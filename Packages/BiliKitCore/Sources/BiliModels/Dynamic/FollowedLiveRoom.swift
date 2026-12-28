import Foundation

/// 关注动态里的开播条目。
///
/// 只保存列表展示信息和从房间号生成的官方网页地址，不持有跳转参数或播放资源。
public struct FollowedLiveRoom: Identifiable, Sendable, Hashable {
    package static let host = "live.bilibili.com"

    public let id: Int64
    public let name: String
    public let title: String
    public let avatarURL: URL?
    public let webPageURL: URL

    /// 只允许正整数房间号组成固定主机的 HTTPS 直达地址，避免把接口的任意跳转交给浏览器，见 SECURITY-MODEL §4。
    public init?(roomID: Int64, name: String, title: String, avatarURL: URL?) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard roomID > 0, !name.isEmpty, let url = URL(string: "https://\(Self.host)/\(roomID)")
        else { return nil }
        self.id = roomID
        self.name = name
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.avatarURL = avatarURL
        webPageURL = url
    }
}
