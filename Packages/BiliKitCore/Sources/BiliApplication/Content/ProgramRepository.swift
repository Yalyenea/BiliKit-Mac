import BiliModels

/// 番剧与影视的只读 port，解析可信作品身份并取指定剧集的原生播放资源。
///
/// 有凭据时按账户读取，本地明确无凭据时匿名请求；精确剧集或稿件须匹配服务端身份。
/// 失败为 `ProgramPlaybackError` 或 `ContentApplicationError`，取消原样传播。
public protocol ProgramRepository: Sendable {
    func resolve(_ reference: ProgramReference) async throws -> ProgramSelection
    func playback(for episode: ProgramEpisode, seasonID: Int64) async throws -> VideoPlayback
}

/// 番剧或影视资源的观看权益与播放限制，供界面给出与实际响应一致的状态。
public enum ProgramPlaybackError: Error, Sendable, Equatable {
    case accessRestricted
    case membershipRequired
    case paymentRequired
    case regionRestricted
    case drmUnsupported
    case previewUnavailable
}
