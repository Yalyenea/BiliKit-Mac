import BiliApplication
import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 番剧影视目录；分类及浏览位置归窗口模型，视图把刷新后的回顶与打开作品分别交给网格和窗口。
public struct ProgramCatalogView: View {
    @Environment(\.locale) private var locale
    private let model: ProgramCatalogModel
    private let gridHost: NativeVideoGridHostContext
    private let onOpenProgram: (ProgramReference) -> Void
    private static let categoryVerticalInset: CGFloat = 10
    private static let categoryBarSpacing: CGFloat = 12

    public init(
        model: ProgramCatalogModel,
        gridHost: NativeVideoGridHostContext,
        onOpenProgram: @escaping (ProgramReference) -> Void
    ) {
        self.model = model
        self.gridHost = gridHost
        self.onOpenProgram = onOpenProgram
    }

    public var body: some View {
        VStack(spacing: 0) {
            categoryBar
            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    RefreshStatusCapsule(
                        isRefreshing: model.isRefreshing,
                        refreshingLabel: text("正在刷新节目"),
                        errorMessage: model.refreshError.map {
                            ContentFailureText.message(for: $0, locale: locale)
                        },
                        retry: refreshRetry
                    )
                }
        }
        .onAppear(perform: model.activate)
        .onDisappear(perform: model.deactivate)
    }

    private var refreshRetry: (() -> Void)? {
        guard model.refreshError?.isRetryable == true else { return nil }
        return { model.refreshCurrentCategory() }
    }

    private var categoryBar: some View {
        HStack(spacing: Self.categoryBarSpacing) {
            ViewThatFits(in: .horizontal) {
                categoryPicker
                    .pickerStyle(.segmented)
                    .fixedSize()
                categoryPicker
                    .pickerStyle(.menu)
                    .fixedSize()
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: model.refreshCurrentCategory) {
                Label(text("刷新节目"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .disabled(model.isRefreshing || model.phase == .loading || model.phase == .idle)
            .help(text("刷新节目"))
        }
        .padding(.horizontal, ProgramPosterGridView.contentInset)
        .padding(.vertical, Self.categoryVerticalInset)
    }

    private var categoryPicker: some View {
        Picker(
            text("节目分类"),
            selection: Binding(get: { model.category }, set: model.selectCategory)
        ) {
            ForEach(ProgramCatalogCategory.allCases) { category in
                Text(category.localizedTitle(locale: locale)).tag(category)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            ProgramPosterGridSkeleton(
                loadingLabel: text("正在加载节目")
            )
        case .loaded where model.listing.items.isEmpty:
            ContentUnavailableView(
                text("暂无节目"),
                systemImage: "film"
            )
        case .loaded:
            let category = model.category
            let generation = model.successfulRefreshGeneration
            ProgramPosterGridView(
                items: model.listing.items,
                pagination: model.pagination,
                gridHost: gridHost,
                readingPosition: Binding(
                    get: { model.readingPosition(for: category) },
                    set: {
                        // 刷新成功时同类旧网格的离场回调不得重写已经清除的位置。
                        guard generation == model.successfulRefreshGeneration else { return }
                        model.saveReadingPosition($0, for: category)
                    }
                ),
                loadMore: model.loadMore,
                onOpen: onOpenProgram
            )
            // 切换分类时旧网格拆除，仍向它创建时的分类写回位置。
            .id(category)
            .id(generation)
            .overlay(alignment: .bottom) {
                model.pagination.overlay(
                    loadingMoreLabel: text("正在加载更多节目"),
                    locale: locale,
                    retry: model.loadMore
                )
            }
        case .failed(let error):
            BrowseFailureView(
                error: error,
                isAwaitingRevalidation: false,
                retry: model.retryFirstPage
            )
        }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        BrowseFeatureStrings.localized(key, locale: locale)
    }
}

extension ProgramCatalogCategory {
    fileprivate func localizedTitle(locale: Locale) -> String {
        switch self {
        case .anime: BrowseFeatureStrings.localized("番剧", locale: locale)
        case .chineseAnimation: BrowseFeatureStrings.localized("国创", locale: locale)
        case .movie: BrowseFeatureStrings.localized("电影", locale: locale)
        case .television: BrowseFeatureStrings.localized("电视剧", locale: locale)
        case .documentary: BrowseFeatureStrings.localized("纪录片", locale: locale)
        case .variety: BrowseFeatureStrings.localized("综艺", locale: locale)
        }
    }
}
