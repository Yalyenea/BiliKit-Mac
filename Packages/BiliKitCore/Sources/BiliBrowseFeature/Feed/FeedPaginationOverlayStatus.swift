import BiliApplication
import BiliUI
import BiliVideoCollectionUI
import Foundation
import SwiftUI

extension FeedPaginationPresentation {
    /// 浏览页的页脚提示从回顶按钮左侧取可用宽度，让两个动作都可以点到。
    @MainActor
    func overlay(
        loadingMoreLabel: String,
        locale: Locale,
        retry: @escaping () -> Void
    ) -> some View {
        PaginationStatusOverlay(
            overlayStatus(loadingMoreLabel: loadingMoreLabel, locale: locale, retry: retry)
        )
        // 胶囊自带的横向边距已覆盖按钮的边距；两边留等宽，让提示仍位于窗口正中。
        .padding(.horizontal, NativeScrollToTopButton.Geometry.buttonSize)
    }

    /// 推荐、热门与搜索底部分页胶囊的状态：加载中优先，其次是加载更多失败；失败可重试才给重试。
    func overlayStatus(
        loadingMoreLabel: String,
        locale: Locale,
        retry: @escaping () -> Void
    ) -> PaginationStatusOverlay.Status {
        if isLoadingMore {
            return .loadingMore(label: loadingMoreLabel)
        }
        if let loadMoreError {
            return .failed(
                message: ContentFailureText.message(for: loadMoreError, locale: locale),
                retry: loadMoreError.isRetryable ? retry : nil
            )
        }
        return .idle
    }
}

extension FeedPresentation {
    /// 以当前已提交的请求重试；原有列表由模型在刷新期间保留。
    @MainActor
    func refreshFeedback(
        label: String,
        locale: Locale,
        isAwaitingRevalidation: Bool,
        retry: @escaping () -> Void
    ) -> RefreshStatusCapsule {
        RefreshStatusCapsule(
            isRefreshing: isRefreshing,
            refreshingLabel: label,
            errorMessage: refreshError.map { ContentFailureText.message(for: $0, locale: locale) },
            retry: refreshError?.isRetryable == true && !isAwaitingRevalidation ? retry : nil
        )
    }
}
