import BiliApplication
import BiliCommentsUI
import BiliUI
import BiliVideoDetailFeature
import CoreGraphics
import Foundation

/// 图片管线按窗口和系统封面分别限制缓存的张数与字节，不负责淘汰顺序。
struct NativeVideoImageCacheLimits: Sendable, Equatable {
    /// 解码预算覆盖常用窗口的可见卡片和相邻几行，单项仍容纳阅读栏的长图。
    ///
    /// 调大延长离屏图片的驻留，调小会在快速折返时重复解码。见 SECURITY-MODEL §4。
    static let window = NativeVideoImageCacheLimits(
        countLimit: 160,
        costLimit: 32 * 1_024 * 1_024,
        maximumEntryCost: 16 * 1_024 * 1_024,
        keepsThumbnails: true
    )

    /// 只留小封面与头像的编码数据，常见几十 KiB 一张，按数百张和总字节双重限制。
    ///
    /// 调大可减少长列表折返时的请求，也会增加内存占用。大图不挤占这部分预算。
    static let thumbnails = CostBoundedLRUCacheLimits(
        maximumItemCost: 256 * 1_024,
        maximumTotalCost: 8 * 1_024 * 1_024,
        maximumCount: 512
    )

    /// Now Playing 只需当前和前后几张封面，2 MiB 的单项上限可放下完整解码的封面。
    static let nowPlayingArtwork = NativeVideoImageCacheLimits(
        countLimit: 4,
        costLimit: 8 * 1_024 * 1_024
    )

    let countLimit: Int
    let costLimit: Int
    let maximumEntryCost: Int
    let keepsThumbnails: Bool

    init(
        countLimit: Int,
        costLimit: Int,
        maximumEntryCost: Int? = nil,
        keepsThumbnails: Bool = false
    ) {
        self.countLimit = countLimit
        self.costLimit = costLimit
        // 默认一张最多占四分之一，避免单幅原图逐出其他图片。
        self.maximumEntryCost = maximumEntryCost ?? costLimit / 4
        self.keepsThumbnails = keepsThumbnails
    }
}

/// 窗口图片优先命中解码结果，淘汰后可从内存中的缩略图重新解码。
///
/// 两层共用图片管线的 Mutex，不读写磁盘。编码数据不能直接交给界面，管线须在锁外按同一用途的限制解码。
final class NativeVideoImageCache {
    private struct Decoded {
        let image: CGImage
        let animation: NativeAnimatedImage?
    }

    private let decoded: CostBoundedLRUCache<NativeVideoImageKey, Decoded>
    private let thumbnails: CostBoundedLRUCache<NativeVideoImageKey, Data>?

    init(limits: NativeVideoImageCacheLimits) {
        decoded = CostBoundedLRUCache(
            limits: .init(
                maximumItemCost: limits.maximumEntryCost,
                maximumTotalCost: limits.costLimit,
                maximumCount: limits.countLimit
            )
        )
        thumbnails =
            limits.keepsThumbnails
            ? CostBoundedLRUCache(limits: NativeVideoImageCacheLimits.thumbnails) : nil
    }

    var count: Int { decoded.count }
    var totalCost: Int { decoded.totalCost + (thumbnails?.totalCost ?? 0) }

    func image(for key: NativeVideoImageKey) -> CGImage? {
        decoded.value(for: key)?.image
    }

    func animation(for key: NativeVideoImageKey) -> NativeAnimatedImage? {
        decoded.value(for: key)?.animation
    }

    func thumbnail(for key: NativeVideoImageKey) -> Data? {
        thumbnails?.value(for: key)
    }

    /// 仅在响应通过校验、首帧成功解码后调用，动图数据只与其解码首帧共存。
    func insert(
        _ image: CGImage,
        animation: NativeAnimatedImage?,
        for key: NativeVideoImageKey,
        source: Data? = nil
    ) {
        let cost = image.bytesPerRow * image.height + (animation?.data.count ?? 0)
        decoded.insert(Decoded(image: image, animation: animation), cost: cost, for: key)
        // 只保留不带查询的卡片缩略图，排除签名链接、评论原图和文章图片，见 SECURITY-MODEL §4、§6。
        if let thumbnails, let source, source.count < cost,
            key.variant == .cover || key.variant == .avatar,
            BiliImageThumbnail.isCardThumbnail(key.url)
        {
            thumbnails.insert(source, cost: source.count, for: key)
        }
    }

    func removeAll() {
        decoded.removeAll()
        thumbnails?.removeAll()
    }
}
