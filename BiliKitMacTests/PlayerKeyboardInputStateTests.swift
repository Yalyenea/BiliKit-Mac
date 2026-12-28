import AppKit
import BiliPlayback
import Foundation
import Testing

@testable import BiliKit

/// 左右键短按跳转、长按临时变速且两者互斥，旧按键与生命周期取消不会结束新的按压。
///
/// 音量键的系统重复按间隔限速，离散快捷键不重复；本地监听仅接管来自播放窗口、未被当前焦点控件领走的按键。
struct PlayerKeyboardInputStateTests {
    @Test
    func shortAndLongPressAreMutuallyExclusiveAndRepeatIndependent() throws {
        var shortState = PlayerKeyboardInputState()
        let shortActions = shortState.keyDown(.right, isRepeat: false, timestamp: 0)
        let shortID = try scheduledPressID(shortActions)
        #expect(shortActions == [.scheduleLongPress(pressID: shortID)])
        #expect(shortState.keyDown(.right, isRepeat: true, timestamp: 0.1).isEmpty)
        #expect(
            shortState.keyUp(.right) == [
                .cancelLongPress(pressID: shortID),
                .seekBy(seconds: 5)
            ]
        )
        #expect(shortState.deadlineReached(pressID: shortID).isEmpty)

        var longState = PlayerKeyboardInputState()
        let longID = try scheduledPressID(
            longState.keyDown(.left, isRepeat: false, timestamp: 0)
        )
        #expect(
            longState.deadlineReached(pressID: longID) == [
                .beginMomentaryRate(rate: .slow, pressID: longID)
            ]
        )
        #expect(longState.keyUp(.left) == [.endMomentaryRate(pressID: longID)])
    }

    @Test
    func staleKeyUpAndLifecycleCancellationCannotEndNewPress() throws {
        var state = PlayerKeyboardInputState()
        let leftID = try scheduledPressID(
            state.keyDown(.left, isRepeat: false, timestamp: 0)
        )
        _ = state.deadlineReached(pressID: leftID)
        let rightActions = state.keyDown(.right, isRepeat: false, timestamp: 1)
        let rightID = try scheduledPressID(rightActions)
        #expect(
            rightActions == [
                .endMomentaryRate(pressID: leftID),
                .scheduleLongPress(pressID: rightID)
            ]
        )
        #expect(rightID != leftID)
        #expect(state.keyUp(.left).isEmpty)
        #expect(
            state.cancel() == [.cancelLongPress(pressID: rightID)]
        )
        #expect(state.keyDown(.right, isRepeat: true, timestamp: 2).isEmpty)
    }

    @Test
    func volumeAndDiscreteShortcutsHaveBoundedRepeatBehavior() {
        var state = PlayerKeyboardInputState()
        #expect(
            state.keyDown(.up, isRepeat: false, timestamp: 1)
                == [.adjustVolume(by: 0.05)]
        )
        #expect(state.keyDown(.up, isRepeat: true, timestamp: 1.04).isEmpty)
        #expect(
            state.keyDown(.up, isRepeat: true, timestamp: 1.08)
                == [.adjustVolume(by: 0.05)]
        )

        let cases: [(PlayerKeyboardShortcut, PlayerKeyboardInputState.Action)] = [
            (.playback, .togglePlayback),
            (.danmaku, .toggleDanmaku),
            (.subtitles, .toggleSubtitles),
            (.fullScreen, .toggleFullScreen)
        ]
        for (shortcut, action) in cases {
            #expect(state.shortcutKeyDown(shortcut, isRepeat: false) == [action])
            #expect(state.shortcutKeyDown(shortcut, isRepeat: true).isEmpty)
            _ = state.shortcutKeyUp(shortcut)
        }
    }

    @Test
    func detailWindowScopeCapturesOnlyAnEnabledUnmodifiedPlayerWindow() {
        #expect(
            PlayerKeyboardEventScope.captures(
                isEnabled: true,
                hasDisallowedModifier: false,
                eventMatchesCaptureWindow: true,
                focusedResponderOwnsKeys: false
            )
        )
    }

    /// 依次为：未启用、带修饰键、不是捕获窗口、焦点控件自行处理按键。
    @Test(
        arguments: [
            (false, false, true, false),
            (true, true, true, false),
            (true, false, false, false),
            (true, false, true, true)
        ]
    )
    func detailWindowScopeExcludesModifiersFocusedControlsAndOtherWindows(
        isEnabled: Bool,
        hasDisallowedModifier: Bool,
        eventMatchesCaptureWindow: Bool,
        focusedResponderOwnsKeys: Bool
    ) {
        #expect(
            !PlayerKeyboardEventScope.captures(
                isEnabled: isEnabled,
                hasDisallowedModifier: hasDisallowedModifier,
                eventMatchesCaptureWindow: eventMatchesCaptureWindow,
                focusedResponderOwnsKeys: focusedResponderOwnsKeys
            )
        )
    }

    @Test
    @MainActor
    func focusedActionsAndTextInputsOwnPlayerKeys() {
        let editableText = NSTextView()
        let editableField = NSTextField()
        let readOnlyText = NSTextView()
        readOnlyText.isEditable = false
        let selectableList = NSCollectionView()
        selectableList.isSelectable = true
        let disabledButton = NSButton()
        disabledButton.isEnabled = false

        func ownsKeys(_ responder: NSResponder?) -> Bool {
            PlayerKeyboardShortcutController.focusedResponderOwnsKeys(responder)
        }

        #expect(ownsKeys(editableText))
        #expect(ownsKeys(editableField))
        #expect(ownsKeys(NSButton()))
        #expect(!ownsKeys(disabledButton))
        #expect(!ownsKeys(selectableList))
        #expect(!ownsKeys(readOnlyText))
        #expect(!ownsKeys(NSView()))
        #expect(!ownsKeys(nil))
    }

    @Test
    @MainActor
    func playbackYieldsToFocusedCommentActionsAndLiveExcludesTheComposer() throws {
        let shortcuts = PlayerKeyboardShortcutController()
        let content = NSView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = content
        let player = NSView()
        content.addSubview(player)
        shortcuts.anchorView = player
        shortcuts.setPlayerFocusRoot(player, scope: .window)
        let pagerButton = FocusableCommentButton()
        content.addSubview(pagerButton)
        let threadAction = FocusableCommentAction()
        threadAction.setAccessibilityElement(true)
        threadAction.setAccessibilityRole(.button)
        content.addSubview(threadAction)

        let playerButton = FocusableCommentButton()
        player.addSubview(playerButton)
        var playbackToggles = 0
        var composerOpens = 0
        shortcuts.onTogglePlayback = {
            playbackToggles += 1
            return nil
        }
        shortcuts.onOpenDanmakuComposer = { composerOpens += 1 }
        shortcuts.startMonitoring()
        defer { shortcuts.stopMonitoring() }

        func sendActivationKeys() throws {
            // 事件只在本进程交给 AppKit，验证实际本地监听器，不依赖前台窗口或系统键盘设置。
            for (characters, keyCode): (String, UInt16) in [(" ", 49), ("\r", 36)] {
                for eventType: NSEvent.EventType in [.keyDown, .keyUp] {
                    let event = try #require(
                        NSEvent.keyEvent(
                            with: eventType,
                            location: .zero,
                            modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber,
                            context: nil,
                            characters: characters,
                            charactersIgnoringModifiers: characters,
                            isARepeat: false,
                            keyCode: keyCode
                        )
                    )
                    NSApp.sendEvent(event)
                }
            }
        }

        for action in [pagerButton as NSView, threadAction] {
            try #require(window.makeFirstResponder(action))
            try #require(window.firstResponder === action)
            #expect(shortcuts.yieldsToFocusedResponder(in: window))
            try sendActivationKeys()
        }
        #expect(playbackToggles == 0)
        #expect(composerOpens == 0)

        try #require(window.makeFirstResponder(playerButton))
        #expect(!shortcuts.yieldsToFocusedResponder(in: window))
        try sendActivationKeys()
        #expect(playbackToggles == 1)
        #expect(composerOpens == 1)

        shortcuts.setPlayerFocusRoot(player, scope: .live)
        try sendActivationKeys()
        #expect(playbackToggles == 2)
        #expect(composerOpens == 1)

        let readOnlyText = NSTextView()
        readOnlyText.isEditable = false
        content.addSubview(readOnlyText)
        try #require(window.makeFirstResponder(readOnlyText))
        #expect(!shortcuts.yieldsToFocusedResponder(in: window))
    }

    @Test
    @MainActor
    func programShortcutsYieldToTheEpisodeSidebarAndEditableText() {
        let shortcuts = PlayerKeyboardShortcutController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let container = NSView()
        window.contentView = container
        let player = NSView()
        container.addSubview(player)
        let anchor = NSView()
        player.addSubview(anchor)
        shortcuts.anchorView = anchor
        let sidebar = NSTextView()
        sidebar.isEditable = false
        container.addSubview(sidebar)
        let playerControl = NSTextView()
        playerControl.isEditable = false
        player.addSubview(playerControl)

        #expect(window.makeFirstResponder(sidebar))
        #expect(!shortcuts.yieldsToFocusedResponder(in: window))
        shortcuts.setPlayerFocusRoot(player, scope: .program(isReady: true))
        #expect(shortcuts.yieldsToFocusedResponder(in: window))

        #expect(window.makeFirstResponder(playerControl))
        #expect(!shortcuts.yieldsToFocusedResponder(in: window))
        playerControl.isEditable = true
        #expect(shortcuts.yieldsToFocusedResponder(in: window))

        let fullScreen = NSWindow(
            contentRect: window.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let fullScreenContent = NSView()
        fullScreen.contentView = fullScreenContent
        shortcuts.isPresentingFullScreen = true
        #expect(shortcuts.yieldsToFocusedResponder(in: fullScreen))
        anchor.removeFromSuperview()
        fullScreenContent.addSubview(anchor)
        #expect(!shortcuts.yieldsToFocusedResponder(in: fullScreen))
        #expect(shortcuts.yieldsToFocusedResponder(in: window))
    }
}

/// 系统分页按钮的第一响应者，不读取测试机的全键盘控制偏好。
@MainActor
private final class FocusableCommentButton: NSButton {
    override var acceptsFirstResponder: Bool { true }
}

/// 评论行自绘的按钮角色与焦点契约，避免测试依赖评论区视图树。
@MainActor
private final class FocusableCommentAction: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
}

/// 取出按下左右键时安排的长按计时 ID；没有安排长按就记录失败。
private func scheduledPressID(
    _ actions: [PlayerKeyboardInputState.Action]
) throws -> UUID {
    let ids = actions.compactMap { action -> UUID? in
        guard case .scheduleLongPress(let pressID) = action else { return nil }
        return pressID
    }
    return try #require(ids.count == 1 ? ids.first : nil)
}
