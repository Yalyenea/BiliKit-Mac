import AppKit
import BiliApplication
import BiliUI

/// 楼中楼展开后底部的页码条：`‹ 1 … 5 6 [7] 8 9 … N ›`，点数字直接翻到那一页，箭头翻到前后页。
///
/// 宽度足够时按 BiliUI 的 `PageNumberSlots` 显示页码；空间不足时保留两侧箭头与当前页进度。
/// 页码变化时重建数字，前后箭头保留焦点并更新目标；当前页与总页数归 `PlaybackCommentReplyState`，翻页意图经
/// `onShowPage` 交回控制器。属于播放侧栏的原生 item，用 AppKit 的理由见 ARCHITECTURE「原生 AppKit 集合视图」的
/// 播放侧栏一条。
@MainActor
final class NativePlaybackCommentReplyPager: NSView {
    /// 页码条暂时被加载状态替代时，面板据此恢复本来正在翻页的方向。
    enum Direction {
        case previous
        case next
    }

    /// 页码与箭头的最小边长，比侧栏正文略小。
    static let itemSize: CGFloat = 24
    private static let itemSpacing: CGFloat = 2
    /// 数字两侧的留白：多位页码不贴边，当前页的胶囊底也不显得局促。
    fileprivate static let numberPadding: CGFloat = 5

    nonisolated override var isFlipped: Bool { true }
    private var slotViews: [NSView] = []
    private var compactPage: CurrentPageView?
    private var onShowPage: ((Int) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 页码条的总页数：按楼中楼总数（还没读到时用根评论给的回复数）推算。
    ///
    /// 已知是末页时就是当前页；否则至少比当前页多一页，回复总数在翻页期间增长时下一页箭头不会被页数夹死。
    static func pageCount(for state: PlaybackCommentReplyState, replyCount: Int) -> Int {
        let counted = CommentPresentationFormatting.pageCount(
            totalCount: state.totalCount > 0 ? state.totalCount : replyCount,
            pageSize: CommentUseCase.replyPageSize
        )
        return state.isEnd ? state.pageNumber : max(counted, state.pageNumber + 1)
    }

    /// `onShowPage` 只收到 1…`pageCount` 之间、不等于当前页的页码。
    func configure(
        currentPage: Int,
        pageCount: Int,
        onShowPage: @escaping (Int) -> Void
    ) {
        self.onShowPage = onShowPage
        let pageCount = max(1, pageCount)
        let currentPage = min(max(1, currentPage), pageCount)
        guard compactPage?.page != currentPage || compactPage?.pageCount != pageCount else {
            return
        }
        let direction = focusedDirection
        let previous =
            (slotViews.first as? PageButton)
            ?? arrow("chevron.left", label: CommentsUIStrings.localized("上一页"))
        let next =
            (slotViews.last as? PageButton)
            ?? arrow("chevron.right", label: CommentsUIStrings.localized("下一页"))
        previous.page = currentPage - 1
        previous.isEnabled = currentPage > 1
        next.page = currentPage + 1
        next.isEnabled = currentPage < pageCount
        if previous.superview == nil { addSubview(previous) }
        if next.superview == nil { addSubview(next) }

        for view in slotViews.dropFirst().dropLast() { view.removeFromSuperview() }
        compactPage?.removeFromSuperview()
        var views: [NSView] = [previous]
        for slot in PageNumberSlots.slots(currentPage: currentPage, pageCount: pageCount) {
            switch slot {
            case .page(let page) where page == currentPage:
                views.append(CurrentPageView(page: page, pageCount: pageCount))
            case .page(let page):
                views.append(pageButton(page, pageCount: pageCount))
            case .gap:
                let gap = PagerLabel(text: "…")
                gap.textColor = .secondaryLabelColor
                views.append(gap)
            }
        }
        views.append(next)
        let compactPage = CurrentPageView(page: currentPage, pageCount: pageCount, showsTotal: true)
        compactPage.isHidden = true
        addSubview(compactPage, positioned: .below, relativeTo: next)
        self.compactPage = compactPage
        for view in views.dropFirst().dropLast() {
            addSubview(view, positioned: .below, relativeTo: next)
        }
        slotViews = views
        if let direction {
            let arrow = direction == .previous ? previous : next
            if window?.firstResponder !== arrow || !arrow.isEnabled {
                focusArrow(in: direction)
            }
        }
        needsLayout = true
    }

    var focusedDirection: Direction? {
        guard let button = window?.firstResponder as? PageButton,
            button.superview === self, let compactPage
        else { return nil }
        if button === slotViews.first { return .previous }
        if button === slotViews.last { return .next }
        return button.page < compactPage.page ? .previous : .next
    }

    /// 当前方向在首尾页不可用时，把同一组内的另一个箭头交给用户。
    func focusArrow(in direction: Direction) {
        let first = slotViews.first as? PageButton
        let last = slotViews.last as? PageButton
        let candidates = direction == .previous ? [first, last] : [last, first]
        guard !isHidden, let button = candidates.compactMap({ $0 }).first(where: \.isEnabled)
        else { return }
        window?.makeFirstResponder(button)
    }

    func reset() {
        for view in slotViews { view.removeFromSuperview() }
        slotViews.removeAll(keepingCapacity: true)
        compactPage?.removeFromSuperview()
        compactPage = nil
        onShowPage = nil
    }

    override func layout() {
        super.layout()
        guard let compactPage,
            let previous = slotViews.first as? PageButton,
            let next = slotViews.last as? PageButton
        else { return }

        let regularWidths = slotViews.map { max(Self.itemSize, ceil($0.fittingSize.width)) }
        let showsCompactPage = Self.totalWidth(regularWidths) > bounds.width
        if compactPage.isHidden == showsCompactPage {
            let numberSlots = slotViews.dropFirst().dropLast()
            // 前后箭头始终是同一组视图；只有焦点所在的数字即将隐藏时才交给同方向的箭头。
            if showsCompactPage, let window, let focused = window.firstResponder as? PageButton,
                numberSlots.contains(where: { $0 === focused })
            {
                let arrow = focused.page < compactPage.page ? previous : next
                if arrow.isEnabled { window.makeFirstResponder(arrow) }
            }
            compactPage.isHidden = !showsCompactPage
            for slot in numberSlots { slot.isHidden = showsCompactPage }
        }
        if showsCompactPage {
            let widthBetweenGaps = max(0, bounds.width - 2 * Self.itemSpacing)
            let arrowWidth = min(Self.itemSize, widthBetweenGaps / 2)
            let summaryWidth = min(
                ceil(compactPage.fittingSize.width),
                widthBetweenGaps - 2 * arrowWidth
            )
            layoutRow([previous, compactPage, next], widths: [arrowWidth, summaryWidth, arrowWidth])
        } else {
            layoutRow(slotViews, widths: regularWidths)
        }
    }

    private static func totalWidth(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + itemSpacing * CGFloat(max(0, widths.count - 1))
    }

    private func layoutRow(_ views: [NSView], widths: [CGFloat]) {
        var x = max(0, (bounds.width - Self.totalWidth(widths)) / 2)
        let y = max(0, (bounds.height - Self.itemSize) / 2)
        for (view, width) in zip(views, widths) {
            view.frame = NSRect(x: x, y: y, width: width, height: Self.itemSize)
            x += width + Self.itemSpacing
        }
    }

    private func arrow(_ symbol: String, label: String) -> PageButton {
        let button = PageButton(page: 0) { [weak self] in self?.onShowPage?($0) }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.toolTip = label
        button.setAccessibilityLabel(label)
        return button
    }

    private func pageButton(_ page: Int, pageCount: Int) -> NSButton {
        let button = PageButton(page: page) { [weak self] in self?.onShowPage?($0) }
        button.title = "\(page)"
        button.font = Self.numberFont
        button.setAccessibilityLabel(
            CommentsUIStrings.localized("第 \(page) 页，共 \(pageCount) 页")
        )
        return button
    }

    fileprivate static var numberFont: NSFont {
        .monospacedDigitSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
            weight: .regular
        )
    }
}

