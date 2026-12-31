import AppKit
import Combine
import HaloCore
import HaloUI

/// Owns the Action Arc (layer 2 — tap-toggle, not hold): building the
/// 4–6 chip snapshot for a slot, the ⇧ / right-click toggle and re-anchor
/// logic, and executing a committed chip.
///
/// This is the only launcher path that touches Accessibility: the
/// Fullscreen chip (and keyboard-shortcut custom chips) need AX, and an
/// untrusted process is routed to `AccessibilityGuide` instead. Same-app
/// window capsules also use AX, but only when already trusted; untrusted,
/// they simply never appear.
@MainActor
final class ActionArcController {
    private let state: HaloState
    private let prefs: AppPreferences
    private let wheel: HaloWindow
    private let arcExecutor: ArcExecutor
    private let accessibilityGuide: AccessibilityGuide
    /// Opens Settings → Actions focused on the given bundleID. Supplied by
    /// `AppDelegate`, which owns the Settings window. Returns `false` if the
    /// secondary-window gate blocked navigation.
    private let openActionEditor: @MainActor (String) -> Bool
    /// Evaluates `LauncherSecondaryWindowGate` before dismissing the Wheel so
    /// a blocked `+ Add` action cancels cleanly and restores focus.
    private let canOpenSecondaryWindow: @MainActor () -> Bool
    /// Reports whether the system is currently sleeping, display-asleep,
    /// screen-locked, or switched away so delayed Accessibility guidance
    /// never launches System Settings behind the lock screen.
    private let isSystemSuspended: @MainActor () -> Bool
    /// Optional same-app window capsules. `AXWindowRuntime` returns `[]`
    /// without AX trust, so this never gates the arc itself.
    private let windowSwitcher = WindowSwitcher(runtime: AXWindowRuntime())
    nonisolated(unsafe) private var fullscreenFetchTask: Task<Void, Never>?
    nonisolated(unsafe) private var windowFetchTask: Task<Void, Never>?
    nonisolated(unsafe) private var windowRaiseTask: Task<Void, Never>?
    private var windowRaiseGeneration: UInt = 0
    private var activeArcObserver: AnyCancellable?
    private var phaseObserver: AnyCancellable?
    private var gridModeObserver: AnyCancellable?
    /// Commit teardown shared with the slot-commit path (onboarding
    /// dismiss, scroll reset). Runs before a window capsule raises.
    private let onBeforeWindowCommit: (@MainActor () -> Void)?

    init(
        state: HaloState,
        prefs: AppPreferences,
        wheel: HaloWindow,
        arcExecutor: ArcExecutor,
        accessibilityGuide: AccessibilityGuide,
        openActionEditor: @escaping @MainActor (String) -> Bool,
        canOpenSecondaryWindow: @escaping @MainActor () -> Bool = { true },
        isSystemSuspended: @escaping @MainActor () -> Bool = { false },
        onBeforeWindowCommit: (@MainActor () -> Void)? = nil
    ) {
        self.state = state
        self.prefs = prefs
        self.wheel = wheel
        self.arcExecutor = arcExecutor
        self.accessibilityGuide = accessibilityGuide
        self.openActionEditor = openActionEditor
        self.canOpenSecondaryWindow = canOpenSecondaryWindow
        self.isSystemSuspended = isSystemSuspended
        self.onBeforeWindowCommit = onBeforeWindowCommit
        state.onSelectArcWindow = { [weak self] windowID, bundleID in
            self?.selectWindow(windowID, bundleID: bundleID)
        }
        self.activeArcObserver = state.$activeArc
            .dropFirst()
            .map { $0 == nil }
            .sink { [weak self] isNil in
                guard isNil else { return }
                MainActor.assumeIsolated {
                    self?.cancelInFlightFetches()
                }
            }
        self.phaseObserver = state.$phase
            .dropFirst()
            .sink { [weak self] phase in
                switch phase {
                case .idle, .hovering, .previewing:
                    MainActor.assumeIsolated {
                        self?.cancelInFlightWindowRaise()
                    }
                case .hidden, .committing:
                    break
                }
            }
        self.gridModeObserver = state.$isGridMode
            .dropFirst()
            .sink { [weak self] isGridMode in
                guard isGridMode else { return }
                MainActor.assumeIsolated {
                    self?.cancelInFlightWindowRaise()
                }
            }
    }

    deinit {
        fullscreenFetchTask?.cancel()
        windowFetchTask?.cancel()
        windowRaiseTask?.cancel()
    }

    private var isCommitting: Bool {
        if case .committing = state.phase { return true }
        return false
    }

    // MARK: - Toggle

