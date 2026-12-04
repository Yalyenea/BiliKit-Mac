import BiliModels
import Foundation

/// 资料库不可用卡片（稍后再看、收藏夹）共用的文字：不可用原因的角标与缺标题时的占位标题，只在这里。
enum LibraryUnavailabilityFormatting {
    /// 番剧与影视用接口给的分类原文（如“电影”），没有分类时写“番剧”；课程、合集、音频各写类别；未知类型写“不支持”；
    /// 失效写“已失效”。
    static func reason(
        _ unavailability: LibraryItemUnavailability,
        locale: Locale = .current
    ) -> String {
        switch unavailability {
        case .pgc(let label):
            programLabel(label, locale: locale)
        case .course:
            LibraryFeatureStrings.localized("课程", locale: locale)
        case .collection:
            LibraryFeatureStrings.localized("合集", locale: locale)
        case .audio:
            LibraryFeatureStrings.localized("音频", locale: locale)
        case .unsupported:
            LibraryFeatureStrings.localized("不支持", locale: locale)
        case .invalid:
            LibraryFeatureStrings.localized("已失效", locale: locale)
        }
    }

    /// 可打开的节目和没有定位标识的节目共享服务器分类文案。
    static func programLabel(_ label: String?, locale: Locale) -> String {
        label ?? LibraryFeatureStrings.localized("番剧", locale: locale)
    }

    /// 不可用条目缺标题时的占位：失效写“已失效视频”，其余写“无标题视频”。
    ///
    /// 普通稿件总有标题；番剧和影视的资料库条目可能缺标题。
    static func placeholderTitle(
        _ unavailability: LibraryItemUnavailability?,
        locale: Locale = .current
    ) -> String {
        switch unavailability {
        case .invalid:
            LibraryFeatureStrings.localized("已失效视频", locale: locale)
        case .pgc, .course, .collection, .audio, .unsupported, nil:
            LibraryFeatureStrings.localized("无标题视频", locale: locale)
        }
    }
}
