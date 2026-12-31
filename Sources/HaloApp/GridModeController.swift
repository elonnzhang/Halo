import AppKit
import HaloCore
import HaloUI

/// Owns the built-in "ALL" virtual profile: the full-screen honeycomb grid
/// that replaces the wheel while `state.isGridMode` is on. Handles entry /
/// exit cross-fades, commit and cancel teardown, and the keyboard / scroll
/// routing the input monitors forward while the grid is up.
///
/// `state.isGridMode` stays the single source of truth; this controller
/// adds no global state and no Accessibility dependency.
@MainActor
final class GridModeController {
    /// What the key monitor should do with a keystroke the grid looked at.
    /// Commit is reported back instead of performed here so it runs through
    /// `AppDelegate.commitSelection`, which also tears down onboarding and
    /// per-summon scroll state.
    enum KeyOutcome {
        case handled
        case commitRequested
        case passThrough
    }

    var isActive: Bool { state.isGridMode }
    var panel: NSPanel { gridWindow.panel }

    private let state: HaloState
    private let prefs: AppPreferences
    private let wheel: HaloWindow
    private let gridWindow: HaloGridWindow
    private let switcher: Switcher
    /// Monotonic token invalidated on every grid/wheel lifecycle transition so
    /// a stale wheel fade-out completion from rapid `Tab → Tab → Tab` cycling
    /// never calls `wheelPanel.orderOut(nil)` on a newer cycle.
    private var wheelFadeGeneration: UInt = 0
    private var pendingWheelFadeGeneration: UInt?
    nonisolated(unsafe) private var wheelFadeDeadlineTask: Task<Void, Never>?
    /// Monotonic token + task handle for an in-flight async ALL commit so a
    /// newer summon, commit, cancel, local window open, or suspend cancels the
    /// stale switch and prevents its failure handler from yanking focus back.
    private var commitGeneration: UInt = 0
    nonisolated(unsafe) private var commitTask: Task<Void, Never>?
    private weak var activeContextMenu: NSMenu?
    /// Runs after a context-menu action dismisses ALL for an external
    /// destination (Reveal in Finder), so the owner can refresh live slots.
    var onDidDismissForExternalAction: (() -> Void)? = nil

    deinit {
        wheelFadeDeadlineTask?.cancel()
        commitTask?.cancel()
    }

    init(
        state: HaloState,
        prefs: AppPreferences,
        wheel: HaloWindow,
        gridWindow: HaloGridWindow,
        switcher: Switcher
    ) {
        self.state = state
        self.prefs = prefs
        self.wheel = wheel
        self.gridWindow = gridWindow
        self.switcher = switcher
        state.gridState.onContextMenuRequest = { [weak self] app, screenPoint in
            self?.presentContextMenu(for: app, at: screenPoint)
        }
    }

    // MARK: - Lifecycle

    /// Hide the wheel and surface the full-screen honeycomb grid.
    /// Idempotent: a no-op when grid mode is already on.
    ///
    /// Cross-fade rather than swap: the wheel panel fades out
    /// concurrently with the grid panel fading in so the user sees a
    /// single continuous transition, not a flash-cut. Both fades use
    /// matched easeOut/easeIn timings (0.16s) so they meet at ~50 %
    /// alpha at the midpoint.
    func cancelPendingCommit() {
        commitGeneration &+= 1
        commitTask?.cancel()
        commitTask = nil
    }