/// 页码条里的一格按钮：无边框，点按时把自己的页码交给页码条。
@MainActor
private final class PageButton: NSButton {
    var page: Int
    private let onPress: (Int) -> Void

    init(page: Int, onPress: @escaping (Int) -> Void) {
        self.page = page
        self.onPress = onPress
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        controlSize = .small
        contentTintColor = .labelColor
        target = self
        action = #selector(press)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var fittingSize: NSSize {
        let size = super.fittingSize
        return NSSize(
            width: size.width + 2 * NativePlaybackCommentReplyPager.numberPadding,
            height: size.height
        )
    }

    @objc private func press() { onPress(page) }
}

/// 页码条里的文字（省略号与当前页数字）：与按钮同一字体，并在给定高度里垂直居中。
///
/// `NSTextField` 标签的文字贴着顶边绘制，直接放进按钮同高的格子会比按钮里的数字偏上。
@MainActor
private final class PagerLabel: NSView {
    private let label: NSTextField

    var textColor: NSColor? {
        get { label.textColor }
        set { label.textColor = newValue }
    }

    init(text: String) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        label.font = NativePlaybackCommentReplyPager.numberFont
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.setAccessibilityElement(false)
        addSubview(label)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var fittingSize: NSSize {
        let size = label.fittingSize
        return NSSize(
            width: size.width + 2 * NativePlaybackCommentReplyPager.numberPadding,
            height: size.height
        )
    }

    override func layout() {
        super.layout()
        let height = ceil(label.fittingSize.height)
        label.frame = NSRect(
            x: 0,
            y: (bounds.height - height) / 2,
            width: bounds.width,
            height: height
        )
    }
}

/// 当前页：强调色胶囊底上的页码，不可点按；读屏读作“当前第 n 页，共 N 页”（静态文本读不出“已选”）。
@MainActor
private final class CurrentPageView: NSView {
    let page: Int
    let pageCount: Int
    private let label: PagerLabel

    init(page: Int, pageCount: Int, showsTotal: Bool = false) {
        self.page = page
        self.pageCount = pageCount
        label = PagerLabel(text: showsTotal ? "\(page) / \(pageCount)" : "\(page)")
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(
            CommentsUIStrings.localized("当前第 \(page) 页，共 \(pageCount) 页")
        )
        setAccessibilitySelected(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override var fittingSize: NSSize { label.fittingSize }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    override func layout() {
        super.layout()
        label.frame = bounds
        needsDisplay = true
    }
}
