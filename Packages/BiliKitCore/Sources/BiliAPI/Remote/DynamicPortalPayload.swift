import BiliModels
import BiliNetworking
import Foundation

/// 关注动态页的开播名单。
///
/// 只认 live_users，忽略最近投稿和推荐，明确为空与响应形状错误分开处理。
struct DynamicPortalPayload: Decodable, Sendable {
    let rooms: [FollowedLiveRoom]

    private enum CodingKeys: String, CodingKey {
        case liveUsers = "live_users"
    }

    private struct LiveUsers: Decodable {
        let items: [LossyDecodable<LiveUser>]
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decodeNil(forKey: .liveUsers) {
            rooms = []
            return
        }
        let users = try container.decode(LiveUsers.self, forKey: .liveUsers)
        var seen = Set<Int64>()
        let valid = users.items.compactMap(\.value)
        // 不能把整份名单都无法识别误报成「没有人开播」，见 SECURITY-MODEL §3。
        guard users.items.isEmpty || !valid.isEmpty else { throw BiliAPIError.decodingFailed }
        rooms = valid.compactMap(\.room).filter { seen.insert($0.id).inserted }
    }
}

private struct LiveUser: Decodable, Sendable {
    let room: FollowedLiveRoom?

    private enum CodingKeys: String, CodingKey {
        case uname, title, face
        case jumpURL = "jump_url"
        case isFollowed = "is_follow"
        case liveStatus = "live_status"
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // 只接受关注开播名单上的房间，显式标为未关注、下播或轮播的行不可打开，见 SECURITY-MODEL §3。
        if fields.contains(.isFollowed) {
            guard let followed = fields.decodeLossyBool(forKey: .isFollowed) else {
                throw BiliAPIError.decodingFailed
            }
            if !followed {
                room = nil
                return
            }
        }
        if fields.contains(.liveStatus), try fields.decodeIntegerText(forKey: .liveStatus) != "1" {
            room = nil
            return
        }
        guard let id = Self.roomID(try fields.decode(String.self, forKey: .jumpURL)) else {
            throw BiliAPIError.decodingFailed
        }
        let avatar = fields.decodeLossyIfPresent(String.self, forKey: .face).flatMap(
            WebImageURL.parse
        )
        room = FollowedLiveRoom(
            roomID: id,
            name: try fields.decode(String.self, forKey: .uname),
            title: try fields.decodeIfPresent(String.self, forKey: .title) ?? "",
            // 主播头像沿用 B 站图床规则，不让不合规图片影响房间入口，见 SECURITY-MODEL §4。
            avatarURL: avatar.flatMap { BiliBFSImageURLPolicy.allows($0) ? $0 : nil }
        )
        guard room != nil else { throw BiliAPIError.decodingFailed }
    }

    /// 只从官方主机的单段十进制路径提取房间号，拒绝用户信息、端口变更和编码分隔符，见 SECURITY-MODEL §4。
    private static func roomID(_ link: String) -> Int64? {
        let absolute = RemoteURLString.resolvingProtocolRelative(link)
        guard let url = URL(string: absolute, encodingInvalidCharacters: false),
            PublicHTTPSURLPolicy().allows(url), url.host()?.lowercased() == FollowedLiveRoom.host
        else { return nil }
        let path = url.path(percentEncoded: true)
        guard path.hasPrefix("/"), let number = Int64(path.dropFirst()), number > 0,
            path == "/\(number)"
        else { return nil }
        return number
    }
}
