import Foundation

/// 节目取流实际下发的是正片还是试看片段。
public enum ProgramPlaybackAccess: Sendable, Equatable {
    case full
    case preview
}

/// 资料库或发现页可提供的节目身份；解析前不假定已知具体剧集。
public enum ProgramReference: Sendable, Equatable, Hashable {
    case episode(Int64)
    case season(Int64)
    case archive(bvid: String, cid: Int64?)

    /// 用户可打开的官方页面，只由已经校验形状的身份生成。
    public var webPageURL: URL? {
        switch self {
        case .episode(let id):
            id > 0 ? URL(string: "https://www.bilibili.com/bangumi/play/ep\(id)") : nil
        case .season(let id):
            id > 0 ? URL(string: "https://www.bilibili.com/bangumi/play/ss\(id)") : nil
        case .archive(let bvid, _):
            BVID.webPageURL(bvid)
        }
    }
}

/// 节目的一集，保留 B 站剧集身份及播放和进度使用的稿件身份。
public struct ProgramEpisode: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let aid: Int64?
    public let bvid: String?
    public let cid: Int64?
    public let title: String
    /// 服务端给出的短集名，只有与显示标题不同时才保留。
    public let shortTitle: String?
    public let durationSeconds: Int?
    public let badge: String?
    public let coverURL: URL?

    public init(
        id: Int64,
        aid: Int64?,
        bvid: String?,
        cid: Int64?,
        title: String,
        durationSeconds: Int?,
        badge: String?,
        shortTitle: String? = nil,
        coverURL: URL? = nil
    ) {
        self.id = id
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.title = title
        self.shortTitle = shortTitle
        self.durationSeconds = durationSeconds
        self.badge = badge
        self.coverURL = coverURL
    }
}

/// 一部番剧或影视作品及其正片顺序，不保留取流或账户状态。
public struct ProgramSeason: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let title: String
    public let synopsis: String
    public let coverURL: URL?
    public let episodes: [ProgramEpisode]
    public let type: Int

    public init(
        id: Int64,
        title: String,
        synopsis: String,
        coverURL: URL?,
        episodes: [ProgramEpisode],
        type: Int
    ) {
        self.id = id
        self.title = title
        self.synopsis = synopsis
        self.coverURL = coverURL
        self.episodes = episodes
        self.type = type
    }
}

/// 从可信响应解析到的作品及目标剧集；只打开作品时由界面决定何时开播。
public struct ProgramSelection: Sendable, Equatable {
    public let season: ProgramSeason
    public let episodeID: Int64?

    public init(season: ProgramSeason, episodeID: Int64?) {
        self.season = season
        self.episodeID = episodeID
    }
}
