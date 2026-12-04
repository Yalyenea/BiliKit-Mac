import Foundation

extension CardGridGeometry {
    /// 视频卡片网格：BiliVideoCollectionUI 的原生网格（`NativeVideoGridView`）与 BiliUI 的加载骨架共用这一个实例。
    ///
    /// 至少 2 列：16:9 封面单列时在常见窗口宽度下过大。调大 `minimumCardWidth` 或调小最大列数，宽窗口里每屏的卡片
    /// 更少；调小则卡片变窄，两行标题放下的字更少。
    package static let video = CardGridGeometry(
        contentPadding: 24,
        horizontalSpacing: 20,
        verticalSpacing: 28,
        minimumCardWidth: 240,
        minimumColumnCount: 2,
        maximumColumnCount: 5,
        height: VideoCardGeometry.height(forWidth:)
    )
}

/// 单张卡片的 16:9 封面与文字区；纵向偏移都从封面底边算起。
public enum VideoCardGeometry {
    public static let coverAspectWidth: CGFloat = 16
    public static let coverAspectHeight: CGFloat = 9
    public static let coverCornerRadius: CGFloat = 10
    public static let textTopSpacing: CGFloat = 8
    public static let avatarSize: CGFloat = 28
    public static let avatarTextSpacing: CGFloat = 8
    public static let titleHeight: CGFloat = 40
    private static let titleFooterSpacing: CGFloat = 2
    public static let footerTopOffset = textTopSpacing + titleHeight + titleFooterSpacing
    public static let footerHeight: CGFloat = 17
    public static let textAreaHeight = footerTopOffset + footerHeight

    public static func coverHeight(forWidth width: CGFloat) -> CGFloat {
        floor(width * coverAspectHeight / coverAspectWidth)
    }

    public static func height(forWidth width: CGFloat) -> CGFloat {
        coverHeight(forWidth: width) + textAreaHeight
    }

    public static func textLeadingInset(showsAvatar: Bool) -> CGFloat {
        showsAvatar ? avatarSize + avatarTextSpacing : 0
    }
}
