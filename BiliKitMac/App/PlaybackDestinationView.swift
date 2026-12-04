import BiliVideoDetailFeature
import SwiftUI

/// 播放历史页的 App 接线，转交窗口模型、播放器宿主与导航动作；内容与播放器生命周期分别归 Feature 和窗口组装。
struct PlaybackDestinationView: View {
    let model: VideoViewModel
    let danmakuModel: DanmakuControlsViewModel
    let chapterModel: VideoChapterModel
    let onlineViewerModel: VideoOnlineViewerModel
    let danmakuComposer: DanmakuComposerModel
    let engagementModel: VideoEngagementModel
    let playerContent: AnyView
    let imagePipeline: NativeVideoImagePipeline
    let onRetry: () -> Void
    let onSelectRelatedVideo: (String, Int64?) -> Void
    let onSelectPlayback: (String, Int64?) -> Void
    /// 在本视图的 body 里读，让「刚才看过」的变化只刷新播放页（见 ARCHITECTURE「播放页」对 detail 观察的要求）。
    let recentlyWatched: () -> [RecentlyWatchedVideo]
    let onSelectIntent: (PlaybackSelectionIntent) -> Void
    let onSeek: @MainActor (String, Int) -> Void

    var body: some View {
        VideoPlaybackView(
            model: model,
            danmakuModel: danmakuModel,
            chapterModel: chapterModel,
            onlineViewerModel: onlineViewerModel,
            danmakuComposer: danmakuComposer,
            engagementModel: engagementModel,
            onRetry: onRetry,
            onSelectRelatedVideo: onSelectRelatedVideo,
            onSelectPlayback: onSelectPlayback,
            recentlyWatched: recentlyWatched(),
            onSelectIntent: onSelectIntent,
            relatedImageLoader: imagePipeline,
            onSeek: onSeek
        ) {
            playerContent
        }
        .historyPageBackground()
        .navigationTitle("播放")
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
    }
}
