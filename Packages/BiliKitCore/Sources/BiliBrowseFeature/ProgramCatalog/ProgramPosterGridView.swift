import BiliModels
import BiliUI
import BiliVideoCollectionUI
import SwiftUI

/// 目录的位置随分类保存；打开节目时额外记录持有焦点的卡片，恢复后即消费该焦点。
struct ProgramPosterReadingPosition {
    var anchorID: String?
    var focusedItemID: String?
}

/// 目录与搜索共用的竖版海报网格；持有回顶按钮、滚动与卡片焦点，翻页和作品导航归调用方。
struct ProgramPosterGridView: View {
    let items: [ProgramCatalogItem]
    let pagination: FeedPaginationPresentation
    let gridHost: NativeVideoGridHostContext
    var readingPosition: Binding<ProgramPosterReadingPosition>? = nil
    let loadMore: () -> Void
    let onOpen: (ProgramReference) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedItem: String?
    @State private var pendingFocusID: String?
    @State private var position = ScrollPosition(idType: String.self, edge: .top)
    @State private var showsScrollToTop = false
    /// 滚动中只记录最近位置，停止或拆除时才同步给窗口，避免按帧重新计算窗口布局。
    @State private var observedOffset: CGFloat?
    @State private var observedResetID: UInt64?

    /// 目录与搜索海报都对齐视频网格的首列。
    static let contentInset = CardGridGeometry.video.contentPadding

    var body: some View {
        ScrollView {
            ProgramPosterGridLayout {
                ForEach(items) { item in
                    ProgramPosterCard(
                        item: item,
                        imageLoader: gridHost.imageLoader,
                        focusedItem: $focusedItem
                    ) { open(item) }
                    .task(id: pendingFocusID) {
                        guard pendingFocusID == item.id else { return }
                        // 海报由懒布局挂载，等该格加入后再交回焦点。
                        await Task.yield()
                        guard !Task.isCancelled, pendingFocusID == item.id else { return }
                        focusedItem = item.id
                        pendingFocusID = nil
                    }
                }
            }
            if let tail = pagination.tailIdentity {
                Color.clear
                    .frame(height: 1)
                    .accessibilityHidden(true)
                    .onScrollVisibilityChange { visible in
                        if visible { loadMore() }
                    }
                    .id(tail)
            }
        }
        .scrollPosition($position, anchor: .top)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, offset in
            observedOffset = offset
            let showsButton = offset >= NativeScrollToTopButton.visibilityOffset
            if showsButton != showsScrollToTop {
                withAnimation(
                    reduceMotion ? nil : .easeInOut(duration: OverlayFadePolicy.durationSeconds)
                ) {
                    showsScrollToTop = showsButton
                }
            }
        }
        .onScrollPhaseChange { _, phase in
            if phase == .idle { persistPosition() }
        }
        .onChange(of: gridHost.scrollReset.wrappedValue, initial: true) { _, reset in
            if reset.requestID != reset.acknowledgedRequestID {
                position.scrollTo(edge: .top)
                observedOffset = 0
                showsScrollToTop = false
                pendingFocusID = nil
                readingPosition?.wrappedValue = ProgramPosterReadingPosition()
                gridHost.scrollOffsetY.wrappedValue = 0
                gridHost.scrollReset.wrappedValue.acknowledgedRequestID = reset.requestID
            } else if observedResetID == nil {
                restorePosition()
            }
            observedResetID = reset.requestID
        }
        .onDisappear(perform: persistPosition)
        .overlay(alignment: .bottomTrailing) {
            if showsScrollToTop {
                FloatingIconButton(
                    "arrow.up",
                    label: BrowseFeatureStrings.localized("返回顶部", locale: locale),
                    action: scrollToTop
                )
                .frame(
                    width: NativeScrollToTopButton.Geometry.buttonSize,
                    height: NativeScrollToTopButton.Geometry.buttonSize
                )
                .background(.background, in: Circle())
                .padding(NativeScrollToTopButton.Geometry.edgeInset)
                .transition(.opacity)
            }
        }
    }

    private func scrollToTop() {
        // 主动回顶时不再尝试把焦点交给尚未挂载的旧卡片。
        pendingFocusID = nil
        withAnimation(reduceMotion ? nil : .easeOut) {
            position.scrollTo(edge: .top)
        }
        if reduceMotion {
            // 直接跳转不一定经过滚动阶段，沿用同一持久化入口立即保存顶部。
            observedOffset = 0
            showsScrollToTop = false
            persistPosition()
        }
    }

    private func restorePosition() {
        guard let readingPosition else {
            position.scrollTo(y: gridHost.scrollOffsetY.wrappedValue)
            return
        }
        var saved = readingPosition.wrappedValue
        let focus = saved.focusedItemID.flatMap { id in
            items.contains(where: { $0.id == id }) ? id : nil
        }
        if let target = focus ?? saved.anchorID, items.contains(where: { $0.id == target }) {
            pendingFocusID = focus
            position.scrollTo(id: target, anchor: .top)
        }
        if saved.focusedItemID != nil {
            saved.focusedItemID = nil
            readingPosition.wrappedValue = saved
        }
    }

    private func persistPosition() {
        let reset = gridHost.scrollReset.wrappedValue
        guard let observedOffset, observedResetID == reset.requestID,
            reset.requestID == reset.acknowledgedRequestID
        else { return }
        guard let readingPosition else {
            gridHost.scrollOffsetY.wrappedValue = observedOffset
            return
        }
        var saved = readingPosition.wrappedValue
        if observedOffset == 0, position.edge == .top || position.isPositionedByUser {
            saved.anchorID = nil
        } else if let id = position.viewID(type: String.self) {
            saved.anchorID = id
        }
        readingPosition.wrappedValue = saved
    }

    private func open(_ item: ProgramCatalogItem) {
        persistPosition()
        if let readingPosition {
            var saved = readingPosition.wrappedValue
            saved.focusedItemID = focusedItem == item.id ? item.id : nil
            if saved.anchorID == nil, (observedOffset ?? 0) > 0 {
                saved.anchorID = item.id
            }
            readingPosition.wrappedValue = saved
        }
        onOpen(item.reference)
    }
}

