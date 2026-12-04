import BiliApplication
import Observation

/// 持有窗口的弹幕显示设置；弹幕会话、缓存和渲染由 presentation port 管理。
///
/// `reset` 停止整条会话，显示设置留给窗口内下一条视频。
@MainActor
@Observable
public final class DanmakuControlsViewModel: AccountRevalidationParticipant {
    /// 用户可以独立设置的三种弹幕位置；可见组合归弹幕控制模型。
    enum DisplayMode: CaseIterable, Hashable {
        case scrolling
        case top
        case bottom
    }

    public private(set) var isEnabled = true
    private var visibleModes = Set(DisplayMode.allCases)
    public private(set) var speedLevel: DanmakuSpeedLevel
    public private(set) var opacity: DanmakuOpacity
    public private(set) var displayArea: DanmakuDisplayArea
    public private(set) var density: DanmakuDensity
    public private(set) var mergesDuplicates: Bool
    public private(set) var authenticationRevalidationGeneration = 0

    public var showsScrolling: Bool { isVisible(.scrolling) }
    public var showsTop: Bool { isVisible(.top) }
    public var showsBottom: Bool { isVisible(.bottom) }

    var hasMultipleVisibleModes: Bool { visibleModes.count > 1 }

    public var canAdjustDensity: Bool {
        displayArea == .full
    }

    @ObservationIgnored
    private let presentation: any DanmakuSessionControlling
    @ObservationIgnored
    private let saveSpeedLevel: @MainActor (DanmakuSpeedLevel) -> Void
    @ObservationIgnored
    private let saveOpacity: @MainActor (DanmakuOpacity) -> Void
    @ObservationIgnored
    private let saveDisplayArea: @MainActor (DanmakuDisplayArea) -> Void
    @ObservationIgnored
    private let saveDensity: @MainActor (DanmakuDensity) -> Void
    @ObservationIgnored
    private let saveMergesDuplicates: @MainActor (Bool) -> Void

    public init(
        presentation: any DanmakuSessionControlling,
        initialSpeedLevel: DanmakuSpeedLevel = .default,
        initialOpacity: DanmakuOpacity = .fullyOpaque,
        initialDisplayArea: DanmakuDisplayArea = .default,
        initialDensity: DanmakuDensity = .default,
        initialMergesDuplicates: Bool = DanmakuDuplicateMerging.defaultIsEnabled,
        saveSpeedLevel: @escaping @MainActor (DanmakuSpeedLevel) -> Void = { _ in },
        saveOpacity: @escaping @MainActor (DanmakuOpacity) -> Void = { _ in },
        saveDisplayArea: @escaping @MainActor (DanmakuDisplayArea) -> Void = { _ in },
        saveDensity: @escaping @MainActor (DanmakuDensity) -> Void = { _ in },
        saveMergesDuplicates: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.presentation = presentation
        self.speedLevel = initialSpeedLevel
        self.opacity = initialOpacity
        self.displayArea = initialDisplayArea
        self.density = initialDensity
        self.mergesDuplicates = initialMergesDuplicates
        self.saveSpeedLevel = saveSpeedLevel
        self.saveOpacity = saveOpacity
        self.saveDisplayArea = saveDisplayArea
        self.saveDensity = saveDensity
        self.saveMergesDuplicates = saveMergesDuplicates
        presentation.setSpeedLevel(initialSpeedLevel)
        presentation.setOpacity(initialOpacity)
        presentation.setDisplayArea(initialDisplayArea)
        presentation.setDensity(initialDensity)
        presentation.setMergesDuplicates(initialMergesDuplicates)
        presentation.setAuthenticationInvalidationHandler { [weak self] in
            self?.authenticationRevalidationGeneration &+= 1
        }
    }

    public func selectVideo(_ identity: PlaybackItemIdentity) {
        presentation.start(for: identity)
    }

    public func reset() {
        presentation.stop()
    }

    public func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        presentation.setEnabled(enabled)
    }

    @discardableResult
    public func toggleEnabled() -> Bool {
        setEnabled(!isEnabled)
        return isEnabled
    }

    public func setShowsScrolling(_ shows: Bool) {
        setVisible(shows, for: .scrolling)
    }

    public func setShowsTop(_ shows: Bool) {
        setVisible(shows, for: .top)
    }

    public func setShowsBottom(_ shows: Bool) {
        setVisible(shows, for: .bottom)
    }

    func isVisible(_ mode: DisplayMode) -> Bool {
        visibleModes.contains(mode)
    }

    /// 面板与写入共用这一条规则，让总开关保持「至少显示一种」的含义。
    func canChangeVisibility(of mode: DisplayMode) -> Bool {
        hasMultipleVisibleModes || !isVisible(mode)
    }

    func setVisible(_ visible: Bool, for mode: DisplayMode) {
        guard isVisible(mode) != visible, canChangeVisibility(of: mode) else { return }
        if visible {
            visibleModes.insert(mode)
        } else {
            visibleModes.remove(mode)
        }
        presentation.setModeVisibility(
            scrolling: showsScrolling,
            top: showsTop,
            bottom: showsBottom
        )
    }

    public func setSpeedLevel(_ speedLevel: DanmakuSpeedLevel) {
        guard self.speedLevel != speedLevel else { return }
        self.speedLevel = speedLevel
        presentation.setSpeedLevel(speedLevel)
        saveSpeedLevel(speedLevel)
    }

    public func setOpacity(_ value: Double) {
        guard let opacity = DanmakuOpacity(value), self.opacity != opacity else {
            return
        }
        self.opacity = opacity
        presentation.setOpacity(opacity)
        saveOpacity(opacity)
    }

    public func setDisplayArea(_ displayArea: DanmakuDisplayArea) {
        guard self.displayArea != displayArea else { return }
        self.displayArea = displayArea
        presentation.setDisplayArea(displayArea)
        saveDisplayArea(displayArea)
    }

    public func setDensity(_ density: DanmakuDensity) {
        guard canAdjustDensity, self.density != density else { return }
        self.density = density
        presentation.setDensity(density)
        saveDensity(density)
    }

    public func setMergesDuplicates(_ merges: Bool) {
        guard mergesDuplicates != merges else { return }
        mergesDuplicates = merges
        presentation.setMergesDuplicates(merges)
        saveMergesDuplicates(merges)
    }
}
