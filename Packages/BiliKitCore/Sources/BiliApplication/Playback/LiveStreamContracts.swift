import BiliModels

/// 只为用户从关注名单选中的房间读取播放许可，每次换台或重试都重新检查。
///
/// 只请求公开播放信息，禁止带账号和设备凭据，见 SECURITY-MODEL §3。
public protocol LiveStreamRepository: Sendable {
    func playback(for room: FollowedLiveRoom) async throws -> LiveRoomPlayback
}

/// 已开播的直播停止原因，供播放页区分下播和网络中断。
public enum LiveStreamEnd: Sendable, Equatable {
    case ended
    case interrupted
}

/// 清单网络不可达或首帧未就绪时，允许继续尝试同一房间已获许可的其他线路。
///
/// 访问限制、凭据错误和来源校验失败不属于线路问题。
public enum LiveStreamStartError: Error, Sendable {
    case routeUnavailable
}

/// 窗口播放器的直播入口，和点播共享播放器、暂停、继续与停止。
///
/// 首帧可以显示后返回。结束回调只属于当次播放，换台、取消或停止时必须撤销，直播不产生点播进度。
@MainActor
public protocol LiveStreamPlaying: AnyObject {
    var isLiveStreamPlaying: Bool { get }
    func startLiveStream(
        _ stream: LiveHLSStream,
        onEnd: @escaping @MainActor (LiveStreamEnd) -> Void
    ) async throws
    func stop()
}
