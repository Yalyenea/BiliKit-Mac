import SwiftUI

/// 原地刷新时盖在内容顶部的状态胶囊：刷新中显示转圈，失败时给出原因和调用方允许的重试操作。
///
/// 首页推荐、热门、搜索、观看历史、稍后再看、收藏夹与关注页共用，外观见 `statusCapsuleChrome()`，出现与消失按
/// `LoadingStateTransition` 淡入淡出。
/// 失败原因出现时通告给读屏：刷新在后台完成，读屏焦点停在网格里，不会经过顶部胶囊。刷新中的转圈不通告，
/// 结果很快就到，每次刷新都报会盖过结果本身。
package struct RefreshStatusCapsule: View {
    private typealias Geometry = StatusCapsuleGeometry

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    private let isRefreshing: Bool
    private let refreshingLabel: String
    private let errorMessage: String?
    private let retry: (() -> Void)?

    package init(
        isRefreshing: Bool,
        refreshingLabel: String,
        errorMessage: String?,
        retry: (() -> Void)? = nil
    ) {
        self.isRefreshing = isRefreshing
        self.refreshingLabel = refreshingLabel
        self.errorMessage = errorMessage
        self.retry = retry
    }

    package var body: some View {
        ZStack {
            if isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .statusCapsuleChrome()
                    .accessibilityLabel(refreshingLabel)
                    .revealsAfterLoadingDelay()
                    .transition(.opacity)
            } else if let errorMessage {
                HStack(spacing: Geometry.spacing) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(BiliUIStrings.localized("刷新失败", locale: locale))
                            .fontWeight(.semibold)
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                            .lineLimit(Geometry.messageLineLimit)
                    }
                    if let retry {
                        Button(BiliUIStrings.localized("重试", locale: locale), action: retry)
                            .controlSize(.small)
                            .fixedSize()
                    }
                }
                .statusCapsuleChrome()
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Geometry.horizontalInset)
        .padding(.top, Geometry.contentPadding)
        .animation(LoadingStateTransition.animation(reduceMotion: reduceMotion), value: phase)
        .accessibilityAnnouncement(announcement, trigger: announcement)
    }

    /// 只有失败原因要通告；刷新中为 nil，所以重试后再次失败时同一句话也会再报一次。
    package var announcement: String? {
        isRefreshing ? nil : errorMessage
    }

    private var phase: LoadingVisualPhase {
        if isRefreshing { return .loading }
        return errorMessage == nil ? .idle : .failure
    }
}
