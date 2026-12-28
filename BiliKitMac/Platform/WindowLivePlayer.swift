import AVKit
import BiliApplication
import BiliModels
import BiliPlayback

/// 直播的窗口播放入口，媒体项归 AVPlayerEngine，画面就绪由同一窗口的 AVPlayerView 判断。
///
/// AVPlayer 在只有声音时也会进入播放状态。每次准备只观察当前项的首帧，返回、超时和取消都先撤销
/// KVO 与计时任务。换项后旧观察不得停止新项。
@MainActor
final class WindowLivePlayer: LiveStreamPlaying {
    /// 给直播留下几个分段的解码时间，避免只出声的线路耗尽整个房间的连接时限。
    private static let frameDeadline: Duration = .seconds(8)
    private let engine: AVPlayerEngine
    private let host: PlayerHostOwner

    init(engine: AVPlayerEngine, host: PlayerHostOwner) {
        self.engine = engine
        self.host = host
    }

    var isLiveStreamPlaying: Bool { engine.isLiveStreamPlaying }

    func stop() { engine.stop() }

    func startLiveStream(
        _ stream: LiveHLSStream,
        onEnd: @escaping @MainActor (LiveStreamEnd) -> Void
    ) async throws {
        try await engine.startLiveStream(stream, onEnd: onEnd)
        try Task.checkCancellation()
        guard let item = engine.player.currentItem else { throw CancellationError() }
        guard let view = host.livePlayerView, view.player === engine.player else {
            engine.stop()
            throw CancellationError()
        }
        let (readiness, observer) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let observation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { _, _ in
            observer.yield(())
        }
        let deadline = Task {
            try await Task.sleep(for: Self.frameDeadline)
            observer.finish()
        }
        defer {
            observation.invalidate()
            deadline.cancel()
            observer.finish()
        }
        for await _ in readiness {
            try Task.checkCancellation()
            guard engine.player.currentItem === item else { throw CancellationError() }
            if view.isReadyForDisplay { return }
        }
        try Task.checkCancellation()
        guard engine.player.currentItem === item else { throw CancellationError() }
        engine.stop()
        throw LiveStreamStartError.routeUnavailable
    }
}
