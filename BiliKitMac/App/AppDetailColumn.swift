import BiliUI
import SwiftUI

/// 主区渲染历史栈顶并持有分页提示的避让高度，导航和写入结果分别由窗口的协调器管理。
///
/// 在独立的 body 里读导航状态，避免 NavigationSplitView 的 detail 闭包漏掉栈顶变化。ZStack 让工具栏和
/// 结果提示在翻页时保持挂载，不会重复通告。只有一次返回无法直达来源根页时才额外显示回到来源的按钮。
struct AppDetailColumn<Root: View, Playback: View, Space: View, Search: View, Dynamic: View>: View {
    let navigationCoordinator: AppNavigationCoordinator
    let accountWrites: AccountWriteCoordinator
    let pageTransitions: NavigationPageTransitions
    /// 当前来源的名字，⌂ 的标题见 `Text(goingBackTo:)`。
    let rootTitle: LocalizedStringResource
    @ViewBuilder let root: () -> Root
    @ViewBuilder let playback: () -> Playback
    @ViewBuilder let space: () -> Space
    @ViewBuilder let search: () -> Search
    @ViewBuilder let dynamic: () -> Dynamic
    /// 栈顶页面底部分页胶囊的高度，写入结果胶囊据此避开它。
    @State private var paginationLaneHeight: CGFloat = 0

    var body: some View {
        ZStack {
            switch navigationCoordinator.topDestination {
            case nil:
                root()
            case .playback:
                playback()
            case .uploaderSpace:
                space()
            case .search:
                search()
            case .dynamic:
                dynamic()
            }
        }
        .onPreferenceChange(PaginationStatusLaneHeightKey.self) { height in
            paginationLaneHeight = height
        }
        .background {
            NavigationPageTransitionAnchor(transitions: pageTransitions)
        }
        .overlay(alignment: .bottom) {
            AccountWriteStatusOverlay(
                accountWrites: accountWrites,
                bottomClearance: paginationLaneHeight
            )
        }
        .toolbar {
            if navigationCoordinator.canNavigateBack {
                ToolbarItem(placement: .navigation) {
                    ControlGroup {
                        Button(action: navigationCoordinator.navigateBack) {
                            Label("返回", systemImage: "chevron.backward")
                        }
                        .help(Text("返回"))
                        if navigationCoordinator.history.count > 1
                            || (navigationCoordinator.isSidebarContextOpen
                                && navigationCoordinator.canGoBack)
                        {
                            Button(action: navigationCoordinator.goHome) {
                                Label {
                                    Text(goingBackTo: rootTitle)
                                } icon: {
                                    Image(systemName: "house")
                                }
                            }
                            .help(Text(goingBackTo: rootTitle))
                        }
                    }
                    // 不加这个样式时，控件组会被排到工具栏右侧，而不是标题左边。
                    .controlGroupStyle(.navigation)
                }
            }
        }
    }
}

extension Text {
    /// 「回到「来源名」」：工具栏的 ⌂ 与菜单栏共用；不叫“回到首页”，侧栏有一个来源就叫「首页」。
    init(goingBackTo rootTitle: LocalizedStringResource) {
        self.init("回到「\(String(localized: rootTitle))」")
    }
}

/// 写入结果胶囊的宿主：单独成一个 View，只有它读取协调者的结果，结果变化时不让整个外壳重新求值。
private struct AccountWriteStatusOverlay: View {
    let accountWrites: AccountWriteCoordinator
    let bottomClearance: CGFloat

    var body: some View {
        AccountWriteStatusCapsule(
            report: accountWrites.windowReport,
            sequence: accountWrites.reportSequence,
            bottomClearance: bottomClearance
        )
    }
}

extension View {
    /// 历史页（播放页、整页空间页、动态详情等）的不透明窗口底色，延伸到工具栏与侧栏下方。
    ///
    /// macOS 没有给页面设底色的接口，页面本身透明，所以自铺。换页转场让移动的历史页叠在不动的那一页上滑，也靠这层
    /// 不透明；新增历史页类型都要铺它（见 ARCHITECTURE「播放页布局」）。
    func historyPageBackground() -> some View {
        background {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        }
    }
}
