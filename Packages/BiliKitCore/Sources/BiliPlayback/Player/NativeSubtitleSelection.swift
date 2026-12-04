@preconcurrency import AVFoundation
import Foundation

/// 只记当前节目的选轨指纹；同一 item 优先用系统属性列表，换源后按显示名和语言重新匹配。
struct NativeSubtitleSelectionPreference: Sendable {
    private let propertyListData: Data?
    private let match: MediaSelectionOptionMatch

    init(_ option: AVMediaSelectionOption) {
        propertyListData = try? PropertyListSerialization.data(
            fromPropertyList: option.propertyList(),
            format: .binary,
            options: 0
        )
        match = MediaSelectionOptionMatch(option)
    }

    func option(in group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        if let propertyListData,
            let propertyList = try? PropertyListSerialization.propertyList(
                from: propertyListData,
                options: [],
                format: nil
            ),
            let exact = group.mediaSelectionOption(withPropertyList: propertyList),
            exact.isPlayable
        {
            return exact
        }
        return match.option(in: group)
    }

    func remapped(in group: AVMediaSelectionGroup?) -> Self? {
        // 新清单的属性列表可能指向另一轨，用匹配到的新选项建立本 item 的记录。
        group.flatMap(match.option(in:)).map(Self.init)
    }
}

/// 引擎持有当前 item 的字幕选轨观察；换项前释放，引擎释放时也会通过 isolated deinit 注销。
///
/// 通知在主线程同步取样，避免菜单连续选择另一轨再关闭时只读到关闭。迟到的通知按 item 和 load 世代丢弃。
@MainActor
final class NativeSubtitleSelectionObservation {
    private let token: any NSObjectProtocol

    init(item: AVPlayerItem, engine: AVPlayerEngine) {
        let generation = engine.loadGeneration
        token = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.mediaSelectionDidChangeNotification,
            object: item,
            queue: .main
        ) { [weak engine, weak item] _ in
            MainActor.assumeIsolated {
                guard let engine, let item,
                    engine.loadGeneration == generation,
                    engine.player.currentItem === item,
                    let group = engine.mediaSelectionGroups.legible,
                    let option = item.currentMediaSelection.selectedMediaOption(in: group),
                    option.isPlayable
                else { return }
                engine.lastSubtitleSelection = NativeSubtitleSelectionPreference(option)
            }
        }
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

/// 原生字幕的开关与选项恢复；只写本 engine 的字幕切换操作 ID 与上次选中的字幕。
extension AVPlayerEngine {
    public func toggleNativeSubtitles() async -> NativeSubtitleToggleResult {
        guard !Task.isCancelled, isMediaSelectionReady else { return .superseded }
        guard let item = player.currentItem else {
            return .unavailable
        }
        let operationID = UUID()
        let generation = loadGeneration
        subtitleToggleOperationID = operationID
        defer {
            if subtitleToggleOperationID == operationID { subtitleToggleOperationID = nil }
        }

        func isCurrentOperation() -> Bool {
            !Task.isCancelled && subtitleToggleOperationID == operationID
                && loadGeneration == generation && player.currentItem === item
        }

        let group: AVMediaSelectionGroup?
        do {
            group = try await item.asset.loadMediaSelectionGroup(for: .legible)
        } catch {
            return isCurrentOperation() ? .unavailable : .superseded
        }
        guard isCurrentOperation() else { return .superseded }
        guard let group else { return .noTracks }

        if let selected = item.currentMediaSelection.selectedMediaOption(in: group) {
            guard group.allowsEmptySelection else { return .unavailable }
            lastSubtitleSelection = NativeSubtitleSelectionPreference(selected)
            item.select(nil, in: group)
            return .disabled
        }
        guard let option = Self.subtitleOption(in: group, restoring: lastSubtitleSelection)
        else { return .noTracks }
        item.select(option, in: group)
        lastSubtitleSelection = NativeSubtitleSelectionPreference(option)
        return .enabled(label: option.displayName)
    }

    /// 开启字幕时选哪一项：能恢复上次的选项就恢复，否则按系统偏好语言排序取第一项。
    ///
    /// 系统可能在字幕菜单里插入不在 BiliKit 目录里的翻译轨（例如有英文字幕时翻成界面语言），按系统排序取
    /// 字幕时可能选中它；没有公开 API 可以排除它。
    static func subtitleOption(
        in group: AVMediaSelectionGroup,
        restoring preference: NativeSubtitleSelectionPreference?
    ) -> AVMediaSelectionOption? {
        let playable = AVMediaSelectionGroup.playableMediaSelectionOptions(
            from: group.options
        )
        guard !playable.isEmpty else { return nil }
        if let restored = preference?.option(in: group) {
            return restored
        }
        let preferred = AVMediaSelectionGroup.mediaSelectionOptions(
            from: playable,
            filteredAndSortedAccordingToPreferredLanguages:
                Locale.preferredLanguages
        )
        return preferred.first ?? playable.first
    }
}
