import BiliApplication
import BiliAuthFeature
import BiliLibraryFeature
import SwiftUI

/// 左侧列表与顶栏共用来源、账号和未读数。
///
/// 顶栏资料库直接复用侧栏的个人分组和选中规则。
///
/// 持有资料库浮层和分组折叠状态，切换导航模式时保留。来源、账号面板和读取会话由窗口持有。
struct AppSourceNavigation<Detail: View>: View {
    @AppStorage(AppNavigationPlacement.storageKey) private var navigationPlacement:
        AppNavigationPlacement = .sidebar
    @State private var isFollowsExpanded = true
    @State private var isFavoritesExpanded = true
    @State private var presentsLibrary = false
    let navigation: AppNavigationCoordinator
    let sources: AppSources
    @Binding var selection: AppSidebarSelection
    let favoriteFolderList: FavoriteFolderListModel
    let followGroupList: FollowGroupListModel
    let accountState: AccountPresentationState
    let imagePipeline: NativeVideoImagePipeline
    let dynamicUnread: DynamicUnreadPolling
    let onPresentAuthentication: () -> Void

    let isSearching: Bool
    let search: () -> Void
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            sidebarContent
                .background(SidebarWidthRestorer(mode: .browsing))
                .navigationSplitViewColumnWidth(
                    min: SidebarColumnMode.browsing.minimumWidth,
                    ideal: SidebarColumnMode.browsing.idealWidth,
                    max: SidebarColumnMode.browsing.maximumWidth
                )
        } detail: {
            detail().modifier(
                AppTopNavigationBar(
                    isEnabled: navigationPlacement == .top,
                    sources: sources,
                    navigation: navigation,
                    selection: $selection,
                    unread: dynamicUnread.badgeText,
                    isSearching: isSearching,
                    search: search,
                    actions: topActions
                )
            )
        }
        .onChange(of: navigationPlacement) { presentsLibrary = false }
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { navigationPlacement.visibility },
            set: { visibility in
                navigationPlacement = visibility == .detailOnly ? .top : .sidebar
            }
        )
    }

    @ViewBuilder
    private func topActions(includesBrowse: Bool) -> some View {
        Button {
            presentsLibrary.toggle()
        } label: {
            Label(includesBrowse ? "导航" : "资料库", systemImage: "line.3.horizontal").titleBarIcon()
        }
        .help(includesBrowse ? Text("导航") : Text("资料库"))
        .popover(isPresented: $presentsLibrary, arrowEdge: .bottom) {
            navigationList(includesBrowse: includesBrowse)
                .frame(
                    width: NavigationBarLayout.libraryWidth,
                    height: includesBrowse ? NavigationBarLayout.libraryHeight : libraryHeight
                )
        }
        Button(action: onPresentAuthentication) {
            accountAvatar
        }
        .accessibilityLabel(accountTitle)
        .accessibilityHint(accountAccessibilityHint)
        .help(accountTitle)
    }

    private var libraryHeight: CGFloat {
        if case .signedIn = accountState { return NavigationBarLayout.libraryHeight }
        return NavigationBarLayout.visitorLibraryHeight
    }

    /// 账号行钉在侧栏底部；macOS 26 起挂成列表的 `safeAreaBar`，列表从它下方滚过，由系统滚动边缘效果垫底。
    ///
    /// macOS 15 没有滚动边缘效果，`safeAreaInset` 会让滚过的行透出账号行，所以仍与列表上下并列、不重叠。
    @ViewBuilder
    private var sidebarContent: some View {
        if #available(macOS 26, *) {
            navigationList(includesBrowse: true)
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    accountBar
                }
        } else {
            VStack(spacing: 0) {
                navigationList(includesBrowse: true)
                accountBar
            }
        }
    }

    private func navigationList(includesBrowse: Bool) -> some View {
        List(selection: selectionBinding) {
            ForEach(visibleSections(includesBrowse: includesBrowse)) { section in
                switch section.group {
                case .browse, .library:
                    if let title = section.group.title {
                        Section {
                            rows(section.sources)
                        } header: {
                            Text(title)
                        }
                    } else {
                        Section {
                            rows(section.sources)
                        }
                    }
                case .follows:
                    // 「关注」组总有标题。
                    if let title = section.group.title {
                        FollowGroupSidebarSection(
                            model: followGroupList,
                            title: title,
                            isExpanded: $isFollowsExpanded,
                            tag: { AppSidebarSelection.item(.follows, id: $0) }
                        )
                    }
                case .favorites:
                    // 「收藏夹」组总有标题。
                    if let title = section.group.title {
                        FavoriteFolderSidebarSection(
                            model: favoriteFolderList,
                            title: title,
                            isExpanded: $isFavoritesExpanded,
                            tag: { AppSidebarSelection.item(.favorites, id: $0) }
                        )
                        // 占位和可选择的文件夹分开更新。两组同时到达时，在原分段里替换所有行会导致系统列表重入。
                        .id(favoriteFolderList.loadedValue != nil)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .background(SidebarReselectDetector { activate(selection) })
    }

    /// 未登录时不展示账户分组，标题栏已有的发现入口只在其收拢时进入菜单。
    private func visibleSections(includesBrowse: Bool) -> [AppSourceSection] {
        sources.sections.filter { section in
            if !includesBrowse && section.group == .browse { return false }
            if case .signedIn = accountState { return true }
            return !section.group.isShownOnlyWhenSignedIn
        }
    }

    private func rows(_ sources: [AppSourceDescriptor]) -> some View {
        ForEach(sources) { source in
            Label {
                Text(source.title)
            } icon: {
                Image(systemName: source.systemImage)
            }
            .badge(source.id == .dynamic ? dynamicUnread.badgeText.map { Text($0) } : nil)
            .tag(AppSidebarSelection.source(source.id))
        }
    }

    private var accountBar: some View {
        accountButton.overlay(alignment: .top) {
            Divider()
                .padding(.horizontal, NavigationBarLayout.accountHorizontalInset)
        }
    }

    private var selectionBinding: Binding<AppSidebarSelection?> {
        Binding(
            get: { selection },
            set: { newValue in
                guard let newValue, newValue != selection else { return }
                activate(newValue)
            }
        )
    }

    private func activate(_ destination: AppSidebarSelection) {
        presentsLibrary = false
        selection = destination
    }

    private var accountButton: some View {
        Button(action: onPresentAuthentication) {
            HStack(spacing: NavigationBarLayout.accountSpacing) {
                accountAvatar

                Text(accountTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)

                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, NavigationBarLayout.accountHorizontalInset)
            .padding(.vertical, NavigationBarLayout.accountVerticalInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(accountAccessibilityHint)
    }

    private var accountTitle: String {
        switch accountState {
        case .resolving:
            AppStrings.localized("账号")
        case .unavailable:
            AppStrings.localized("检查登录状态")
        case .signedOut:
            AppStrings.localized("登录")
        case .signedIn:
            accountState.displayName ?? AppStrings.localized("账号")
        }
    }

    private var accountAccessibilityHint: String {
        switch accountState {
        case .resolving:
            AppStrings.localized("正在检查本机登录状态")
        case .unavailable:
            AppStrings.localized("打开账号以重试恢复")
        case .signedOut:
            AppStrings.localized("打开扫码登录")
        case .signedIn:
            AppStrings.localized("打开账号管理")
        }
    }

    private var accountAvatar: some View {
        Group {
            if let requestURL = NativeVideoImagePipeline.accountAvatarRequestURL(
                for: accountState.avatarURL
            ) {
                AccountAvatarImage(requestURL: requestURL, imagePipeline: imagePipeline) {
                    fallbackAvatar
                }
            } else {
                fallbackAvatar
            }
        }
        .frame(
            width: NavigationBarLayout.accountAvatarSize,
            height: NavigationBarLayout.accountAvatarSize
        )
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var fallbackAvatar: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.hierarchical)
    }
}
