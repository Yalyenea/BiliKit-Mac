import AppKit
import BiliUI

/// 网格只记上一次视口及位移，系统发起的准备与滚动后的主动刷新共用同一范围。
///
/// 逐行阅读时避免频繁重排，快速滚动时把更多余量分给前方，身后仍留一部分供折返。
struct NativeGridPreparation {
    /// 首次挂载与滚动后方各留半屏，兼顾首批请求数量和反向时的图片准备。
    private static let margin: CGFloat = 0.5
    /// 一次位移超过十二分之一屏，半屏余量只够再滚六次，须提早给图片下载和解码留时间。
    private static let rapidStep: CGFloat = 1.0 / 12
    /// 快滚每消耗三分之一屏就补充前方卡片，普通滚动等半屏余量用完再补。
    private static let rapidRefreshStep: CGFloat = 1.0 / 3

    private var previous: NSRect?
    private var displacement: CGFloat = 0
    private var isRapid: Bool { abs(displacement) > Self.rapidStep }

    /// 系统和滚动通知可连续传入同一个视口，重复的更新保持前一次方向，换尺寸重新判断。
    mutating func observe(_ visible: NSRect) {
        guard !visible.isEmpty else { return }
        defer { previous = visible }
        guard let previous, previous.size == visible.size else {
            displacement = 0
            return
        }
        let delta = visible.minY - previous.minY
        if delta != 0 { displacement = delta / visible.height }
    }

    func target(visible: NSRect, bounds: NSRect) -> NSRect {
        area(visible: visible, margin: Self.margin).intersection(bounds)
    }

    private func area(visible: NSRect, margin: CGFloat) -> NSRect {
        let margin = visible.height * margin
        var result = visible.insetBy(dx: 0, dy: -margin)
        if displacement != 0 {
            // 快滚时前方的总提前量与近尾翻页一致，普通滚动只在前方多准备半屏。
            let extra =
                visible.height
                * (isRapid ? CardGridGeometry.nearEndViewportMultiple - Self.margin : Self.margin)
            if displacement < 0 { result.origin.y -= extra }
            result.size.height += extra
        }
        return result
    }

    func needsRefresh(prepared: NSRect, visible: NSRect, bounds: NSRect) -> Bool {
        // 先算应保留的余量，再裁到内容边界。否则快到最后一行时会误把实际还没准备的区域扣掉。
        let required = area(
            visible: visible,
            margin: isRapid ? Self.margin - Self.rapidRefreshStep : 0
        )
        .intersection(bounds)
        guard !required.isEmpty else { return false }
        return prepared.isEmpty || prepared.minY > required.minY || prepared.maxY < required.maxY
    }
}

/// 原生网格在 `CardGridGeometry` 之上的部分：组合布局的一节与近尾判断按实例的参数算，近尾倍数是所有
/// 卡片种类共用的网格策略。
extension CardGridGeometry {
    /// 视野底边离内容底部不足这么多个视野高度时请求下一页，下一页的卡片与封面在滚到之前就绪。
    ///
    /// 调大会更早翻页、多加载用户未必看到的页；调小则快速滚动时可能先到底再等下一页。
    static let nearEndViewportMultiple: CGFloat = 1.5

    /// 视野底边是否接近内容底部。
    ///
    /// `extraHeight` 是首行之上与末行之下额外让出的高度（顶部附加视图与底部悬浮控件），
    /// 与 `layoutSection` 的上下边距同源。
    func isNearEnd(
        itemCount: Int,
        width: CGFloat,
        visibleMaximumY: CGFloat,
        viewportHeight: CGFloat,
        extraHeight: CGFloat
    ) -> Bool {
        guard
            itemCount > 0,
            isRenderableViewport(width: width),
            visibleMaximumY.isFinite,
            viewportHeight.isFinite,
            viewportHeight > 0
        else { return false }
        let remaining =
            contentHeight(for: width, itemCount: itemCount, bottomInset: extraHeight)
            - visibleMaximumY
        return remaining < viewportHeight * Self.nearEndViewportMultiple
    }

    /// 网格组合布局的唯一一节：卡片尺寸取 `itemSize(for:)`，与骨架、`contentHeight` 同源。
    ///
    /// `width` 是 section provider 拿到的容器宽度。每行都排满 `columnCount(for:)` 张：卡片宽度向下取整后余下的
    /// 不足一列宽，再放一张至少要多出一个卡片宽加间距，所以组只装得下这么多张；余量经 `.flexible` 间距平均摊进
    /// 列间，首尾贴齐左右边距，不满的末行各张仍在本列的位置。`bottomInset` 加在底边距上、`topInset`（顶部附加视图的
    /// 高度）加在顶边距上，两者之和与 `isNearEnd` 的 `extraHeight` 同源。
    @MainActor
    func layoutSection(
        forWidth width: CGFloat,
        bottomInset: CGFloat,
        topInset: CGFloat
    ) -> NSCollectionLayoutSection {
        let size = itemSize(for: width)
        let item = NSCollectionLayoutItem(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .absolute(size.width),
                heightDimension: .absolute(size.height)
            )
        )
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .absolute(size.height)
            ),
            subitems: [item]
        )
        group.interItemSpacing = NSCollectionLayoutSpacing.flexible(horizontalSpacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = verticalSpacing
        section.contentInsets = NSDirectionalEdgeInsets(
            top: Self.topContentPadding + topInset,
            leading: contentPadding,
            bottom: contentPadding + bottomInset,
            trailing: contentPadding
        )
        return section
    }
}
