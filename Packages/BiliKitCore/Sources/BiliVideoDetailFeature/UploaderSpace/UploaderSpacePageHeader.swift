import AppKit
import BiliCommentsUI
import BiliModels
import BiliVideoCollectionUI
import SwiftUI

/// 整页空间页头部的尺寸；头部高度是网格顶部附加视图的高度，与宽度无关。
enum UploaderSpacePageGeometry {
    static let avatarSize: CGFloat = 72
    static let compactAvatarSize: CGFloat = 52
    static let horizontalPadding: CGFloat = 24
    static let compactHorizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 18
    static let avatarTextSpacing: CGFloat = 16
    static let compactAvatarTextSpacing: CGFloat = 10
    static let lineSpacing: CGFloat = 4
    static let followButtonMinimumWidth: CGFloat = 64
    /// 窗口变窄时缩小头像和间距，让两行昵称与完整的关注按钮都能留在同一行头部。
    static let compactWidth: CGFloat = 500
    /// 宽窄两种排法的头部占位一致，切换投稿／动态或调整窗口宽度时下方网格不会跳动。
    static let headerHeight = avatarSize + verticalPadding * 2
}

/// 整页空间页的头部：头像、昵称、粉丝与投稿数、签名和关注按钮；关注状态与写入归调用方。
///
/// 放在网格内容顶部的附加视图里随卡片滚动，所以是嵌套的 `NSHostingView` 的根，拿不到外层 SwiftUI 环境：需要的都由
/// 参数给出。昵称最多两行，统计和签名各一行，高度固定为 `UploaderSpacePageGeometry.headerHeight`。
struct UploaderSpacePageHeader: View {
    let content: VideoUploaderHeaderContent
    let imagePipeline: any VideoDetailImageLoading
    let onToggleFollow: @MainActor () -> Void
    /// 已关注时点按交出按钮背后的视图，由调用方在它下方弹出「已关注」菜单；nil 时点按照旧切换关注。
    ///
    /// 有菜单而按钮背后的视图已经不在（还没挂上或已拆下）时点按什么也不做：退回切换会把“打开菜单”变成直接取消关注。
    let showFollowingMenu: ((NSView) -> Void)?
    /// 按钮背后的 AppKit 视图，菜单弹在它下方；改它不触发重新渲染。
    @State private var menuAnchor = FollowMenuAnchor()

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < UploaderSpacePageGeometry.compactWidth
            let avatarSize =
                compact
                ? UploaderSpacePageGeometry.compactAvatarSize : UploaderSpacePageGeometry.avatarSize
            HStack(
                spacing: compact
                    ? UploaderSpacePageGeometry.compactAvatarTextSpacing
                    : UploaderSpacePageGeometry.avatarTextSpacing
            ) {
                UploaderSpacePageAvatar(
                    url: content.avatarURL,
                    purpose: content.avatarPurpose,
                    imagePipeline: imagePipeline
                )
                .frame(width: avatarSize, height: avatarSize)

                identity(compact: compact)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let follow = content.follow {
                    followButton(follow, compact: compact)
                }
            }
            .padding(
                .horizontal,
                compact
                    ? UploaderSpacePageGeometry.compactHorizontalPadding
                    : UploaderSpacePageGeometry.horizontalPadding
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: UploaderSpacePageGeometry.headerHeight)
    }

    private func identity(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: UploaderSpacePageGeometry.lineSpacing) {
            Text(content.name)
                .font((compact ? Font.title3 : .title2).weight(.semibold))
                .foregroundStyle(Color(nsColor: NativeMemberNameColor.color(isVIP: content.isVIP)))
                .lineLimit(2)
                .help(content.name)
                .accessibilityAddTraits(.isHeader)
            if case .text(let stats) = content.stats {
                Text(stats)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(stats)
            }
            if case .text(let signature) = content.signature {
                Text(signature)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(signature)
            }
        }
    }

    private func followButton(_ follow: VideoUploaderFollowContent, compact: Bool) -> some View {
        Button {
            if follow.isFollowing, let showFollowingMenu {
                if let view = menuAnchor.view { showFollowingMenu(view) }
            } else {
                onToggleFollow()
            }
        } label: {
            Label(
                UploaderFollowButtonLabel.title(isFollowing: follow.isFollowing),
                systemImage: UploaderFollowButtonLabel.systemImage(isFollowing: follow.isFollowing)
            )
            .frame(minWidth: UploaderSpacePageGeometry.followButtonMinimumWidth)
        }
        .modifier(UploaderFollowButtonStyle(isProminent: !follow.isFollowing))
        .controlSize(compact ? .regular : .large)
        .fixedSize()
        .disabled(!follow.isEnabled)
        // 与播放页侧栏的按钮一致：标签固定为「关注」，值说明是否已关注。
        .accessibilityLabel(UploaderFollowButtonLabel.accessibilityLabel)
        .accessibilityValue(
            UploaderFollowButtonLabel.accessibilityValue(isFollowing: follow.isFollowing)
        )
        .background(FollowMenuAnchorView(anchor: menuAnchor))
    }
}

/// 头部的圆形头像：先取已解码的缓存，没有再经窗口图片管线加载；地址变了重新取。
private struct UploaderSpacePageAvatar: View {
    let url: URL?
    let purpose: VideoDetailImagePurpose
    let imagePipeline: any VideoDetailImageLoading
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let cached = imagePipeline.cachedImage(for: url, purpose: purpose) {
                image = cached
                return
            }
            image = await imagePipeline.image(for: url, purpose: purpose)?.image
        }
    }
}

/// 关注按钮的样式：macOS 26 起是胶囊形的液态玻璃，「关注」用强调色的玻璃；更早的系统用带边框按钮，「关注」染强调色。
///
/// 胶囊形写明而不靠自动形状：自动形状按尺寸档决定，播放页侧栏那一个是 small 档、会成圆角矩形，两处要一致。
private struct UploaderFollowButtonStyle: ViewModifier {
    let isProminent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if isProminent {
                content.buttonStyle(.glassProminent).buttonBorderShape(.capsule)
            } else {
                content.buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else {
            content
                .buttonStyle(.bordered)
                .tint(isProminent ? .accentColor : nil)
        }
    }
}

/// 弱引用关注按钮背后的那块 AppKit 视图；头部是嵌套 `NSHostingView` 的根，菜单要按它定位。
private final class FollowMenuAnchor {
    weak var view: NSView?
}

private struct FollowMenuAnchorView: NSViewRepresentable {
    let anchor: FollowMenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}
