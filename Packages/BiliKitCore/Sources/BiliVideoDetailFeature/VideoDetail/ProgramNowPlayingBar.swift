import BiliModels
import BiliVideoCollectionUI
import SwiftUI

/// 正片下方的作品、当前集和选集操作；读取节目与选中状态，通过调用方换集。
struct ProgramNowPlayingBar: View {
    @Environment(\.locale) private var locale
    @State private var isSynopsisPresented = false
    let season: ProgramSeason
    let episode: ProgramEpisode
    let isPreview: Bool
    let selectionState: ProgramEpisodeSelectionState
    let imageLoader: any NativeVideoImageLoading
    let onSelect: (ProgramEpisode) -> Void

    private static let detailSpacing: CGFloat = 5
    private static let actionSpacing: CGFloat = 8
    private static let topInset: CGFloat = 10
    private static let nextImageWidth: CGFloat = 58
    private static let nextTitleWidth: CGFloat = 112
    private static let nextHorizontalInset: CGFloat = 8
    private static let nextVerticalInset: CGFloat = 5
    private static let nextCornerRadius: CGFloat = 8

    var body: some View {
        NowPlayingInformationLayout {
            information
            actions
        }
        .padding(.top, Self.topInset)
        .overlay(alignment: .top) { Divider().accessibilityHidden(true) }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: Self.detailSpacing) {
            seasonName
            let title = ProgramPlaybackText.displayEpisodeTitle(episode, locale: locale)
            Text(title)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .help(ProgramPlaybackText.episodeMenuTitle(episode, locale: locale))
            metadata
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var seasonName: some View {
        if let synopsis = ProgramPlaybackText.synopsis(season) {
            Button {
                isSynopsisPresented = true
            } label: {
                HStack(spacing: Self.detailSpacing) {
                    Text(season.title)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(text("简介"))
            .accessibilityHint(text("简介"))
            .popover(isPresented: $isSynopsisPresented, arrowEdge: .bottom) {
                ProgramSynopsisPopover(title: season.title, synopsis: synopsis)
            }
            .font(.callout.weight(.medium))
            .lineLimit(1)
        } else {
            Text(season.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder private var metadata: some View {
        let summary = ProgramPlaybackText.episodeMetadata(episode, locale: locale)
        if summary != nil || isPreview {
            HStack(spacing: Self.actionSpacing) {
                if isPreview {
                    Label(text("正在试看"), systemImage: "play.rectangle")
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if let summary {
                    Text(summary).monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var actions: some View {
        let index = season.episodes.firstIndex { $0.id == episode.id }
        let previous = index.flatMap { $0 > 0 ? season.episodes[$0 - 1] : nil }
        let next = index.flatMap { $0 + 1 < season.episodes.count ? season.episodes[$0 + 1] : nil }
        return HStack(spacing: Self.actionSpacing) {
            if let previous {
                let label = text("上一集")
                let destination = ProgramPlaybackText.episodeMenuTitle(previous, locale: locale)
                let hint = "\(label) · \(destination)"
                Button {
                    onSelect(previous)
                } label: {
                    Label(label, systemImage: "backward.end.fill").labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .help(hint)
                .accessibilityHint(destination)
                .fixedSize()
            }
            if !season.episodes.isEmpty {
                ProgramEpisodePickerButton(
                    season: season,
                    selectedEpisodeID: episode.id,
                    selectionState: selectionState,
                    imageLoader: imageLoader,
                    onSelect: onSelect
                )
                .fixedSize()
            }
            if let next {
                nextButton(next)
            }
        }
        .controlSize(.large)
    }

    private func nextButton(_ next: ProgramEpisode) -> some View {
        let label = text("下一集")
        let title = ProgramPlaybackText.displayEpisodeTitle(next, locale: locale)
        let destination = ProgramPlaybackText.episodeMenuTitle(next, locale: locale)
        let hint = "\(label) · \(destination)"
        let eyebrow =
            next.shortTitle.flatMap(Int64.init).map {
                "\(label) · \($0.formatted(.number.grouping(.never).locale(locale)))"
            } ?? label
        let shape = RoundedRectangle(cornerRadius: Self.nextCornerRadius)
        return Button {
            onSelect(next)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Self.actionSpacing) {
                    ProgramEpisodeThumbnail(episode: next, imageLoader: imageLoader)
                        .frame(width: Self.nextImageWidth)
                    VStack(alignment: .leading, spacing: Self.detailSpacing / 2) {
                        Text(eyebrow).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                    }
                    .frame(width: Self.nextTitleWidth, alignment: .leading)
                    Image(systemName: "forward.end.fill").font(.caption).foregroundStyle(.tint)
                }
                .fixedSize(horizontal: true, vertical: false)
                Label(label, systemImage: "forward.end.fill")
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, Self.nextHorizontalInset)
            .padding(.vertical, Self.nextVerticalInset)
            .background {
                shape.fill(.quaternary)
                    .overlay { shape.strokeBorder(.primary.opacity(0.13)) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(destination)
        .help(hint)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        ProgramPlaybackText.localized(key, locale: locale)
    }
}

/// 根据操作区的实际宽度摆放同一组信息与按钮；跨过窄窗断点时保留弹出面板的锚点与焦点。
private struct NowPlayingInformationLayout: Layout {
    private static let columnSpacing: CGFloat = 24
    private static let rowSpacing: CGFloat = 12
    private static let minimumTitleWidth: CGFloat = 228

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        frames(for: proposal.width, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let layout = frames(for: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, [layout.information, layout.actions]) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(
        for proposedWidth: CGFloat?,
        subviews: Subviews
    ) -> (size: CGSize, information: CGRect, actions: CGRect) {
        guard subviews.count == 2 else { return (.zero, .zero, .zero) }
        let idealActionsWidth = subviews[1].sizeThatFits(.unspecified).width
        let inlineMinimum = Self.minimumTitleWidth + Self.columnSpacing + idealActionsWidth
        let width = proposedWidth.flatMap { $0.isFinite ? max(0, $0) : nil } ?? inlineMinimum
        let inline = width >= inlineMinimum
        let actionsWidth = min(idealActionsWidth, width)
        let informationWidth = inline ? width - actionsWidth - Self.columnSpacing : width
        let informationHeight = subviews[0].sizeThatFits(
            .init(width: informationWidth, height: nil)
        ).height
        let actionsHeight = subviews[1].sizeThatFits(.init(width: actionsWidth, height: nil)).height
        if inline {
            let height = max(informationHeight, actionsHeight)
            return (
                CGSize(width: width, height: height),
                CGRect(
                    x: 0,
                    y: (height - informationHeight) / 2,
                    width: informationWidth,
                    height: informationHeight
                ),
                CGRect(
                    x: width - actionsWidth,
                    y: (height - actionsHeight) / 2,
                    width: actionsWidth,
                    height: actionsHeight
                )
            )
        }
        let actionsY = informationHeight + Self.rowSpacing
        return (
            CGSize(width: width, height: actionsY + actionsHeight),
            CGRect(x: 0, y: 0, width: width, height: informationHeight),
            CGRect(x: 0, y: actionsY, width: actionsWidth, height: actionsHeight)
        )
    }
}

/// 播放器与选集侧栏共用的简介浮层；展开状态归各自的入口。
struct ProgramSynopsisPopover: View {
    let title: String
    let synopsis: String

    private static let width: CGFloat = 320
    private static let maximumTextHeight: CGFloat = 220
    private static let inset: CGFloat = 16
    private static let spacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .vertical) {
                synopsisText.fixedSize(horizontal: false, vertical: true)
                ScrollView { synopsisText }
            }
            .frame(maxHeight: Self.maximumTextHeight)
        }
        .padding(Self.inset)
        .frame(width: Self.width)
    }

    private var synopsisText: some View {
        Text(synopsis)
            .font(.callout)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 复用侧栏选集的原生弹出面板；只持有面板显隐，选择经外层打开。
struct ProgramEpisodePickerButton: View {
    @Environment(\.locale) private var locale
    @State private var isPresented = false
    let season: ProgramSeason
    let selectedEpisodeID: Int64?
    let selectionState: ProgramEpisodeSelectionState
    let imageLoader: any NativeVideoImageLoading
    let onSelect: (ProgramEpisode) -> Void

    private static let width: CGFloat = 320
    private static let maximumHeight: CGFloat = 432
    private static let headerHeight: CGFloat = 48
    /// 每个条目预留两行标题和一行资料；长列表达到上限后滚动。
    private static let rowHeightAllowance: CGFloat = 64

    var body: some View {
        let label = ProgramPlaybackText.localized("选集", locale: locale)
        Button {
            isPresented = true
        } label: {
            Label(label, systemImage: "list.bullet.rectangle")
        }
        .buttonStyle(.bordered)
        .help(label)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            ProgramEpisodeSidebarContent(
                season: season,
                selectedEpisodeID: selectedEpisodeID,
                selectionState: selectionState,
                imageLoader: imageLoader,
                showsWorkHeader: false,
                onSelectEpisode: selectEpisode
            )
            .frame(
                width: Self.width,
                height: min(
                    Self.maximumHeight,
                    Self.headerHeight + CGFloat(season.episodes.count) * Self.rowHeightAllowance
                )
            )
        }
    }

    private func selectEpisode(_ id: Int64) {
        // 当前集在选集里仍可按下，用于关闭面板，播放位置留给当前播放器。
        if id == selectedEpisodeID {
            isPresented = false
            return
        }
        guard let episode = season.episodes.first(where: { $0.id == id }) else { return }
        isPresented = false
        onSelect(episode)
    }
}
