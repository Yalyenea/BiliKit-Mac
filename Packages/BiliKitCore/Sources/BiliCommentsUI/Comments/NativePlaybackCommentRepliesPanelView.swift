import AppKit
import BiliApplication
import BiliModels

/// 楼中楼面板：未展开时显示最多两条预览回复与“共 N 条回复”，展开后显示当前页回复与页码条、加载与重试。
///
/// 看对话时原地换成那串对话：顶部「返回全部回复」，底部「加载更多」，回复行不再提供「查看对话」。
///
/// 每次配置按回复 ID 复用行视图：仍显示的回复沿用原来的行，新出现的回复从备用行里取、不够才新建，退出显示的行
/// 释放图片与正文后留作备用（最多 `spareRowLimit` 行）；回复状态与动作回调由条目传入，分页请求归 ViewModel。
/// 同一楼原地重配时，之前没显示过的回复行淡入（见 `newlyShownReplyIDs`），展开、翻页、进出对话与加载更多因此
/// 都有过渡；收起后显示的预览不在原页里时同样淡入。行高不做动画，变化即时完成。控制器只对可见的楼原地重配，
/// 复用前的 `reset` 清掉记录，滚动进来的行不淡入。
/// 属于播放侧栏的原生 item，用 AppKit 的理由见 ARCHITECTURE「原生 AppKit 集合视图」的播放侧栏一条。
@MainActor
final class NativePlaybackCommentRepliesPanelView: NSView {
    nonisolated override var isFlipped: Bool { true }
    private let headerLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    /// 加载中的小转圈，与评论列表页脚一致。
    ///
    /// 何时露出取共用页脚布局；旁边的状态文字提供读屏说明。
    private let loadingSpinner = NSProgressIndicator.sidebarLoadingSpinner(controlSize: .small)
    private let expandButton = NSButton(title: "", target: nil, action: nil)
    private let collapseButton = NSButton(
        title: CommentsUIStrings.localized("收起"),
        target: nil,
        action: nil
    )
    private let retryButton = NSButton(
        title: CommentsUIStrings.localized("重试"),
        target: nil,
        action: nil
    )
    private let pager = NativePlaybackCommentReplyPager()
    private let backButton = NSButton(
        title: CommentsUIStrings.localized("返回全部回复"),
        target: nil,
        action: nil
    )
    private let loadMoreButton = NSButton(
        title: CommentsUIStrings.localized("加载更多"),
        target: nil,
        action: nil
    )
    /// 一页回复的条数：备用行留到这么多，展开、翻页与收起来回切换时不再新建行视图。
    ///
    /// 调大只在看长对话后多留几行空闲视图；调小则翻页时更常新建行。
    static let spareRowLimit = 10
    private static let statusAccessorySpacing: CGFloat = 8
    private static let retryButtonHeight: CGFloat = 24