/// 目录首载时以真实卡片的列宽、封面比例和标题高度占住版面；加载阶段与公告由目录视图提供。
struct ProgramPosterGridSkeleton: View {
    let loadingLabel: String

    /// 在常用窗口宽度下覆盖前几行，避免为未加载结果绘制整页占位。
    private static let placeholderCount = 18

    var body: some View {
        ScrollView {
            ProgramPosterGridLayout {
                ForEach(0..<Self.placeholderCount, id: \.self) { _ in
                    ProgramPosterCardLayout(title: "MMMMMMMM", metadata: "MMMMM") {
                        Rectangle().fill(.quaternary)
                    }
                    .redacted(reason: .placeholder)
                }
            }
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loadingLabel)
    }
}

private struct ProgramPosterGridLayout<Content: View>: View {
    @ViewBuilder let content: () -> Content

    private static var cardMinimumWidth: CGFloat { 148 }
    private static var columnSpacing: CGFloat { 18 }
    private static var rowSpacing: CGFloat { 20 }

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(minimum: Self.cardMinimumWidth),
                    spacing: Self.columnSpacing,
                    alignment: .top
                )
            ],
            alignment: .leading,
            spacing: Self.rowSpacing,
            content: content
        )
        .scrollTargetLayout()
        .padding([.horizontal, .bottom], ProgramPosterGridView.contentInset)
        .padding(.top, CardGridGeometry.topContentPadding)
    }
}

