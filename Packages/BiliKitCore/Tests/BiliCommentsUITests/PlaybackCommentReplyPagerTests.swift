import AppKit
import BiliApplication
import Testing

@testable import BiliCommentsUI

/// 楼中楼的页码按已知回复总数推算，页码很长时也能从窄侧栏去前后页。
@Suite
@MainActor
struct PlaybackCommentReplyPagerTests {
    @Test(arguments: [
        (25, 1, false, 0, 3),
        (0, 1, false, 25, 3),
        (25, 3, true, 0, 3),
        (25, 3, false, 0, 4),
        (10, 2, true, 0, 2)
    ])
    func pageCountFollowsTotalsAndTheKnownEnd(
        totalCount: Int,
        pageNumber: Int,
        isEnd: Bool,
        replyCount: Int,
        expected: Int
    ) {
        var state = PlaybackCommentReplyState()
        state.totalCount = totalCount
        state.pageNumber = pageNumber
        state.isEnd = isEnd
        #expect(
            NativePlaybackCommentReplyPager.pageCount(for: state, replyCount: replyCount)
                == expected
        )
    }

    @Test
    func narrowPagerKeepsBothNavigationArrowsReachable() {
        // 播放侧栏最窄时扣除内容边距与楼中楼缩进，页码条约有 308pt。
        let pager = NativePlaybackCommentReplyPager(
            frame: NSRect(x: 0, y: 0, width: 308, height: 26)
        )
        let currentPage = 12_345
        var requestedPages: [Int] = []
        pager.configure(currentPage: currentPage, pageCount: 23_456) {
            requestedPages.append($0)
        }
        let arrows = pager.subviews.compactMap { view -> NSButton? in
            guard let button = view as? NSButton, button.imagePosition == .imageOnly else {
                return nil
            }
            return button
        }

        for width: CGFloat in [600, 308, 600] {
            pager.setFrameSize(NSSize(width: width, height: pager.bounds.height))
            pager.needsLayout = true
            pager.layoutSubtreeIfNeeded()
            requestedPages.removeAll()
            // 宽窄切换后原来的箭头仍可聚焦和点击，目标页不随布局变化。
            for button in arrows
            where button.superview === pager && button.isEnabled && !button.isHidden
                && !button.frame.isEmpty && pager.bounds.contains(button.frame)
            {
                button.performClick(nil)
            }
            #expect(requestedPages.sorted() == [currentPage - 1, currentPage + 1])
        }
    }

    @Test
    func turningThePageKeepsKeyboardFocusOnTheForwardArrow() throws {
        let pager = NativePlaybackCommentReplyPager(
            frame: NSRect(x: 0, y: 0, width: 308, height: 26)
        )
        let window = NSWindow(
            contentRect: pager.bounds,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = pager
        defer { window.contentView = NSView() }
        var requestedPage: Int?
        let currentPage = 12_345
        pager.configure(currentPage: currentPage, pageCount: 23_456) { requestedPage = $0 }
        pager.layoutSubtreeIfNeeded()

        let forward = try #require(
            pager.subviews.compactMap { $0 as? NSButton }
                .filter { $0.imagePosition == .imageOnly && $0.isEnabled }.first { button in
                    button.performClick(nil)
                    return requestedPage == currentPage + 1
                }
        )
        try #require(window.makeFirstResponder(forward))
        try #require(window.firstResponder === forward)

        pager.configure(currentPage: currentPage + 1, pageCount: 23_456) { requestedPage = $0 }
        pager.layoutSubtreeIfNeeded()

        #expect(window.firstResponder === forward && forward.superview === pager)
        let focused = window.firstResponder as? NSButton
        focused?.performClick(nil)
        #expect(requestedPage == currentPage + 2)
    }
}