    /// One-shot tap-trigger handler (⇧ press edge or right-click). Three
    /// branches:
    ///   - Arc not up → show for the hovered/origin slot.
    ///   - Arc up, cursor on a DIFFERENT app slot → re-anchor in one tap
    ///     (user pointed at another app, they want its arc).
    ///   - Arc up, cursor on same slot / empty slot / deadzone → toggle off.
    func toggle() {
        if isCommitting { return }
        guard let currentArc = state.activeArc else {
            tryShow()
            return
        }
        if let slot = LauncherActionArcAnchorPolicy.resolveReanchorSlot(
            hoveredSlotID: state.currentHoverSlot,
            currentArcSlotIndex: currentArc.slotIndex,
            slots: state.slots,
            slotCount: state.slotCount
        ),
        let newArc = buildArc(forSlot: slot.id, slot: slot) {
            present(newArc)
            HaloLog.summon.debug("toggle arc → re-anchor slot=\(slot.id) app=\(newArc.bundleID)")
            return
        }
        hideArc()
        HaloLog.summon.debug("toggle arc → hidden")
    }

    /// Try to show the Action Arc. Picks the anchor slot in this order:
    ///   1. The slot the cursor is currently hovering (if it has an app)
    ///   2. The slot whose app matches the pre-summon frontmost app
    ///      (so triggering ⇧/right-click from the deadzone surfaces the
    ///      current app's actions)
    /// Snapshots the target's AX state; fullscreen state arrives
    /// asynchronously so opening the arc does no AX IPC on the main thread.
    private func tryShow() {
        guard state.activeArc == nil else { return }
        guard let target = anchorSlot() else { return }
        guard let arc = buildArc(forSlot: target.0, slot: target.1) else { return }
        present(arc)
        HaloLog.summon.debug("show arc app=\(arc.bundleID) fs=\(arc.appIsFullscreen) ax=\(arc.axGranted) slot=\(arc.slotIndex)")
    }

    /// Shows `arc`, then resolves its fullscreen state and window capsules
    /// independently in the background when AX is trusted so neither waits
    /// on the other or delays the arc. `HaloState` drops any result that
    /// arrives after the arc closed or re-anchored.
    private func present(_ arc: ActiveArc) {
        cancelInFlightFetches()
        cancelInFlightWindowRaise()
        state.showArc(arc)
        guard let presented = state.activeArc, presented.axGranted, presented.isAppRunning else { return }
        startMetadataFetches(for: presented)
    }

    private func startMetadataFetches(for arc: ActiveArc) {
        let switcher = windowSwitcher
        let bundleID = arc.bundleID
        let slotIndex = arc.slotIndex
        let sessionID = arc.sessionID
        if let pid = Self.liveProcessIdentifier(forBundleID: bundleID) {
            fullscreenFetchTask = Task { [weak self] in
                let isFullscreen = await FullScreenToggler.isFullscreenAsync(forPID: pid)
                guard !Task.isCancelled, let self else { return }
                self.state.updateActiveArcFullscreen(
                    isFullscreen,
                    forBundleID: bundleID,
                    slotIndex: slotIndex,
                    sessionID: sessionID
                )
            }
        }
        windowFetchTask = Task { [weak self] in
            let windows = await switcher.switchableWindows(forBundleID: bundleID)
            guard !Task.isCancelled, let self else { return }
            self.state.updateActiveArcWindows(
                windows,
                forBundleID: bundleID,
                slotIndex: slotIndex,
                sessionID: sessionID
            )
        }
    }

    func syncActiveArcRunningState(_ isRunning: Bool, forBundleID bundleID: String) {
        guard let activeArc = state.activeArc,
              LauncherActionArcAnchorPolicy.bundleIDsMatch(activeArc.bundleID, bundleID) else { return }
        let action = LauncherActionArcSyncPolicy.metadataFetchAction(
            wasAppRunning: activeArc.isAppRunning,
            isAppRunning: isRunning,
            axGranted: activeArc.axGranted
        )
        if action == .cancelInFlight {
            cancelInFlightFetches()
        }
        state.updateActiveArcRunningState(isRunning, forBundleID: bundleID)
        if action == .startFetches,
           let updatedArc = state.activeArc,
           LauncherActionArcAnchorPolicy.bundleIDsMatch(updatedArc.bundleID, bundleID),
           updatedArc.isAppRunning {
            cancelInFlightFetches()
            startMetadataFetches(for: updatedArc)
        }
    }

    func hideArc() {
        cancelInFlightFetches()
        state.hideArc()
    }

    func cancelPendingFetches() {
        cancelInFlightFetches()
    }

    private func cancelInFlightFetches() {
        fullscreenFetchTask?.cancel()
        fullscreenFetchTask = nil
        windowFetchTask?.cancel()
        windowFetchTask = nil
    }

    func cancelPendingWindowRaise() {
        cancelInFlightWindowRaise()
    }

