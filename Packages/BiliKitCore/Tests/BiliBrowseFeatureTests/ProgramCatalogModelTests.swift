import BiliApplication
import BiliModels
import Observation
import Testing

@testable import BiliBrowseFeature

/// 目录跨分类保留已显示的节目与分页；只有刷新成功才替换海报与当前分类的阅读位置。
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct ProgramCatalogModelTests {
    @Test
    func failedPageRetriesAndReturningKeepsTheLoadedPrograms() async {
        let repository = ProgramCatalogRepositoryStub()
        let model = ProgramCatalogModel(repository: repository)

        model.selectCategory(.movie)
        await waitUntil { model.phase != .loading }
        #expect(model.listing.items.map(\.seasonID) == [21, 22])

        model.loadMore()
        await waitUntil { !model.pagination.isLoadingMore }
        #expect(model.listing.items.map(\.seasonID) == [21, 22])
        #expect(model.pagination.loadMoreError == .transportFailure)
        #expect(!model.pagination.canLoadMore)

        model.loadMore()
        await waitUntil { !model.pagination.isLoadingMore }
        model.deactivate()
        model.activate()

        #expect(model.category == .movie)
        #expect(model.phase == .loaded)
        #expect(model.listing.items.map(\.seasonID) == [21, 22, 23])
        #expect(!model.pagination.canLoadMore)
        #expect(await repository.pages == [1, 2, 2])
    }

    @Test
    func returningToACategoryKeepsItsPagesWithoutRefetching() async {
        let repository = ProgramCatalogRepositoryStub()
        let model = ProgramCatalogModel(repository: repository)

        model.selectCategory(.movie)
        await waitUntil { model.phase != .loading }
        model.loadMore()
        await waitUntil { !model.pagination.isLoadingMore }
        model.loadMore()
        await waitUntil { !model.pagination.isLoadingMore }
        #expect(model.listing.items.map(\.seasonID) == [21, 22, 23])

        model.selectCategory(.television)
        await waitUntil { model.phase != .loading }
        model.selectCategory(.movie)
        await waitUntil { model.phase != .loading }

        #expect(model.listing.items.map(\.seasonID) == [21, 22, 23])
        #expect(!model.pagination.canLoadMore)
        #expect(await repository.pages == [1, 2, 2, 1])
    }

    @Test
    func failedRefreshKeepsTheListAndPositionUntilARefreshSucceeds() async {
        let repository = ProgramCatalogRepositoryStub()
        let model = ProgramCatalogModel(repository: repository)
        model.selectCategory(.movie)
        await waitUntil { model.phase != .loading }
        model.loadMore()
        await waitUntil { !model.pagination.isLoadingMore }

        let original = ProgramPosterReadingPosition(anchorID: "ss22", focusedItemID: "ss22")
        let other = ProgramPosterReadingPosition(anchorID: "ss90", focusedItemID: nil)
        model.saveReadingPosition(original, for: .movie)
        model.saveReadingPosition(other, for: .television)
        let generation = model.successfulRefreshGeneration

        await repository.setNextFirstPage(.failure(.unavailable))
        model.refreshCurrentCategory()
        model.refreshCurrentCategory()
        #expect(model.isRefreshing)
        #expect(model.listing.items.map(\.seasonID) == [21, 22])
        await waitUntil { !model.isRefreshing }

        #expect(model.refreshError == .unavailable)
        #expect(model.listing.items.map(\.seasonID) == [21, 22])
        #expect(model.pagination.loadMoreError == .transportFailure)
        #expect(model.readingPosition(for: .movie).anchorID == original.anchorID)
        #expect(model.readingPosition(for: .movie).focusedItemID == original.focusedItemID)
        #expect(model.successfulRefreshGeneration == generation)

        await repository.setNextFirstPage(.success([24, 25]))
        model.refreshCurrentCategory()
        await waitUntil { !model.isRefreshing }

        #expect(model.refreshError == nil)
        #expect(model.listing.items.map(\.seasonID) == [24, 25])
        #expect(model.pagination.loadMoreError == nil)
        #expect(model.readingPosition(for: .movie).anchorID == nil)
        #expect(model.readingPosition(for: .movie).focusedItemID == nil)
        #expect(model.readingPosition(for: .television).anchorID == other.anchorID)
        #expect(model.successfulRefreshGeneration == generation &+ 1)
        #expect(await repository.pages == [1, 2, 1, 1])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        while !condition(), !Task.isCancelled {
            let (changes, continuation) = AsyncStream<Void>.makeStream()
            withObservationTracking {
                _ = condition()
            } onChange: {
                continuation.finish()
            }
            // 结束 stream 表示模型有变更；继承测试的取消，无需为等待预设轮询间隔。
            for await _ in changes {}
        }
    }
}

/// 目录 port 的替身：第二页首次失败，首载或刷新可注入单次不同的结果。
private actor ProgramCatalogRepositoryStub: ProgramCatalogRepository {
    private(set) var pages: [Int] = []
    private var nextFirstPage: Result<[Int64], ContentApplicationError>?

    func setNextFirstPage(_ result: Result<[Int64], ContentApplicationError>) {
        nextFirstPage = result
    }

    func programCatalog(
        category: ProgramCatalogCategory,
        page: Int
    ) async throws -> ProgramCatalogPage {
        pages.append(page)
        if page == 2, pages.count == 2 {
            throw ContentApplicationError.transportFailure
        }
        let ids: [Int64]
        if page == 1, let nextFirstPage {
            self.nextFirstPage = nil
            ids = try nextFirstPage.get()
        } else {
            ids = page == 1 ? [21, 22] : [22, 23]
        }
        return ProgramCatalogPage(
            pageNumber: page,
            items: ids.map {
                ProgramCatalogItem(
                    seasonID: $0,
                    title: "电影 \($0)",
                    coverURL: nil,
                    subtitle: nil,
                    badge: nil
                )
            },
            hasMore: page == 1
        )
    }
}
