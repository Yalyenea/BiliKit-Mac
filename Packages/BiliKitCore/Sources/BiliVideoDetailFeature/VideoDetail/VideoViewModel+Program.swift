import BiliApplication
import BiliModels

/// 播放页的节目详情与选集进度。
///
/// 由视频模型持有，播放宿主与稿件共用。
public enum ProgramPlaybackState: Sendable, Equatable {
    case loading
    case choosing(ProgramSeason)
    case preparing(ProgramSeason, ProgramEpisode)
    case ready(ProgramEpisodePlayback)
    case failed(ProgramSeason?, ProgramEpisode?, VideoLoadFailure)

    var season: ProgramSeason? {
        switch self {
        case .loading: nil
        case .choosing(let season), .preparing(let season, _), .failed(let season?, _, _): season
        case .ready(let item): item.season
        case .failed(nil, _, _): nil
        }
    }

    var episode: ProgramEpisode? {
        switch self {
        case .preparing(_, let episode), .failed(_, let episode?, _): episode
        case .ready(let item): item.episode
        case .loading, .choosing, .failed(_, nil, _): nil
        }
    }
}

/// 已解析并安装的节目媒体，供时间线、系统播放信息与进度匹配同一剧集。
public struct ProgramEpisodePlayback: Sendable, Equatable {
    public let season: ProgramSeason
    public let episode: ProgramEpisode
    public let identity: PlaybackItemIdentity
    public let playback: VideoPlayback
}

/// 可重试的节目选择。
///
/// 只保存请求所需信息，任务生命周期归视频模型的 `loadTask`。
struct ProgramPlaybackRequest {
    let reference: ProgramReference
    let repository: any ProgramRepository
}

extension VideoViewModel {
    public var presentedProgramPlayback: ProgramEpisodePlayback? {
        guard case .ready(let item) = programState else { return nil }
        return item
    }

    public var blocksProgramPlaybackInteraction: Bool {
        if case .preparing = programState { return true }
        return false
    }

    /// 打开作品或指定剧集；同一作品的切集复用详情，媒体请求始终按选中剧集发出。
    public func selectProgram(
        _ reference: ProgramReference,
        startSeconds: Int?,
        repository: any ProgramRepository
    ) {
        let knownSelection: ProgramSelection? =
            if case .episode(let id) = reference,
                let season = programState?.season, season.episodes.contains(where: { $0.id == id })
            {
                ProgramSelection(season: season, episodeID: id)
            } else {
                nil
            }

        reset()
        programRequest = ProgramPlaybackRequest(reference: reference, repository: repository)
        requestedStartSeconds = startSeconds
        if let season = knownSelection?.season,
            let episode = season.episodes.first(where: { $0.id == knownSelection?.episodeID })
        {
            programState = .preparing(season, episode)
        } else {
            programState = .loading
        }
        loadTask.replace { [weak self] isCurrent in
            guard let self else { return }
            do {
                let selection: ProgramSelection
                if let knownSelection {
                    selection = knownSelection
                } else {
                    selection = try await repository.resolve(reference)
                }
                try Task.checkCancellation()
                guard isCurrent() else { return }
                try await self.prepareProgram(
                    selection,
                    startSeconds: startSeconds,
                    repository: repository,
                    isCurrent: isCurrent
                )
            } catch is CancellationError {
                if isCurrent() { self.reset() }
            } catch {
                guard isCurrent() else { return }
                self.presentProgramPlaybackFailure(self.programLoadFailure(error))
            }
        }
    }

    func retryProgramIfFailed() -> Bool {
        guard case .failed(_, let episode, _) = programState, let request = programRequest else {
            return false
        }
        selectProgram(
            episode.map { .episode($0.id) } ?? request.reference,
            startSeconds: requestedStartSeconds,
            repository: request.repository
        )
        return true
    }

    private func prepareProgram(
        _ selection: ProgramSelection,
        startSeconds: Int?,
        repository: any ProgramRepository,
        isCurrent: LatestTask.IsCurrent
    ) async throws {
        let season = selection.season
        let episode: ProgramEpisode
        if let id = selection.episodeID {
            guard let selected = season.episodes.first(where: { $0.id == id }) else {
                throw ContentApplicationError.invalidResponse
            }
            episode = selected
        } else if season.episodes.count == 1, let onlyEpisode = season.episodes.first {
            episode = onlyEpisode
        } else {
            programState = .choosing(season)
            return
        }
        programState = .preparing(season, episode)
        guard let bvid = episode.bvid, BVID.isValid(bvid), let cid = episode.cid, cid > 0 else {
            throw ContentApplicationError.contentUnavailable
        }
        let identity = PlaybackItemIdentity(bvid: bvid, cid: cid)
        let intent = PlaybackLoadIntent()
        requestedPlaybackIdentity = identity
        playbackIntent = intent
        let media = try await repository.playback(for: episode, seasonID: season.id)
        try Task.checkCancellation()
        guard isCurrent() else { return }
        let resume: Double? =
            if let startSeconds {
                Double(startSeconds)
            } else if let record = media.resumeMetadata, record.lastPlayedCID == cid {
                Double(record.positionMilliseconds) / 1_000
            } else {
                nil
            }
        let allowedResume = resume.flatMap { seconds in
            guard !media.isProgramPreview, let duration = episode.durationSeconds,
                seconds > 0, seconds < Double(duration)
            else { return nil as Double? }
            return seconds
        }
        guard
            try await startMedia(
                media,
                identity: identity,
                intent: intent,
                linkStartSeconds: nil,
                resumePositionSeconds: allowedResume,
                isCurrent: isCurrent
            )
        else { return }
        presentedPlaybackIdentity = identity
        requestedStartSeconds = nil
        programState = .ready(
            ProgramEpisodePlayback(
                season: season,
                episode: episode,
                identity: identity,
                playback: media
            )
        )
    }

    func programLoadFailure(_ error: any Error) -> VideoLoadFailure {
        if let error = error as? ContentApplicationError {
            recordAuthenticationInvalidationIfNeeded(error)
            return .content(error)
        }
        if let error = error as? ProgramPlaybackError { return .program(error) }
        return .playback
    }

    func presentProgramPlaybackFailure(
        _ failure: VideoLoadFailure,
        retryPositionSeconds: Double? = nil
    ) {
        loadTask.cancel()
        playback.stop()
        clearResumeNotice()
        presentedPlaybackIdentity = nil
        if let retryPositionSeconds,
            let seconds = Int(exactly: retryPositionSeconds.rounded(.down)),
            seconds >= 0
        {
            requestedStartSeconds = seconds
        }
        programState = .failed(programState?.season, programState?.episode, failure)
    }
}
