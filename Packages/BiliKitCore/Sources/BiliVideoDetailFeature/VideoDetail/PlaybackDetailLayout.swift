import SwiftUI

/// 播放页主区：视频取剩余空间里最大的 16:9，下方是自适应横排（`PlaybackShelf`）；主区不滚动。
///
/// 标题与数据在工具栏，弹幕设置在工具栏弹出面板，简介、选集与评论在侧栏。真实页面与加载骨架
/// 共用这一份布局，加载完成时视频与推荐位置不跳动。
struct PlaybackDetailLayout<Player: View, Related: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let player: Player
    private let related: Related

    init(
        @ViewBuilder player: () -> Player,
        @ViewBuilder related: () -> Related
    ) {
        self.player = player()
        self.related = related()
    }

    var body: some View {
        GeometryReader { viewport in
            let layout = PlaybackPageLayout(size: viewport.size)
            VStack(spacing: layout.sectionSpacing) {
                player
                    .aspectRatio(PlaybackPageLayout.playerAspectRatio, contentMode: .fit)
                    // 投影画在播放器下方的同尺寸形状上：播放器是经 NSViewRepresentable 宿主的
                    // AVPlayerView，直接对它用 `.shadow` 不可靠。画面没有圆角裁切，形状因此也是直角。
                    .background {
                        Rectangle()
                            .fill(.black)
                            .shadow(
                                color: .black.opacity(
                                    PlaybackPageLayout.playerShadowOpacity(colorScheme)
                                ),
                                radius: PlaybackPageLayout.playerShadowRadius,
                                y: PlaybackPageLayout.playerShadowOffsetY
                            )
                    }
                    .padding(.horizontal, layout.shelf.contentInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                related
            }
            .padding(.top, layout.verticalContentPadding)
            .padding(.bottom, layout.relatedBottomPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.videoCardShelfGeometry, layout.shelf)
            .environment(\.usesNarrowPlaybackControls, layout.usesNarrowControls)
        }
        // 骨架与内容共用这套几何，加载阶段切换只在外层交叉淡化，布局内部不参与任何动画：
        // 新建的 AppKit 视图（播放器、推荐横排）否则会从初始 frame 动画到最终位置，看起来像“飞入”。
        .transaction { $0.animation = nil }
    }
}

/// 播放主区从可用空间选出的边距和横排规格，真实页面与骨架共用。
struct PlaybackPageLayout {
    /// 播放栏不足这个高度时，常规横排会占去接近一半；切为紧凑尺寸给原生播放器留出空间。
    private static let compactHeight: CGFloat = 660
    /// 播放栏比此值窄时，收小横排并把页签和合集工具收进菜单。
    private static let compactWidth: CGFloat = 600
    private static let regularVerticalPadding: CGFloat = 24
    private static let compactVerticalPadding: CGFloat = 12
    private static let regularSectionSpacing: CGFloat = 18
    private static let compactSectionSpacing: CGFloat = 10

    static let playerAspectRatio: CGFloat = 16.0 / 9.0

    let shelf: VideoCardShelfGeometry
    let usesNarrowControls: Bool
    let verticalContentPadding: CGFloat
    let sectionSpacing: CGFloat

    /// 横排卡片下方已有可视区留白，页面只补足剩余部分。
    var relatedBottomPadding: CGFloat { max(0, verticalContentPadding - shelf.bottomInset) }

    init(size: CGSize) {
        usesNarrowControls = size.width < Self.compactWidth
        let compact = usesNarrowControls || size.height < Self.compactHeight
        shelf = compact ? .compact : .regular
        verticalContentPadding = compact ? Self.compactVerticalPadding : Self.regularVerticalPadding
        sectionSpacing = compact ? Self.compactSectionSpacing : Self.regularSectionSpacing
    }

    /// 视频投影的模糊半径。
    ///
    /// 与下移量合计 10pt，给紧凑横排的标题留出清晰的边缘。
    static let playerShadowRadius: CGFloat = 8
    /// 投影下移量：光源略偏上，画面像浮在背景之上；顶部只剩约 8pt 阴影，远小于顶部留白。
    static let playerShadowOffsetY: CGFloat = 2

    /// 浅色外观的投影不透明度：保持轻，只把画面边缘与背景分开。
    static let playerShadowLightOpacity: Double = 0.22
    /// 深色外观的投影不透明度。
    ///
    /// 深色背景本身接近黑色，投影要比浅色深得多才分辨得出边缘。
    static let playerShadowDarkOpacity: Double = 0.8

    static func playerShadowOpacity(_ colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? playerShadowDarkOpacity : playerShadowLightOpacity
    }
}

extension EnvironmentValues {
    /// 由播放主区按宽度写入，横排据此使用单个菜单或分段控件。
    @Entry var usesNarrowPlaybackControls = false
}
