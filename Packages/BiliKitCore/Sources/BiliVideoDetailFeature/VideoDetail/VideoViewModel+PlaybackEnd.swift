import BiliApplication
import BiliModels

extension VideoViewModel {
    /// 当前 item 播完时按偏好处理（`PlaybackEndPolicy`），返回做了什么或要调用方接着做什么。
    ///
    /// 由 App 的播放结束观察者在时间线刚进入 `ended` 时调用一次。`snapshot` 必须属于此刻呈现、也是最新请求的那一项，
    /// 且页面已就绪；用户刚另选了分 P 或视频、旧 item 的结束才到时不动作。重播在这里执行，成功后断点浮层随之收起：它说的
    /// “上次看到”已经不是这一轮。下一项（`PlaybackNextItem`）只给出，不在这里跳转：跳转要经过 App 的导航。
    public func handlePlaybackEnded(
        _ snapshot: PlaybackTimelineSnapshot,
        behavior: PlaybackEndBehavior
    ) async -> PlaybackEndHandling {
        guard snapshot.state == .ended, isPresenting(snapshot) else { return .none }
        if let program = presentedProgramPlayback {
            return await handleProgramPlaybackEnded(program, behavior: behavior)
        }
        guard
            case .ready(let playable) = state,
            let identity = presentedPlaybackIdentity,
            let intent = playbackIntent
        else { return .none }
        let context = playable.context
        let next: PlaybackNextItem?
        switch PlaybackEndPolicy.action(behavior: behavior, accessNotice: playable.accessNotice) {
        case .none:
            return .none
        case .replay:
            next = .replay
        case .next(let wraps):
            // 用户在选集菜单里另选的一集还在解析：那是用户的选择，连播不抢。
            if let selected = selectedCollectionEpisode,
                collectionEpisodePageStates[selected] == .loading
            {
                return .none
            }
            next = PlaybackNextItem.after(
                page: context.selectedPage,
                in: context,
                episode: currentCollectionEpisode(for: identity, in: context),
                wraps: wraps
            )
        }
        switch next {
        case nil:
            return .none
        case .replay:
            guard await playback.replayFromBeginning(identity: identity, intent: intent) else {
                return .replayFailed
            }
            if presentedPlaybackIdentity == identity {
                clearResumeNotice()
            }
            return .replayed
        case .page(let page):
            return .advance(.page(bvid: identity.bvid, page: page))
        case .episode(let episode):
            guard episode.isPlayableSelection else { return .nextUnavailable }
            return .advance(.episode(episode))
        }
    }

    private func handleProgramPlaybackEnded(
        _ program: ProgramEpisodePlayback,
        behavior: PlaybackEndBehavior
    ) async -> PlaybackEndHandling {
        guard !program.playback.isProgramPreview, let intent = playbackIntent else { return .none }
        switch PlaybackEndPolicy.action(behavior: behavior, accessNotice: nil) {
        case .none:
            return .none
        case .replay:
            break
        case .next(let wraps):
            let episodes = program.season.episodes
            guard let index = episodes.firstIndex(where: { $0.id == program.episode.id }) else {
                return .none
            }
            let following = episodes.index(after: index)
            guard following < episodes.endIndex || wraps else { return .none }
            let next = episodes[following < episodes.endIndex ? following : episodes.startIndex]
            if next.id != program.episode.id {
                guard next.bvid != nil, next.cid != nil else { return .nextUnavailable }
                return .advance(.program(next))
            }
        }
        guard await playback.replayFromBeginning(identity: program.identity, intent: intent) else {
            return .replayFailed
        }
        if playbackIntent == intent { clearResumeNotice() }
        return .replayed
    }

    /// `snapshot` 是否仍属于此刻呈现、也是最新请求的那一项（含同一次 load）。
    ///
    /// 播完的处理在动作前核对；连播的下一集解析完才跳转，跳转前也经它核对，期间用户换了分 P 或视频就作废。
    public func isPresenting(_ snapshot: PlaybackTimelineSnapshot) -> Bool {
        guard let identity = presentedPlaybackIdentity, let intent = playbackIntent else {
            return false
        }
        return snapshot.identity == identity
            && requestedPlaybackIdentity == identity
            && snapshot.loadIntent == intent
    }
}
