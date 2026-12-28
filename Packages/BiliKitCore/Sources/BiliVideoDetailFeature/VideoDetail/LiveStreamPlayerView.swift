import BiliModels
import BiliUI
import SwiftUI

/// 关注直播的主区，复用窗口的原生播放器和播放页几何，换台与媒体生命周期由窗口和直播模型管理。
public struct LiveStreamPlayerView<Player: View>: View {
    @Environment(\.locale) private var locale
    private let model: LiveStreamPlaybackModel
    private let room: FollowedLiveRoom
    private let player: () -> Player

    public init(
        model: LiveStreamPlaybackModel,
        room: FollowedLiveRoom,
        @ViewBuilder player: @escaping () -> Player
    ) {
        self.model = model
        self.room = room
        self.player = player
    }

    public var body: some View {
        Group {
            switch model.phase {
            case .connecting, .playing:
                PlaybackStage {
                    player()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { PlaybackSurfaceBackground() }
                        .overlay {
                            if model.phase == .connecting {
                                ProgressView(
                                    model.isSwitchingRoute ? text("正在切换直播线路") : text("正在连接直播")
                                )
                                .controlSize(.small)
                                .padding(LivePlaybackLayout.spacing)
                                .floatingGlassCapsule()
                                .environment(\.colorScheme, .dark)
                                .revealsAfterLoadingDelay()
                            }
                        }
                    nowPlaying
                }
                .transaction { $0.animation = nil }
            case .ended: failure(text("主播已下播"))
            case .restricted: failure(text("当前直播需要在网页查看"))
            case .unsupported: failure(text("该直播暂不支持原生播放"))
            case .interrupted: failure(text("直播连接中断"))
            case .idle: EmptyView()
            }
        }
        .navigationTitle(room.name)
        .navigationSubtitle(text("直播"))
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
    }

    private var nowPlaying: some View {
        let title = room.title.isEmpty ? room.name : room.title
        return HStack(spacing: LivePlaybackLayout.spacing) {
            if model.phase == .playing {
                Label(text("直播中"), systemImage: "dot.radiowaves.left.and.right")
                    .font(.callout.bold())
                    .foregroundStyle(.tint)
                    .fixedSize()
            }
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(1)
                .help(title)
            Spacer(minLength: 0)
            if model.phase == .playing {
                Button(action: model.reconnect) {
                    Label(text("重新连接"), systemImage: "arrow.clockwise")
                }
                .labelStyle(.iconOnly)
                .help(text("重新连接"))
            }
            webLink.labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
    }

    private func failure(_ title: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "dot.radiowaves.left.and.right")
        } actions: {
            Button(text("重试"), action: model.reconnect)
            webLink
        }
    }

    private var webLink: some View {
        let label = text("在浏览器中打开")
        return Link(destination: room.webPageURL) {
            Label(label, systemImage: "arrow.up.right.square")
        }
        .help(label)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        VideoDetailFeatureStrings.localized(key, locale: locale)
    }
}

private enum LivePlaybackLayout {
    static let spacing: CGFloat = 12
}
