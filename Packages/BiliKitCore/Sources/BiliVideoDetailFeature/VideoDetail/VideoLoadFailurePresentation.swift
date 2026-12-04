import BiliApplication
import BiliUI
import Foundation

/// 播放页失败的唯一措辞与重试判断：主区失败视图（`VideoPlaybackView`）与 App 的播放侧栏都只读这里。
/// 内容失败交给 BiliUI 的 `ContentFailureText`，播放准备失败用本 Feature 自己的文案。
extension VideoLoadFailure {
    public var isRetryable: Bool {
        switch self {
        case .content(let error):
            error.isRetryable
        case .program:
            false
        case .playback:
            true
        }
    }

    public var title: String {
        switch self {
        case .content(let error):
            error.videoDetailFailureText.title
        case .program:
            VideoDetailFeatureStrings.localized("无法播放此剧集")
        case .playback:
            VideoDetailFeatureStrings.localized("无法准备播放")
        }
    }

    public var message: String {
        switch self {
        case .content(let error):
            error.videoDetailFailureText.message
        case .program(let reason):
            switch reason {
            case .membershipRequired:
                VideoDetailFeatureStrings.localized("此剧集需要大会员观看。")
            case .paymentRequired:
                VideoDetailFeatureStrings.localized("此剧集需要单独购买。")
            case .accessRestricted:
                VideoDetailFeatureStrings.localized("当前账号无法观看此剧集。")
            case .regionRestricted:
                VideoDetailFeatureStrings.localized("此剧集在当前地区不可播放。")
            case .drmUnsupported:
                VideoDetailFeatureStrings.localized("此剧集的受保护媒体需要在哔哩哔哩观看。")
            case .previewUnavailable:
                VideoDetailFeatureStrings.localized("此剧集的试看片段暂不可播放。")
            }
        case .playback:
            VideoDetailFeatureStrings.localized("当前媒体轨道或网络响应无法交给系统播放器。")
        }
    }
}

extension ContentApplicationError {
    /// 播放页不跟踪账户复核进度；没有专属标题的失败统称“无法加载内容”。
    fileprivate var videoDetailFailureText: ContentFailureText {
        ContentFailureText(
            error: self,
            fallbackTitle: VideoDetailFeatureStrings.localized("无法加载内容")
        )
    }
}
