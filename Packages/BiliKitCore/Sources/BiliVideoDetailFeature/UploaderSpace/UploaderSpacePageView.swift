import AppKit
import BiliApplication
import BiliCommentsUI
import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 右侧整页的 UP 主空间页：工具栏可切换「投稿／动态」；投稿页签的头部随投稿网格滚动，排序与空间内搜索在工具栏右侧，右下角
/// 「返回顶部」；动态页签是 App 交来的 `dynamics`（Library 的空间动态，头部同样是 `UploaderSpacePageHeaderView`）。
///
/// 内容、排序、搜索、页签与翻页归 `UploaderSpaceViewModel`（整页那一份，由 App 的导航打开）；滚动位置、回顶请求与取图 port
/// 来自 App 的 `NativeVideoGridHostContext`。同一投稿条件的网格在加载、空与失败状态都保留，头部随网格滚动。
/// 普通投稿与搜索结果各挂接自己的位置，工具栏的搜索框保持挂载。页签居中，右侧排序与搜索的变化不影响它的位置。
/// 导航标题与「已关注」菜单预读挂在两种页签外面。
/// 选中投稿交给 `onSelect`。
public struct UploaderSpacePageView: View {
    @Environment(\.hasTitleBarNavigation) private var hasTitleBarNavigation
    @Environment(\.locale) private var locale
    @Environment(\.uploaderFollowingMenu) private var followingMenu
    let model: UploaderSpaceViewModel
    let imagePipeline: any VideoDetailImageLoading
    let gridHost: NativeVideoGridHostContext
    /// 关注按钮的状态；看自己的空间时为 nil，不显示按钮。
    let follow: VideoUploaderFollowContent?
    let onToggleFollow: @MainActor () -> Void
    /// 「已关注」菜单里的取消关注：显式取消，不经切换（菜单弹出后关注状态可能已经变了）。
    let onUnfollow: @MainActor () -> Void
    let onSelect: (String) -> Void
    /// 动态页签的内容（Library 的空间动态）；只在动态页签显示。
    let dynamics: AnyView
    @Environment(\.openURL) private var openURL
    @Environment(\.videoCardAccountWriting) private var accountWriting
    /// 卡片展示数据按位置缓存，加载更多时只格式化新追加的投稿，见 `NativeVideoCardCache`。
    @State private var cards = NativeVideoCardCache<UploaderVideo>()
    private static let searchScopeHeight: CGFloat = 32

    public init(
        model: UploaderSpaceViewModel,
        imagePipeline: any VideoDetailImageLoading,
        gridHost: NativeVideoGridHostContext,
        follow: VideoUploaderFollowContent?,
        onToggleFollow: @escaping @MainActor () -> Void,
        onUnfollow: @escaping @MainActor () -> Void,
        onSelect: @escaping (String) -> Void,
        dynamics: AnyView
    ) {
        self.dynamics = dynamics
        self.model = model
        self.imagePipeline = imagePipeline
        self.gridHost = gridHost
        self.follow = follow
        self.onToggleFollow = onToggleFollow
        self.onUnfollow = onUnfollow
        self.onSelect = onSelect
    }

    public var body: some View {
        Group {
            switch model.content {
            case .videos:
                videosContent
            case .dynamics:
                dynamics
            }
        }
        .navigationTitle(displayOwner.name)
        .toolbar {
            ToolbarItem(placement: hasTitleBarNavigation ? .primaryAction : .principal) {
                contentPicker
            }
        }
        // 已关注时预读关系，「已关注」菜单弹出时就有状态。
        .task(id: follow?.isFollowing == true ? displayOwner.id : nil) {
            guard follow?.isFollowing == true else { return }
            followingMenu?.prefetch(displayOwner.id)
        }
    }

    /// 投稿页签：网格、头部下方的状态与分页胶囊，排序与空间内搜索在工具栏右侧。
    private var videosContent: some View {
        ZStack(alignment: .top) {
            grid
                .ignoresSafeArea(.container, edges: .top)
            stateContent
                .padding(.top, videosHeaderHeight)
        }
        .overlay(alignment: .bottom) {
            PaginationStatusOverlay(paginationStatus)
        }
        .toolbar {
            if model.searchKeyword == nil {
                ToolbarItem(placement: .primaryAction) {
                    orderPicker
                }
            }
        }
        .modifier(UploaderSpacePageSearch(model: model))
    }

