import BiliVideoDetailFeature

/// 协调器驱动播放的入口，由 `WindowComposition` 构造；协调器不拥有播放器。
struct AppPlaybackSession {
    /// 开始或替换活视频。
    let start: (PlaybackSelectionIntent) -> Void
    /// 停止播放器与弹幕。
    let stop: () -> Void
    /// 暂停，让画面停在当前帧随旧页离开；还没有呈现中的画面（仍在加载）时不暂停并返回 false：这时没有画面可留，
    /// 暂停也拦不住随后加载完成的自动起播。
    let pauseKeepingPicture: () -> Bool
    /// 活视频此刻是否在播放（含等待缓冲）；被盖住时据此记下“是不是盖住暂停的”。
    let isPlaying: () -> Bool
    /// 继续播放活视频；回到被盖住、由盖住暂停的视频时调用。
    let resume: () -> Void
    /// 呈现中视频此刻的秒数；没有呈现中的视频时为 nil。
    ///
    /// 被盖住暂停时记下，回来时据此判断用户被盖住期间动过没有。
    let presentedPosition: () -> Double?
    /// 活视频此刻的分 P 与秒数，写成重建用的选择意图；没有呈现中的视频时为 nil。
    let resumePoint: () -> PlaybackSelectionIntent?
    /// 把呈现中的视频写成「刚才看过」的一项（标题、封面等取自视频模型）；呈现的已不是这个 BVID 时为 nil。
    let recentlyWatchedEntry: (PlaybackSelectionIntent) -> RecentlyWatchedVideo?
    /// 画中画是否进行中；被盖住时画中画里的视频继续播放，不暂停。
    let isPictureInPictureActive: () -> Bool
}
