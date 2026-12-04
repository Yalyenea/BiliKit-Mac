import BiliApplication
import BiliLibraryFeature
import BiliModels
import BiliVideoCollectionUI
import BiliVideoDetailFeature
import Observation
import SwiftUI

/// 整页空间页：VideoDetail 的 `UploaderSpacePageView`（投稿与「投稿／动态」页签），动态页签是 Library 的
/// `DynamicSpaceListView`，两者的头部都是 VideoDetail 的 `UploaderSpacePageHeaderView`。
///
/// 两个 Feature 互不 import，所以在 App 拼：头部以 `AnyView` 交给 Library 的列表，列表以 `AnyView` 交给空间页。空间动态的
/// 列表归 `DynamicFeedSession.space`（窗口一份），这里在 UP 主变化时让它换人；关闭与账户变化时的清空由窗口外壳负责。
/// 独立成 View 结构体，在自己的 `body` 里读模型，换人只刷新这一页。
struct SpacePageDestinationView: View {
    let page: UploaderSpaceViewModel
    let imagePipeline: NativeVideoImagePipeline
    let videosGridHost: NativeVideoGridHostContext
    let dynamicsGridHost: NativeVideoGridHostContext
    let follow: VideoUploaderFollowContent?
    let onToggleFollow: @MainActor () -> Void
    let onUnfollow: @MainActor () -> Void
    let dynamicSession: DynamicFeedSession
    let accountState: AccountPresentationState
    let onSelectVideo: (String) -> Void
    let onOpenSpace: DynamicFeedView.OpenSpace
    let onOpenLink: DynamicFeedView.OpenLink
    let onOpenPictures: DynamicFeedView.OpenPictures
    let onOpenDetail: DynamicFeedView.OpenDetail
    let onSetLiked: DynamicFeedView.SetLiked
    let onPresentAuthentication: () -> Void

    var body: some View {
        UploaderSpacePageView(
            model: page,
            imagePipeline: imagePipeline,
            gridHost: videosGridHost,
            follow: follow,
            onToggleFollow: onToggleFollow,
            onUnfollow: onUnfollow,
            onSelect: onSelectVideo,
            dynamics: AnyView(
                DynamicSpaceListView(
                    session: dynamicSession,
                    accountState: accountState,
                    header: AnyView(
                        UploaderSpacePageHeaderView(
                            model: page,
                            imagePipeline: imagePipeline,
                            follow: follow,
                            onToggleFollow: onToggleFollow,
                            onUnfollow: onUnfollow
                        )
                    ),
                    headerHeight: UploaderSpacePageHeaderView.height,
                    gridHost: dynamicsGridHost,
                    onSelectVideo: onSelectVideo,
                    onOpenSpace: onOpenSpace,
                    onOpenLink: onOpenLink,
                    onOpenPictures: onOpenPictures,
                    onOpenDetail: onOpenDetail,
                    onSetLiked: onSetLiked,
                    onPresentAuthentication: onPresentAuthentication
                )
            )
        )
        .historyPageBackground()
        .onChange(of: page.owner?.id, initial: true) { _, memberID in
            if let memberID { dynamicSession.space.show(memberID: memberID) }
        }
    }
}

/// 整页空间的网格归属；同一个历史项原地换人时仍会更换归属。
struct SpacePageGridScope: Hashable {
    let entryID: UInt64?
    let memberID: Int64?

    @MainActor
    init(entryID: UInt64?, page: UploaderSpaceViewModel) {
        self.entryID = entryID
        memberID = page.owner?.id
    }
}

/// App 窗口拥有的三个空间网格位置；列表、分页和请求仍由投稿与动态模型持有。
///
/// 每个网格捕获自己的位置实例。换人、换历史项或换搜索词后，旧网格拆除时写回的偏移只会落在旧实例上。
@MainActor
final class SpacePageGridScroll {
    /// 窗口保活里的三个独立位置，普通投稿和搜索结果可以各自摘下再挂回。
    enum Lane: CaseIterable {
        case uploads
        case search
        case dynamics
    }

    fileprivate struct Identity: Hashable {
        let scope: SpacePageGridScope
        let keyword: String?
    }

    /// 一个挂载周期的滚动位置与回顶请求；网格通过绑定修改，换身份时由外部给它新实例。
    @MainActor
    @Observable
    fileprivate final class Position {
        let identity: Identity
        var offsetY: CGFloat = 0
        var reset = NativeVideoGridScrollResetState()

        init(identity: Identity) { self.identity = identity }
    }

    private var scope: SpacePageGridScope?
    private var positions: [Lane: Position] = [:]

    func host(
        scope: SpacePageGridScope,
        lane: Lane,
        keyword: String? = nil,
        imageLoader: any NativeVideoImageLoading,
        retainer: NativeVideoGridRetainer
    ) -> NativeVideoGridHostContext {
        if self.scope != scope {
            self.scope = scope
            positions.removeAll()
        }
        let identity = Identity(scope: scope, keyword: keyword)
        let current: Position
        if let saved = positions[lane], saved.identity == identity {
            current = saved
        } else {
            current = Position(identity: identity)
            positions[lane] = current
        }
        @Bindable var position = current
        return NativeVideoGridHostContext(
            scrollOffsetY: $position.offsetY,
            scrollReset: $position.reset,
            imageLoader: imageLoader,
            retention: NativeVideoGridRetention(
                retainer: retainer,
                key: lane,
                contentIdentity: identity
            )
        )
    }

    func resetUploads(scope: SpacePageGridScope) {
        guard self.scope == scope else { return }
        positions[.uploads]?.reset.request()
    }

    func clearSearch(scope: SpacePageGridScope, retainer: NativeVideoGridRetainer) {
        guard self.scope == scope else { return }
        positions[.search] = nil
        retainer.discard(key: Lane.search)
    }

    func clear(retainer: NativeVideoGridRetainer) {
        scope = nil
        positions.removeAll()
        for lane in Lane.allCases { retainer.discard(key: lane) }
    }
}
