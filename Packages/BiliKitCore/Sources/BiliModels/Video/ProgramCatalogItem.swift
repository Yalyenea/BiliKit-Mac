import Foundation

/// 番剧影视目录和搜索共用的一张海报，靠正片季度 ID 标识与去重；完整剧集信息由详情加载。
public struct ProgramCatalogItem: Identifiable, Sendable, Equatable {
    public var id: String { "ss\(seasonID)" }
    public var reference: ProgramReference { .season(seasonID) }

    public let seasonID: Int64
    public let title: String
    public let coverURL: URL?
    public let subtitle: String?
    public let badge: String?

    public init(
        seasonID: Int64,
        title: String,
        coverURL: URL?,
        subtitle: String?,
        badge: String?
    ) {
        self.seasonID = seasonID
        self.title = title
        self.coverURL = coverURL
        self.subtitle = subtitle
        self.badge = badge
    }
}
