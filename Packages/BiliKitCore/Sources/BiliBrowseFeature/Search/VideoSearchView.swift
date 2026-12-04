import BiliApplication
import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 搜索来源的主区：未提交搜索时显示起始页（本机搜索历史与 B 站热搜），提交后按 `BrowseViewModel` 的状态
/// 显示骨架、空结果、失败页或按分类的网格（综合第一页另有置顶用户），
/// 叠加刷新与分页状态胶囊。
///
/// 拥有呈现与网格渲染；不拥有请求、分页与 generation（`BrowseViewModel`）、起始页的输入（App 经
/// `SearchStartPageContext` 给出）。滚动位置、回顶请求与图片管线属于 App 窗口，经 `NativeVideoGridHostContext`
/// 原样交给网格，置顶用户区域另经 `imageLoader` 取图。草稿、分类、筛选与提交在 `VideoSearchSession`，工具栏搜索框、
/// 分类分段与排序筛选控件的宿主在 App。点专栏交出链接目标（App 经评论的链接路由打开），点用户交出这个人。
public struct VideoSearchView: View {
    /// 点专栏交出的链接目标。
    public typealias OpenLink = (CommentLinkTarget) -> Void
    /// 点用户（用户卡片或综合的置顶用户）交出的这个人。
    public typealias OpenUser = (VideoOwner) -> Void
    /// 点节目海报交出的节目身份，由 App 按该季度打开播放页。
    public typealias OpenProgram = (ProgramReference) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    private let model: BrowseViewModel
    private let submittedSearchCriteria: SearchCriteria?
    private let programScope: ProgramSearchScope?
    private let resultsContext: AnyView?
    private let gridHost: NativeVideoGridHostContext
    private let imageLoader: any NativeVideoImageLoading
    private let startPageContext: SearchStartPageContext?
    private let onSelect: (String) -> Void
    private let onOpenLink: OpenLink
    private let onOpenUser: OpenUser
    private let onOpenProgram: OpenProgram
    private let onSelectProgramScope: @MainActor @Sendable (ProgramSearchScope) -> Void
    private let onClearFilters: () -> Void

    /// `startPageContext` 为 nil 时起始页留空；`resultsContext` 由 App 提供已提交的关键词与条件操作。
    public init(
        model: BrowseViewModel,
        submittedSearchCriteria: SearchCriteria?,
        programScope: ProgramSearchScope?,
        resultsContext: AnyView? = nil,
        gridHost: NativeVideoGridHostContext,
        imageLoader: any NativeVideoImageLoading,
        startPageContext: SearchStartPageContext?,
        onSelect: @escaping (String) -> Void,
        onOpenLink: @escaping OpenLink,
        onOpenUser: @escaping OpenUser,
        onOpenProgram: @escaping OpenProgram,
        onSelectProgramScope: @escaping @MainActor @Sendable (ProgramSearchScope) -> Void,
        onClearFilters: @escaping () -> Void
    ) {
        self.model = model
        self.submittedSearchCriteria = submittedSearchCriteria
        self.programScope = programScope
        self.resultsContext = resultsContext
        self.gridHost = gridHost
        self.imageLoader = imageLoader
        self.startPageContext = startPageContext
        self.onSelect = onSelect
        self.onOpenLink = onOpenLink
        self.onOpenUser = onOpenUser
        self.onOpenProgram = onOpenProgram
        self.onSelectProgramScope = onSelectProgramScope
        self.onClearFilters = onClearFilters
    }

