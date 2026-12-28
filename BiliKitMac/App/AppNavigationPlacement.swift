import SwiftUI

/// 设备上的导航位置偏好。
///
/// 窗口只切换原生分栏的可见性，当前页面和播放会话始终由同一个窗口持有。
enum AppNavigationPlacement: String {
    case sidebar
    case top

    static let storageKey = "navigationPlacement"

    var visibility: NavigationSplitViewVisibility {
        self == .sidebar ? .all : .detailOnly
    }
}

/// 「显示」菜单和设置共用的位置选择，系统侧栏按钮和拖动分隔线也会更新这项偏好。
struct AppNavigationPlacementPicker: View {
    @AppStorage(AppNavigationPlacement.storageKey) private var placement: AppNavigationPlacement =
        .sidebar

    var body: some View {
        Picker("导航位置", selection: $placement) {
            Label("侧边栏", systemImage: "sidebar.left")
                .tag(AppNavigationPlacement.sidebar)
            Label("顶栏", systemImage: "rectangle.topthird.inset.filled")
                .tag(AppNavigationPlacement.top)
        }
    }
}
