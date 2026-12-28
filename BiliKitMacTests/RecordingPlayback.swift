import BiliApplication
import BiliModels
import Foundation

@testable import BiliKit

/// 播放 port 的唯一测试替身：记录 load/begin/stop；`holdsLoads` 时 load 挂起到
/// `failPendingLoad()` 为止，用于驱动加载失败路径。
@MainActor
final class RecordingPlayback: PlaybackControlling, LiveStreamPlaying {
    private struct ControlledFailure: Error {}

    private let holdsLoads: Bool
    private(set) var loadedIdentities: [PlaybackItemIdentity] = []
    private(set) var startedIdentities: [PlaybackItemIdentity] = []
    private(set) var stopCallCount = 0
    private var pendingLoad: CheckedContinuation<Void, any Error>?
    private var loadWaiters = CountWaiters()
    private var stopWaiters = CountWaiters()

    init(holdsLoads: Bool = false) {
        self.holdsLoads = holdsLoads
    }

    func playbackFailureEvents() -> AsyncStream<PlaybackFailureEvent> {
        AsyncStream { $0.finish() }
    }

    func playbackSourceExpiryEvents() -> AsyncStream<PlaybackSourceExpiryEvent> {
        AsyncStream { $0.finish() }
    }

    func refreshSource(
        _ playback: VideoPlayback,
        identity: PlaybackItemIdentity,
        intent: PlaybackLoadIntent
    ) async throws {}

    func load(
        _ playback: VideoPlayback,
        identity: PlaybackItemIdentity,
        intent: PlaybackLoadIntent,
        startPositionSeconds: Double?
    ) async throws {
        loadedIdentities.append(identity)
        loadWaiters.resume(reaching: loadedIdentities.count)
        guard holdsLoads else { return }
        try await withCheckedThrowingContinuation { continuation in
            pendingLoad = continuation
        }
    }

    func beginPlayback(
        identity: PlaybackItemIdentity,
        intent: PlaybackLoadIntent
    ) async -> PlaybackStartOutcome {
        startedIdentities.append(identity)
        return .startedAtBeginning
    }

    func restartFromBeginning(
        identity: PlaybackItemIdentity,
        intent: PlaybackLoadIntent,
        resumeToken: PlaybackResumeToken
    ) async -> Bool { false }

    func replayFromBeginning(
        identity: PlaybackItemIdentity,
        intent: PlaybackLoadIntent
    ) async -> Bool { false }

    private(set) var isLiveStreamPlaying = false
    var unavailableLiveRoutes: Set<URL> = []
    private(set) var displayedLiveStream: LiveHLSStream?
    private(set) var liveEndHandlers: [@MainActor (LiveStreamEnd) -> Void] = []

    func startLiveStream(
        _ stream: LiveHLSStream,
        onEnd: @escaping @MainActor (LiveStreamEnd) -> Void
    ) async throws {
        if unavailableLiveRoutes.contains(stream.playlist) {
            throw LiveStreamStartError.routeUnavailable
        }
        displayedLiveStream = stream
        liveEndHandlers.append(onEnd)
        isLiveStreamPlaying = true
    }

    func play() { isLiveStreamPlaying = true }

    func pause() { isLiveStreamPlaying = false }

    func stop() {
        displayedLiveStream = nil
        isLiveStreamPlaying = false
        stopCallCount += 1
        stopWaiters.resume(reaching: stopCallCount)
    }

    func failPendingLoad() {
        pendingLoad?.resume(throwing: ControlledFailure())
        pendingLoad = nil
    }

    func waitForLoadCallCount(_ target: Int) async {
        await withCheckedContinuation {
            loadWaiters.add($0, until: target, current: loadedIdentities.count)
        }
    }

    func waitForStopCallCount(_ target: Int) async {
        await withCheckedContinuation {
            stopWaiters.add($0, until: target, current: stopCallCount)
        }
    }
}

/// 直播读取替身由测试提供指定房间的许可，默认不返回播放源。
struct LiveStreamRepositoryStub: LiveStreamRepository {
    let resolve: @Sendable (FollowedLiveRoom) async throws -> LiveRoomPlayback

    init(
        resolve: @escaping @Sendable (FollowedLiveRoom) async throws -> LiveRoomPlayback = { _ in
            .ended
        }
    ) {
        self.resolve = resolve
    }

    func playback(for room: FollowedLiveRoom) async throws -> LiveRoomPlayback {
        try await resolve(room)
    }
}
