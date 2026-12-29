import Foundation

/// Platform contract for the Action Arc. Each runtime method is a single
/// system effect; the executor sequences them based on `ArcChip` and the
/// target app. Lives in HaloCore so the dispatch logic can be unit-tested
/// without AppKit — the macOS-backed live impl is in HaloUI.
public protocol ArcRuntime: Sendable {
    /// Send terminate() to the running app. False when no running instance.
    func quit(bundleID: String) -> Bool
    /// Hide the running app. False when no running instance / rejected.
    func hide(bundleID: String) -> Bool
    /// Dispatch a toggle of the focused window's `AXFullScreen` attribute.
    /// Returns `false` immediately when AX is untrusted or no running instance
    /// exists; on macOS the actual AX IPC runs asynchronously off-main with a
    /// bounded timeout so hung target apps cannot stall the launcher.
    func toggleFullscreen(bundleID: String) -> Bool
    /// Execute the user's custom action through `ActionExecutor`. The
    /// bundleID is forwarded so keystroke actions can activate + target
    /// the bound app.
    func executeCustom(_ action: HaloAction, forBundleID bundleID: String) -> ActionOutcome
}

public struct ArcExecutor: Sendable {
    private let runtime: ArcRuntime

    public init(runtime: ArcRuntime) {
        self.runtime = runtime
    }

    /// Determines whether dismissing the wheel after committing `chip` on
    /// `targetBundleID` should restore `previousFrontApp` (whose bundle ID was
    /// captured at summon time as `originBundleID`).
    ///
    /// - `.builtin(.fullscreenToggle)`: AX toggles `AXFullScreen` without
    ///   activating any app, so restoring the pre-summon frontmost app avoids
    ///   leaving windowless Halo frontmost.
    /// - `.builtin(.quit)` / `.builtin(.hide)`: restores focus when targeting a
    ///   background app (`targetBundleID` differs from `originBundleID`
    ///   case-insensitively), while avoiding reactivating an origin app that the
    ///   user just quit or hid (or when `originBundleID` is missing/blank).
    /// - `.custom` / `.emptyCustom`: returns `false` because custom actions
    ///   activate their target/handler or open Settings.
    public static func shouldRestorePreviousFront(
        for chip: ArcChip,
        targetBundleID: String,
        originBundleID: String?
    ) -> Bool {
        switch chip {
        case .builtin(.fullscreenToggle):
            return true
        case .builtin(.quit), .builtin(.hide):
            let trimmedOrigin = originBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmedOrigin.isEmpty else { return false }
            let trimmedTarget = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTarget.isEmpty else { return false }
            return trimmedTarget.caseInsensitiveCompare(trimmedOrigin) != .orderedSame
        case .custom, .emptyCustom:
            return false
        }
    }

    /// Determines whether Halo should yield activation (`NSApp.hide(nil)`) after
    /// committing `chip` on the origin frontmost app.
    ///
    /// - `.builtin(.quit)` / `.builtin(.hide)`: when targeting the summon-origin
    ///   app, `restorePreviousFront` is `false` (so we don't reactivate an app
    ///   that was just quit or hidden). Without yielding activation, windowless
    ///   Halo would remain the active frontmost app.
    /// - `.custom(.appleScript)`: non-activating AppleScripts (`beep`,
    ///   `display notification`, `do shell script`, Music `playpause`, etc.)
    ///   dispatch asynchronously on `appleScriptQueue` without activating any
    ///   external app; yielding activation avoids leaving windowless Halo stuck
    ///   frontmost stealing the menu bar and keyboard input. If the script
    ///   later activates an external app, macOS activates that target cleanly
    ///   even after `NSApp.hide(nil)`.
    ///
    /// Yielding is skipped if the action failed, if focus is already being
    /// restored to a different origin app, or if Halo has a visible secondary
    /// window (Settings, Studio, Practice, etc.) that must stay visible.
    public static func shouldYieldHaloActivation(
        for chip: ArcChip,
        outcome: ActionOutcome,
        restorePreviousFront: Bool,
        hasVisibleSecondaryWindow: Bool
    ) -> Bool {
        guard outcome == .executed,
              !restorePreviousFront,
              !hasVisibleSecondaryWindow
        else { return false }
        switch chip {
        case .builtin(.quit), .builtin(.hide):
            return true
        case .custom(let action) where action.kind == .appleScript:
            return true
        case .builtin(.fullscreenToggle), .custom, .emptyCustom:
            return false
        }
    }

    /// Returns `true` only on a clean `⇧` off→on edge with no unrelated
    /// modifier keys (`⌘`, `⌃`, `⌥`) held after stripping Halo's active
    /// hold-to-summon trigger modifiers, so system chords like `⌘⇧3`/`⌘⇧4`/
    /// `⌘⇧5` (Screenshots), `⌘⇧Tab`, `⌃⇧Tab`, or `⌥⇧…` do not accidentally
    /// open or dismiss the Action Arc.
    public static func shouldToggleOnShiftEdge(
        previousShiftHeld: Bool,
        nowShiftHeld: Bool,
        effectiveHasCommand: Bool,
        effectiveHasControl: Bool,
        effectiveHasOption: Bool
    ) -> Bool {
        nowShiftHeld && !previousShiftHeld
            && !effectiveHasCommand && !effectiveHasControl && !effectiveHasOption
    }

    @discardableResult
    public func execute(chip: ArcChip, forBundleID bundleID: String) -> ActionOutcome {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else {
            HaloLog.switcher.info("arc execute → FAILED (empty bundleID)")
            return .failed
        }
        switch chip {
        case .builtin(.quit):
            let ok = runtime.quit(bundleID: trimmedBundleID)
            HaloLog.switcher.info("arc quit \(trimmedBundleID) → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .builtin(.hide):
            let ok = runtime.hide(bundleID: trimmedBundleID)
            HaloLog.switcher.info("arc hide \(trimmedBundleID) → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .builtin(.fullscreenToggle):
            let ok = runtime.toggleFullscreen(bundleID: trimmedBundleID)
            HaloLog.switcher.info("arc fullscreen \(trimmedBundleID) → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .custom(let action):
            return runtime.executeCustom(action, forBundleID: trimmedBundleID)

        case .emptyCustom:
            // The AppDelegate routes empty-custom to Settings before
            // commit reaches the executor; if we still see it here treat
            // as no-op success so we don't shake-and-fail spuriously.
            return .executed
        }
    }
}
