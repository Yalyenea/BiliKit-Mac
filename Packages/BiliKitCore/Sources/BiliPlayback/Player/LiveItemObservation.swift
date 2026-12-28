@preconcurrency import AVFoundation
import BiliApplication
import Foundation

/// 直播项就绪后的失败与自然结束观察，点播进度和结束策略不参与。
///
/// AVPlayerEngine 换项前释放本对象，先撤销等待任务再注销观察。播放恢复和主动暂停也结束等待；
/// 回调统一回主线程，由引擎核对加载代次，防止旧项终止新台。
@MainActor
final class LiveItemObservation {
    /// 清单可能仍能访问却已停止更新。
    ///
    /// 给 AVPlayer 留出多次分段刷新时间，再让用户手动重连。
    private static let stallDeadline: Duration = .seconds(20)
    private let stall = LatestTask()
    private let control: NSKeyValueObservation
    private let status: NSKeyValueObservation
    private let end: NSObjectProtocol
    private let failure: NSObjectProtocol

    init(
        player: AVPlayer,
        item: AVPlayerItem,
        onEnd: @escaping @MainActor @Sendable (LiveStreamEnd) -> Void
    ) {
        control = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak stall] player, _ in
            Task { @MainActor [weak player, weak stall] in
                guard let player, let stall else { return }
                guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate else {
                    stall.cancel()
                    return
                }
                guard !stall.isRunning else { return }
                stall.replace { [weak player] isCurrent in
                    try? await Task.sleep(for: Self.stallDeadline)
                    guard isCurrent(), player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    else { return }
                    // 结束回调会同步卸载本观察并取消等待任务。和通知一样单独交付，避免取消状态吞掉页面的中断提示。
                    Task { @MainActor in onEnd(.interrupted) }
                }
            }
        }
        let center = NotificationCenter.default
        end = center.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in onEnd(.ended) }
        }
        failure = center.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in onEnd(.interrupted) }
        }
        status = item.observe(\.status, options: [.initial, .new]) { observed, _ in
            if observed.status == .failed {
                Task { @MainActor in onEnd(.interrupted) }
            }
        }
    }

    isolated deinit {
        stall.cancel()
        control.invalidate()
        status.invalidate()
        NotificationCenter.default.removeObserver(end)
        NotificationCenter.default.removeObserver(failure)
    }
}
