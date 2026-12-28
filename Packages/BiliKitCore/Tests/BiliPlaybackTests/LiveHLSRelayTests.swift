import BiliApplication
import BiliModels
import BiliNetworking
import Foundation
import Testing

@testable import BiliPlayback

/// 直播清单只向播放器披露当前会话的分段，刷新不破坏在读分段，未知或未获许可的引用不能触发远端请求。
@Suite(.timeLimit(.minutes(1)))
struct LiveHLSRelayTests {
    private let origin = URL(string: "https://edge.bilivideo.com/live/index.m3u8?key=sample")!

    @Test
    func slidingPlaylistIssuesStableBoundedLocalRoutesAndForwardsOnlyMedia() async throws {
        let transport = LiveFixtureTransport()
        let asset = try await LiveHLSRelay.prepare(
            LiveHLSStream(playlist: origin),
            client: transport
        )
        defer { asset.stop() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func paths() async throws -> [String] {
            let (data, response) = try await session.data(from: asset.url)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("https:") && !text.contains("sig="))
            return text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(
                String.init
            )
        }
        let first = try await paths()
        let second = try await paths()
        try #require(first.count == 2 && second.count == 2)
        #expect(first.last == second.first)
        let url = try #require(URL(string: first[0], relativeTo: asset.url))
        let (bytes, response) = try await session.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(bytes == LiveFixtureTransport.transportPacket)
        _ = try await paths()
        let (_, expired) = try await session.data(from: url)
        #expect((expired as? HTTPURLResponse)?.statusCode == 404)
        #expect(await transport.requestedMedia == ["/live/part1.ts"])
    }

    @Test
    func onlyTransportFailureAllowsAnotherRoute() async {
        let stream = LiveHLSStream(playlist: origin)
        await #expect(throws: LiveStreamStartError.routeUnavailable) {
            _ = try await LiveHLSRelay.prepare(
                stream,
                client: LiveFixtureTransport(failure: .transport(errorType: "URLError"))
            )
        }
        for failure in [HTTPRangeResponseError.statusCode(403), .statusCode(302), .disallowedURL] {
            await #expect(throws: failure) {
                _ = try await LiveHLSRelay.prepare(
                    stream,
                    client: LiveFixtureTransport(failure: failure)
                )
            }
        }
    }

    @Test
    func fragmentedMP4MapAndSegmentsAreRewrittenWithoutForwardingPreloadHints() throws {
        let text = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:3
            #EXT-X-MAP:URI="init.mp4"
            #EXTINF:2.0,ignored title
            https://cdn.bilivideo.cn/chunk.m4s?sig=sample
            #EXT-X-PRELOAD-HINT:TYPE=PART,URI="https://other.test/next"
            """
        let index = try LiveHLSPlaylist(Data(text.utf8), source: origin, previous: nil)
        let result = String(decoding: index.data, as: UTF8.self)
        #expect(result.contains("#EXT-X-MAP:URI="))
        #expect(!result.contains("other.test") && !result.contains("https:"))
        #expect(Set(index.resources.values.map(\.kind)) == [.initialization, .fragment])
    }

    @Test(arguments: [
        "#EXTINF:2,\nhttps://cdn.bilivideo.com.untrusted.test/media.ts",
        "#EXTINF:2,\n//127.0.0.1/media.ts",
        "#EXT-X-MAP:URI=\"https://example.org/private.mp4\"\n#EXTINF:2,\nchunk.m4s",
        "#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF:2,\nmedia.ts",
        "#EXT-X-STREAM-INF:BANDWIDTH=1200000\nnested.m3u8",
        "#EXTINF:2,\n#EXT-X-BYTERANGE:300@0\nfile.mp4"
    ])
    func rejectsUnsafeOrUnsupportedMedia(_ content: String) {
        let data = Data("#EXTM3U\n#EXT-X-TARGETDURATION:2\n\(content)\n".utf8)
        #expect(throws: LiveHLSPlaylist.Failure.self) {
            try LiveHLSPlaylist(data, source: origin, previous: nil)
        }
    }
}

/// 连续返回向前滑动一段的清单，记录实际转发的媒体路径，网络留在本机回环内。
private actor LiveFixtureTransport: HTTPMediaObjectStreaming {
    static let transportPacket = Data([0x47]) + Data(repeating: 0, count: 187)
    private let failure: HTTPRangeResponseError?
    private var sequence = 0
    private(set) var requestedMedia: [String] = []

    init(failure: HTTPRangeResponseError? = nil) {
        self.failure = failure
    }

    func streamObject(
        from url: URL,
        headers: [String: String],
        allowedTypes: Set<String>,
        maximumBytes: UInt64,
        onResponse: @escaping @Sendable (UInt64?) async throws -> Void,
        onChunk: @escaping @Sendable (Data) async throws -> Void
    ) async throws {
        if let failure { throw failure }
        let bytes: Data
        if url.pathExtension == "m3u8" {
            sequence += 1
            let playlist = """
                #EXTM3U
                #EXT-X-TARGETDURATION:3
                #EXT-X-MEDIA-SEQUENCE:\(sequence)
                #EXTINF:2,
                part\(sequence).ts?sig=sample
                #EXTINF:2,
                part\(sequence+1).ts?sig=sample
                """
            bytes = Data(playlist.utf8)
        } else {
            requestedMedia.append(url.path)
            bytes = Self.transportPacket
        }
        try await onResponse(UInt64(bytes.count))
        try await onChunk(bytes.prefix(3))
        try await onChunk(bytes.dropFirst(3))
    }
}