    public var body: some View {
        VStack(spacing: 0) {
            if submittedSearchCriteria != nil, let resultsContext {
                resultsContext
            }
            if let programScope {
                Picker(
                    BrowseFeatureStrings.localized("节目搜索范围", locale: locale),
                    selection: Binding(get: { programScope }, set: onSelectProgramScope)
                ) {
                    ForEach(ProgramSearchScope.allCases) { scope in
                        Text(scope.localizedTitle(locale: locale)).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.vertical)
            }

            ZStack {
                results
                    .transition(.opacity)
            }
            .animation(
                LoadingStateTransition.animation(reduceMotion: reduceMotion),
                value: visualPhase
            )
        }
    }

    private var visualPhase: LoadingVisualPhase {
        guard let submittedSearchCriteria else { return .idle }
        let request = FeedRequest.search(SearchRequest(criteria: submittedSearchCriteria, page: 1))
        switch model.presentation(for: request).state {
        case .idle, .loading:
            return .loading
        case .loaded(.search(_, let listing)) where listing.isEmpty:
            return .empty
        case .loaded(.search(_, _)):
            return .content
        case .failed(request: .search, error: _):
            return .failure
        default:
            return .transitioning
        }
    }

    @ViewBuilder
    private var results: some View {
        if let submittedSearchCriteria {
            let request = FeedRequest.search(
                SearchRequest(criteria: submittedSearchCriteria, page: 1)
            )
            searchResults(for: request)
        } else {
            startPage
        }
    }

    @ViewBuilder
    private var startPage: some View {
        if let startPageContext {
            SearchStartView(context: startPageContext)
        }
    }

    @ViewBuilder
    private func searchResults(for request: FeedRequest) -> some View {
        let presentation = model.presentation(for: request)
        switch presentation.state {
        case .idle, .loading:
            SearchResultsSkeleton(criteria: request.searchCriteria)
        case .loaded(.search(let query, let listing)) where listing.isEmpty:
            VStack(spacing: 12) {
                ContentUnavailableView.search(text: query)
                // 筛选只作用于按视频提交的结果（综合加了筛选也按视频提交）。
                if case .video(let criteria) = request.searchCriteria,
                    criteria.duration != .all || criteria.publicationRange != nil
                {
                    Button(
                        BrowseFeatureStrings.localized("清除筛选", locale: locale),
                        action: onClearFilters
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                refreshStatus(presentation, request: request)
            }
        case .loaded(.search(_, let listing)):
            loadedResults(request: request, listing: listing)
                .overlay(alignment: .top) {
                    refreshStatus(presentation, request: request)
                }
        case .failed(request: .search, let error):
            BrowseFailureView(
                error: error,
                isAwaitingRevalidation: model.isAwaitingAuthenticationRevalidation,
                retry: { model.retry(request) }
            )
        default:
            startPage
        }
    }

    /// 同条件再次提交是原地刷新；结果为空时也要显示刷新中与刷新失败。
    private func refreshStatus(_ presentation: FeedPresentation, request: FeedRequest) -> some View
    {
        presentation.refreshFeedback(
            label: BrowseFeatureStrings.localized("正在刷新搜索结果", locale: locale),
            locale: locale,
            isAwaitingRevalidation: model.isAwaitingAuthenticationRevalidation,
            retry: { model.retry(request) }
        )
    }

    private func loadedResults(request: FeedRequest, listing: SearchListing) -> some View {
        let pagination = model.pagination(for: request)
        let loadMore = { model.loadMore(.search) }
        return Group {
            switch listing {
            case .videos(let list, let topUsers):
                GeometryReader { proxy in
                    SearchNativeGridView(
                        content: LoadedFeedContent(
                            items: list.items,
                            tailState: pagination.gridTailState,
                            loadMore: loadMore,
                            select: onSelect
                        ),
                        decorations: topUsersDecorations(topUsers, width: proxy.size.width),
                        host: gridHost
                    )
                }
            case .programs(let list):
                ProgramPosterGridView(
                    items: list.items,
                    pagination: pagination,
                    gridHost: gridHost,
                    loadMore: loadMore,
                    onOpen: onOpenProgram
                )
            case .articles(let list):
                SearchArticleGridView(
                    articles: list.items,
                    tailState: pagination.gridTailState,
                    host: gridHost,
                    loadMore: loadMore,
                    onOpen: { onOpenLink(.article(cv: $0)) }
                )
            case .users(let list):
                SearchUserGridView(
                    users: list.items,
                    tailState: pagination.gridTailState,
                    host: gridHost,
                    loadMore: loadMore,
                    onOpen: onOpenUser
                )
            }
        }
        .ignoresSafeArea(
            .container,
            edges: programScope == nil && resultsContext == nil ? .top : []
        )
        .overlay(alignment: .bottom) {
            pagination.overlay(
                loadingMoreLabel: BrowseFeatureStrings.localized("正在加载更多搜索结果", locale: locale),
                locale: locale,
                retry: { model.loadMore(.search) }
            )
        }
    }
}

extension VideoSearchView {
    /// 视频结果始终能返回顶部；综合第一页的置顶用户另放在顶部，和 `SearchTopUsersLayout` 共用高度。
    fileprivate func topUsersDecorations(
        _ users: [SearchUser],
        width: CGFloat
    ) -> NativeVideoGridDecorations {
        let backToTop = BrowseFeatureStrings.localized("返回顶部", locale: locale)
        guard !users.isEmpty, width > 0 else {
            return NativeVideoGridDecorations(topAccessory: nil, scrollToTopLabel: backToTop)
        }
        let layout = SearchTopUsersLayout(width: width, users: users)
        return NativeVideoGridDecorations(
            topAccessory: NativeVideoGridTopAccessory(
                height: layout.height,
                content: AnyView(
                    SearchTopUsersAccessory(
                        users: users,
                        height: layout.height,
                        imageLoader: imageLoader,
                        onOpenUser: onOpenUser,
                        onSelectVideo: onSelect
                    )
                )
            ),
            scrollToTopLabel: backToTop
        )
    }
}

/// 首载占位：视频与专栏画对应卡片的网格骨架（专栏没有头像位），不为综合的置顶用户留位置（有没有要等结果）；用户与关注
/// 列表一样直接转圈（人物卡片矮、每屏条数多，骨架占位意义不大）。
private struct SearchResultsSkeleton: View {
    @Environment(\.locale) private var locale
    let criteria: SearchCriteria?

    var body: some View {
        let label = BrowseFeatureStrings.localized(
            "正在搜索“\(criteria?.query ?? "")”",
            locale: locale
        )
        switch criteria {
        case .program, .user:
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(label)
                .revealsAfterLoadingDelay()
        case .article:
            VideoCardGridSkeleton(loadingLabel: label, showsAvatar: false)
        case .all, .video, nil:
            VideoCardGridSkeleton(loadingLabel: label)
        }
    }
}

extension ProgramSearchScope {
    fileprivate func localizedTitle(locale: Locale) -> String {
        switch self {
        case .animation: BrowseFeatureStrings.localized("番剧与国创", locale: locale)
        case .filmAndTelevision: BrowseFeatureStrings.localized("影视", locale: locale)
        }
    }
}

extension FeedRequest {
    fileprivate var searchCriteria: SearchCriteria? {
        guard case .search(let request) = self else { return nil }
        return request.criteria
    }
}
