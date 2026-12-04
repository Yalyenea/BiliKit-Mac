import BiliApplication
import BiliBrowseFeature
import Foundation
import SwiftUI

/// 搜索结果上方的条件条；只读取已提交的查询与筛选，清除动作交回搜索会话。
struct SearchResultsContext: View {
    @Environment(\.locale) private var locale
    private let session: VideoSearchSession
    private let previousQuery: String?
    private let showsVideosOnly: Bool
    private let publication: (filter: VideoPublicationFilter, range: VideoPublicationTimeRange)?
    private let duration: VideoDurationFilter?

    private static let horizontalInset: CGFloat = 16
    private static let verticalInset: CGFloat = 6
    private static let itemSpacing: CGFloat = 7
    private static let chipInset: CGFloat = 8
    private static let chipSpacing: CGFloat = 2
    private static let chipButtonWidth: CGFloat = 20
    private static let chipHeight: CGFloat = 22
    /// 与结果区对接时预留一行；查询和筛选文字过长时截断，不改变结果区的起点。
    static let height = chipHeight + verticalInset * 2

    init?(session: VideoSearchSession) {
        guard let submitted = session.submittedCriteria else { return nil }

        let draft = SearchText.normalized(session.draft)
        let previousQuery = !draft.isEmpty && draft != submitted.query ? submitted.query : nil
        let video =
            if case .video(let criteria) = submitted { criteria } else {
                nil as VideoSearchCriteria?
            }
        let showsVideosOnly = session.category == .all && video != nil
        let publication = video?.publicationRange.map { (session.appliedPublicationFilter, $0) }
        let duration = video.flatMap { $0.duration == .all ? nil : $0.duration }
        guard previousQuery != nil || showsVideosOnly || publication != nil || duration != nil
        else {
            return nil
        }

        self.session = session
        self.previousQuery = previousQuery
        self.showsVideosOnly = showsVideosOnly
        self.publication = publication
        self.duration = duration
    }

    var body: some View {
        HStack(spacing: Self.itemSpacing) {
            if let previousQuery {
                let label = text("“\(previousQuery)” 的结果")
                Text(label)
                    .truncationMode(.middle)
                    .help(label)
            }
            if showsVideosOnly {
                Text(text("仅显示视频"))
                    .layoutPriority(1)
            }
            if let publication {
                filterChip(
                    publicationTitle(filter: publication.filter, range: publication.range),
                    clearTitle: text("清除发布日期筛选"),
                    clear: session.clearPublicationFilter
                )
                .layoutPriority(2)
            }
            if let duration {
                filterChip(
                    duration.localizedTitle(locale: locale),
                    clearTitle: text("清除时长筛选"),
                    clear: session.clearDurationFilter
                )
                .layoutPriority(2)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Self.horizontalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
    }

    private func filterChip(
        _ title: String,
        clearTitle: String,
        clear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Self.chipSpacing) {
            Text(title)
                .help(title)
                .accessibilityHidden(true)

            Button(action: clear) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .frame(width: Self.chipButtonWidth, height: Self.chipHeight)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help(clearTitle)
            .accessibilityLabel(clearTitle)
            .accessibilityValue(title)
        }
        .padding(.leading, Self.chipInset)
        .background(.quaternary, in: Capsule())
    }

    private func publicationTitle(
        filter: VideoPublicationFilter,
        range: VideoPublicationTimeRange
    ) -> String {
        guard filter == .custom else { return filter.localizedTitle(locale: locale) }
        // 已提交查询的结束时间是最后一天的最后一秒；用冻结范围显示应用时的起止日期。
        let start = Date(timeIntervalSince1970: TimeInterval(range.beginTimestamp))
        let end = Date(timeIntervalSince1970: TimeInterval(range.endTimestamp))
        return Date.IntervalFormatStyle(date: .numeric, time: .omitted)
            .locale(locale)
            .format(start..<end)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        AppStrings.localized(key, locale: locale)
    }
}
