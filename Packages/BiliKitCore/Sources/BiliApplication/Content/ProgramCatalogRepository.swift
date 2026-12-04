import BiliModels

/// B 站提供可分页索引的节目分类，目录界面据此显示选择；远端取值由 BiliAPI 映射。
public enum ProgramCatalogCategory: CaseIterable, Hashable, Identifiable, Sendable {
    case anime
    case chineseAnimation
    case movie
    case television
    case documentary
    case variety

    public var id: Self { self }
}

/// 番剧影视索引的一页，包含远端确认的页码、海报和是否可继续读取。
public struct ProgramCatalogPage: Equatable, Sendable {
    public let pageNumber: Int
    public let items: [ProgramCatalogItem]
    public let hasMore: Bool

    public init(pageNumber: Int, items: [ProgramCatalogItem], hasMore: Bool) {
        self.pageNumber = pageNumber
        self.items = items
        self.hasMore = hasMore
    }
}

/// 番剧影视索引的只读入口；调用方从第一页开始，沿同一分类的页码继续。
public protocol ProgramCatalogRepository: Sendable {
    func programCatalog(
        category: ProgramCatalogCategory,
        page: Int
    ) async throws -> ProgramCatalogPage
}
