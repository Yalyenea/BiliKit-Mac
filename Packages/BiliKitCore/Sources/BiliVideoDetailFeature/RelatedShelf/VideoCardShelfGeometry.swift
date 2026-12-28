import BiliUI
import SwiftUI

/// 播放横排的尺寸与滚动换算；AppKit 横排与 SwiftUI 骨架从同一份值取用。
struct VideoCardShelfGeometry: Equatable {
    static let regular = Self(
        cardWidth: 224,
        spacing: 16,
        contentInset: CardGridGeometry.video.contentPadding,
        bottomInset: 22,
        headerSpacing: 12
    )
    /// 矮窗用窄卡片和较小间距，保留两行标题并把高度让给视频。
    static let compact = Self(
        cardWidth: 156,
        spacing: 12,
        contentInset: 16,
        bottomInset: 12,
        headerSpacing: 6
    )

    /// 两种高度共用一行控件，键盘和鼠标操作范围不随窗口高度变化。
    static let headerHeight: CGFloat = 28

    let cardWidth: CGFloat
    let spacing: CGFloat
    let contentInset: CGFloat
    let bottomInset: CGFloat
    let headerSpacing: CGFloat

    var cardHeight: CGFloat { VideoCardGeometry.height(forWidth: cardWidth) }
    var viewportHeight: CGFloat { cardHeight + bottomInset }
    var stride: CGFloat { cardWidth + spacing }

    /// 一次翻页跨过的卡片数。
    ///
    /// 两侧内容边距之间能完整放下的卡片（向下取整），至少 1 张。只算完整卡片，翻页后上一页最后露出的
    /// 半张成为新一页的首张；与 `placeholderCount` 语义不同。
    func pageCapacity(viewportWidth: CGFloat) -> Int {
        let availableWidth = max(cardWidth, viewportWidth - contentInset * 2)
        return max(1, Int(floor((availableWidth + spacing) / stride)))
    }

    /// 加载骨架铺满可见宽度所需的占位卡片数。
    ///
    /// 首卡起点在前缘内容边距处，按“到右缘为止排得下几张”向上取整，被右缘截断的半张也画，至少 1 张。
    /// 与 `pageCapacity` 不同，它不扣尾部边距、也不只算完整卡片；右缘只露出卡片间距时多画的一张在视野外，
    /// 由骨架裁掉。宽度不是有限值时按 1 张处理，下一次布局拿到真实宽度后再铺满。
    func placeholderCount(viewportWidth: CGFloat) -> Int {
        guard viewportWidth.isFinite else { return 1 }
        let visibleWidth = viewportWidth - contentInset + spacing
        return max(1, Int(ceil(visibleWidth / stride)))
    }

    func documentWidth(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        return contentInset * 2
            + CGFloat(itemCount) * cardWidth
            + CGFloat(itemCount - 1) * spacing
    }

    func offset(for index: Int) -> CGFloat {
        CGFloat(max(0, index)) * stride
    }

    /// 锚点卡片前面露出的上一张卡片宽度比例：露出一部分让人知道左边还有，又把位置留给后面几集。
    static let anchorLeadingPeekFraction: CGFloat = 0.3

    /// 让第 `index` 张卡片靠前缘、前面露出上一张一部分的逻辑偏移。
    func anchorOffset(for index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        return offset(for: index) - cardWidth * Self.anchorLeadingPeekFraction
    }

    func nearestIndex(offset: CGFloat, itemCount: Int) -> Int {
        guard itemCount > 0 else { return 0 }
        return min(itemCount - 1, max(0, Int(round(max(0, offset) / stride))))
    }
}

extension EnvironmentValues {
    /// 由播放主区按可用空间写入，横排各分页不得自行挑选尺寸。
    @Entry var videoCardShelfGeometry = VideoCardShelfGeometry.regular
}

extension View {
    /// 对齐播放主区、横排标题和节目选集的安全区边距。
    func playbackShelfMargins() -> some View {
        modifier(PlaybackShelfMargins())
    }
}

/// 横排标题与节目选集随播放布局采用同一组边距。
private struct PlaybackShelfMargins: ViewModifier {
    @Environment(\.videoCardShelfGeometry) private var geometry

    func body(content: Content) -> some View {
        content.padding(.horizontal, geometry.contentInset)
    }
}