    func enter(usageRecords: [UsageRecord], runningBundleIDs: Set<String>) {
        guard !state.isGridMode else { return }
        cancelPendingCommit()
        invalidateWheelFade()
        let generation = wheelFadeGeneration
        pendingWheelFadeGeneration = generation
        // Each visit starts centred on the top app with no search. Reset
        // here rather than on the way out, so the panel fades out showing
        // what was on screen.
        state.gridState.resetViewport()
        PerfSignpost.measure("grid.order") {
            state.gridState.loadApps(usageRecords: usageRecords, runningBundleIDs: runningBundleIDs)
        }
        state.isGridMode = true
        state.activeProfileID = GridProfile.id
        let preferredScreen = Self.preferredScreen(for: wheel.panel)
        wheel.pauseCursorTracking()
        // Transfer any macOS 13 hidden Halo windows from the Wheel before
        // summoning ALL so grid owns them for cancel/commit and Wheel
        // dismisses never double-restore them.
        gridWindow.mergeHiddenForSummon(wheel.takeHiddenForSummon())
        // Bring up the grid panel first on the Wheel's display so its alpha
        // animation cross-fades cleanly alongside the wheel's fade-out.
        PerfSignpost.measure("grid.panel") {
            gridWindow.summon(preferredScreen: preferredScreen)
        }
        // Fade the wheel panel out in parallel. Pass clicks straight through
        // immediately, and pair the NSAnimationContext completion handler with
        // a generation-guarded deadline fallback so a dropped animation
        // completion can never leave the faded wheel panel ordered-in.
        let wheelPanel = wheel.panel
        wheelPanel.ignoresMouseEvents = true
        let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 0.16
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            wheelPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.finishWheelFade(generation: generation)
            }
        })
        cancelWheelFadeDeadline()
        wheelFadeDeadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.06) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishWheelFade(generation: generation)
        }
    }

    private func finishWheelFade(generation: UInt) {
        // A newer enter/leave/cancel/commit cycle supersedes this fade-out,
        // and whichever of the animation completion or deadline task arrives
        // second is a no-op.
        guard pendingWheelFadeGeneration == generation, wheelFadeGeneration == generation else { return }
        pendingWheelFadeGeneration = nil
        cancelWheelFadeDeadline()
        if !state.isGridMode, state.phase != .hidden { return }
        let wheelPanel = wheel.panel
        wheelPanel.orderOut(nil)
        // Cancel any lingering alpha animation and restore alpha/hit-testing so
        // a future re-entry (leave → wheel) starts from a clean state.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            wheelPanel.animator().alphaValue = 1
        }
        wheelPanel.alphaValue = 1
        wheelPanel.ignoresMouseEvents = false
    }

    private func invalidateWheelFade() {
        wheelFadeGeneration &+= 1
        pendingWheelFadeGeneration = nil
        cancelWheelFadeDeadline()
    }

    private func cancelWheelFadeDeadline() {
        wheelFadeDeadlineTask?.cancel()
        wheelFadeDeadlineTask = nil
    }

    /// Resolve the live display currently hosting the Wheel panel so `Wheel → ALL`
    /// stays on the same display even if the cursor crossed onto another monitor.
    /// Falls back to checking the panel frame's center when `panel.screen` is `nil`.
    private static func preferredScreen(for wheelPanel: NSPanel) -> NSScreen? {
        let screens = NSScreen.screens
        if let owning = wheelPanel.screen,
           screens.contains(where: { $0 === owning }) {
            return owning
        }
        let frame = wheelPanel.frame
        guard !frame.isNull,
              !frame.isInfinite,
              !frame.isEmpty,
              frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              frame.size.width.isFinite,
              frame.size.height.isFinite,
              frame.size.width > 0,
              frame.size.height > 0
        else {
            return nil
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard center.x.isFinite, center.y.isFinite,
              screens.contains(where: { RadialPanelFrame.containsInclusive($0.frame, point: center) }),
              let index = RadialPanelFrame.screenIndex(containing: center, in: screens.map(\.frame))
        else {
            return nil
        }
        return screens[index]
    }

    /// Restore the wheel panel and dismiss the grid.
    /// Idempotent: a no-op when grid mode is already off.
    ///
    /// We deliberately do NOT call `HaloWindow.summon()` here — that
    /// would recapture `previousFrontApp` (now Halo itself, since the
    /// grid is frontmost), warp the cursor, and replay the explode
    /// curve. We just want the wheel back where it was, with its
    /// pre-grid context intact, so the user can ESC and land back on
    /// the app they originally summoned from.
    func cancelActiveContextMenu() {
        guard LauncherContextMenuPolicy.shouldCancelTrackingOnLauncherDismiss(
            isMenuOpen: state.gridState.isContextMenuOpen || activeContextMenu != nil
        ) else { return }
        activeContextMenu?.cancelTrackingWithoutAnimation()
    }

    func leave(beforeOrderFront: (() -> Void)? = nil) {
        cancelActiveContextMenu()
        guard state.isGridMode else { return }
        cancelPendingCommit()
        invalidateWheelFade()
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        if LauncherGridReturnPolicy.shouldRefreshBeforeOrderFront(isGridModeAfterLeave: state.isGridMode) {
            beforeOrderFront?()
        }
        // Refit the hidden wheel to the live display topology before ordering
        // it back to the front: display unplug/move/resize events that landed
        // while ALL was active skipped `HaloWindow.refitToCurrentScreen()`
        // because the wheel panel was ordered out.
        wheel.prepareForGridReturn()
        // Cross-fade: bring the wheel panel back at alpha 0, animate
        // up while the grid animates down.
        let wheelPanel = wheel.panel
        wheelPanel.ignoresMouseEvents = false
        wheelPanel.alphaValue = 0
        wheelPanel.orderFrontRegardless()
        wheelPanel.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            wheelPanel.animator().alphaValue = 1
        }
        // Return ownership of any macOS 13 hidden Halo windows to the Wheel
        // before dismissing ALL so grid dismiss neither flashes them back
        // behind the Wheel nor drops them from a subsequent Esc cancel.
        wheel.mergeHiddenForSummon(gridWindow.takeHiddenForSummon())
        gridWindow.dismiss(animated: true, restoreHiddenWindows: false)
        state.gridState.endVisit()
        wheel.resumeCursorTracking()
    }

    /// Dismiss the ALL grid when the user directly re-summons the Wheel from
    /// inside ALL. Unlike `leave()`, this skips wheel fade-in, backdrop
    /// presentation, and cursor-tracking resumption because `HaloWindow.summon`
    /// runs immediately afterward and owns those transitions cleanly.
    func dismissForWheelResummon() {
        cancelActiveContextMenu()
        guard state.isGridMode else { return }
        cancelPendingCommit()
        invalidateWheelFade()
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        state.gridState.endVisit()
        // Hand hidden Halo windows back to the Wheel before dismissing ALL so
        // they don't flash back via `orderBack` right before `wheel.summon()`.
        wheel.mergeHiddenForSummon(gridWindow.takeHiddenForSummon())
        gridWindow.dismiss(animated: true, restoreHiddenWindows: false)
    }

    /// Launch the icon under the cursor / keyboard selection, then dismiss
    /// the grid panel. No slot, no arc — these don't apply to the
    /// honeycomb view. `onNoSelection` runs when nothing is selected
    /// (the caller's full cancel path).
    ///
    /// The selected icon plays its press burst (driven by
    /// `committingBundleID`) while the panel fades and the target app
    /// comes forward. The switch does not wait for the burst: as on the
    /// wheel, the app opens the moment the user commits.
    func commitSelection(onWillCommit: () -> Void = {}, onNoSelection: () -> Void) {
        HaloLog.summon.debug("commit grid bundleID=\(self.state.gridState.selectedBundleID ?? "nil")")
        // Resolve commit policy before performing any teardown: a second Return
        // or click during an in-flight fade must not cancel or re-launch, and an
        // empty commit while searching / filtering / loading keeps ALL open with
        // zero side effects.
        let action = LauncherGridCommitPolicy.resolve(
            committingBundleID: state.gridState.committingBundleID,
            selectedBundleID: state.gridState.selectedBundleID,
            hasActiveSearch: state.gridState.hasActiveSearchQuery,
            runningOnlyFilter: state.gridState.runningOnlyFilter,
            isLoading: state.gridState.isLoading
        )
        switch action {
        case .ignoreInFlightCommit, .keepOpen:
            return
        case .dismissEmpty:
            onNoSelection()
            return
        case .commit(let bundleID):
            cancelActiveContextMenu()
            onWillCommit()
            cancelPendingCommit()
            invalidateWheelFade()
            SoundEffectPlayer.shared.play(.commit)
            LiveCurationFeedback.commit()
            state.gridState.committingBundleID = bundleID
            // The grid keeps its layout and the launch highlight while it
            // fades; the next entry resets it. Also clear the wheel's
            // previousFrontApp / hiddenForSummon state without restoring focus.
            let fallbackApp = wheel.dismiss(animated: false, restorePreviousFront: false)
            gridWindow.dismiss(animated: true, restoreHiddenWindows: false)
            state.isGridMode = false
            state.activeProfileID = prefs.activeProfileID
            state.phase = .hidden
            let generation = commitGeneration
            let switcher = self.switcher
            commitTask = Task { @MainActor [weak self, switcher] in
                let outcome = await switcher.switchToAsync(bundleID: bundleID)
                guard !Task.isCancelled, let self, self.commitGeneration == generation else { return }
                self.commitTask = nil
                if outcome == .failed {
                    HaloLog.switcher.info("grid commit failed bundleID=\(bundleID)")
                    self.wheel.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
                }
            }
        }
    }

    /// Grid half of a full cancel: dismiss the full-screen panel, stop
    /// transient grid motion, and don't re-summon the wheel (cancel = full
    /// dismiss, the wheel is already orderOut-ed under the grid). The wheel
    /// still holds the app Halo was summoned from, so dismissing it hands
    /// focus back there, as ESC on the wheel does.
    func cancel() {
        cancelActiveContextMenu()
        cancelPendingCommit()
        invalidateWheelFade()
        state.phase = .hidden
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        state.gridState.endVisit()
        gridWindow.dismiss(animated: true, restoreHiddenWindows: true)
        wheel.dismiss(animated: false, restorePreviousFront: true)
    }

    // MARK: - Live curation

    /// Pin / unpin `bundleID` in the active profile with tactile feedback.
    /// `AppPreferences.objectWillChange` re-runs `applyPreferences()`, which
    /// refreshes the wheel slots behind the grid.
    private func togglePin(_ bundleID: String, playSound: Bool) {
        let outcome = prefs.togglePinInActiveProfile(bundleID: bundleID)
        guard outcome != .unsupportedSlotSource else { return }
        LiveCurationFeedback.selectionTick()
        if playSound { SoundEffectPlayer.shared.play(.slide) }
    }

    /// Native right-click menu for an ALL icon. Every action works without
    /// Accessibility permission. While the menu is up, `isContextMenuOpen`
    /// pauses pointer retargeting and outside-click cancel.
    private func presentContextMenu(for app: GridState.GridApp, at screenPoint: CGPoint) {
        guard LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: state.isGridMode),
              !state.gridState.isContextMenuOpen
        else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let profile = prefs.activeProfile
        if profile.slotSource != .runningDockApps {
            let format = prefs.isPinnedInActiveProfile(app.bundleID)
                ? NSLocalizedString("Unpin from “%@”", comment: "ALL context menu: remove the app's pin from the active profile")
                : NSLocalizedString("Pin to “%@”", comment: "ALL context menu: pin the app into the active profile")
            menu.addItem(ClosureMenuItem(title: String(format: format, profile.name)) { [weak self] in
                guard let self,
                      LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: self.state.isGridMode)
                else { return }
                self.togglePin(app.bundleID, playSound: false)
            })
        }
        menu.addItem(ClosureMenuItem(title: NSLocalizedString("Reveal in Finder", comment: "ALL context menu: show the app bundle in Finder")) { [weak self] in
            guard let self,
                  LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: self.state.isGridMode)
            else { return }
            self.revealInFinder(app)
        })
        if GridState.normalizedLiveRegularBundleID(
            bundleID: app.bundleID,
            activationPolicy: .regular,
            isTerminated: false,
            processIdentifier: 1
        ) != nil {
            let suppressFormat = prefs.isHaloSuppressed(forFrontmost: app.bundleID)
                ? NSLocalizedString("Resume Halo in %@", comment: "Menu bar: remove the frontmost app from the whitelist")
                : NSLocalizedString("Suppress Halo in %@", comment: "Menu bar: add the frontmost app to the whitelist")
            menu.addItem(ClosureMenuItem(title: String(format: suppressFormat, app.name)) { [weak self] in
                guard let self,
                      LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: self.state.isGridMode)
                else { return }
                let result = MenuBarWhitelist.toggling(app.bundleID, in: self.prefs.whitelistedBundleIDs)
                self.prefs.whitelistedBundleIDs = result.list
                if !result.isSuppressed {
                    SuppressionMonitor.shared.clear(bundleID: app.bundleID)
                }
                HaloLog.settings.info("ALL menu \(result.isSuppressed ? "suppressed" : "resumed") Halo in \(app.bundleID)")
            })
        }
        let running = Self.quittableRunningApps(forBundleID: app.bundleID)
        if !running.isEmpty {
            menu.addItem(.separator())
            let quitFormat = NSLocalizedString("Quit %@", comment: "ALL context menu: quit the running app")
            menu.addItem(ClosureMenuItem(title: String(format: quitFormat, app.name)) { [weak self] in
                guard let self,
                      LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: self.state.isGridMode)
                else { return }
                _ = self.terminateRegularApp(bundleID: app.bundleID)
            })
        }

        activeContextMenu = menu
        state.gridState.isContextMenuOpen = true
        defer {
            if activeContextMenu === menu {
                activeContextMenu = nil
            }
            state.gridState.contextMenuClosedAt = ProcessInfo.processInfo.systemUptime
            state.gridState.isContextMenuOpen = false
        }
        // Blocks in a menu tracking loop until the user picks or dismisses.
        menu.popUp(positioning: nil, at: screenPoint, in: nil)
    }

    /// Reveal `app` in Finder, dismissing ALL only when the bundle still
    /// exists on disk so an app uninstalled mid-session doesn't dismiss ALL
    /// into nothing.
    private func revealInFinder(_ app: GridState.GridApp) {
        guard FileManager.default.fileExists(atPath: app.url.path) else {
            HaloLog.switcher.info("ALL reveal skipped missing bundle bundleID=\(app.bundleID)")
            return
        }
        dismissForExternalAction()
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
    }

    /// Dismiss ALL and the hidden wheel without restoring the pre-summon app
    /// so an external destination (Finder) or one of Halo's own secondary
    /// windows stays on top.
    @discardableResult
    func dismissForExternalAction() -> NSRunningApplication? {
        dismissWithoutRestoringFront(animated: true, notifyExternalAction: true)
    }

    /// Dismiss ALL and the hidden wheel immediately during system sleep/lock
    /// without running a 160ms fade or firing `onDidDismissForExternalAction`
    /// (which would synchronously scan running apps and spawn background icon
    /// warmups while sleeping).
    func dismissForSystemSuspend() {
        cancelActiveContextMenu()
        _ = dismissWithoutRestoringFront(animated: false, notifyExternalAction: false)
    }

    @discardableResult
    private func dismissWithoutRestoringFront(
        animated: Bool,
        notifyExternalAction: Bool
    ) -> NSRunningApplication? {
        cancelActiveContextMenu()
        cancelPendingCommit()
        invalidateWheelFade()
        let fallbackApp = wheel.dismiss(animated: false, restorePreviousFront: false)
        gridWindow.dismiss(animated: animated, restoreHiddenWindows: false)
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        state.phase = .hidden
        state.gridState.endVisit()
        if notifyExternalAction {
            onDidDismissForExternalAction?()
        }
        return fallbackApp
    }

    private static func quittableRunningApps(forBundleID bundleID: String) -> [NSRunningApplication] {
        guard let normalizedID = GridState.normalizedLiveRegularBundleID(
            bundleID: bundleID,
            activationPolicy: .regular,
            isTerminated: false,
            processIdentifier: 1
        ) else { return [] }
        return NSWorkspaceArcRuntime.matchingRunningApplications(forTrimmedBundleID: normalizedID)
            .filter { GridState.isLiveRegularRunningApp($0) }
    }

    @discardableResult
    private func terminateRegularApp(bundleID: String) -> Bool {
        let running = Self.quittableRunningApps(forBundleID: bundleID)
        guard !running.isEmpty else { return false }
        let accepted = running.map { $0.terminate() }.contains(true)
        let remainingUnterminated = running.filter { !$0.isTerminated }.count
        if GridState.shouldClearRunningStateImmediately(
            terminateAccepted: accepted,
            remainingUnterminatedCount: remainingUnterminated
        ) {
            state.gridState.runningBundleIDs = NSWorkspaceArcRuntime.removingBundleID(
                bundleID,
                from: state.gridState.runningBundleIDs
            )
        }
        return accepted
    }

    private func selectedGridApp() -> GridState.GridApp? {
        guard let bundleID = state.gridState.selectedBundleID else { return nil }
        return state.gridState.apps.first { $0.bundleID == bundleID }
    }

    /// Resolve a plain `⌘`-letter shortcut from the active keyboard layout so
    /// AZERTY `⌘A` (hardware keyCode 12) never quits an app and Dvorak /
    /// Dvorak - QWERTY ⌘ / Colemak / QWERTZ follow the user's real Command
    /// layer keys. Falls back to ANSI hardware keyCodes only when the layout
    /// yields empty or non-ASCII characters (e.g. Cyrillic or non-Latin IME).
    static func commandShortcutLetter(
        for event: NSEvent,
        characters: String?
    ) -> String? {
        KeyboardLayoutResolver.commandShortcutLetter(
            characters: characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: Int(event.keyCode)
        )
    }

    // MARK: - Input

    /// Keystrokes while the grid is up (ESC and Tab are handled by the
    /// caller first). Bare Return commits the icon under the cursor / keyboard
    /// focus; bare Space does too until a search is under way, after which it
    /// types (app names have spaces). System shortcuts (`⌃Space` IME switch,
    /// `⌘Space`, `⌥Space`, modified Return, and `⌃←`/`⌃→` Spaces) pass through.
    func handleKeyDown(
        _ event: NSEvent,
        effectiveModifiers: WheelKeyRouting.EffectiveModifiers? = nil
    ) -> KeyOutcome {
        let flags = event.modifierFlags
        let keyCode = Int(event.keyCode)
        let rawHasCommand = flags.contains(.command)
        let rawHasControl = flags.contains(.control)
        let rawHasOption = flags.contains(.option)
        let rawHasShift = flags.contains(.shift)
        let effective = effectiveModifiers ?? WheelKeyRouting.EffectiveModifiers(
            hasCommand: rawHasCommand,
            hasControl: rawHasControl,
            hasOption: rawHasOption,
            hasShift: rawHasShift
        )
        switch GridKeyRouting.classify(
            keyCode: event.keyCode,
            hasCommand: effective.hasCommand,
            hasControl: effective.hasControl,
            hasOption: effective.hasOption,
            hasShift: effective.hasShift,
            searchIsEmpty: !state.gridState.hasActiveSearchQuery
        ) {
        case .commit:
            return .commitRequested
        case .passThrough:
            return .passThrough
        case .stepArrow:
            // Arrow keys → step the keyboard selection. Delta
            // ±1 for ←→, ±columns for ↑↓ so the user can walk
            // the cluster row-by-row in addition to mousing.
            let cols = columnsEstimate()
            let delta: Int
            switch keyCode {
            case 123: delta = -1                   // ←
            case 124: delta =  1                   // →
            case 126: delta = -cols                // ↑
            case 125: delta =  cols                // ↓
            default: delta = 0
            }
            stepSelection(by: delta, columns: cols)
            return .handled
        case .continueHandling:
            break
        }
        // Backspace → trim the search query; pure ⌘⌫ clears it completely;
        // other modified chords (⌃⌫, ⌥⌫, ⌘⇧⌫, …) pass through untouched.
        if keyCode == 51 {
            switch GridKeyRouting.backspaceAction(
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption,
                hasShift: effective.hasShift
            ) {
            case .clearAll:
                state.gridState.clearSearch()
                return .handled
            case .deleteOne:
                state.gridState.backspaceSearch()
                return .handled
            case .passThrough:
                return .passThrough
            }
        }
        // Digital Crown keyboard zoom shortcuts: ⌘+ / ⌘- / ⌘0, plus ALL
        // action shortcuts (⌘L / ⌘P / ⌘R / ⌘Q). Uses `effective` so holding
        // a non-⌘ summon key (e.g. Left `⌥`) does not block ALL ⌘ shortcuts,
        // while holding `⌥⌘` does not trigger accidental ⌘ shortcuts on bare letters.
        if effective.hasCommand {
            let shortcutChars = WheelKeyRouting.commandShortcutCharacters(
                characters: event.characters,
                rawHasOption: rawHasOption,
                rawHasControl: rawHasControl,
                effective: effective
            )
            if WheelKeyRouting.isPlainCommand(effective),
               let letter = Self.commandShortcutLetter(for: event, characters: shortcutChars) {
                switch letter {
                case "l":
                    // ⌘L → toggle Running-Only filter in ALL.
                    guard GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: event.isARepeat) else {
                        return .handled
                    }
                    state.gridState.toggleRunningOnlyFilter()
                    LiveCurationFeedback.selectionTick()
                    return .handled
                case "p":
                    // ⌘P → pin / unpin the selected app in the active profile
                    // without leaving ALL.
                    guard GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: event.isARepeat) else {
                        return .handled
                    }
                    if let bundleID = state.gridState.selectedBundleID {
                        togglePin(bundleID, playSound: true)
                    }
                    return .handled
                case "r":
                    // ⌘R → reveal the selected app bundle in Finder (leaves ALL).
                    guard GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: event.isARepeat) else {
                        return .handled
                    }
                    if let app = selectedGridApp() {
                        revealInFinder(app)
                    }
                    return .handled
                case "q":
                    // ⌘Q → quit the selected running app while ALL stays up, so
                    // several background apps can be cleaned up in a row.
                    guard GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: event.isARepeat) else {
                        return .handled
                    }
                    if let bundleID = state.gridState.selectedBundleID,
                       terminateRegularApp(bundleID: bundleID) {
                        LiveCurationFeedback.selectionTick()
                        HaloLog.switcher.info("ALL ⌘Q quit \(bundleID)")
                    }
                    return .handled
                default:
                    break
                }
            }
            if !effective.hasOption && !effective.hasControl,
               let zoomAction = KeyboardLayoutResolver.gridZoomAction(
                   characters: shortcutChars,
                   charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                   keyCode: event.keyCode,
                   hasShift: effective.hasShift,
                   isShiftStripped: rawHasShift && !effective.hasShift
               ) {
                guard GridKeyRouting.allowsZoomShortcut(
                    action: zoomAction,
                    isRepeat: event.isARepeat
                ) else {
                    return .handled
                }
                switch zoomAction {
                case .zoomIn:
                    state.gridState.lens.zoomBy(factor: 1.18)
                case .zoomOut:
                    state.gridState.lens.zoomBy(factor: 1 / 1.18)
                case .reset:
                    state.gridState.lens.resetZoom(
                        centeringOn: GridKeyRouting.resetZoomCenterBundleID(
                            selectedBundleID: state.gridState.selectedBundleID
                        )
                    )
                }
                return .handled
            }
        }
        // Unmatched pure ⌘ and held-summon fallback chords stay handled so
        // background Halo windows (e.g. Settings) don't receive stray ⌘W / ⌘,
        // and held summon keys + letters never leak or inject macOS Option
        // glyphs (`œ`, `ß`) into the search query; effective system chords
        // (⌘⇧3/4/5, ⌘⌃Q, ⌘⌥Esc, ⌃1–9, unstripped ⌥ chords) pass through.
        // Live-key character routing for the remaining keystrokes goes through
        // `characters` (NOT charactersIgnoringModifiers) so ⇧ produces capital
        // letters. Filter to printable ASCII so we don't pollute the query.
        switch GridKeyRouting.unmatchedInputOutcome(
            rawHasCommand: rawHasCommand,
            rawHasControl: rawHasControl,
            rawHasOption: rawHasOption,
            effective: effective
        ) {
        case .handled:
            return .handled
        case .passThrough:
            return .passThrough
        case .appendSearchText:
            break
        }
        if let chars = event.characters, !chars.isEmpty {
            for ch in chars where ch.isLetter || ch.isNumber
                || ch == " " || ch == "-" || ch == "."
                || ch == "_" {
                state.gridState.appendSearch(ch)
            }
        }
        return .handled
    }

    /// Route a scroll through to the grid's fluid pan or Digital Crown zoom.
    /// - Trackpad two-finger movement and smooth-scroll mice
    ///   (`hasPreciseScrollingDeltas` or active gesture `phase`/`momentumPhase`):
    ///   1:1 free 2D pan with native macOS momentum and rubber-band edge bounce;
    ///   holding `⇧` maps vertical scrolling to horizontal panning.
    /// - Classic discrete mouse scroll wheel: continuous Digital Crown zoom
    ///   anchored at the cursor (horizontal tilt or `⇧` + vertical scroll pans
    ///   horizontally).
    func handleScroll(_ event: NSEvent, heldSummonModifiers: HotkeyModifiers = []) {
        let gs = state.gridState
        switch GridScrollRouting.resolve(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            hasPhase: !event.phase.isEmpty,
            hasMomentumPhase: !event.momentumPhase.isEmpty,
            hasShift: event.modifierFlags.contains(.shift),
            heldSummonModifiers: heldSummonModifiers
        ) {
        case .pan(let delta, let usesDiscreteEndPhase):
            if usesDiscreteEndPhase {
                gs.lens.scroll(by: delta, phase: .ended)
            } else {
                gs.lens.scroll(
                    by: delta,
                    phase: event.phase,
                    momentumPhase: event.momentumPhase
                )
            }
        case .zoom(let factor):
            let anchor = cursorOffsetFromViewportCenter()
            gs.lens.zoomBy(factor: factor, anchorOffset: anchor)
        case .ignore:
            break
        }
    }

    /// Route trackpad pinch magnification into continuous cursor-anchored zoom.
    func handleMagnify(_ event: NSEvent) {
        guard event.magnification.isFinite else { return }
        let anchor = cursorOffsetFromViewportCenter()
        state.gridState.lens.magnify(
            by: event.magnification,
            phase: event.phase,
            anchorOffset: anchor
        )
    }

    /// Cursor offset relative to the honeycomb viewport center in SwiftUI view
    /// coordinates (y-down). Returns `.zero` if the cursor is outside the panel.
    private func cursorOffsetFromViewportCenter() -> CGSize {
        GridState.cursorOffsetFromViewportCenter(
            mouse: NSEvent.mouseLocation,
            panelFrame: gridWindow.panel.frame,
            topSafeInset: GridState.viewportTopSafeInset(
                profilePillCount: state.profilePills.count,
                menuBarInset: state.gridState.menuBarInset,
                panelScale: HaloUI.Geometry.panelScale
            )
        )
    }

    /// Mirror of the column formula in `HoneycombGridView`: 7-9 columns most
    /// of the time, clamped to 5..13. Lives here so the key monitor can step
    /// the keyboard selection by full rows without re-rendering.
    private func columnsEstimate() -> Int {
        let count = max(state.gridState.filteredApps.count, 1)
        let raw = Int(ceil(Double(count).squareRoot() * 1.35))
        return min(13, max(5, raw))
    }

    /// Move the grid selection to the visual neighbour: ±1 horizontally,
    /// ±columns vertically. Stepping glides the lens smoothly to the app.
    private func stepSelection(by delta: Int, columns: Int) {
        let gs = state.gridState
        gs.hoveredBundleID = nil
        let next = gs.neighbourBundleID(of: gs.selectedBundleID, delta: delta, columns: columns)
        gs.selectedBundleID = next
        if let next {
            gs.lens.centre(on: next)
        }
    }
}

/// `NSMenuItem` that runs a closure, so a transient menu needs no separate
/// target object.
@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func fire() {
        handler()
    }
}
