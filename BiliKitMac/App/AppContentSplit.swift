import BiliUI
import BiliVideoDetailFeature
import SwiftUI

/// 窗口和主区的宽度预算。
///
/// 窗口最窄时仍容得下两列视频，详情栏放不下时由用户从右边展开。
enum AppWindowLayout {
    static let minimumWidth: CGFloat = 760
    /// 至少给紧凑播放器、工具栏与相关推荐留出一屏。
    static let minimumHeight: CGFloat = 560
    /// 给播放器、两列卡片和文章留足阅读宽度。
    ///
    /// 详情栏的最大拖动范围与是否并排用同一条边界。
    private static let minimumReadingWidth: CGFloat = 520
    private static let dividerWidth: CGFloat = 1

    /// 参数是扣除导航后的可用宽度。
    ///
    /// 返回 nil 时禁止把主区挤窄，也不允许分栏撑大窗口。
    static func maximumPanelWidth(in width: CGFloat) -> CGFloat? {
        let remaining = width - minimumReadingWidth - dividerWidth
        let sizing = SidebarColumnMode.playback
        guard remaining >= sizing.minimumWidth else { return nil }
        return min(remaining, sizing.maximumWidth)
    }
}

/// 右栏底层内容完全取决于栈顶页面。
///
/// UP 主预览可以盖在任意页面上，生命周期由导航协调器单独管理。
enum AppContextPanel {
    case video
    case program
    case discussion
    case live

    var symbol: String {
        switch self {
        case .program: "list.bullet"
        case .live: "dot.radiowaves.left.and.right"
        case .video, .discussion: "bubble.left.and.bubble.right"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .video: "简介与评论"
        case .program: "选集"
        case .discussion: "评论"
        case .live: "关注的直播"
        }
    }
}

extension AppNavigationCoordinator {
    /// 窗口分栏与右栏按钮共用的内容类型，不根据正在后台播放的视频判断。
    var contextPanel: AppContextPanel? {
        switch topDestination {
        case .playback(let intent):
            switch intent.target {
            case .video: .video
            case .program: .program
            case .live: .live
            }
        case .dynamic: .discussion
        case .uploaderSpace, .search, nil: nil
        }
    }
}

/// 主区始终挂在同一个水平分栏里。
///
/// 右侧宽窗并排、窄窗按需浮出，切换布局不卸载主区播放器。
///
/// 此处只记窗口内的展开意图。收起后从正文打开 UP 主预览仍要显示，返回预览前的页面时沿用原意图。
struct AppContentSplit<Page: View, Panel: View>: View {
    @Environment(\.hasTitleBarNavigation) private var hasTitleBarNavigation
    let navigation: AppNavigationCoordinator
    let isEditingComment: (AppContextPanel?) -> Bool
    @ViewBuilder let page: () -> Page
    @ViewBuilder let panel: (AppContextPanel?, (() -> Void)?) -> Panel

    @State private var inlineHidden = false
    @State private var compactPresented = false

    var body: some View {
        GeometryReader { viewport in
            let maximum = AppWindowLayout.maximumPanelWidth(in: viewport.size.width)
            let kind = navigation.contextPanel
            let preview = navigation.isSidebarContextOpen
            let inline = maximum != nil
            let visible = preview || (kind != nil && (inline ? !inlineHidden : compactPresented))
            let showsOverlay = !inline && visible
            let compact =
                !inline
                || (hasTitleBarNavigation
                    && viewport.size.width < NavigationBarLayout.fullNavigationWidth)
            HSplitView {
                page()
                    .environment(\.compactToolbarLabels, compact)
                    .accessibilityHidden(showsOverlay)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                if let maximum, visible {
                    panel(kind, nil)
                        .frame(
                            minWidth: SidebarColumnMode.playback.minimumWidth,
                            idealWidth: min(SidebarColumnMode.playback.idealWidth, maximum),
                            maxWidth: maximum,
                            maxHeight: .infinity
                        )
                        .background(.regularMaterial)
                        .background(SidebarWidthRestorer(mode: .playback))
                }
            }
            .overlay(alignment: .trailing) {
                if showsOverlay {
                    ZStack(alignment: .trailing) {
                        compactPanel(kind, availableWidth: viewport.size.width)
                    }
                }
            }
            .toolbar {
                if kind != nil || preview {
                    ToolbarItem(placement: .primaryAction) {
                        panelButton(kind, inline: inline, visible: visible)
                            .environment(
                                \.compactToolbarLabels,
                                compact && hasTitleBarNavigation && kind == .video
                            )
                    }
                }
            }
            .onChange(of: inline) { compactPresented = false }
        }
        .onChange(of: navigation.topDestination) { compactPresented = false }
    }

    private func panelButton(_ kind: AppContextPanel?, inline: Bool, visible: Bool) -> some View {
        let title: LocalizedStringResource = if let kind, !visible { kind.title } else { "收起右栏" }
        return Button {
            if visible { closePanel() }
            guard kind != nil else { return }
            if inline {
                inlineHidden = visible
            } else {
                compactPresented = !visible
            }
        } label: {
            if visible {
                Label("收起右栏", systemImage: "sidebar.right")
            } else if let kind {
                Label {
                    Text(kind == .video && !inline ? "评论" : kind.title)
                } icon: {
                    Image(systemName: kind.symbol)
                }
                .adaptiveToolbarLabel()
            }
        }
        .help(Text(title))
        .keyboardShortcut("i", modifiers: [.control, .command])
    }

    private func closePanel() {
        if navigation.isSidebarContextOpen { navigation.dismissSidebarContext() }
        compactPresented = false
    }

    @ViewBuilder
    private func compactPanel(_ kind: AppContextPanel?, availableWidth: CGFloat) -> some View {
        let inset = CompactPanelLayout.inset
        // 键盘焦点可能还在播放器上，浮层的外部点击区也接收 Esc。编辑评论时先让输入框取消回复或收起草稿。
        let editing = !navigation.isSidebarContextOpen && isEditingComment(kind)
        Button(action: closePanel) {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(editing ? nil : .cancelAction)
        .focusable(false)
        .accessibilityHidden(true)
        panel(kind, closePanel)
            .frame(
                width: min(
                    SidebarColumnMode.playback.idealWidth,
                    max(0, availableWidth - inset * 2)
                )
            )
            .frame(maxHeight: .infinity)
            .background(
                .ultraThickMaterial,
                in: .rect(cornerRadius: CompactPanelLayout.cornerRadius)
            )
            .clipShape(.rect(cornerRadius: CompactPanelLayout.cornerRadius))
            .shadow(color: .black.opacity(0.15), radius: CompactPanelLayout.shadowRadius)
            .padding(inset)
    }
}

private enum CompactPanelLayout {
    static let inset: CGFloat = 10
    static let cornerRadius: CGFloat = 18
    static let shadowRadius: CGFloat = 12
}
