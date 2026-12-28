import BiliNetworking
import Foundation

/// 直播媒体清单中的一个初始化段或音视频段，只允许流式转发给当前播放器。
struct LiveHLSSegment: Hashable, Sendable {
    enum Kind: String {
        case transport = "ts"
        case initialization = "mp4"
        case fragment = "m4s"

        var contentType: String { self == .transport ? "video/mp2t" : "video/mp4" }

        var allowedTypes: Set<String> {
            switch self {
            case .transport: ["video/mp2t", "application/octet-stream"]
            case .initialization, .fragment:
                ["video/mp4", "application/mp4", "video/iso.segment", "application/octet-stream"]
            }
        }
    }

    let url: URL
    let kind: Kind
}

/// 一轮直播清单快照，只把本机相对路径交给 AVPlayer，绝不直接交出上游清单。
///
/// 仅重建单轨媒体清单中已知的时间、序列、初始化段与媒体段。忽略附加元数据和低延迟预取指令，
/// 不将未审核的 URI、密钥、远端主清单或带字节区间的资源交给播放器，见 SECURITY-MODEL §4、§5。
struct LiveHLSPlaylist: Sendable {
    enum Failure: Error { case invalid, unsupported, untrusted }

    /// 直播滑动窗口只需要最近的若干段，限制单次字典和回环路由的增长，见 SECURITY-MODEL §5。
    private static let maximumResources = 128

    let data: Data
    let resources: [String: LiveHLSSegment]
    private let paths: [LiveHLSSegment: String]

    init(_ bytes: Data, source: URL, previous: LiveHLSPlaylist?) throws {
        guard let text = String(data: bytes, encoding: .utf8) else { throw Failure.invalid }
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.first == "#EXTM3U" else { throw Failure.invalid }
        var output = ["#EXTM3U"]
        var paths: [LiveHLSSegment: String] = [:]
        var hasMap = false
        var expectsURI = false
        var hasTarget = false
        var hasMedia = false
        var ended = false
        func path(for raw: Substring, kind: LiveHLSSegment.Kind) throws -> String {
            // 相对引用用真实清单 URL 解析，绝对引用也要重新过媒体白名单，见 SECURITY-MODEL §4。
            guard !raw.isEmpty, !raw.contains("\\"), !raw.contains("\""),
                let url = URL(string: String(raw), relativeTo: source)?.absoluteURL,
                BiliMediaCDNURLPolicy().allows(url)
            else { throw Failure.untrusted }
            let segment = LiveHLSSegment(url: url, kind: kind)
            if let path = paths[segment] { return path }
            guard paths.count < Self.maximumResources else { throw Failure.invalid }
            // 同一媒体段在相邻两次刷新中必须同名，否则 AVPlayer 会把同一序列当成被替换的片段。
            let path = previous?.paths[segment] ?? "\(UUID().uuidString).\(kind.rawValue)"
            paths[segment] = path
            return path
        }

        for line in lines.dropFirst() {
            guard !ended else { throw Failure.invalid }
            if !line.hasPrefix("#") {
                guard expectsURI else { throw Failure.invalid }
                output.append(try path(for: line, kind: hasMap ? .fragment : .transport))
                hasMedia = true
                expectsURI = false
                continue
            }
            let fields = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let value = fields.count == 2 ? fields[1] : ""
            switch fields[0] {
            case "#EXT-X-TARGETDURATION", "#EXT-X-VERSION", "#EXT-X-MEDIA-SEQUENCE",
                "#EXT-X-DISCONTINUITY-SEQUENCE":
                guard let number = UInt64(value) else { throw Failure.invalid }
                if fields[0] == "#EXT-X-TARGETDURATION" {
                    guard number > 0, !hasTarget else { throw Failure.invalid }
                    hasTarget = true
                }
                output.append("\(fields[0]):\(number)")
            case "#EXT-X-MAP":
                let prefix = "URI=\""
                guard !expectsURI, value.hasPrefix(prefix), value.hasSuffix("\"") else {
                    throw Failure.unsupported
                }
                let file = try path(
                    for: value.dropFirst(prefix.count).dropLast(),
                    kind: .initialization
                )
                output.append("#EXT-X-MAP:URI=\"\(file)\"")
                hasMap = true
            case "#EXTINF":
                let raw = value.prefix { $0 != "," }
                guard !expectsURI, let duration = Double(raw), duration.isFinite, duration > 0,
                    raw.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) })
                else { throw Failure.invalid }
                output.append("#EXTINF:\(raw),")
                expectsURI = true
            case "#EXT-X-KEY":
                guard value == "METHOD=NONE" else { throw Failure.unsupported }
            case "#EXT-X-BYTERANGE", "#EXT-X-STREAM-INF", "#EXT-X-I-FRAME-STREAM-INF",
                "#EXT-X-SESSION-KEY", "#EXT-X-SKIP", "#EXT-X-MEDIA", "#EXT-X-DEFINE":
                throw Failure.unsupported
            case "#EXT-X-DISCONTINUITY", "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-GAP":
                output.append(String(fields[0]))
            case "#EXT-X-ENDLIST":
                output.append("#EXT-X-ENDLIST")
                ended = true
            default:
                continue
            }
        }
        guard hasTarget, hasMedia, !expectsURI else { throw Failure.invalid }
        self.data = Data((output.joined(separator: "\n") + "\n").utf8)
        self.paths = paths
        self.resources = Dictionary(uniqueKeysWithValues: paths.map { ($1, $0) })
    }
}
