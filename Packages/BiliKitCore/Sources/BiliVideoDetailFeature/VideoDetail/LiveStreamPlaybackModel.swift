import BiliApplication
import BiliModels
import Observation

/// 窗口内当前直播的房间和播放阶段，媒体项与结束观察归共享播放器。
///
/// 导航换台、重试、退出和关窗都先使 LatestTask 失效，再清除播放器。迟到的取流结果和旧房间结束事件
/// 只能通过原请求的 isCurrent 检查写回，不能覆盖新台。连接时限随取流任务结束而取消。
@MainActor
@Observable
public final class LiveStreamPlaybackModel {
    /// 直播页面的显示状态，切换到普通视频前必须重置到空闲。
    public enum Phase: Equatable {
        case idle, connecting, playing, ended, restricted, unsupported, interrupted
    }

    public private(set) var room: FollowedLiveRoom?
    public private(set) var phase = Phase.idle
    /// 在同一房间的首条线路不可用时展示换线进度，换台或重试从首条重新开始。
    public private(set) var isSwitchingRoute = false

    /// 导航覆盖直播页时只暂停正在播放的媒体，保留用户手动暂停的意图。
    public var isPlaying: Bool { playback.isLiveStreamPlaying }

    /// 预留接口、清单和数个直播分段的准备时间，过久则让用户主动重试。
    private static let connectionDeadline: Duration = .seconds(25)
    private let repository: any LiveStreamRepository
    private let playback: any LiveStreamPlaying
    private let request = LatestTask()

    public init(repository: any LiveStreamRepository, playback: any LiveStreamPlaying) {
        self.repository = repository
        self.playback = playback
    }

    /// 导航只从关注名单或同一历史项选择房间；每次进入都要重新取流。
    public func select(_ room: FollowedLiveRoom) {
        reset()
        self.room = room
        isSwitchingRoute = false
        phase = .connecting
        request.replace { [weak self, playback, repository] isCurrent in
            guard isCurrent() else { return }
            let deadline = Task { @MainActor [weak self] in
                try await Task.sleep(for: Self.connectionDeadline)
                guard let self, isCurrent(), phase == .connecting else { return }
                request.cancel()
                playback.stop()
                phase = .interrupted
            }
            defer { deadline.cancel() }
            do {
                let permission = try await repository.playback(for: room)
                guard isCurrent() else { return }
                switch permission {
                case .streams(let streams):
                    for stream in streams {
                        guard isCurrent(), self?.phase == .connecting else { return }
                        do {
                            try await playback.startLiveStream(stream) { [weak self] event in
                                guard let self, isCurrent() else { return }
                                phase = event == .ended ? .ended : .interrupted
                                request.cancel()
                            }
                            guard isCurrent(), self?.phase == .connecting else { return }
                            self?.phase = .playing
                            return
                        } catch LiveStreamStartError.routeUnavailable {
                            guard isCurrent(), self?.phase == .connecting else { return }
                            self?.isSwitchingRoute = true
                        }
                    }
                    self?.phase = .interrupted
                case .ended: self?.phase = .ended
                case .restricted: self?.phase = .restricted
                case .unsupported: self?.phase = .unsupported
                }
            } catch {
                guard isCurrent() else { return }
                self?.phase = .interrupted
            }
        }
    }

    func reconnect() {
        if let room { select(room) }
    }

    /// 只有直播持有窗口播放器时才能停止它，避免离场回调关闭随后开始的点播。
    public func reset() {
        guard room != nil else { return }
        request.cancel()
        room = nil
        phase = .idle
        playback.stop()
    }
}
