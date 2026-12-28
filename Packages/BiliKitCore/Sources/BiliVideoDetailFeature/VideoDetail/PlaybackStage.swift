import SwiftUI

/// 番剧和直播共用的画面与信息栏布局，第三项简介只使用余量，播放器及其生命周期归调用方。
struct PlaybackStage: Layout {
    private static let regularInset: CGFloat = 24
    private static let compactInset: CGFloat = 12
    private static let compactWidth: CGFloat = 560
    private static let spacing: CGFloat = 13
    private static let synopsisSpacing: CGFloat = 24
    private static let idealSize = CGSize(width: 760, height: 560)

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions(by: Self.idealSize)
        return CGSize(
            width: size.width.isFinite ? size.width : Self.idealSize.width,
            height: size.height.isFinite ? size.height : Self.idealSize.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let player = subviews.first, let details = subviews.dropFirst().first else { return }
        let ratio = PlaybackPageLayout.playerAspectRatio
        let inset = bounds.width < Self.compactWidth ? Self.compactInset : Self.regularInset
        let availableHeight = max(0, bounds.height - 2 * inset - Self.spacing)
        let availableWidth = max(0, bounds.width - 2 * inset)
        var width = min(availableWidth, availableHeight * ratio)
        var detailsHeight = details.sizeThatFits(.init(width: width, height: nil)).height

        // 缩短画面时信息栏可能换行；用同一个提议宽度重新量高，让片名和操作始终对齐画面。
        while width > 0 && width / ratio + detailsHeight > availableHeight {
            let fittedWidth = min(width, max(0, availableHeight - detailsHeight) * ratio)
            guard width - fittedWidth > 0.5 else { break }
            width = fittedWidth
            detailsHeight = details.sizeThatFits(.init(width: width, height: nil)).height
        }

        let playerHeight = width / ratio
        // 有简介时给正文保留余量；只有画面和信息栏时整组居中，收起右栏后也保持对齐。
        let freeHeight = max(0, availableHeight - playerHeight - detailsHeight)
        let top = bounds.minY + inset + (subviews.count == 2 ? freeHeight / 2 : 0)
        let leading = bounds.midX - width / 2
        player.place(
            at: CGPoint(x: leading, y: top),
            anchor: .topLeading,
            proposal: .init(width: width, height: playerHeight)
        )
        details.place(
            at: CGPoint(x: leading, y: top + playerHeight + Self.spacing),
            anchor: .topLeading,
            proposal: .init(width: width, height: detailsHeight)
        )
        if let synopsis = subviews.dropFirst(2).first {
            let synopsisTop =
                top + playerHeight + Self.spacing + detailsHeight + Self.synopsisSpacing
            synopsis.place(
                at: CGPoint(x: leading, y: synopsisTop),
                anchor: .topLeading,
                proposal: .init(width: width, height: max(0, bounds.maxY - inset - synopsisTop))
            )
        }
    }
}
