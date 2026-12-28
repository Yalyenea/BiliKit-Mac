import BiliApplication
import BiliModels
import BiliNetworking
import Foundation
@preconcurrency import Network
import Synchronization

/// 一次直播会话的清单与媒体路由。
///
/// 每个播放项的 loopback server 只持有一个 relay。请求归连接的 Task，断开与换台由 server 按连接取消；
/// 本 actor 只保留当前和上一轮分段，容许刷新时 AVPlayer 仍在索取上一轮的内容。
actor LiveHLSRelay {
    static let entry = "live.m3u8"
    static let contentType = "application/vnd.apple.mpegurl"
    /// 清单只描述最近的窗口，避免异常 CDN 响应撑大内存和解析工作，见 SECURITY-MODEL §4。
    private static let maximumPlaylistBytes: UInt64 = 256 * 1_024
    /// 能容纳数秒高码率直播；超过即中断该次请求，不把直播路由用作任意文件传输，见 SECURITY-MODEL §5。
    private static let maximumSegmentBytes: UInt64 = 32 * 1_024 * 1_024
    private static let playlistTypes: Set<String> = [
        contentType, "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl",
        "application/octet-stream"
    ]
    private static let headers = [
        "User-Agent": HTTPUserAgent.browserCompatible, "Referer": "https://live.bilibili.com/"
    ]

    private let url: URL
    private let client: any HTTPMediaObjectStreaming
    /// 起播前先验证清单，第一次本机请求直接消费校验结果，避免对同一份清单发两次上游请求。
    private var initialPlaylist: Data?
    private var current: LiveHLSPlaylist?
    private var previous: LiveHLSPlaylist?
    /// 每次取清单递增，较早发起的响应晚到时取已发布的较新清单，不能把分段表倒退。
    private var requestNumber: UInt64 = 0
    private var publishedNumber: UInt64 = 0

    init(stream: LiveHLSStream, client: any HTTPMediaObjectStreaming) throws {
        // 进入网络层前重复核对来源，禁止把回环服务用作外部 URL 代理，见 SECURITY-MODEL §4。
        guard BiliMediaCDNURLPolicy().allows(stream.playlist),
            stream.playlist.pathExtension == "m3u8"
        else {
            throw LiveHLSPlaylist.Failure.untrusted
        }
        url = stream.playlist
        self.client = client
    }

    /// 只给 AVPlayer 安装本机 URL。
    ///
    /// 准备失败或任务取消时先停监听再抛出错误。
    static func prepare(
        _ stream: LiveHLSStream,
        client: any HTTPMediaObjectStreaming
    ) async throws -> PreparedPlaybackAsset {
        let relay = try LiveHLSRelay(stream: stream, client: client)
        try await relay.prime()
        try Task.checkCancellation()
        let server = LoopbackPlaybackServer()
        do {
            try await server.start()
            try Task.checkCancellation()
            let entryURL = try server.registerLive(relay)
            return PreparedPlaybackAsset(url: entryURL, server: server)
        } catch {
            server.stop()
            throw error
        }
    }

    /// 先于注册本地路由执行，只有网络传输失败才允许换线。
    ///
    /// 拒绝重定向、访问限制和无效响应后不重放，见 SECURITY-MODEL §4。
    private func prime() async throws {
        do {
            initialPlaylist = try await playlist()
        } catch HTTPRangeResponseError.transport {
            try Task.checkCancellation()
            throw LiveStreamStartError.routeUnavailable
        }
    }

    func playlist() async throws -> Data {
        if let initialPlaylist {
            self.initialPlaylist = nil
            return initialPlaylist
        }
        requestNumber &+= 1
        let number = requestNumber
        let buffer = Mutex(Data())
        try await client.streamObject(
            from: url,
            headers: Self.headers,
            allowedTypes: Self.playlistTypes,
            maximumBytes: Self.maximumPlaylistBytes,
            onResponse: { _ in },
            onChunk: { chunk in buffer.withLock { $0.append(chunk) } }
        )
        try Task.checkCancellation()
        if number < publishedNumber, let current { return current.data }
        let snapshot = try LiveHLSPlaylist(buffer.withLock { $0 }, source: url, previous: current)
        publishedNumber = number
        previous = current
        current = snapshot
        return snapshot.data
    }

    func segment(for key: String) -> LiveHLSSegment? {
        current?.resources[key] ?? previous?.resources[key]
    }

    /// 连接只提供表内的分段，由受限媒体 transport 逐块转发，见 SECURITY-MODEL §4、§5。
    func stream(_ segment: LiveHLSSegment, to connection: NWConnection) async throws {
        guard BiliMediaCDNURLPolicy().allows(segment.url) else {
            throw LiveHLSPlaylist.Failure.untrusted
        }
        let writer = LiveSegmentWriter(connection: connection, kind: segment.kind)
        do {
            try await client.streamObject(
                from: segment.url,
                headers: Self.headers,
                allowedTypes: segment.kind.allowedTypes,
                maximumBytes: Self.maximumSegmentBytes,
                onResponse: { length in await writer.accept(length: length) },
                onChunk: { chunk in try await writer.append(chunk) }
            )
            guard await writer.started else { throw LiveHLSPlaylist.Failure.invalid }
            connection.cancel()
        } catch {
            // 已有响应头时只能断开，不能把 502 接在媒体字节后面，见 SECURITY-MODEL §5。
            if await writer.started { throw CancellationError() }
            throw error
        }
    }
}

