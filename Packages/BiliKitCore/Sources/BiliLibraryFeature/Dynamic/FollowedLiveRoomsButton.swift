import BiliApplication
import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 动态页只在用户点击时读取名单，选择房间后由播放页接管名单。
struct FollowedLiveRoomsButton: View {
    @Environment(\.locale) private var locale
    let model: FollowedLiveRoomsModel
    let imageLoader: any NativeVideoImageLoading
    let onOpen: DynamicFeedView.OpenLiveRoom

    var body: some View {
        let title = LibraryFeatureStrings.localized("关注的直播", locale: locale)
        Button(action: model.load) {
            Label(title, systemImage: "dot.radiowaves.left.and.right")
                .adaptiveToolbarLabel()
        }
        .help(title)
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            LiveRoomList(model: model, currentID: nil, imageLoader: imageLoader) { room in
                model.showSidebar()
                onOpen(room)
            }
            .frame(width: LiveRoomLayout.width)
        }
        .onDisappear(perform: model.dismissPopover)
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { model.isPresented }, set: { if !$0 { model.dismissPopover() } })
    }
}

/// 直播右栏显示当前房间与可切换的关注主播，选择交给窗口导航，账户切换和退出清理由会话负责。
public struct FollowedLiveRoomsSidebar: View {
    private let model: FollowedLiveRoomsModel
    private let currentID: Int64?
    private let imageLoader: any NativeVideoImageLoading
    private let onOpen: DynamicFeedView.OpenLiveRoom

    public init(
        model: FollowedLiveRoomsModel,
        currentRoom: FollowedLiveRoom?,
        imageLoader: any NativeVideoImageLoading,
        onOpen: @escaping DynamicFeedView.OpenLiveRoom
    ) {
        self.model = model
        self.currentID = currentRoom?.id
        self.imageLoader = imageLoader
        self.onOpen = onOpen
    }

    public var body: some View {
        LiveRoomList(model: model, currentID: currentID, imageLoader: imageLoader, onOpen: onOpen)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear(perform: model.showSidebar)
    }
}

private struct LiveRoomList: View {
    @Environment(\.locale) private var locale
    let model: FollowedLiveRoomsModel
    let currentID: Int64?
    let imageLoader: any NativeVideoImageLoading
    let onOpen: DynamicFeedView.OpenLiveRoom

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(LibraryFeatureStrings.localized("关注的直播", locale: locale))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if case .loaded = model.state {
                    let refresh = LibraryFeatureStrings.localized("刷新", locale: locale)
                    Button(action: model.load) {
                        Label(refresh, systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help(refresh)
                }
            }
            .padding(LiveRoomLayout.headerInset)
            Divider()
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .closed, .loading:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(LibraryFeatureStrings.localized("正在加载直播", locale: locale))
                .revealsAfterLoadingDelay()
                .frame(height: LiveRoomLayout.messageHeight)
        case .failed(let error):
            VStack(spacing: LiveRoomLayout.spacing) {
                Text(
                    ContentFailureText.message(
                        for: error,
                        revalidation: model.revalidation.isAwaiting ? .awaiting : .finished,
                        locale: locale
                    )
                )
                if error.isRetryable && !model.revalidation.isAwaiting {
                    Button(
                        LibraryFeatureStrings.localized("重试", locale: locale),
                        action: model.load
                    )
                }
            }
            .multilineTextAlignment(.center)
            .padding(LiveRoomLayout.headerInset)
            .frame(minHeight: LiveRoomLayout.messageHeight)
        case .loaded(let rooms) where rooms.isEmpty:
            Text(LibraryFeatureStrings.localized("关注的主播暂时都没开播", locale: locale))
                .foregroundStyle(.secondary)
                .frame(height: LiveRoomLayout.messageHeight)
        case .loaded(let rooms):
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rooms) { room in
                        LiveRoomLink(
                            room: room,
                            imageLoader: imageLoader,
                            selected: currentID == room.id,
                            onOpen: { onOpen(room) }
                        )
                    }
                }
                .padding(LiveRoomLayout.listInset)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: currentID == nil ? LiveRoomLayout.listHeight(count: rooms.count) : nil)
        }
    }
}

/// 直播行只持有悬停状态。
///
/// 当前行高亮只按房间号判断，换台交给窗口，头像交给匿名图片管线。
private struct LiveRoomLink: View {
    @Environment(\.locale) private var locale
    @State private var isHovered = false
    let room: FollowedLiveRoom
    let imageLoader: any NativeVideoImageLoading
    let selected: Bool
    let onOpen: () -> Void

    var body: some View {
        let hint = LibraryFeatureStrings.localized("观看直播", locale: locale)
        Button(action: onOpen) {
            HStack(spacing: LiveRoomLayout.spacing) {
                if let url = room.avatarURL {
                    NativeVideoImageView(
                        url: BiliImageThumbnail.url(url, size: .avatar),
                        kind: .avatar,
                        imageLoader: imageLoader
                    )
                    .frame(width: LiveRoomLayout.avatar, height: LiveRoomLayout.avatar)
                    .clipShape(Circle())
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .frame(width: LiveRoomLayout.avatar, height: LiveRoomLayout.avatar)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: LiveRoomLayout.titleSpacing) {
                    Text(verbatim: room.name).font(.body.weight(.medium))
                    if !room.title.isEmpty {
                        Text(verbatim: room.title).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: selected ? "waveform" : "play.fill")
                    .font(.caption.bold())
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, LiveRoomLayout.spacing)
            .frame(height: LiveRoomLayout.rowHeight)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: LiveRoomLayout.radius).fill(.tint.opacity(0.13))
                } else if isHovered {
                    RoundedRectangle(cornerRadius: LiveRoomLayout.radius).fill(.quaternary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(hint)
        .accessibilityHint(hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private enum LiveRoomLayout {
    static let width: CGFloat = 340
    static let avatar: CGFloat = 36
    static let rowHeight: CGFloat = 56
    static let radius: CGFloat = 8
    static let headerInset: CGFloat = 14
    static let listInset: CGFloat = 6
    static let spacing: CGFloat = 10
    static let titleSpacing: CGFloat = 3
    static let messageHeight: CGFloat = 100
    /// 六行加上面板标题后仍能放进最矮的主窗口，更多房间在面板里滚动。
    private static let visibleRows = 6

    static func listHeight(count: Int) -> CGFloat {
        rowHeight * CGFloat(min(count, visibleRows)) + listInset * 2
    }
}
