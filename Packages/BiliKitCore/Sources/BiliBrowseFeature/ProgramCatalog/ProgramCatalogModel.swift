import BiliApplication
import BiliModels
import Observation

/// 番剧影视目录的窗口工作集：按分类持有读取状态和阅读位置，打开节目的导航归 App。
///
/// 首载、翻页与刷新共用 `LatestTask`；换分类、离开目录或关窗时取消，跨分类结果不会写回。
@MainActor
@Observable
public final class ProgramCatalogModel {
    /// 当前分类的首载阶段；加载成功后，翻页的进度与错误由列表单独记录。
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(ContentApplicationError)
    }

    /// 离开的分类保存列表与错误；请求只由当前分类运行。
    private struct Workset {
        var phase = Phase.idle
        var listing = PagedVideoList<ProgramCatalogItem, Int>(stallPolicy: .stop)
        var refreshError: ContentApplicationError?
    }

    private enum Request {
        case initial
        case refresh
        case more(Int)

        var page: Int {
            switch self {
            case .initial, .refresh: 1
            case .more(let page): page
            }
        }
    }

    public private(set) var category = ProgramCatalogCategory.anime
    private(set) var phase = Phase.idle
    private(set) var listing = PagedVideoList<ProgramCatalogItem, Int>(stallPolicy: .stop)
    private(set) var refreshError: ContentApplicationError?
    /// 手动刷新成功后递增，目录用它清掉旧网格的在途滚动位置。
    private(set) var successfulRefreshGeneration: UInt64 = 0
    var isRefreshing: Bool { listing.isRefreshing }
    var pagination: FeedPaginationPresentation { FeedPaginationPresentation(listing) }

    @ObservationIgnored private let repository: any ProgramCatalogRepository
    @ObservationIgnored private let loadTask = LatestTask()
    @ObservationIgnored private var inactiveWorksets: [ProgramCatalogCategory: Workset] = [:]
    @ObservationIgnored private var readingPositions:
        [ProgramCatalogCategory: ProgramPosterReadingPosition] = [:]
    /// 开始刷新会清掉分页错误；本来就有错误时保留这一份，以便刷新失败或取消后继续重试原来的页。
    @ObservationIgnored private var paginationBeforeRefresh:
        PagedVideoList<ProgramCatalogItem, Int>?

    public init(repository: any ProgramCatalogRepository) {
        self.repository = repository
    }

    func readingPosition(for category: ProgramCatalogCategory) -> ProgramPosterReadingPosition {
        readingPositions[category]
            ?? ProgramPosterReadingPosition(anchorID: nil, focusedItemID: nil)
    }

    func saveReadingPosition(
        _ position: ProgramPosterReadingPosition,
        for category: ProgramCatalogCategory
    ) {
        readingPositions[category] = position
    }

    func activate() {
        guard phase == .idle else { return }
        loadFirstPage(.initial)
    }

    func selectCategory(_ category: ProgramCatalogCategory) {
        guard self.category != category else { return }
        deactivate()
        inactiveWorksets[self.category] = Workset(
            phase: phase,
            listing: listing,
            refreshError: refreshError
        )
        self.category = category
        let workset = inactiveWorksets.removeValue(forKey: category) ?? Workset()
        phase = workset.phase
        listing = workset.listing
        refreshError = workset.refreshError
        activate()
    }

    /// 目录离开时撤销在途请求，保留已加载的海报、下页游标与失败状态。
    public func deactivate() {
        loadTask.cancel()
        if phase == .loading { phase = .idle }
        listing.cancelLoadMore(requiringManualContinue: false)
        restorePaginationAfterRefresh()
    }

    /// App 关窗时取消请求并丢弃各分类的工作集与阅读位置。
    public func reset() {
        loadTask.cancel()
        category = .anime
        phase = .idle
        listing = PagedVideoList(stallPolicy: .stop)
        refreshError = nil
        paginationBeforeRefresh = nil
        inactiveWorksets.removeAll()
        readingPositions.removeAll()
    }

    func retryFirstPage() {
        guard case .failed = phase else { return }
        loadFirstPage(.initial)
    }

    func refreshCurrentCategory() {
        guard phase != .loading, !isRefreshing else { return }
        if phase == .loaded {
            if listing.loadMoreError != nil { paginationBeforeRefresh = listing }
            listing.beginRefresh()
            load(.refresh)
        } else {
            loadFirstPage(.refresh)
        }
    }

    func loadMore() {
        guard phase == .loaded, let page = listing.beginLoadMore() else { return }
        load(.more(page))
    }

    private func loadFirstPage(_ request: Request) {
        phase = .loading
        load(request)
    }

    private func restorePaginationAfterRefresh() {
        if let paginationBeforeRefresh {
            listing = paginationBeforeRefresh
            self.paginationBeforeRefresh = nil
        } else {
            listing.restoreAfterFailedRefresh()
        }
    }

    private func load(_ request: Request) {
        let category = self.category
        let page = request.page
        loadTask.replace { [weak self, repository] isCurrent in
            do {
                let response = try await repository.programCatalog(category: category, page: page)
                guard isCurrent(), let self else { return }
                guard response.pageNumber == page else {
                    throw ContentApplicationError.invalidResponse
                }
                let decoded = VideoListPage(
                    items: response.items,
                    nextCursor: response.hasMore ? page + 1 : nil
                )
                switch request {
                case .initial, .refresh:
                    paginationBeforeRefresh = nil
                    listing.replaceFirstPage(decoded, bvid: \.id)
                    phase = .loaded
                    if case .refresh = request {
                        refreshError = nil
                        readingPositions.removeValue(forKey: category)
                        successfulRefreshGeneration &+= 1
                    }
                case .more:
                    listing.apply(decoded, requested: page, bvid: \.id)
                }
            } catch {
                guard isCurrent(), let self else { return }
                // 会话切换可能中断仍在前台的匿名请求，保留重试入口。
                let failure = error as? ContentApplicationError ?? .unavailable
                switch request {
                case .refresh where isRefreshing:
                    restorePaginationAfterRefresh()
                    refreshError = failure
                case .initial, .refresh:
                    phase = .failed(failure)
                case .more:
                    listing.failLoadMore(failure)
                }
            }
        }
    }
}
