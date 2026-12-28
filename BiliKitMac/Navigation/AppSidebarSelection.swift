/// 顶栏与侧栏共用的选择值：一个平级来源，或来源提供的多行之一。
///
/// 每行用不同的值作 tag：同一来源的多行若共用来源的 tag，会同时高亮，键盘上下移动也会乱。
/// 来源本身仍是 `AppTab`（`AppNavigationCoordinator.selectedTab`），根视图、停用与账户语义照旧按 `AppTab` 穷尽 switch。
enum AppSidebarSelection: Hashable {
    /// 单行来源的行。
    case source(AppTab)
    /// 提供多行的来源（`AppSourceDescriptor.itemSelection` 非 nil）里的一行；`id` 由来源解释。
    case item(AppTab, id: Int64)
}

/// 提供多行的来源在侧栏上的选中读写：哪一行被选中、选中一行时交给来源。
///
/// 只保存闭包，不拥有状态；被选中的条目记在来源自己的模型里，切换导航布局后由它恢复高亮。
@MainActor
struct AppSourceItemSelection {
    /// 来源当前选中的条目；没有时为 nil，侧栏按来源本身（`.source`）高亮，即不高亮任何一行。
    let selectedID: @MainActor () -> Int64?
    /// 用户在侧栏选中一行；在切换到该来源之前调用。
    let select: @MainActor (Int64) -> Void
}

extension AppSources {
    /// 侧栏此刻应高亮的值：提供多行的来源有选中条目时是那一行，其余是来源本身。
    func sidebarSelection(for tab: AppTab) -> AppSidebarSelection {
        if let id = self[tab].itemSelection?.selectedID() {
            return .item(tab, id: id)
        }
        return .source(tab)
    }

    /// 在任一导航布局里激活来源。
    ///
    /// 再次点选当前行回根页，换行先清空旧历史，再把条目交给来源。
    ///
    /// 顶栏按钮直接调用。系统列表重选时不发选择变化，由 `SidebarReselectDetector` 把当前行再交给这里。
    func select(_ selection: AppSidebarSelection, in coordinator: AppNavigationCoordinator) {
        if selection == sidebarSelection(for: coordinator.selectedTab) {
            coordinator.goHome()
            return
        }
        switch selection {
        case .source(let tab):
            coordinator.selectedTab = tab
        case .item(let tab, let id):
            // 跨来源由 selectedTab 收口；同一来源换分组或收藏夹时它不会变化。
            if tab == coordinator.selectedTab { coordinator.closeForSidebarSelection() }
            self[tab].itemSelection?.select(id)
            coordinator.selectedTab = tab
        }
    }
}