    private func cancelInFlightWindowRaise() {
        windowRaiseGeneration &+= 1
        windowRaiseTask?.cancel()
        windowRaiseTask = nil
    }

    /// Picks the primary non-self live Action Arc target process for `bundleID`
    /// (`.regular`, falling back to `.accessory`, never `.prohibited` or Halo
    /// itself) so background helper processes or Halo's own PID never hijack
    /// the fullscreen AX query.
    private static func liveProcessIdentifier(forBundleID bundleID: String) -> pid_t? {
        NSWorkspaceArcRuntime.primaryArcTarget(forBundleID: bundleID)?.processIdentifier
    }

    /// Builds an `ActiveArc` snapshot — chip list and AX trust — for a
    /// given slot. Fullscreen starts `false` and is resolved by `present`. The arc is a one-shot snapshot frozen at
    /// trigger time; it only re-anchors through `toggle()`.
    private func buildArc(forSlot slotIdx: Int, slot: HaloSlot) -> ActiveArc? {
        guard let app = slot.app else { return nil }
        let customActions = prefs.actions(forBundleID: app.bundleID)
            .prefix(HaloAction.maxCustomChipsPerApp)
        var chips: [ArcChip] = [
            .builtin(.quit),
            .builtin(.fullscreenToggle),
            .builtin(.hide),
        ]
        if customActions.isEmpty {
            chips.append(.emptyCustom)
        } else {
            chips.append(contentsOf: customActions.map { ArcChip.custom($0) })
        }
        let isAppRunning = ActiveArc.resolveInitialRunningState(
            liveProcessIdentifier: Self.liveProcessIdentifier(forBundleID: app.bundleID)
        )
        // No synchronous AX here: `present` fills in the real fullscreen
        // state asynchronously.
        return ActiveArc(
            slotIndex: slotIdx,
            bundleID: app.bundleID,
            appName: app.name,
            chips: chips,
            appIsFullscreen: false,
            axGranted: AXPermissionGate.isTrusted,
            isAppRunning: isAppRunning
        )
    }

    /// Resolves which slot the arc should anchor to. Hovering a populated slot
    /// anchors directly to it; hovering an empty or out-of-range slot returns
    /// `nil` without falling through. Only when the cursor is in the deadzone
    /// (`currentHoverSlot == nil`) do we look up the trimmed summon-origin app
    /// so a "summon + ⇧" sequence surfaces actions for the app the user came
    /// from without moving the mouse.
    private func anchorSlot() -> (Int, HaloSlot)? {
        LauncherActionArcAnchorPolicy.resolveAnchorSlot(
            hoveredSlotID: state.currentHoverSlot,
            slots: state.slots,
            slotCount: state.slotCount,
            summonOriginBundleID: state.summonOriginBundleID
        ).map { ($0.id, $0) }
    }

    // MARK: - Commit