    private var contentPicker: some View {
        Picker(
            VideoDetailFeatureStrings.localized("空间内容"),
            selection: Binding(get: { model.content }, set: { model.selectContent($0) })
        ) {
            Text(VideoDetailFeatureStrings.localized("投稿")).tag(UploaderSpaceContent.videos)
            Text(VideoDetailFeatureStrings.localized("动态")).tag(UploaderSpaceContent.dynamics)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help(VideoDetailFeatureStrings.localized("空间内容"))
    }

    private var displayOwner: VideoOwner { model.displayOwner }

    private var videos: [UploaderVideo] {
        if case .loaded(let videos) = model.state { return videos }
        return []
    }

    private var grid: some View {
        NativeVideoGridView(
            items: cards.cards(for: videos, make: UploaderSpacePageCards.presentation),
            accessibilityLabel: VideoDetailFeatureStrings.localized("UP 主投稿"),
            tailState: NativeVideoGridTailState(
                canLoadMore: model.loadMoreTailIdentity != nil,
                tailIdentity: model.loadMoreTailIdentity,
                isLoading: model.footer == .loading
            ),
            decorations: NativeVideoGridDecorations(
                topAccessory: NativeVideoGridTopAccessory(
                    height: videosHeaderHeight,
                    content: AnyView(videosHeader)
                ),
                scrollToTopLabel: VideoDetailFeatureStrings.localized("返回顶部")
            ),
            host: gridHost,
            onNearEnd: model.loadMore,
            onSelect: onSelect,
            cardMenu: { [openURL, accountWriting] card in
                UploaderSpaceCardMenu.menu(
                    videoID: card.id,
                    openURL: openURL,
                    writing: accountWriting
                )
            }
        )
        // 同一空间的普通列表与搜索结果用独立保活位置；搜索框在网格外，换结果时不拆工具栏。
        .id(model.searchKeyword)
    }

    private var videosHeaderHeight: CGFloat {
        UploaderSpacePageHeaderView.height
            + (model.searchKeyword == nil ? 0 : Self.searchScopeHeight)
    }

    private var videosHeader: some View {
        VStack(spacing: 0) {
            UploaderSpacePageHeaderView(
                model: model,
                imagePipeline: imagePipeline,
                follow: follow,
                onToggleFollow: onToggleFollow,
                onUnfollow: onUnfollow
            )
            if let keyword = model.searchKeyword {
                let label = VideoDetailFeatureStrings.localized("搜索词「\(keyword)」", locale: locale)
                HStack(spacing: UploaderSpacePageGeometry.avatarTextSpacing) {
                    Label(label, systemImage: "magnifyingglass")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(label)
                    Spacer(minLength: 0)
                    Button(
                        VideoDetailFeatureStrings.localized("清除搜索", locale: locale),
                        action: model.clearPageSearch
                    )
                    .buttonStyle(.borderless)
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, UploaderSpacePageGeometry.horizontalPadding)
                .frame(height: Self.searchScopeHeight)
            }
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch model.state {
        case .closed, .loading:
            VideoCardGridSkeleton(
                loadingLabel: VideoDetailFeatureStrings.localized("正在加载投稿")
            )
        case .failed(let error):
            ContentUnavailableView {
                Label(
                    model.searchKeyword == nil
                        ? VideoDetailFeatureStrings.localized("无法加载内容", locale: locale)
                        : VideoDetailFeatureStrings.localized("无法搜索投稿", locale: locale),
                    systemImage: "exclamationmark.triangle"
                )
            } description: {
                Text(ContentFailureText.message(for: error, locale: locale))
            } actions: {
                if error.isRetryable {
                    Button(
                        VideoDetailFeatureStrings.localized("重试", locale: locale),
                        action: model.reload
                    )
                }
            }
        case .loaded(let videos) where videos.isEmpty:
            if model.searchKeyword != nil {
                ContentUnavailableView(
                    VideoDetailFeatureStrings.localized("没有找到相关投稿", locale: locale),
                    systemImage: "magnifyingglass"
                )
            } else {
                ContentUnavailableView(
                    VideoDetailFeatureStrings.localized("还没有投稿", locale: locale),
                    systemImage: "play.rectangle"
                )
            }
        case .loaded:
            EmptyView()
        }
    }

    private var paginationStatus: PaginationStatusOverlay.Status {
        switch model.footer {
        case .loading:
            return .loadingMore(label: VideoDetailFeatureStrings.localized("正在加载更多投稿"))
        case .failed(let error):
            let model = model
            let retry: (() -> Void)? = error.isRetryable ? { model.loadMore() } : nil
            return .failed(message: ContentFailureText.message(for: error), retry: retry)
        case .none, .loadMore:
            return .idle
        }
    }

    private var orderPicker: some View {
        Picker(
            selection: Binding(get: { model.order }, set: { model.setOrder($0) })
        ) {
            Text(VideoDetailFeatureStrings.localized("最新发布")).tag(UploaderVideoOrder.newest)
            Text(VideoDetailFeatureStrings.localized("最多播放")).tag(UploaderVideoOrder.mostPlayed)
        } label: {
            Label(VideoDetailFeatureStrings.localized("排序"), systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu)
    }
}

/// 整页空间页的头部（头像、名字、签名、粉丝与投稿数、关注按钮）：投稿网格与动态页签（App 交给 Library 的空间动态）共用这一份，
/// 各自作为网格的顶部附加视图，高度是 `height`。
///
/// 已关注时点关注按钮弹出「已关注」菜单，菜单里的取消关注经 `onUnfollow`。只凭 MID 打开、名片还没到时名字显示 UID。
public struct UploaderSpacePageHeaderView: View {
    @Environment(\.uploaderFollowingMenu) private var followingMenu
    let model: UploaderSpaceViewModel
    let imagePipeline: any VideoDetailImageLoading
    let follow: VideoUploaderFollowContent?
    let onToggleFollow: @MainActor () -> Void
    let onUnfollow: @MainActor () -> Void

    /// 头部在网格顶部占的高度。
    public static var height: CGFloat { UploaderSpacePageGeometry.headerHeight }

    public init(
        model: UploaderSpaceViewModel,
        imagePipeline: any VideoDetailImageLoading,
        follow: VideoUploaderFollowContent?,
        onToggleFollow: @escaping @MainActor () -> Void,
        onUnfollow: @escaping @MainActor () -> Void
    ) {
        self.model = model
        self.imagePipeline = imagePipeline
        self.follow = follow
        self.onToggleFollow = onToggleFollow
        self.onUnfollow = onUnfollow
    }

    public var body: some View {
        UploaderSpacePageHeader(
            content: VideoUploaderHeaderContent(
                owner: model.displayOwner,
                profileState: model.profile.map { .loaded($0) } ?? .loading,
                follow: follow,
                avatarSize: .large
            ),
            imagePipeline: imagePipeline,
            onToggleFollow: onToggleFollow,
            showFollowingMenu: showFollowingMenu
        )
    }

    private var showFollowingMenu: ((NSView) -> Void)? {
        guard let followingMenu else { return nil }
        let ownerID = model.displayOwner.id
        let onUnfollow = onUnfollow
        return { button in
            followingMenu.popUp(mid: ownerID, below: button, unfollow: onUnfollow)
        }
    }
}

/// 工具栏里的空间内搜索框：回车搜索，清空回到投稿列表。
///
/// 单独成一个修饰符，只有它读取搜索框草稿：每敲一个字只让它重新求值，不让整页（网格与头部）跟着重算。
private struct UploaderSpacePageSearch: ViewModifier {
    let model: UploaderSpaceViewModel

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .searchable(
                text: $model.searchDraft,
                placement: .toolbar,
                prompt: Text(VideoDetailFeatureStrings.localized("搜索 UP 主的投稿"))
            )
            .onSubmit(of: .search) {
                model.submitSearch(model.searchDraft)
            }
            .onChange(of: model.searchDraft) { _, draft in
                if draft.isEmpty { model.clearPageSearch() }
            }
    }
}

extension UploaderSpaceViewModel {
    /// 工具栏和页内状态共用清空入口，退出搜索时草稿与已提交的关键词同时清空。
    fileprivate func clearPageSearch() {
        searchDraft = ""
        clearSearch()
    }

    /// 页面上显示的 UP 主：只凭 MID 打开、名片还没到或失败时名字为空，显示 UID（与预览一致，“UID”不做本地化）。
    var displayOwner: VideoOwner {
        guard let owner else { return VideoOwner(id: 0, name: "") }
        guard owner.name.isEmpty else { return owner }
        return VideoOwner(id: owner.id, name: "UID \(owner.id)", avatarURL: owner.avatarURL)
    }
}
