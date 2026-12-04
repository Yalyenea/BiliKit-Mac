import BiliModels
import BiliUI
import BiliVideoCollectionUI
import Foundation

/// 观看历史卡片的已格式化文字、缩略图地址、可用性与读屏标签，由列表网格映射为原生卡片（`nativeCard`）。
///
/// 进度、观看时间与设备文案在这里格式化。视频与可定位的节目显示进度，专栏显示「专栏」。打不开的条目由角标与读屏说明原因；
/// 作者或头像缺失时省略对应位置。卡片 ID 是条目的 `id`。
public struct WatchHistoryCardPresentation: Sendable, Equatable {
    public let id: String
    public let title: String
    public let coverURL: URL?
    public let avatarURL: URL?
    public let showsAvatar: Bool
    public let coverTrailingText: String?
    public let footerLeadingText: String
    public let footerTrailingText: String
    /// 日期前的观看设备图标（SF Symbol 名）；设备未知时为 nil。
    public let footerTrailingSymbolName: String?
    /// 不可用的原因（角标文字）；能打开时为 nil。
    public let unavailableReason: String?
    public let accessibilityLabel: String
    private let coverProgressFraction: Double?
    private let isProgram: Bool
    /// UP 主入口；MID 无效（不可用条目常见 0）时由 `NativeVideoCardPresentation` 丢弃。
    let owner: NativeVideoCardOwner?

    public init(item: WatchHistoryItem, locale: Locale = InterfaceLocale.current) {
        let viewedAt = LibraryCardFormatting.timestamp(item.viewedAt, locale: locale)
        let coverText: String?
        let spokenKind: String?
        let reason: String?
        let programLabel: String?
        let fraction: Double?
        switch item.content {
        case .video(_, let progressSeconds, let durationSeconds, _):
            let progress = LibraryCardFormatting.progress(
                progressSeconds: progressSeconds,
                durationSeconds: durationSeconds,
                locale: locale
            )
            coverText = progress
            fraction = VideoDurationFormatting.inProgressFraction(
                positionSeconds: progressSeconds,
                durationSeconds: durationSeconds
            )
            spokenKind = LibraryFeatureStrings.localized("观看进度 \(progress)", locale: locale)
            reason = nil
            programLabel = nil
        case .program(let program, let progressSeconds, let durationSeconds):
            let label = LibraryUnavailabilityFormatting.programLabel(program.label, locale: locale)
            programLabel = label
            if let progressSeconds, let durationSeconds {
                let progress = LibraryCardFormatting.progress(
                    progressSeconds: progressSeconds,
                    durationSeconds: durationSeconds,
                    locale: locale
                )
                coverText = progress
                fraction = VideoDurationFormatting.inProgressFraction(
                    positionSeconds: progressSeconds,
                    durationSeconds: durationSeconds
                )
                spokenKind = LibraryFeatureStrings.localized("观看进度 \(progress)", locale: locale)
            } else {
                coverText = label
                spokenKind = nil
                fraction = nil
            }
            reason = nil
        case .article:
            coverText = LibraryFeatureStrings.localized("专栏", locale: locale)
            spokenKind = coverText
            reason = nil
            programLabel = nil
            fraction = nil
        case .unavailable(let unavailability):
            coverText = nil
            reason = LibraryUnavailabilityFormatting.reason(unavailability, locale: locale)
            spokenKind = reason
            programLabel = nil
            fraction = nil
        }
        id = item.id
        title = item.title
        coverURL = BiliImageThumbnail.url(item.coverURL, size: .videoCover)
        avatarURL = BiliImageThumbnail.url(item.owner?.avatarURL, size: .avatar)
        showsAvatar = item.owner?.avatarURL != nil
        coverTrailingText = coverText
        coverProgressFraction = fraction
        footerLeadingText = item.owner?.name ?? ""
        owner = item.owner.map { NativeVideoCardOwner(memberID: $0.id, name: $0.name) }
        footerTrailingText = viewedAt
        footerTrailingSymbolName = item.device.map(WatchHistoryCardFormatting.symbolName)
        unavailableReason = reason
        isProgram = programLabel != nil
        accessibilityLabel = ListFormatter.localizedString(
            byJoining: [
                item.title,
                programLabel,
                spokenKind,
                item.owner?.name,
                viewedAt,
                item.device.map { WatchHistoryCardFormatting.deviceLabel($0, locale: locale) }
            ].compactMap(\.self)
        )
    }

    var nativeCard: NativeVideoCardPresentation {
        NativeVideoCardPresentation(
            id: id,
            title: title,
            coverURL: coverURL,
            avatarURL: avatarURL,
            showsAvatar: showsAvatar,
            coverTrailingText: coverTrailingText,
            coverProgressFraction: coverProgressFraction,
            footerLeadingText: footerLeadingText,
            footerTrailingText: footerTrailingText,
            footerTrailingSymbolName: footerTrailingSymbolName,
            accessibilityLabel: accessibilityLabel,
            availability: unavailableReason.map { .unavailable(badge: $0) } ?? .available,
            isProgram: isProgram,
            owner: owner
        )
    }
}

/// 观看历史卡片特有的文字规则：观看设备的图标与读屏说明；进度与观看时间见 `LibraryCardFormatting`。
enum WatchHistoryCardFormatting {
    static func symbolName(_ device: WatchHistoryDevice) -> String {
        switch device {
        case .phone: "smartphone"
        case .pad: "ipad"
        case .web: "desktopcomputer"
        case .tv: "tv"
        }
    }

    static func deviceLabel(_ device: WatchHistoryDevice, locale: Locale = .current) -> String {
        switch device {
        case .phone: LibraryFeatureStrings.localized("在手机上观看", locale: locale)
        case .pad: LibraryFeatureStrings.localized("在平板上观看", locale: locale)
        case .web: LibraryFeatureStrings.localized("在网页上观看", locale: locale)
        case .tv: LibraryFeatureStrings.localized("在电视上观看", locale: locale)
        }
    }
}