    /// Execute the chip at `chipIdx`. Out-of-range indices are ignored.
    /// Empty custom chip routes to Settings → Actions;
    /// AX-gated chips (Fullscreen, keyboard-shortcut customs) without
    /// permission start the Accessibility authorization guide instead of
    /// executing. Every other custom kind runs without AX.
    func commitChip(_ chipIdx: Int, arc: ActiveArc) {
        guard let liveArc = state.activeArc else { return }
        guard LauncherArcCommitPolicy.canCommitChip(
            isCommitting: isCommitting,
            activeArcSessionID: liveArc.sessionID,
            targetArcSessionID: arc.sessionID,
            chipIndex: chipIdx,
            chipCount: liveArc.chips.count,
            isChipAvailable: liveArc.isChipAvailable(at: chipIdx)
        ) else { return }
        cancelInFlightWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        let chip = liveArc.chips[chipIdx]

        // AX gate: if the chip needs AX and we don't have it, guide the user
        // to grant it. Restore the previous frontmost app first; the guide
        // opens System Settings once that focus change has settled, so its
        // close button can hand focus back to that app instead of to Halo.
        if Self.requiresAX(chip), !AXPermissionGate.isTrusted {
            hideArc()
            wheel.dismiss(animated: true, restorePreviousFront: true)
            accessibilityGuide.present(
                languageOverride: prefs.appLanguageOverride,
                isSystemSuspended: isSystemSuspended
            )
            return
        }

        // Empty custom chip → open Settings, pre-target this bundleID.
        if case .emptyCustom = chip {
            switch LauncherSecondaryWindowActionPolicy.resolveArcEmptyCustom(
                canOpenSecondaryWindow: canOpenSecondaryWindow()
            ) {
            case .cancelAndRestoreFocus:
                hideArc()
                wheel.dismiss(animated: true, restorePreviousFront: true)
            case .openActionEditor:
                hideArc()
                let fallbackApp = wheel.dismiss(animated: false, restorePreviousFront: false)
                if !openActionEditor(liveArc.bundleID) {
                    wheel.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
                }
            }
            return
        }

        SoundEffectPlayer.shared.play(.commit)
        state.phase = .committing(liveArc.slotIndex)

        let originBundleID = state.summonOriginBundleID
        let restorePreviousFront = ArcExecutor.shouldRestorePreviousFront(
            for: chip,
            targetBundleID: liveArc.bundleID,
            originBundleID: originBundleID
        )

        // Match layer-1's running-app commit order: fire fade first so the
        // ripple plays, then dispatch the action (synchronous / fire-and-forget).
        wheel.fireRipple(color: rippleColor(forChip: chip, arc: liveArc))
        let fallbackApp = wheel.dismiss(animated: true, restorePreviousFront: restorePreviousFront)

        let outcome = arcExecutor.execute(chip: chip, forBundleID: liveArc.bundleID)
        if outcome == .failed {
            HaloLog.switcher.info("arc commit failed bundleID=\(liveArc.bundleID) chip=\(chipIdx)")
            if !restorePreviousFront {
                wheel.restoreFallbackFrontApp(
                    fallbackApp,
                    requireHaloActive: LauncherArcCommitPolicy.shouldRequireHaloActiveForFallbackRestore()
                )
            }
        }
        hideArc()
        if ArcExecutor.shouldYieldHaloActivation(
            for: chip,
            outcome: outcome,
            restorePreviousFront: restorePreviousFront,
            hasVisibleSecondaryWindow: SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: nil,
                in: NSApp?.windows ?? [],
                includeMiniaturized: false
            )
        ), NSApp.isActive {
            NSApp.hide(nil)
        }
    }

    // MARK: - Window capsules

    /// Raise one of the arc app's windows (capsule click, or `Return` /
    /// `Space` on the keyboard-focused capsule). Closes the arc and wheel
    /// without restoring the pre-summon app, since the target app becomes
    /// frontmost. Logs never include window titles.
    func selectWindow(_ windowID: Int, bundleID: String) {
        guard LauncherArcCommitPolicy.canCommit(
            isCommitting: isCommitting,
            hasActiveArc: state.activeArc != nil
        ),
        let arc = state.activeArc,
        LauncherActionArcAnchorPolicy.bundleIDsMatch(arc.bundleID, bundleID) else { return }
        let targetBundleID = arc.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedTitle = arc.windows.first(where: { $0.id == windowID })?.title
        cancelInFlightWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        onBeforeWindowCommit?()
        SoundEffectPlayer.shared.play(.commit)
        state.phase = .committing(arc.slotIndex)
        wheel.fireRipple(color: slotColor(arc))
        let fallbackApp = wheel.dismiss()
        hideArc()
        let switcher = windowSwitcher
        let generation = windowRaiseGeneration
        windowRaiseTask = Task { [weak self] in
            let ok = await switcher.raise(
                windowID: windowID,
                title: expectedTitle,
                bundleID: targetBundleID
            )
            guard !Task.isCancelled, let self, self.windowRaiseGeneration == generation else { return }
            self.windowRaiseTask = nil
            HaloLog.switcher.info("arc window raise bundleID=\(targetBundleID) → \(ok ? "ok" : "FAILED")")
            if !ok {
                self.wheel.restoreFallbackFrontApp(
                    fallbackApp,
                    requireHaloActive: LauncherArcCommitPolicy.shouldRequireHaloActiveForFallbackRestore()
                )
            }
        }
    }

    private static func requiresAX(_ chip: ArcChip) -> Bool {
        switch chip {
        case .builtin(let kind): return kind.requiresAX
        case .custom(let action): return action.kind.requiresAX
        case .emptyCustom: return false
        }
    }

    /// Chip's accent for the ripple. Built-ins have fixed colours so
    /// quit always ripples red, fullscreen yellow, hide blue. Custom
    /// falls back to the slot's identity color.
    private func rippleColor(forChip chip: ArcChip, arc: ActiveArc) -> IdentityColor {
        switch chip {
        case .builtin(.quit):
            return IdentityColor(lightness: 0.62, chroma: 0.22, hue: 24)   // red
        case .builtin(.fullscreenToggle):
            return IdentityColor(lightness: 0.78, chroma: 0.18, hue: 75)   // yellow
        case .builtin(.hide):
            return IdentityColor(lightness: 0.62, chroma: 0.20, hue: 240)  // blue
        case .custom, .emptyCustom:
            return slotColor(arc)
        }
    }

    /// The arc slot's identity colour, looked up by slotIndex.
    private func slotColor(_ arc: ActiveArc) -> IdentityColor {
        state.slots
            .first(where: { $0.id == arc.slotIndex })?.identityColor
            ?? IdentityColor(lightness: 0.6, chroma: 0.18, hue: 140)
    }
}