    /// 正在显示的回复行，顺序与回复一致。
    private var replyRows: [NativePlaybackCommentRowView] = []
    /// 退出显示、留作复用的行：已移出视图层级，图片、正文与动画都已释放。
    private var spareRows: [NativePlaybackCommentRowView] = []
    /// 上一次配置显示的是哪一楼的哪些回复；只用来判断这次哪些行是新出现的。
    private var shownRootID: CommentID?
    private var shownReplyIDs: Set<CommentID> = []
    /// 进入对话的回复身份；返回原页或换楼时丢弃。
    private var dialogOriginID: CommentID?
    /// 页码条被加载状态暂时替代时记下翻页方向；仅在收起按钮仍保有临时焦点时恢复。
    private var suspendedPageDirection: NativePlaybackCommentReplyPager.Direction?
    private var thread: CommentThread?
    private var replyState: PlaybackCommentReplyState?
    private var textRenderer: NativePlaybackCommentTextRenderer?
    private var textScope: NativePlaybackCommentTextScope?
    private var onExpand: (() -> Void)?
    private var onCollapse: (() -> Void)?
    private var onShowPage: ((Int) -> Void)?
    private var onShowDialog: ((BiliModels.Comment) -> Void)?
    private var onLoadMoreDialog: (() -> Void)?
    private var onCloseDialog: (() -> Void)?
    private var onRetry: (() -> Void)?
    /// 各文字按钮最近一次量出的宽度与当时的标题；标题不变时 `layout()` 直接沿用。
    ///
    /// 按钮的图标、字体与样式在创建后都不变，宽度只随标题变；`fittingSize` 每次都要为按钮临时建一个 Auto Layout 引擎，
    /// 改侧栏宽度时每帧都会排一遍所有可见的回复面板。
    private var buttonWidths: [ObjectIdentifier: (title: String, width: CGFloat)] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        headerLabel.font = .preferredFont(forTextStyle: .callout)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = .preferredFont(forTextStyle: .callout)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.cell?.truncatesLastVisibleLine = true
        for button in [expandButton, collapseButton, retryButton, backButton, loadMoreButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        expandButton.isBordered = false
        expandButton.contentTintColor = .controlAccentColor
        expandButton.alignment = .left
        expandButton.image = NSImage(
            systemSymbolName: "chevron.down",
            accessibilityDescription: CommentsUIStrings.localized("展开")
        )
        expandButton.imagePosition = .imageLeading
        expandButton.imageScaling = .scaleProportionallyDown
        collapseButton.isBordered = false
        collapseButton.contentTintColor = .controlAccentColor
        expandButton.target = self
        expandButton.action = #selector(expand)
        collapseButton.target = self
        collapseButton.action = #selector(collapse)
        retryButton.target = self
        retryButton.action = #selector(retry)
        for button in [backButton, loadMoreButton] {
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            button.alignment = .left
        }
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
        backButton.imagePosition = .imageLeading
        backButton.imageScaling = .scaleProportionallyDown
        backButton.target = self
        backButton.action = #selector(closeDialog)
        loadMoreButton.target = self
        loadMoreButton.action = #selector(loadMoreDialog)
        for subview in [
            headerLabel,
            statusLabel,
            loadingSpinner,
            expandButton,
            collapseButton,
            retryButton,
            pager,
            backButton,
            loadMoreButton
        ] {
            addSubview(subview)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor =
            NSColor.quaternaryLabelColor
            .withAlphaComponent(0.12).cgColor
    }

    func configure(
        thread: CommentThread,
        replyState: PlaybackCommentReplyState?,
        textRenderer: NativePlaybackCommentTextRenderer,
        avatarLoader: NativePlaybackCommentAvatarLoader,
        pictureLoader: NativePlaybackCommentPictureLoader,
        textScope: NativePlaybackCommentTextScope,
        onTextLayoutChange: @escaping () -> Void,
        onExpand: @escaping () -> Void,
        onCollapse: @escaping () -> Void,
        onShowPage: @escaping (Int) -> Void,
        onRetry: @escaping () -> Void,
        onShowDialog: @escaping (BiliModels.Comment) -> Void,
        onLoadMoreDialog: @escaping () -> Void,
        onCloseDialog: @escaping () -> Void,
        onOpenLink: @escaping (CommentLinkTarget) -> Void,
        onOpenPictures: @escaping (NativePlaybackCommentPictureGallery) -> Void,
        onOpenAuthorSpace: ((CommentAuthor) -> Void)?,
        rowActions: NativePlaybackCommentRowActions?
    ) {
        let sameThread = shownRootID == thread.id
        let previousFocus = sameThread ? window?.firstResponder as? NSView : nil
        let previousPageDirection = sameThread ? pager.focusedDirection : nil
        let wasInDialog = sameThread && self.replyState?.dialog != nil
        if !sameThread {
            dialogOriginID = nil
            suspendedPageDirection = nil
        }
        let focusedDialogOrigin = dialogOriginID.flatMap { origin in
            replyRows.first { $0.commentForLayout?.id == origin }?.dialogFocusControl
        }
        let opensFocusedDialog = focusedDialogOrigin != nil && previousFocus === focusedDialogOrigin
        self.thread = thread
        self.replyState = replyState
        self.textRenderer = textRenderer
        self.textScope = textScope
        self.onExpand = onExpand
        self.onCollapse = onCollapse
        self.onShowPage = onShowPage
        self.onRetry = onRetry
        self.onShowDialog = onShowDialog
        self.onLoadMoreDialog = onLoadMoreDialog
        self.onCloseDialog = onCloseDialog
        guard case .available(let details) = thread.root.payload,
            details.replyCount > 0
        else {
            retireRows(replyRows)
            replyRows = []
            isHidden = true
            loadingSpinner.setSpinning(false)
            shownRootID = thread.id
            shownReplyIDs = []
            dialogOriginID = nil
            suspendedPageDirection = nil
            return
        }
        isHidden = false
        let expanded = replyState?.isExpanded == true
        let dialog = expanded ? replyState?.dialog : nil
        let replies =
            expanded
            ? replyState?.shownReplies ?? []
            : Array(thread.replyPreview.prefix(2))
        // 「查看对话」只在翻页列表里提供，预览与对话里不再进入另一串对话。翻页加载中原页的回复还在，入口也保留，
        // 不随点下一页先消失；这时点它会放弃那次翻页（见 `PlaybackCommentsViewModel.showDialog`）。
        let offersDialog = expanded && dialog == nil
        let fadingReplyIDs = Self.newlyShownReplyIDs(
            previousRootID: shownRootID,
            previousReplyIDs: shownReplyIDs,
            rootID: thread.id,
            replyIDs: replies.map(\.id)
        )
        shownRootID = thread.id
        shownReplyIDs = Set(replies.map(\.id))
        var rowsByReplyID: [CommentID: NativePlaybackCommentRowView] = [:]
        for row in replyRows {
            guard let replyID = row.commentForLayout?.id, rowsByReplyID[replyID] == nil else {
                continue
            }
            rowsByReplyID[replyID] = row
        }
        var rows: [NativePlaybackCommentRowView] = []
        for reply in replies {
            let row: NativePlaybackCommentRowView
            if let shown = rowsByReplyID.removeValue(forKey: reply.id) {
                row = shown
            } else {
                row = takeSpareRow()
                addSubview(row)
            }
            row.configure(
                comment: reply,
                isReply: true,
                textRenderer: textRenderer,
                avatarLoader: avatarLoader,
                pictureLoader: pictureLoader,
                textScope: textScope,
                onTextLayoutChange: onTextLayoutChange,
                onOpenLink: onOpenLink,
                onOpenPictures: onOpenPictures,
                onOpenAuthorSpace: onOpenAuthorSpace,
                onViewDialog: offersDialog && reply.isReplyInDialog
                    ? { [weak self] in
                        self?.dialogOriginID = reply.id
                        self?.onShowDialog?(reply)
                    }
                    : nil,
                actions: rowActions
            )
            rows.append(row)
            if fadingReplyIDs.contains(reply.id) {
                NativePlaybackSidebarFade.fadeIn(row)
            }
        }
        retireRows(replyRows.filter { row in !rows.contains { $0 === row } })
        replyRows = rows
        orderRowSubviews()
        headerLabel.isHidden = !expanded || dialog != nil
        backButton.isHidden = dialog == nil
        collapseButton.isHidden = !expanded
        expandButton.isHidden = expanded
        let footer =
            expanded
            ? replyState.map {
                NativePlaybackCommentsItemMeasurement.replyFooterLayout(
                    for: $0,
                    replyCount: details.replyCount
                )
            }
            : nil
        // 按最终状态更新，仍然可操作的按钮保留现有焦点。
        pager.isHidden = footer?.pager == nil
        loadMoreButton.isHidden = footer?.loadMore == nil
        if case .failed(let error)? = footer?.kind {
            retryButton.isHidden = !error.isRetryable || footer?.status == nil
        } else {
            retryButton.isHidden = true
        }
        statusLabel.isHidden = true
        loadingSpinner.setSpinning(footer?.kind == .loading && footer?.status != nil)
        if let footer, let replyState {
            let pageCount = NativePlaybackCommentReplyPager.pageCount(
                for: replyState,
                replyCount: details.replyCount
            )
            let count = CommentPresentationFormatting.compactCount(
                replyState.totalCount > 0 ? replyState.totalCount : details.replyCount
            )
            let hasArrivedAtPage =
                replyState.pageNumber > 1 || replyState.totalCount > 0
                || replyState.isEnd || !replyState.replies.isEmpty || footer.kind == .emptyPage
            headerLabel.stringValue =
                pageCount > 1 && hasArrivedAtPage
                ? CommentsUIStrings.localized("第 \(replyState.pageNumber) 页 · 共 \(count) 条回复")
                : CommentsUIStrings.localized("共 \(count) 条回复")
            headerLabel.toolTip = headerLabel.stringValue

            if footer.status != nil, let text = statusText(for: footer.kind, state: replyState) {
                statusLabel.stringValue = text
                statusLabel.toolTip = text
                statusLabel.isHidden = false
            }
            if footer.pager != nil {
                pager.configure(
                    currentPage: replyState.pageNumber,
                    pageCount: pageCount,
                    onShowPage: { [weak self] in self?.onShowPage?($0) }
                )
            }
        } else {
            if expandButton.isHidden {
                expandButton.title = ""
                expandButton.setAccessibilityHelp(nil)
            } else {
                let count = CommentPresentationFormatting.compactCount(details.replyCount)
                expandButton.title = CommentsUIStrings.localized("共 \(count) 条回复")
                expandButton.setAccessibilityHelp(
                    CommentsUIStrings.localized("展开楼中楼，每页显示十条回复")
                )
            }
        }
        updateKeyboardFocus(
            previous: previousFocus,
            pageDirection: previousPageDirection,
            expanded: expanded,
            isInDialog: dialog != nil,
            opensFocusedDialog: !wasInDialog && opensFocusedDialog
        )
        if wasInDialog, dialog == nil { dialogOriginID = nil }
        needsLayout = true
        needsDisplay = true
    }

    private func statusText(
        for footer: NativePlaybackCommentRepliesFooter,
        state: PlaybackCommentReplyState
    ) -> String? {
        let page = state.requestedPageNumber ?? state.pageNumber
        switch footer {
        case .loading:
            return state.dialog == nil
                ? CommentsUIStrings.localized("正在加载第 \(page) 页…")
                : CommentsUIStrings.localized("回复加载中…")
        case .failed(let error):
            if state.dialog != nil {
                return error.isRetryable
                    ? CommentsUIStrings.localized("回复加载失败") : error.nonRetryableDescription
            }
            return error.isRetryable
                ? CommentsUIStrings.localized("第 \(page) 页加载失败")
                : CommentsUIStrings.localized("第 \(page) 页 · \(error.nonRetryableDescription)")
        case .emptyPage:
            return CommentsUIStrings.localized("这一页没有可显示的回复")
        case .emptyDialog:
            return CommentsUIStrings.localized("这串对话暂时没有可显示的回复")
        case .pager, .loadMoreDialog, .none:
            return nil
        }
    }

    private func updateKeyboardFocus(
        previous: NSView?,
        pageDirection: NativePlaybackCommentReplyPager.Direction?,
        expanded: Bool,
        isInDialog: Bool,
        opensFocusedDialog: Bool
    ) {
        guard let window, let previous else {
            suspendedPageDirection = nil
            return
        }
        if !expanded {
            suspendedPageDirection = nil
            if previous === collapseButton || previous === backButton || pageDirection != nil {
                window.makeFirstResponder(expandButton)
            }
        } else if isInDialog {
            suspendedPageDirection = nil
            if opensFocusedDialog { window.makeFirstResponder(backButton) }
        } else if previous === backButton {
            let origin = replyRows.first { $0.commentForLayout?.id == dialogOriginID }
            window.makeFirstResponder(origin?.dialogFocusControl ?? collapseButton)
        } else if previous === expandButton {
            window.makeFirstResponder(collapseButton)
        } else if pager.isHidden, let pageDirection {
            suspendedPageDirection = pageDirection
            window.makeFirstResponder(collapseButton)
        } else if previous !== collapseButton {
            suspendedPageDirection = nil
        } else if let suspendedPageDirection, !pager.isHidden {
            self.suspendedPageDirection = nil
            pager.focusArrow(in: suspendedPageDirection)
        }
    }

    override func layout() {
        super.layout()
        guard let thread,
            case .available(let details) = thread.root.payload
        else { return }
        let padding = NativePlaybackCommentsItemMeasurement.replyPanelPadding
        let width = max(60, bounds.width - padding * 2)
        var y = padding
        let expanded = replyState?.isExpanded == true
        if expanded {
            headerLabel.frame = NSRect(x: padding, y: y, width: max(1, width - 62), height: 20)
            backButton.frame = NSRect(
                x: padding,
                y: y - 2,
                width: min(max(1, width - 62), fittingWidth(of: backButton)),
                height: 24
            )
            collapseButton.frame = NSRect(
                x: max(padding, bounds.width - padding - 54),
                y: y - 2,
                width: 54,
                height: 24
            )
            y += NativePlaybackCommentsItemMeasurement.replyHeaderRowHeight
        }
        for row in replyRows {
            guard let reply = row.commentForLayout else { continue }
            let height = NativePlaybackCommentsItemMeasurement.comment(
                reply,
                width: width,
                isReply: true,
                textRenderer: textRenderer,
                textScope: textScope
            )
            row.frame = NSRect(x: padding, y: y, width: width, height: height)
            y += height + NativePlaybackCommentsItemMeasurement.replyRowSpacing
        }
        if !replyRows.isEmpty { y -= NativePlaybackCommentsItemMeasurement.replyRowSpacing }
        if expanded, let replyState {
            let footer = NativePlaybackCommentsItemMeasurement.replyFooterLayout(
                for: replyState,
                replyCount: details.replyCount
            )
            func footerFrame(_ range: Range<CGFloat>) -> NSRect {
                NSRect(
                    x: padding,
                    y: y + range.lowerBound,
                    width: width,
                    height: range.upperBound - range.lowerBound
                )
            }
            if let status = footer.status {
                layoutStatus(in: footerFrame(status))
            }
            if let pagerRange = footer.pager {
                pager.frame = footerFrame(pagerRange)
            }
            if let loadMore = footer.loadMore {
                var frame = footerFrame(loadMore)
                frame.size.width = min(width, fittingWidth(of: loadMoreButton))
                loadMoreButton.frame = frame
            }
        } else {
            if expandButton.isHidden {
                expandButton.frame = .zero
            } else {
                if !replyRows.isEmpty { y += 9 }
                expandButton.frame = NSRect(
                    x: padding,
                    y: y,
                    width: min(width, fittingWidth(of: expandButton)),
                    height: 24
                )
            }
        }
    }

    private func layoutStatus(in rect: NSRect) {
        var textRect = rect
        if !loadingSpinner.isHidden {
            var spinnerRect = rect
            spinnerRect.size.width = loadingSpinner.intrinsicContentSize.width
            loadingSpinner.frame = loadingSpinner.centeredFrame(in: spinnerRect)
            textRect.origin.x = loadingSpinner.frame.maxX + Self.statusAccessorySpacing
            textRect.size.width = max(1, rect.maxX - textRect.minX)
        } else if !retryButton.isHidden {
            let buttonWidth = min(rect.width, fittingWidth(of: retryButton))
            let buttonHeight = min(rect.height, Self.retryButtonHeight)
            retryButton.frame = NSRect(
                x: rect.maxX - buttonWidth,
                y: floor(rect.midY - buttonHeight / 2),
                width: buttonWidth,
                height: buttonHeight
            )
            textRect.size.width = max(
                1,
                retryButton.frame.minX - Self.statusAccessorySpacing - rect.minX
            )
        }
        statusLabel.preferredMaxLayoutWidth = textRect.width
        let fittedHeight = statusLabel.cell?.cellSize(forBounds: textRect).height ?? rect.height
        textRect.size.height = min(rect.height, ceil(fittedHeight))
        textRect.origin.y = floor(rect.midY - textRect.height / 2)
        statusLabel.frame = textRect
    }

    /// 按钮按当前标题的固有宽度（向上取整），标题与上次相同时沿用记下的值。
    private func fittingWidth(of button: NSButton) -> CGFloat {
        let id = ObjectIdentifier(button)
        if let memo = buttonWidths[id], memo.title == button.title { return memo.width }
        let width = ceil(button.fittingSize.width)
        buttonWidths[id] = (button.title, width)
        return width
    }

    func releaseOffscreenResources() {
        for row in replyRows { row.releaseOffscreenResources() }
    }

    func reset() {
        retireRows(replyRows)
        replyRows = []
        // 复用后的下一次配置按首次显示处理，不淡入。
        shownRootID = nil
        shownReplyIDs = []
        dialogOriginID = nil
        suspendedPageDirection = nil
        thread = nil
        replyState = nil
        textRenderer = nil
        textScope = nil
        onExpand = nil
        onCollapse = nil
        onShowPage = nil
        pager.reset()
        onRetry = nil
        onShowDialog = nil
        onLoadMoreDialog = nil
        onCloseDialog = nil
        headerLabel.stringValue = ""
        statusLabel.stringValue = ""
        headerLabel.toolTip = nil
        statusLabel.toolTip = nil
        loadingSpinner.setSpinning(false)
    }

    /// 同一楼原地重配时之前没显示过的回复；换了一楼或刚复用（`previousRootID` 为 nil）时为空，不淡入。
    ///
    /// 只看回复身份：表情、头像到达引起的重配不换回复，不会淡入；加载更多只淡入新接上的几条。
    nonisolated static func newlyShownReplyIDs(
        previousRootID: CommentID?,
        previousReplyIDs: Set<CommentID>,
        rootID: CommentID,
        replyIDs: [CommentID]
    ) -> Set<CommentID> {
        guard previousRootID == rootID else { return [] }
        return Set(replyIDs).subtracting(previousReplyIDs)
    }

    private func takeSpareRow() -> NativePlaybackCommentRowView {
        if let row = spareRows.popLast() { return row }
        let row = NativePlaybackCommentRowView()
        // 面板虽是 layer-backed，子视图的图层要到上屏绘制时才建；淡入要在加入时就挂上动画，所以行自己要图层。
        row.wantsLayer = true
        return row
    }

    /// 让退出显示的行释放资源并移出视图层级，留作备用直到 `spareRowLimit`；残留的淡入一并去掉，
    /// 否则复用时不该淡入的行也会从透明开始。
    private func retireRows(_ rows: [NativePlaybackCommentRowView]) {
        for row in rows {
            row.releaseOffscreenResources()
            row.reset()
            row.layer?.removeAllAnimations()
            row.removeFromSuperview()
            if spareRows.count < Self.spareRowLimit { spareRows.append(row) }
        }
    }

    /// 让回复行在子视图里的先后与回复顺序一致：读屏按子视图顺序朗读，沿用的行原本排在新加入的行之前。
    private func orderRowSubviews() {
        var previous: NativePlaybackCommentRowView?
        for row in replyRows {
            if let previous,
                let rowIndex = subviews.firstIndex(of: row),
                let previousIndex = subviews.firstIndex(of: previous),
                rowIndex < previousIndex
            {
                addSubview(row, positioned: .above, relativeTo: previous)
            }
            previous = row
        }
    }

    @objc private func expand() { onExpand?() }
    @objc private func collapse() { onCollapse?() }
    /// 看对话时重试的是对话的这一页，否则是楼中楼的这一页。
    @objc private func retry() {
        if replyState?.dialog != nil {
            onLoadMoreDialog?()
        } else {
            onRetry?()
        }
    }
    @objc private func loadMoreDialog() { onLoadMoreDialog?() }
    @objc private func closeDialog() { onCloseDialog?() }
}
