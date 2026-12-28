import BiliModels
import BiliNetworking
import Foundation

/// 房间状态与本次许可的直播流，只保留起播候选，签名参数不进入导航或缓存。
struct LiveRoomPlaybackPayload: Decodable, Sendable {
    private let roomID: Int64
    private let shortID: Int64?
    private let status: Int
    private let hidden: Bool
    private let locked: Bool
    private let encrypted: Bool
    private let info: PlayInfo?

    private enum CodingKeys: String, CodingKey {
        case roomID = "room_id"
        case shortID = "short_id"
        case status = "live_status"
        case hidden = "is_hidden"
        case locked = "is_locked"
        case encrypted
        case info = "playurl_info"
    }

    /// 长短房间号必须命中请求，隐藏、加密与锁定优先于流信息，不把轮播当直播，见 SECURITY-MODEL §4。
    func playback(for requestedID: Int64) throws -> LiveRoomPlayback {
        guard roomID > 0, roomID == requestedID || shortID == requestedID else {
            throw BiliAPIError.decodingFailed
        }
        guard !hidden, !locked, !encrypted else { return .restricted }
        switch status {
        case 0, 2: return .ended
        case 1: break
        default: throw BiliAPIError.decodingFailed
        }
        guard let streams = info?.playurl?.stream else { return .restricted }
        // 多个 CDN 可提供同一个房间。先选 TS，避免部分分片 MP4 可以走时却没有首帧。
        var seen = Set<URL>()
        var candidates: [LiveHLSStream] = []
        for formatName in ["ts", "fmp4"] {
            for entry in streams where entry.protocolName == "http_hls" {
                for format in entry.format where format.name == formatName {
                    for codec in format.codec where codec.name == "avc" || codec.name == "hevc" {
                        for endpoint in codec.endpoints {
                            guard let url = codec.playlistURL(at: endpoint),
                                seen.insert(url).inserted
                            else { continue }
                            candidates.append(LiveHLSStream(playlist: url))
                            if candidates.count == Self.routeLimit { return .streams(candidates) }
                        }
                    }
                }
            }
        }
        return candidates.isEmpty ? .unsupported : .streams(candidates)
    }

    /// 每种封装按两个 CDN 预留候选，限制单次地址总数，避免异常响应引发连续重试。
    private static let routeLimit = 4

    private struct PlayInfo: Decodable {
        let playurl: PlayURL?
    }

    private struct PlayURL: Decodable {
        let stream: [Stream]
    }

    private struct Stream: Decodable {
        let protocolName: String
        let format: [Format]

        enum CodingKeys: String, CodingKey {
            case protocolName = "protocol_name"
            case format
        }
    }

    private struct Format: Decodable {
        let name: String
        let codec: [Codec]

        enum CodingKeys: String, CodingKey {
            case name = "format_name"
            case codec
        }
    }

    private struct Codec: Decodable {
        let name: String
        let base: String
        let endpoints: [Endpoint]

        enum CodingKeys: String, CodingKey {
            case name = "codec_name"
            case base = "base_url"
            case endpoints = "url_info"
        }

        /// 主机、路径和查询各自限定范围，只接受受信 CDN 上的播放列表，见 SECURITY-MODEL §4。
        func playlistURL(at endpoint: Endpoint) -> URL? {
            // 查询可能已从 base 开始，只检查路径扩展名，拼接时保持服务端的顺序和转义。
            guard base.hasPrefix("/"), !base.hasPrefix("//"), !base.contains("#"),
                !base.contains("\\"),
                let path = URLComponents(string: base, encodingInvalidCharacters: false),
                path.percentEncodedPath.hasSuffix(".m3u8")
            else { return nil }
            let host =
                endpoint.host.hasSuffix("/") ? String(endpoint.host.dropLast()) : endpoint.host
            guard let origin = URL(string: host, encodingInvalidCharacters: false),
                BiliMediaCDNURLPolicy().allows(origin), origin.query == nil,
                origin.path(percentEncoded: true).isEmpty,
                // base 可以以问号或 & 结尾，extra 只能延续查询，不能再改路径。
                path.percentEncodedQuery != nil || endpoint.extra.isEmpty
                    || endpoint.extra.hasPrefix("?"),
                let url = URL(
                    string: host + base + endpoint.extra,
                    encodingInvalidCharacters: false
                ),
                url.host == origin.host,
                url.path(percentEncoded: true) == path.percentEncodedPath,
                BiliMediaCDNURLPolicy().allows(url)
            else { return nil }
            return url
        }
    }

    private struct Endpoint: Decodable {
        let host: String
        let extra: String
    }
}