extension LoopbackPlaybackServer {
    /// 与点播共用 Host、随机路径、请求头和连接上限，直播只接受清单或其生成的分段名，见 SECURITY-MODEL §5。
    func respondLive(
        to request: LoopbackHTTPRequest,
        key: String,
        relay: LiveHLSRelay,
        on connection: NWConnection
    ) async throws {
        if key == LiveHLSRelay.entry {
            let bytes = try await relay.playlist()
            try await respond(
                to: request,
                with: .inMemory(data: bytes, contentType: LiveHLSRelay.contentType),
                on: connection
            )
            return
        }
        guard let segment = await relay.segment(for: key) else {
            sendStatus(404, reason: "Not Found", on: connection)
            return
        }
        // 清单不允许 BYTERANGE，分段按完整 HTTP 对象响应。HEAD 不向上游取媒体正文。
        if request.method == "HEAD" {
            try await Self.sendChunk(
                LiveSegmentWriter.head(for: segment.kind, length: nil),
                on: connection
            )
            connection.cancel()
        } else {
            try await relay.stream(segment, to: connection)
        }
    }
}

/// 单个直播分段的下游写入器，只暂存验证格式所需的首部，连接与取消由 loopback server 管理。
private actor LiveSegmentWriter {
    /// ISO BMFF 盒头的类型是第 5–8 字节；TS 包只需首字节。
    private static let signatureLength = 8
    let connection: NWConnection
    let kind: LiveHLSSegment.Kind
    private var length: UInt64?
    private var prefix = Data()
    private(set) var started = false

    init(connection: NWConnection, kind: LiveHLSSegment.Kind) {
        self.connection = connection
        self.kind = kind
    }

    func accept(length: UInt64?) { self.length = length }

    static func head(for kind: LiveHLSSegment.Kind, length: UInt64?) -> Data {
        var headers = [
            "Connection": "close", "Cache-Control": "no-store",
            "Accept-Ranges": "none", "Content-Type": kind.contentType
        ]
        if let length { headers["Content-Length"] = String(length) }
        return LoopbackPlaybackServer.responseHead(status: 200, reason: "OK", headers: headers)
    }

    func append(_ chunk: Data) async throws {
        guard !started else {
            try await LoopbackPlaybackServer.sendChunk(chunk, on: connection)
            return
        }
        let consumed = min(Self.signatureLength - prefix.count, chunk.count)
        prefix.append(chunk.prefix(consumed))
        guard prefix.count == Self.signatureLength else { return }
        // 部分 CDN 返回通用二进制类型，避免把 HTML 或嵌套的远端清单当作分段交给 AVPlayer，见 SECURITY-MODEL §4。
        let valid: Bool
        switch kind {
        case .transport:
            valid = prefix.first == 0x47 || prefix.starts(with: "ID3".utf8)
        case .initialization, .fragment:
            let box = String(decoding: prefix.suffix(4), as: UTF8.self)
            valid = ["ftyp", "moov", "styp", "sidx", "moof", "emsg", "prft", "free"].contains(box)
        }
        guard valid else { throw LiveHLSPlaylist.Failure.invalid }
        started = true
        var first = Self.head(for: kind, length: length)
        first.append(prefix)
        try await LoopbackPlaybackServer.sendChunk(first, on: connection)
        if consumed < chunk.count {
            try await LoopbackPlaybackServer.sendChunk(chunk.dropFirst(consumed), on: connection)
        }
    }
}
