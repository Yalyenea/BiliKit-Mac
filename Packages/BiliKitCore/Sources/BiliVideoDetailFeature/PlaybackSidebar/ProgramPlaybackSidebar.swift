import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 番剧播放的选集侧栏；作品与当前一集归播放模型，选集经 App 的同一条导航路径打开。
public struct ProgramPlaybackSidebar: View {
    private let model: VideoViewModel
    private let imageLoader: any NativeVideoImageLoading
    private let onSelectEpisode: (PlaybackSelectionIntent) -> Void

    public init(
        model: VideoViewModel,
        imageLoader: any NativeVideoImageLoading,
        onSelectEpisode: @escaping (PlaybackSelectionIntent) -> Void
    ) {
        self.model = model
        self.imageLoader = imageLoader
        self.onSelectEpisode = onSelectEpisode
    }

    public var body: some View {
        if let state = model.programState, let season = state.season {
            ProgramEpisodeSidebarContent(
                season: season,
                selectedEpisodeID: state.episode?.id,
                selectionState: ProgramEpisodeSelectionState(state),
                imageLoader: imageLoader,
                onSelectEpisode: { episodeID in
                    guard episodeID != state.episode?.id else { return }
                    onSelectEpisode(PlaybackSelectionIntent(program: .episode(episodeID)))
                }
            )
            .id(season.id)
        } else if case .loading = model.programState {
            ProgramEpisodeSidebarSkeleton()
        } else {
            // 没有作品时由主区报告加载或错误，侧栏保持自身位置与导航布局。
            Color.clear.accessibilityHidden(true)
        }
    }
}

private enum ProgramEpisodeSidebarLayout {
    static let inset: CGFloat = 14
    static let headerSpacing: CGFloat = 10
    static let headerVerticalInset: CGFloat = 9
    static let headerControlSpacing: CGFloat = 6
    static let posterWidth: CGFloat = 34
    static let titleSpacing: CGFloat = 4
    static let rowSpacing: CGFloat = 3
    static let rowHorizontalInset: CGFloat = 8
    static let rowVerticalInset: CGFloat = 6
    static let rowRadius: CGFloat = 8
    static let thumbnailWidth: CGFloat = 68
    static let thumbnailHeight = thumbnailWidth / BiliImageThumbnail.Size.videoCover.aspectRatio
    static let thumbnailRadius: CGFloat = 5
    static let rowMinimumHeight = thumbnailHeight + rowVerticalInset * 2
    static let stateSize: CGFloat = 14
    static let focusLineWidth: CGFloat = 2
    /// 分段按列表位置，每段约三屏，长季能快速接近目标集而无需滚过整份列表。
    static let episodesPerJumpRange = 24
    /// 一行至少有一半进入视野时，切到这一行不再挪动列表。
    static let visibleRowThreshold = 0.5
}

/// 选集条目从播放器状态提取的标记；准备与失败只说明当前集，状态变化由模型拥有。
enum ProgramEpisodeSelectionState {
    case selected
    case preparing
    case failed

    init(_ state: ProgramPlaybackState) {
        switch state {
        case .preparing: self = .preparing
        case .failed: self = .failed
        case .loading, .choosing, .ready: self = .selected
        }
    }

    func accessibilityValue(locale: Locale) -> String {
        switch self {
        case .selected: ""
        case .preparing: ProgramPlaybackText.localized("正在准备播放", locale: locale)
        case .failed: ProgramPlaybackText.localized("无法播放", locale: locale)
        }
    }
}

