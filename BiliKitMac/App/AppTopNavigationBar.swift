import BiliUI
import SwiftUI

/// 标题栏导航和资料库浮层的尺寸。
enum NavigationBarLayout {
    static let accountAvatarSize: CGFloat = 28
    static let accountSpacing: CGFloat = 10
    static let accountHorizontalInset: CGFloat = 16
    static let accountVerticalInset: CGFloat = 10

    static let libraryWidth: CGFloat = 284
    static let libraryHeight: CGFloat = 360
    /// 访客只有稍后再看和观看历史两行，不为登录后的分组留空。
    static let visitorLibraryHeight: CGFloat = 110
    static let itemHeight: CGFloat = 30
    static let itemInset: CGFloat = 9
    static let itemSpacing: CGFloat = 2
    static let controlSpacing: CGFloat = 5
    /// 在需要保留标题、返回和页面工具时，让出文字导航的位置。
    static let fullNavigationWidth: CGFloat = 1_180
    static let compactItemInset: CGFloat = 5
    static let badgeInset: CGFloat = 5
}

/// 标题栏中央是主导航，搜索、资料库与账号在右侧。
///
/// 导航和当前页共用系统工具栏。空间不足的详情页把主导航放进右上角的菜单，优先保留播放操作。
struct AppTopNavigationBar<Actions: View>: ViewModifier {
    let isEnabled: Bool
    let sources: AppSources
    let navigation: AppNavigationCoordinator
    @Binding var selection: AppSidebarSelection
    let unread: String?
    let isSearching: Bool
    let search: () -> Void
    @ViewBuilder let actions: (Bool) -> Actions

    @State private var narrow = false

    func body(content: Content) -> some View {
        let isBrowse =
            navigation.topDestination == nil && sources[navigation.selectedTab].group == .browse
        let collapsed = narrow && (!isBrowse || isSearching)
        content
            .onGeometryChange(for: Bool.self) {
                $0.size.width < NavigationBarLayout.fullNavigationWidth
            } action: {
                narrow = $0
            }
            .toolbar(removing: isEnabled && isBrowse ? .title : nil)
            .toolbar {
                if isEnabled {
                    if #available(macOS 26, *) {
                        items(collapsed).sharedBackgroundVisibility(.hidden)
                    } else {
                        items(collapsed)
                    }
                }
            }
            .environment(\.hasTitleBarNavigation, isEnabled)
    }

    @ToolbarContentBuilder
    private func items(_ collapsed: Bool) -> some ToolbarContent {
        if !collapsed {
            ToolbarItem(placement: .principal) {
                HStack(spacing: NavigationBarLayout.itemSpacing) {
                    ForEach(sources.ordered.filter { $0.group == .browse && $0.id != .search }) {
                        source in
                        let destination = AppSidebarSelection.source(source.id)
                        let isSelected = selection == destination
                        Button {
                            selection = destination
                        } label: {
                            HStack(spacing: NavigationBarLayout.badgeInset) {
                                Text(source.title)
                                if source.id == .dynamic, let unread {
                                    Text(unread)
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(NavigationTabStyle(isSelected: isSelected, compact: narrow))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .fixedSize()
            }
        }
        ToolbarItem(placement: .automatic) {
            HStack(spacing: NavigationBarLayout.controlSpacing) {
                if !isSearching {
                    Button(action: search) {
                        Label("搜索 B 站", systemImage: "magnifyingglass").titleBarIcon()
                    }
                    .help(Text("搜索 B 站"))
                }
                actions(collapsed)
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .fixedSize()
        }
    }
}

/// 每个按钮只持有自己的悬停状态，选中项由来源决定。
private struct NavigationTabStyle: ButtonStyle {
    let isSelected: Bool
    let compact: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((compact ? Font.body : .title3).weight(isSelected ? .bold : .medium))
            .foregroundStyle(isSelected || hovered ? .primary : .secondary)
            .padding(
                .horizontal,
                compact ? NavigationBarLayout.compactItemInset : NavigationBarLayout.itemInset
            )
            .frame(height: NavigationBarLayout.itemHeight)
            .background {
                if hovered || configuration.isPressed {
                    Capsule().fill(.primary.opacity(configuration.isPressed ? 0.12 : 0.06))
                }
            }
            .contentShape(Capsule())
            .onHover { hovered = $0 }
    }
}

extension View {
    /// 搜索、导航菜单和头像共用同一点击区域。
    func titleBarIcon() -> some View {
        font(.title3.weight(.medium))
            .frame(width: NavigationBarLayout.itemHeight, height: NavigationBarLayout.itemHeight)
            .contentShape(Rectangle())
    }
}
