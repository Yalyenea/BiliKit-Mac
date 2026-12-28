import BiliModels
import Foundation

extension BiliAPIClient {
    /// 从关注名单中的房间号读取网页端公开的 HLS 播放信息。
    ///
    /// 直播 API 使用单独的固定主机，不转发用户链接、账号或设备 Cookie，见 SECURITY-MODEL §3、§4。
    func liveRoomPlayback(roomID: Int64) async throws -> LiveRoomPlayback {
        guard roomID > 0 else { throw BiliAPIError.invalidRequest }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.live.bilibili.com"
        components.path = "/xlive/web-room/v2/index/getRoomPlayInfo"
        // 请求 HLS 的 TS 和 fMP4，接受 AVC、HEVC。原画只作为偏好，始终使用服务端实际下发的档位与签名。
        components.queryItems = [
            URLQueryItem(name: "room_id", value: String(roomID)),
            URLQueryItem(name: "protocol", value: "1"),
            URLQueryItem(name: "format", value: "1,2"),
            URLQueryItem(name: "codec", value: "0,1"),
            URLQueryItem(name: "qn", value: "10000"),
            URLQueryItem(name: "platform", value: "web"),
            URLQueryItem(name: "ptype", value: "8")
        ]
        guard let url = components.url else { throw BiliAPIError.invalidRequest }
        let payload: LiveRoomPlaybackPayload = try await get(
            url: url,
            referer: "https://live.bilibili.com/",
            access: .unlinkedAnonymous
        )
        return try payload.playback(for: roomID)
    }
}
