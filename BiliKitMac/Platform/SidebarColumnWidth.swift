import AppKit
import SwiftUI

/// 左侧全局导航与右侧详情栏各自的宽度范围。
///
/// SwiftUI 分栏和用户拖动后的持久化共用此处的边界。
enum SidebarColumnMode: Equatable {
    case browsing
    case playback

    /// 浏览态下限：最长的固定文字（英文 “Watch history”）连图标与列表边距约 150，再窄开始截断；
    /// 用户拖过下限时系统收起侧栏，所以文字完整的最后一档才收起。
    private static let browsingMinimumWidth: CGFloat = 180
    /// 浏览态默认：约 1290 宽的窗口里详情区仍能排 4 列卡片（网格 4 列需要 1068）；调宽会让常见窗宽少一列。
    private static let browsingIdealWidth: CGFloat = 220
    /// 浏览态上限：收藏夹名较长时可以拖宽，超过后只是空白。
    private static let browsingMaximumWidth: CGFloat = 320
    /// 评论在头像、边距与回复缩进后仍能容纳一行正文。
    ///
    /// 再窄时改用浮层，避免牺牲视频宽度。
    private static let playbackMinimumWidth: CGFloat = 340
    /// 常规窗口可完整看到作者、评论和选集信息，余下宽度留给主区。
    private static let playbackIdealWidth: CGFloat = 376
    /// 大屏上的阅读宽度上限，实际还受主区最小宽度限制。
    private static let playbackMaximumWidth: CGFloat = 840

    var minimumWidth: CGFloat {
        switch self {
        case .browsing: Self.browsingMinimumWidth
        case .playback: Self.playbackMinimumWidth
        }
    }

    var idealWidth: CGFloat {
        switch self {
        case .browsing: Self.browsingIdealWidth
        case .playback: Self.playbackIdealWidth
        }
    }

    var maximumWidth: CGFloat {
        switch self {
        case .browsing: Self.browsingMaximumWidth
        case .playback: Self.playbackMaximumWidth
        }
    }

    func clamped(_ width: CGFloat) -> CGFloat {
        min(maximumWidth, max(minimumWidth, width))
    }
}

/// 用户拖出的分栏宽度，导航与详情各存一份，所有窗口共用；持久化范围见 SECURITY-MODEL §6。
///
/// 只保存数值，不拥有恢复时机（交给 `SidebarWidthRestoringView`）。
struct SidebarWidthStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 该状态应恢复到的宽度：记住的值夹进当前范围；没有、损坏或非有限值时用该状态的默认宽度。
    func restoredWidth(for mode: SidebarColumnMode) -> CGFloat {
        guard let number = defaults.strictNumber(forKey: Self.key(for: mode)),
            number.doubleValue.isFinite
        else { return mode.idealWidth }
        return mode.clamped(CGFloat(number.doubleValue))
    }

    func record(_ width: CGFloat, for mode: SidebarColumnMode) {
        guard width.isFinite else { return }
        defaults.set(Double(mode.clamped(width)), forKey: Self.key(for: mode))
    }

    private static func key(for mode: SidebarColumnMode) -> String {
        switch mode {
        case .browsing: "sidebarWidth.browsing"
        case .playback: "sidebarWidth.playback"
        }
    }
}

/// 挂在导航或详情的分栏内，按列恢复拖出的宽度。
///
/// 一个视图身份始终只负责同一列。
struct SidebarWidthRestorer: NSViewRepresentable {
    let mode: SidebarColumnMode

    func makeNSView(context: Context) -> SidebarWidthRestoringView {
        SidebarWidthRestoringView(mode: mode)
    }

    func updateNSView(_ view: SidebarWidthRestoringView, context: Context) {}
}

/// SwiftUI 分栏没有列宽绑定，通过 AppKit 的公开分隔线位置恢复和记录用户调整的宽度。
///
/// 主线程上弱引用本列所在的分栏。挂入窗口时在首次布局后恢复，离开时撤销观察；迟到的恢复只作用于原分栏。
final class SidebarWidthRestoringView: NSView {
    private let store = SidebarWidthStore()
    private let mode: SidebarColumnMode
    private weak var splitView: NSSplitView?

    init(mode: SidebarColumnMode) {
        self.mode = mode
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observed = splitView {
            NotificationCenter.default.removeObserver(
                self,
                name: NSSplitView.didResizeSubviewsNotification,
                object: observed
            )
            splitView = nil
        }
        guard window != nil, let split = enclosingNavigationSplitView() else { return }
        splitView = split
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(recordResize(_:)),
            name: NSSplitView.didResizeSubviewsNotification,
            object: split
        )
        // 新挂的右栏要等两列都进入分栏后才能定位分隔线。
        DispatchQueue.main.async { [weak self, weak split] in
            guard let self, let split, self.splitView === split,
                let column = self.visibleColumn(in: split),
                split.arrangedSubviews.count == 2
            else { return }
            let width = self.store.restoredWidth(for: self.mode)
            let position =
                self.mode == .browsing ? width : split.bounds.width - split.dividerThickness - width
            if abs(column.frame.width - width) > 0.5 {
                split.setPosition(position, ofDividerAt: 0)
            }
        }
    }

    /// 收起时 setPosition 会重新打开侧栏，因此只操作本视图实际所在且仍显示的列。
    private func visibleColumn(in split: NSSplitView) -> NSView? {
        guard let column = split.arrangedSubviews.first(where: { isDescendant(of: $0) }),
            !split.isSubviewCollapsed(column)
        else { return nil }
        return column
    }

    @objc private func recordResize(_ notification: Notification) {
        // 程序恢复时不在 live resize，拖动窗口边缘则没有分隔线序号；两者都不应覆盖用户偏好。
        guard notification.userInfo?["NSSplitViewDividerIndex"] != nil, let splitView,
            splitView.inLiveResize, let column = visibleColumn(in: splitView)
        else { return }
        store.record(column.frame.width, for: mode)
    }
}

extension NSView {
    /// 向上第一个由 `NSSplitViewController` 管理的 `NSSplitView`，即所在的导航或内容分栏。
    ///
    /// 按委托类型找而不按私有视图类名，系统换内部层级时仍成立；侧栏宽度记忆与页面转场共用。
    func enclosingNavigationSplitView() -> NSSplitView? {
        var candidate = superview
        while let view = candidate {
            if let splitView = view as? NSSplitView, splitView.delegate is NSSplitViewController {
                return splitView
            }
            candidate = view.superview
        }
        return nil
    }
}
