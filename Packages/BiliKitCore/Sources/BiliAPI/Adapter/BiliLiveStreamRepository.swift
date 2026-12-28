import BiliApplication
import BiliModels

/// 把关注主播的播放许可读取交给窗口 API，连接与取消归窗口及其播放会话。
public struct BiliLiveStreamRepository: LiveStreamRepository {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient) {
        self.client = client
    }

    public func playback(for room: FollowedLiveRoom) async throws -> LiveRoomPlayback {
        do {
            return try await client.liveRoomPlayback(roomID: room.id)
        } catch {
            throw BiliAPIError.contentApplicationError(for: error)
        }
    }
}
