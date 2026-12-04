import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 节目播放主区呈现正片和当前剧集；左侧选集由窗口挂载，收起后仍可用原生工具栏选集。
///
/// 只读取播放状态并转发用户意图，播放器宿主和播放任务分别归窗口和播放模型。
struct ProgramPlaybackView<Player: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    let state: ProgramPlaybackState
    let reference: ProgramReference?
    let danmakuModel: DanmakuControlsViewModel
    let imageLoader: any NativeVideoImageLoading
    let selectEpisode: (ProgramEpisode) -> Void
    let retry: () -> Void
    @ViewBuilder let player: () -> Player

    private static var loadingSpacing: CGFloat { 10 }
    private static var failurePageInset: CGFloat { 12 }
    private static var failureSpacing: CGFloat { 10 }
    private static var failurePlayerInset: CGFloat { 16 }

    var body: some View {
        Group {
            if let episode = state.episode, let season = state.season {
                ProgramPlaybackStage {
                    player()
                        .overlay { playbackOverlay }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            // 和视频播放页一样，把投影画在宿主下方，原生画面和控制条可保持完整。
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
                    ProgramNowPlayingBar(
                        season: season,
                        episode: episode,
                        isPreview: isPreview,
                        selectionState: ProgramEpisodeSelectionState(state),
                        imageLoader: imageLoader,
                        onSelect: selectEpisode
                    )
                    if let synopsis = ProgramPlaybackText.synopsis(season) {
                        ViewThatFits(in: .vertical) {
                            VStack(alignment: .leading, spacing: Self.loadingSpacing) {
                                Text(text("简介"))
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                Text(synopsis)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            Color.clear.frame(height: 0).accessibilityHidden(true)
                        }
                    }
                }
                // 缩放和换集时，原生播放器按实际窗口尺寸布局，避免跟随外层加载转场移动。
                .transaction { $0.animation = nil }
            } else if case .choosing(let season) = state {
                ProgramSeasonIntroduction(
                    season: season,
                    imageLoader: imageLoader,
                    onSelect: selectEpisode
                )
            } else if case .failed(_, _, let failure) = state {
                failureView(failure)
            } else {
                loadingIndicator(text("正在加载节目"), overPlayer: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(state.season?.title ?? text("番剧影视"))
        .toolbar {
            if state.episode != nil {
                ToolbarItem(placement: .primaryAction) {
                    DanmakuControlsView(model: danmakuModel)
                }
            }
        }
    }

    private var isPreview: Bool {
        guard case .ready(let item) = state else { return false }
        return item.playback.isProgramPreview
    }

    @ViewBuilder private var playbackOverlay: some View {
        switch state {
        case .preparing:
            loadingIndicator(text("正在准备播放"), overPlayer: true)
        case .failed(_, _, let failure):
            playerFailure(failure)
                .background(.black)
                .environment(\.colorScheme, .dark)
        case .loading, .choosing, .ready:
            EmptyView()
        }
    }

    private func loadingIndicator(_ label: String, overPlayer: Bool) -> some View {
        VStack(spacing: Self.loadingSpacing) {
            if overPlayer {
                PlayerLoadingIndicator()
            } else {
                ProgressView()
            }
            Text(label).font(.callout)
        }
        .foregroundStyle(overPlayer ? Color.white : .secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .revealsAfterLoadingDelay()
    }

    private func failureView(_ failure: VideoLoadFailure) -> some View {
        VStack(spacing: Self.failureSpacing) {
            ContentFailureView(
                title: failure.title,
                message: failure.message,
                retry: failure.isRetryable ? retry : nil
            )
            webLink
        }
        .padding(Self.failurePageInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func playerFailure(_ failure: VideoLoadFailure) -> some View {
        // 16:9 画面在最窄时只有两百多点高，标题、原因与恢复动作优先于大号图标。
        VStack(spacing: Self.failureSpacing) {
            Text(failure.title)
                .font(.headline)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(failure.message)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
            ViewThatFits(in: .horizontal) {
                HStack { playerFailureActions(failure) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack { playerFailureActions(failure) }
            }
        }
        .multilineTextAlignment(.center)
        .padding(Self.failurePlayerInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func playerFailureActions(_ failure: VideoLoadFailure) -> some View {
        if failure.isRetryable {
            Button(text("重试"), action: retry)
                .buttonStyle(.borderedProminent)
        }
        webLink
    }

    @ViewBuilder private var webLink: some View {
        let page = state.episode.map { ProgramReference.episode($0.id) } ?? reference
        if let url = page?.webPageURL {
            Link(text("在浏览器中打开"), destination: url)
        }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        ProgramPlaybackText.localized(key, locale: locale)
    }
}

/// 尚未指定正片时的作品页首；从首集播放或交给侧栏与工具栏选择具体剧集。
private struct ProgramSeasonIntroduction: View {
    @Environment(\.locale) private var locale
    let season: ProgramSeason
    let imageLoader: any NativeVideoImageLoading
    let onSelect: (ProgramEpisode) -> Void

    private static let contentWidth: CGFloat = 760
    private static let contentInset: CGFloat = 24
    private static let featuredPosterWidth: CGFloat = 182
    private static let compactPosterWidth: CGFloat = 104
    private static let featuredTitleWidth: CGFloat = 350
    private static let columnSpacing: CGFloat = 20
    private static let sectionSpacing: CGFloat = 26
    private static let detailsSpacing: CGFloat = 8
    private static let actionSpacing: CGFloat = 10
    private static let synopsisWidth: CGFloat = 580

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                ViewThatFits(in: .horizontal) {
                    hero(posterWidth: Self.featuredPosterWidth) {
                        titleDetails(titleFont: .largeTitle).frame(
                            minWidth: Self.featuredTitleWidth
                        )
                    }
                    hero(posterWidth: Self.compactPosterWidth) {
                        titleDetails(titleFont: .title2)
                    }
                }
                if let synopsis = ProgramPlaybackText.synopsis(season) {
                    Divider()
                    VStack(alignment: .leading, spacing: Self.detailsSpacing) {
                        Text(ProgramPlaybackText.localized("简介", locale: locale))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(synopsis)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineSpacing(Self.detailsSpacing / 2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: Self.synopsisWidth, alignment: .leading)
                }
            }
            .frame(maxWidth: Self.contentWidth, alignment: .leading)
            .padding(.horizontal, Self.contentInset)
            .padding(.vertical, Self.sectionSpacing)
            .frame(maxWidth: .infinity)
        }
    }

    private func hero<Details: View>(
        posterWidth: CGFloat,
        @ViewBuilder details: () -> Details
    ) -> some View {
        HStack(alignment: .center, spacing: Self.columnSpacing) {
            ProgramPlaybackPoster(season: season, imageLoader: imageLoader)
                .frame(width: posterWidth)
            details()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func titleDetails(titleFont: Font) -> some View {
        VStack(alignment: .leading, spacing: Self.detailsSpacing) {
            Text(season.title)
                .font(titleFont.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(
                season.episodes.isEmpty
                    ? ProgramPlaybackText.localized("暂无可选剧集", locale: locale)
                    : ProgramPlaybackText.episodeCount(season.episodes.count, locale: locale)
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            actions.padding(.top, Self.actionSpacing)
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Self.actionSpacing) { actionButtons }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: Self.actionSpacing) { actionButtons }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        if let first = season.episodes.first {
            Button {
                onSelect(first)
            } label: {
                Label(
                    ProgramPlaybackText.localized("播放首集", locale: locale),
                    systemImage: "play.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            ProgramEpisodePickerButton(
                season: season,
                selectedEpisodeID: nil,
                selectionState: .selected,
                imageLoader: imageLoader,
                onSelect: onSelect
            )
            .controlSize(.large)
        }
        if let url = ProgramReference.season(season.id).webPageURL {
            Link(ProgramPlaybackText.localized("在浏览器中打开", locale: locale), destination: url)
        }
    }
}

/// 选集行与相邻集操作共用的横向剧照位；按调用方的宽度排版，远端图片由窗口管线加载。
struct ProgramEpisodeThumbnail: View {
    let episode: ProgramEpisode
    let imageLoader: any NativeVideoImageLoading

    // 侧栏和画面下的剧照都小于 88pt，用同一份缩略图可共用缓存。
    private static let thumbnailSize = BiliImageThumbnail.Size.cover(pointWidth: 88)
    private static let radius: CGFloat = 5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius)
        shape
            .fill(.quaternary)
            .aspectRatio(PlaybackPageLayout.playerAspectRatio, contentMode: .fit)
            .overlay {
                if let url = BiliImageThumbnail.url(episode.coverURL, size: Self.thumbnailSize) {
                    NativeVideoImageView(url: url, kind: .cover, imageLoader: imageLoader)
                } else {
                    Image(systemName: "film")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
            .accessibilityHidden(true)
    }
}

/// 作品海报与封面加载占位；尺寸由侧栏和作品页按各自可用空间提供。
struct ProgramPlaybackPoster: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let season: ProgramSeason
    let imageLoader: any NativeVideoImageLoading

    private static let radius: CGFloat = 8

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius)
        shape
            .fill(.quaternary)
            .aspectRatio(BiliImageThumbnail.Size.programPoster.aspectRatio, contentMode: .fit)
            .overlay {
                NativeVideoImageView(
                    url: BiliImageThumbnail.url(season.coverURL, size: .programPoster),
                    kind: .cover,
                    imageLoader: imageLoader
                )
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.12))
            }
            .accessibilityHidden(true)
    }
}

/// 播放主区、工具栏和侧栏共用的节目文案；短集名和标签使用同一份服务端数据。
enum ProgramPlaybackText {
    static func localized(_ key: String.LocalizationValue, locale: Locale) -> String {
        VideoDetailFeatureStrings.localized(key, locale: locale)
    }

    static func episodeCount(_ count: Int, locale: Locale) -> String {
        String(format: localized("共 %lld 集", locale: locale), locale: locale, Int64(count))
    }

    static func synopsis(_ season: ProgramSeason) -> String? {
        let synopsis = season.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        return synopsis.isEmpty ? nil : synopsis
    }

    static func episodeMenuTitle(_ episode: ProgramEpisode, locale: Locale) -> String {
        [
            distinctEpisodeLabel(episode, locale: locale),
            displayEpisodeTitle(episode, locale: locale), episode.badge
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    static func displayEpisodeTitle(_ episode: ProgramEpisode, locale: Locale) -> String {
        guard let label = episodeLabel(episode, locale: locale) else { return episode.title }
        if episode.title == (episode.shortTitle ?? label)
            || (episode.shortTitle == nil && Int64(episode.title) != nil)
        {
            return label
        }
        if let separator = episode.title.firstIndex(where: { "：:".contains($0) }),
            let number = episode.shortTitle.flatMap(Int64.init)
        {
            // 部分长标题已含集号；只剥离能与服务端短集名核对的前缀，保留片名中本来就有的冒号。
            let prefix = episode.title[..<separator].filter { !$0.isWhitespace }
            let name = episode.title[episode.title.index(after: separator)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix == "第\(number)集", !name.isEmpty { return name }
        }
        return episode.title
    }

    static func episodeMetadata(_ episode: ProgramEpisode, locale: Locale) -> String? {
        let fields = [
            distinctEpisodeLabel(episode, locale: locale), episodeDuration(episode, locale: locale),
            episode.badge
        ].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    static func distinctEpisodeLabel(_ episode: ProgramEpisode, locale: Locale) -> String? {
        let label = episodeLabel(episode, locale: locale)
        return label == displayEpisodeTitle(episode, locale: locale) ? nil : label
    }

    static func episodeDuration(_ episode: ProgramEpisode, locale: Locale) -> String? {
        guard let seconds = episode.durationSeconds, seconds > 0 else { return nil }
        return VideoDurationFormatting.string(seconds: seconds, locale: locale)
    }

    static func episodeLabel(_ episode: ProgramEpisode, locale: Locale) -> String? {
        guard
            let shortTitle = episode.shortTitle
                ?? (Int64(episode.title) != nil ? episode.title : nil)
        else { return nil }
        if let number = Int64(shortTitle), number > 0 {
            return String(format: localized("第 %lld 集", locale: locale), locale: locale, number)
        }
        return shortTitle
    }
}