/// 番剧详情的短暂侧栏占位；加载说明由主区通告。
private struct ProgramEpisodeSidebarSkeleton: View {
    private typealias Layout = ProgramEpisodeSidebarLayout
    private static let headerLineWidth: CGFloat = 80
    private static let headerLineHeight: CGFloat = 12
    private static let captionLineWidth: CGFloat = 48
    private static let captionLineHeight: CGFloat = 8
    private static let posterAspectRatio = BiliImageThumbnail.Size.programPoster.aspectRatio
    private static let rowCount = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Layout.headerSpacing) {
                RoundedRectangle(cornerRadius: Layout.rowRadius)
                    .fill(.quaternary)
                    .aspectRatio(Self.posterAspectRatio, contentMode: .fit)
                    .frame(width: Layout.posterWidth)
                RoundedRectangle(cornerRadius: Layout.titleSpacing)
                    .fill(.quaternary)
                    .frame(width: Self.headerLineWidth, height: Self.headerLineHeight)
            }
            .padding(.horizontal, Layout.inset)
            .padding(.vertical, Layout.headerVerticalInset)

            Divider()
            RoundedRectangle(cornerRadius: Layout.titleSpacing)
                .fill(.quaternary)
                .frame(width: Self.headerLineWidth, height: Self.headerLineHeight)
                .padding(.horizontal, Layout.inset)
                .padding(.vertical, Layout.headerVerticalInset)

            VStack(spacing: Layout.rowSpacing) {
                ForEach(0..<Self.rowCount, id: \.self) { _ in
                    HStack(spacing: Layout.rowHorizontalInset) {
                        RoundedRectangle(cornerRadius: Layout.thumbnailRadius)
                            .fill(.quaternary)
                            .frame(width: Layout.thumbnailWidth, height: Layout.thumbnailHeight)
                        VStack(alignment: .leading, spacing: Layout.titleSpacing) {
                            RoundedRectangle(cornerRadius: Layout.titleSpacing)
                                .fill(.quaternary)
                                .frame(width: Self.headerLineWidth, height: Self.headerLineHeight)
                            RoundedRectangle(cornerRadius: Layout.titleSpacing)
                                .fill(.quaternary)
                                .frame(width: Self.captionLineWidth, height: Self.captionLineHeight)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: Layout.stateSize)
                    }
                    .padding(.horizontal, Layout.rowHorizontalInset)
                    .frame(height: Layout.rowMinimumHeight)
                }
            }
            .padding(.horizontal, Layout.inset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// 侧栏与播放器弹出面板共用的纵向选集；本视图持有简介浮层、可见集与键盘焦点，播放和面板的关闭归调用方。
///
/// 嵌入弹出面板时由调用方给出可滚动的高度，并隐藏已有的作品摘要。
struct ProgramEpisodeSidebarContent: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSynopsisPresented = false
    @State private var visibleEpisodes: Set<Int64> = []
    @FocusState private var focusedEpisodeID: Int64?
    /// 等滚动目标挂载后交接焦点；新方向键替换目标，离开列表时清除。
    @State private var pendingFocusID: Int64?
    let season: ProgramSeason
    let selectedEpisodeID: Int64?
    let selectionState: ProgramEpisodeSelectionState
    let imageLoader: any NativeVideoImageLoading
    let showsWorkHeader: Bool
    let onSelectEpisode: (Int64) -> Void

    private typealias Layout = ProgramEpisodeSidebarLayout

    init(
        season: ProgramSeason,
        selectedEpisodeID: Int64?,
        selectionState: ProgramEpisodeSelectionState,
        imageLoader: any NativeVideoImageLoading,
        showsWorkHeader: Bool = true,
        onSelectEpisode: @escaping (Int64) -> Void
    ) {
        self.season = season
        self.selectedEpisodeID = selectedEpisodeID
        self.selectionState = selectionState
        self.imageLoader = imageLoader
        self.showsWorkHeader = showsWorkHeader
        self.onSelectEpisode = onSelectEpisode
    }

    var body: some View {
        ScrollViewReader { reader in
            VStack(alignment: .leading, spacing: 0) {
                if showsWorkHeader {
                    workHeader
                        .padding(.horizontal, Layout.inset)
                        .padding(.vertical, Layout.headerVerticalInset)
                    Divider()
                }
                episodeHeader(reader)
                    .padding(.horizontal, Layout.inset)
                    .padding(.vertical, Layout.headerVerticalInset)
                episodeList(reader)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var workHeader: some View {
        HStack(spacing: Layout.headerSpacing) {
            ProgramPlaybackPoster(season: season, imageLoader: imageLoader)
                .frame(width: Layout.posterWidth)
            VStack(alignment: .leading, spacing: Layout.titleSpacing) {
                Text(season.title)
                    .font(.headline)
                    .lineLimit(2)
                    .help(season.title)
                    .accessibilityAddTraits(.isHeader)
                if let synopsis = ProgramPlaybackText.synopsis(season) {
                    synopsisButton(synopsis)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func synopsisButton(_ synopsis: String) -> some View {
        let title = ProgramPlaybackText.localized("简介", locale: locale)
        return Button {
            isSynopsisPresented = true
        } label: {
            Label(title, systemImage: "info.circle")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .popover(isPresented: $isSynopsisPresented, arrowEdge: .trailing) {
            ProgramSynopsisPopover(title: season.title, synopsis: synopsis)
        }
    }

    private func episodeHeader(_ reader: ScrollViewProxy) -> some View {
        HStack(spacing: Layout.headerControlSpacing) {
            Text(ProgramPlaybackText.localized("选集", locale: locale))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: true, vertical: false)
            if !season.episodes.isEmpty {
                let count = season.episodes.count
                let description = ProgramPlaybackText.episodeCount(count, locale: locale)
                ViewThatFits(in: .horizontal) {
                    Text(description).fixedSize()
                    Text(count.formatted(.number.locale(locale))).fixedSize()
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel(description)
                .help(description)
            }
            Spacer(minLength: 0)
            if season.episodes.count > Layout.episodesPerJumpRange {
                episodeRangeMenu(reader)
            }
            if !season.episodes.isEmpty {
                let title = ProgramPlaybackText.localized("跳到当前集", locale: locale)
                Button {
                    if let selectedEpisodeID {
                        scrollFromHeader(to: selectedEpisodeID, anchor: .center, reader: reader)
                    }
                } label: {
                    Label(title, systemImage: "scope")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
                .disabled(selectedEpisodeID == nil)
                .accessibilityLabel(title)
                .help(title)
            }
        }
    }

    private func episodeRangeMenu(_ reader: ScrollViewProxy) -> some View {
        let title = ProgramPlaybackText.localized("跳到指定位置", locale: locale)
        let count = season.episodes.count
        let starts = Array(stride(from: 0, to: count, by: Layout.episodesPerJumpRange))
        return Menu {
            ForEach(starts, id: \.self) { start in
                let end = min(count, start + Layout.episodesPerJumpRange)
                let number = IntegerFormatStyle<Int>.number.grouping(.never).locale(locale)
                let range = "\((start + 1).formatted(number))–\(end.formatted(number))"
                Button(range) {
                    scrollFromHeader(to: season.episodes[start].id, anchor: .top, reader: reader)
                }
            }
        } label: {
            Label(title, systemImage: "list.bullet.indent")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel(title)
        .help(title)
    }

    private func scrollFromHeader(to id: Int64, anchor: UnitPoint, reader: ScrollViewProxy) {
        // 目录跳转只更新视口，丢弃尚未落地的方向键焦点请求。
        pendingFocusID = nil
        withAnimation(reduceMotion ? nil : .easeOut) {
            reader.scrollTo(id, anchor: anchor)
        }
    }

    @ViewBuilder private func episodeList(_ reader: ScrollViewProxy) -> some View {
        if season.episodes.isEmpty {
            Text(ProgramPlaybackText.localized("暂无可选剧集", locale: locale))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Layout.inset)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Layout.rowSpacing) {
                    ForEach(season.episodes) { episode in
                        ProgramEpisodeRow(
                            episode: episode,
                            imageLoader: imageLoader,
                            selectionState: episode.id == selectedEpisodeID ? selectionState : nil,
                            focusedEpisodeID: $focusedEpisodeID,
                            moveFocus: { moveFocus(by: $0, from: episode.id, reader: reader) },
                            select: { onSelectEpisode(episode.id) }
                        )
                        .id(episode.id)
                        .task(id: pendingFocusID == episode.id) {
                            guard pendingFocusID == episode.id else { return }
                            // 等懒列表里的这一行注册焦点目标，过时的请求由当前 ID 与取消状态丢弃。
                            await Task.yield()
                            guard !Task.isCancelled, pendingFocusID == episode.id else { return }
                            focusedEpisodeID = episode.id
                            pendingFocusID = nil
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Layout.inset)
                .padding(.bottom, Layout.inset)
            }
            .onScrollTargetVisibilityChange(
                idType: Int64.self,
                threshold: Layout.visibleRowThreshold
            ) { ids in
                visibleEpisodes = Set(ids)
            }
            .onChange(of: selectedEpisodeID, initial: showsWorkHeader) { _, id in
                // 已经可见时保留原位，使连续选集不会打断浏览。
                if let id, !visibleEpisodes.contains(id) { reader.scrollTo(id, anchor: .center) }
            }
            .onAppear {
                guard !showsWorkHeader else { return }
                let current = season.episodes.first { $0.id == selectedEpisodeID }
                guard let episode = current ?? season.episodes.first else { return }
                pendingFocusID = episode.id
                reader.scrollTo(episode.id, anchor: .center)
            }
            .onDisappear { pendingFocusID = nil }
        }
    }

    private func moveFocus(by offset: Int, from id: Int64, reader: ScrollViewProxy) {
        let episodes = season.episodes
        guard let position = episodes.firstIndex(where: { $0.id == (pendingFocusID ?? id) }),
            episodes.indices.contains(position + offset)
        else { return }
        let nextID = episodes[position + offset].id
        if visibleEpisodes.contains(nextID) {
            pendingFocusID = nil
            focusedEpisodeID = nextID
        } else {
            pendingFocusID = nextID
            withAnimation(reduceMotion ? nil : .easeOut) {
                reader.scrollTo(nextID, anchor: .center)
            }
        }
    }
}

/// 一个可从键盘或指针打开的剧集条目；悬停归本行，焦点和播放状态由侧栏提供。
private struct ProgramEpisodeRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false
    let episode: ProgramEpisode
    let imageLoader: any NativeVideoImageLoading
    let selectionState: ProgramEpisodeSelectionState?
    let focusedEpisodeID: FocusState<Int64?>.Binding
    let moveFocus: (Int) -> Void
    let select: () -> Void

    private typealias Layout = ProgramEpisodeSidebarLayout
    // Mac 将方向键也标成 numericPad，不能用 isEmpty 判断有无用户按住的修饰键。
    private static let navigationModifiers: EventModifiers = [.command, .control, .option, .shift]
    private var isSelected: Bool { selectionState != nil }
    private var isFocused: Bool { focusedEpisodeID.wrappedValue == episode.id }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.rowRadius)
        let episodeLabel = ProgramPlaybackText.distinctEpisodeLabel(episode, locale: locale)
        let displayTitle = ProgramPlaybackText.displayEpisodeTitle(episode, locale: locale)
        let title = [episodeLabel, displayTitle].compactMap { $0 }.joined(separator: " · ")
        let details = [ProgramPlaybackText.episodeDuration(episode, locale: locale), episode.badge]
            .compactMap { $0 }
        let metadata = ([episodeLabel].compactMap { $0 } + details).joined(separator: " · ")
        let shortLabel = episodeLabel.map { episode.shortTitle ?? $0 }
        let compactMetadata = ([shortLabel].compactMap { $0 } + details).joined(separator: " · ")
        Button(action: select) {
            HStack(spacing: Layout.rowHorizontalInset) {
                thumbnail
                VStack(alignment: .leading, spacing: Layout.titleSpacing) {
                    Text(displayTitle)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !metadata.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            Text(metadata).fixedSize(horizontal: true, vertical: false)
                            Text(compactMetadata).fixedSize(horizontal: true, vertical: false)
                            Text(
                                [shortLabel, episode.badge ?? details.first].compactMap { $0 }
                                    .joined(separator: " · ")
                            )
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                statusIcon
                    .frame(width: Layout.stateSize, height: Layout.stateSize)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Layout.rowHorizontalInset)
            .padding(.vertical, Layout.rowVerticalInset)
            .frame(minHeight: Layout.rowMinimumHeight)
            .background {
                if isSelected {
                    shape.fill(Color.accentColor.opacity(contrast == .increased ? 0.24 : 0.14))
                        .overlay {
                            shape.strokeBorder(
                                contrast == .increased
                                    ? Color.primary.opacity(0.55) : Color.accentColor.opacity(0.28)
                            )
                        }
                } else if isHovered {
                    shape.fill(.quaternary)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused(focusedEpisodeID, equals: episode.id)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard isFocused, press.modifiers.isDisjoint(with: Self.navigationModifiers) else {
                return .ignored
            }
            moveFocus(press.key == .upArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { press in
            guard isFocused, press.modifiers.isDisjoint(with: Self.navigationModifiers) else {
                return .ignored
            }
            select()
            return .handled
        }
        .overlay {
            if isFocused {
                shape.strokeBorder(
                    contrast == .increased ? Color.primary : .accentColor,
                    lineWidth: Layout.focusLineWidth
                )
                .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(title)
        .accessibilityValue(
            (details + [selectionState?.accessibilityValue(locale: locale) ?? ""])
                .filter { !$0.isEmpty }.joined(separator: " · ")
        )
        .help(([title] + details).joined(separator: " · "))
        .onHover { isHovered = $0 }
    }

    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.thumbnailRadius)
        return ProgramEpisodeThumbnail(episode: episode, imageLoader: imageLoader)
            .frame(width: Layout.thumbnailWidth, height: Layout.thumbnailHeight)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.12))
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var statusIcon: some View {
        switch selectionState {
        case .selected:
            Image(systemName: "play.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
        case .preparing:
            ProgressView().controlSize(.mini)
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.tint)
        case nil:
            Color.clear
        }
    }
}