/// 节目海报、标题与远端提供的进度或类型；卡片持有悬停状态，焦点归网格，导航归网格的调用方。
private struct ProgramPosterCard: View {
    let item: ProgramCatalogItem
    let imageLoader: any NativeVideoImageLoading
    let focusedItem: FocusState<String?>.Binding
    let onOpen: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false
    private static let focusRadius: CGFloat = 11
    private static let focusOutset: CGFloat = 3
    private static let focusLineWidth: CGFloat = 2
    private static let hoverLineWidth: CGFloat = 1

    private var isFocused: Bool { focusedItem.wrappedValue == item.id }

    var body: some View {
        let title = normalized(item.title)
        let subtitle = supportingText(item.subtitle, excluding: [title])
        let badge = supportingText(item.badge, excluding: [title, subtitle].compactMap { $0 })
        let details = [subtitle, badge].compactMap { $0 }
        Button(action: onOpen) {
            ProgramPosterCardLayout(title: title, metadata: subtitle, badge: badge) {
                NativeVideoImageView(
                    url: BiliImageThumbnail.url(item.coverURL, size: .programPoster),
                    kind: .cover,
                    imageLoader: imageLoader
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused(focusedItem, equals: item.id)
        .onHover { isHovered = $0 }
        .onKeyPress(.return) {
            guard isFocused else { return .ignored }
            onOpen()
            return .handled
        }
        .overlay {
            if isFocused || isHovered {
                RoundedRectangle(cornerRadius: Self.focusRadius)
                    .strokeBorder(
                        outlineColor,
                        lineWidth: isFocused ? Self.focusLineWidth : Self.hoverLineWidth
                    )
                    .padding(-Self.focusOutset)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(details.joined(separator: " · "))
        .help(([title] + details).joined(separator: " · "))
    }

    private var outlineColor: Color {
        if isFocused { return contrast == .increased ? .primary : .accentColor }
        return .primary.opacity(contrast == .increased ? 0.7 : 0.28)
    }

    private func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func supportingText(_ value: String?, excluding labels: [String]) -> String? {
        guard let value else { return nil }
        let text = normalized(value)
        // 只去掉同值。不同的进度与资格信息可能同时有用，不能按包含关系删减。
        guard !text.isEmpty,
            !labels.contains(where: { text.caseInsensitiveCompare($0) == .orderedSame })
        else {
            return nil
        }
        return text
    }
}

private struct ProgramPosterCardLayout<Poster: View>: View {
    let title: String
    let metadata: String?
    var badge: String? = nil
    @ViewBuilder let poster: () -> Poster

    @Environment(\.colorSchemeContrast) private var contrast
    private static var posterRadius: CGFloat { 8 }
    private static var posterBorderWidth: CGFloat { 1 }
    private static var captionSpacing: CGFloat { 3 }
    private static var captionTopInset: CGFloat { 7 }
    private static var badgeInset: CGFloat { 6 }
    private static var badgeHorizontalPadding: CGFloat { 5 }
    private static var badgeVerticalPadding: CGFloat { 3 }
    private static var badgeRadius: CGFloat { 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.captionTopInset) {
            let shape = RoundedRectangle(cornerRadius: Self.posterRadius)
            Color.clear
                .aspectRatio(BiliImageThumbnail.Size.programPoster.aspectRatio, contentMode: .fit)
                .overlay(content: poster)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, Self.badgeHorizontalPadding)
                            .padding(.vertical, Self.badgeVerticalPadding)
                            .background(
                                .black.opacity(contrast == .increased ? 0.9 : 0.74),
                                in: .rect(cornerRadius: Self.badgeRadius)
                            )
                            .padding([.top, .horizontal], Self.badgeInset)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    shape.strokeBorder(
                        .primary.opacity(contrast == .increased ? 0.6 : 0.12),
                        lineWidth: Self.posterBorderWidth
                    )
                }

            VStack(alignment: .leading, spacing: Self.captionSpacing) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)

                // 即使远端没给进度，也保留一行的高度；首载占位和同排卡片共用这条基线。
                Text(metadata ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
