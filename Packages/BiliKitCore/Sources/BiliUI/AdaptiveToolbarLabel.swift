import SwiftUI

extension EnvironmentValues {
    /// 窗口把主导航放在标题栏时，页面分类控件让出中间位置。
    @Entry public var hasTitleBarNavigation = false

    /// 窗口按导航之后的可用宽度设置。
    ///
    /// 工具栏按钮在窄窗优先保留图标，朗读名称与帮助不变。
    @Entry public var compactToolbarLabels = false
}

extension View {
    /// 动态和观看历史的范围选择在窄窗改用菜单，给刷新与关注直播保留点击位置。
    public func adaptiveCategoryPicker() -> some View {
        modifier(AdaptiveCategoryPicker())
    }

    /// 筛选、互动与弹幕按钮共用的标签样式。
    ///
    /// 调用方负责提供名称和帮助。
    public func adaptiveToolbarLabel() -> some View {
        modifier(AdaptiveToolbarLabel())
    }
}

private struct AdaptiveToolbarLabel: ViewModifier {
    @Environment(\.compactToolbarLabels) private var compact

    func body(content: Content) -> some View {
        if compact {
            content.labelStyle(.iconOnly)
        } else {
            content.labelStyle(.titleAndIcon)
        }
    }
}

private struct AdaptiveCategoryPicker: ViewModifier {
    @Environment(\.compactToolbarLabels) private var compact

    func body(content: Content) -> some View {
        if compact {
            content.pickerStyle(.menu)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}
