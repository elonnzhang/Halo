import AppKit
import Combine
import HaloCore
import HaloUI

/// Owns the `NSEvent` monitors that drive Halo while it is on screen
/// (local key, ⇧ flagsChanged, right-click, scroll, magnify; plus demand-mounted
/// global click-outside and grid-gesture monitors) and the transient per-summon
/// input state they share.
///
/// Local monitors are inert while `state.phase == .hidden` and pass events
/// through unchanged. Global monitors are installed only while Halo needs them
/// (wheel or ALL grid visible for click-outside, ALL grid visible for trackpad
/// gestures) so Halo generates zero WindowServer global-monitor IPC while hidden. Grid-mode
/// input is forwarded to `GridModeController`, Action Arc toggles to
/// `ActionArcController`, and the summon-level actions (cancel, commit, Tab
/// profile cycle) go back to `AppDelegate` through `Handlers`.
@MainActor
final class InputMonitorCoordinator {
    /// Summon-level actions owned by `AppDelegate`. Callers should capture
    /// the delegate weakly; this coordinator is owned by it.
    struct Handlers {
        var cancel: @MainActor () -> Void
        var commit: @MainActor () -> Void
        var cycleProfile: @MainActor (_ delta: Int) -> Void
        var dismissForLocalWindowInteraction: @MainActor () -> Void
        var dismissForExternalClick: @MainActor () -> Void
        var heldSummonModifiers: @MainActor (_ hasCommand: Bool, _ hasControl: Bool, _ hasOption: Bool, _ hasShift: Bool) -> HotkeyModifiers = { _, _, _, _ in [] }
        var tabSummonModifiers: @MainActor () -> HotkeyModifiers = { [] }
        var onModifierFlagsChanged: @MainActor (_ hasCommand: Bool, _ hasControl: Bool, _ hasOption: Bool, _ hasShift: Bool) -> Void = { _, _, _, _ in }
    }

    private let state: HaloState
    private let prefs: AppPreferences
    private let wheel: HaloWindow
    private let grid: GridModeController
    private let arc: ActionArcController
    private let handlers: Handlers

    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var flagsMonitor: Any?
    nonisolated(unsafe) private var rightMouseMonitor: Any?
    nonisolated(unsafe) private var localClickOutsideMonitor: Any?
    nonisolated(unsafe) private var clickOutsideMonitor: Any?
    nonisolated(unsafe) private var scrollMonitor: Any?
    nonisolated(unsafe) private var magnifyMonitor: Any?
    nonisolated(unsafe) private var gridGestureGlobalMonitor: Any?
    nonisolated(unsafe) private var globalMonitorObserver: AnyCancellable?
    private var isInstalled = false
    private var lastGridScrollTimestamp: TimeInterval = -1
    private var lastGridMagnifyTimestamp: TimeInterval = -1
    private var scrollAccumulator = SlotScrollAccumulator()
    /// Tracks ⇧ press/release transitions in `installFlagsMonitor` so we
    /// only react on edges. NSEvent.modifierFlags reads the live HID
    /// state; flagsChanged fires on every modifier delta (including the
    /// ⌘ that arrives during the user's double-tap), so we filter for
    /// ⇧ explicitly.
    private var shiftHeld: Bool = false

    init(
        state: HaloState,
        prefs: AppPreferences,
        wheel: HaloWindow,
        grid: GridModeController,
        arc: ActionArcController,
        handlers: Handlers
    ) {
        self.state = state
        self.prefs = prefs
        self.wheel = wheel
        self.grid = grid
        self.arc = arc
        self.handlers = handlers
    }

    deinit {
        globalMonitorObserver?.cancel()
        let monitors = [
            keyMonitor,
            flagsMonitor,
            rightMouseMonitor,
            localClickOutsideMonitor,
            clickOutsideMonitor,
            scrollMonitor,
            magnifyMonitor,
            gridGestureGlobalMonitor,
        ].compactMap { $0 }
        guard !monitors.isEmpty else { return }
        if Thread.isMainThread {
            for monitor in monitors {
                NSEvent.removeMonitor(monitor)
            }
        } else {
            let box = UncheckedMonitorListBox(monitors: monitors)
            DispatchQueue.main.async {
                for monitor in box.monitors {
                    NSEvent.removeMonitor(monitor)
                }
            }
        }
    }

    // MARK: - Lifecycle

    func install() {
        uninstall()
        isInstalled = true
        installKeyMonitor()
        installFlagsMonitor()
        installRightMouseMonitor()
        installLocalClickOutsideMonitor()
        installScrollMonitor()
        installMagnifyMonitor()
        observeGlobalMonitorDemand()
    }

    /// Removes every installed monitor and cancels demand observation.
    func uninstall() {
        isInstalled = false
        globalMonitorObserver?.cancel()
        globalMonitorObserver = nil
        for monitor in [keyMonitor, flagsMonitor, rightMouseMonitor, localClickOutsideMonitor, clickOutsideMonitor, scrollMonitor, magnifyMonitor, gridGestureGlobalMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        keyMonitor = nil
        flagsMonitor = nil
        rightMouseMonitor = nil
        localClickOutsideMonitor = nil
        clickOutsideMonitor = nil
        scrollMonitor = nil
        magnifyMonitor = nil
        gridGestureGlobalMonitor = nil
    }

    /// Demand-mounts the two global `NSEvent` monitors only when Halo is on
    /// screen, eliminating idle WindowServer IPC and per-event `Task`
    /// allocations while Halo is hidden.
    ///
    /// `@Published` delivers changes synchronously on `@MainActor`, so the
    /// monitor is installed on the exact turn `phase` leaves `.hidden` or
    /// `isGridMode` turns on.
    private func observeGlobalMonitorDemand() {
        globalMonitorObserver = Publishers.CombineLatest(
            state.$phase.map { $0 != .hidden }.removeDuplicates(),
            state.$isGridMode.removeDuplicates()
        )
        .sink { [weak self] isVisible, isGridMode in
            MainActor.assumeIsolated {
                self?.syncGlobalMonitors(isVisible: isVisible, isGridMode: isGridMode)
            }
        }
    }

    private func syncGlobalMonitors(isVisible: Bool, isGridMode: Bool) {
        let needsClickOutside = isInstalled && (isVisible || isGridMode)
        if needsClickOutside {
            if clickOutsideMonitor == nil {
                installClickOutsideMonitor()
            }
        } else {
            removeClickOutsideMonitor()
        }

        let needsGridGesture = isInstalled && isGridMode
        if needsGridGesture {
            if gridGestureGlobalMonitor == nil {
                installGridGestureGlobalMonitor()
            }
        } else {
            removeGridGestureGlobalMonitor()
        }
    }

    private func removeClickOutsideMonitor() {
        guard let monitor = clickOutsideMonitor else { return }
        NSEvent.removeMonitor(monitor)
        clickOutsideMonitor = nil
    }

    private func removeGridGestureGlobalMonitor() {
        guard let monitor = gridGestureGlobalMonitor else { return }
        NSEvent.removeMonitor(monitor)
        gridGestureGlobalMonitor = nil
    }

    // MARK: - Transient state

    /// Drop the partial scroll step so the next session starts from zero.
    /// Called on summon, commit, and cancel.
    func resetScrollAccumulator() {
        scrollAccumulator.reset()
    }

    /// Seed the ⇧ edge detector from the live modifier state at summon, so a
    /// ⇧ already held when Halo appears doesn't count as a fresh press.
    func syncShiftState() {
        shiftHeld = NSEvent.modifierFlags.contains(.shift)
    }

    // MARK: - Key monitor

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.state.phase != .hidden || self.state.isGridMode else { return event }
            // Let macOS NSMenu handle arrow keys, Return, and Esc natively while open.
            if self.state.isProfileMenuOpen || self.state.gridState.isContextMenuOpen { return event }
            return self.handleKeyDown(event)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let keyCode = Int(event.keyCode)
        let flags = event.modifierFlags
        let hasCommand = flags.contains(.command)
        let hasControl = flags.contains(.control)
        let hasOption = flags.contains(.option)
        let hasShift = flags.contains(.shift)
        // Strip modifier keys currently held solely to keep a hold-to-summon
        // trigger (e.g. `⌥⌘Space` or double-tap-and-hold Left `⌥`) open, so
        // `Tab`/`⇧Tab`, `Esc`, arrows, digits, and `Return` still work while
        // holding the trigger (including in ALL after releasing Space while
        // `⌥⌘` remains held), while unrelated system chords pass through.
        let heldMods = handlers.heldSummonModifiers(hasCommand, hasControl, hasOption, hasShift)
        let effective = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption,
            hasShift: hasShift,
            heldSummonModifiers: heldMods
        )
        // ESC / ⇧ESC → in ALL with an active search query, clear search first
        // (keeping ALL open); otherwise cancel (works for wheel, Action Arc,
        // and grid mode). System chords like ⌘⌥Esc (Force Quit) pass through
        // even on key-repeat; Halo-owned repeats are swallowed.
        if keyCode == 53 {
            switch WheelKeyRouting.escapeKeyAction(
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption,
                isRepeat: event.isARepeat
            ) {
            case .perform:
                if state.handleGridEscapeIfSearching() {
                    LiveCurationFeedback.selectionTick()
                    return nil
                }
                handlers.cancel()
                return nil
            case .swallow:
                return nil
            case .passThrough:
                return event
            }
        }
        // Tab / ⇧Tab → next / previous Profile. Routes through
        // `AppDelegate.cycleProfileWhileSummoned`, which knows how to flip
        // between the wheel and the grid (ALL profile). Unrelated modifier
        // chords (`⌃Tab`, `⌃⇧Tab`, `⌥Tab`, `⌘Tab`) pass through untouched even
        // on key-repeat; Halo-owned repeats are swallowed.
        if keyCode == 48 { // Tab
            // For Tab / ⇧Tab, strip non-Shift summon modifiers across the whole
            // session (even if the user briefly released and re-pressed ⌥ or
            // ⌥⌘ inside ALL), while stripping ⇧ only when it is actively held
            // from the summon chord so free-hand ⇧Tab still cycles backward.
            let tabHeldMods = WheelKeyRouting.tabSummonModifiers(
                activeHeldModifiers: heldMods,
                sessionSummonModifiers: handlers.tabSummonModifiers()
            )
            let tabEffective = WheelKeyRouting.strippingHeldSummonModifiers(
                hasCommand: hasCommand,
                hasControl: hasControl,
                hasOption: hasOption,
                hasShift: hasShift,
                heldSummonModifiers: tabHeldMods
            )
            let tabAction = WheelKeyRouting.profileCycleTabAction(
                hasCommand: tabEffective.hasCommand,
                hasControl: tabEffective.hasControl,
                hasOption: tabEffective.hasOption,
                isRepeat: event.isARepeat
            )
            HaloLog.summon.debug(
                "tab grid=\(self.state.isGridMode) repeat=\(event.isARepeat) action=\(tabAction) raw=\(hasCommand ? "⌘" : "")\(hasOption ? "⌥" : "")\(hasControl ? "⌃" : "")\(hasShift ? "⇧" : "") held=\(tabHeldMods.symbols)"
            )
            switch tabAction {
            case .perform:
                let delta = tabEffective.hasShift ? -1 : 1
                handlers.cycleProfile(delta)
                return nil
            case .swallow:
                return nil
            case .passThrough:
                return event
            }
        }
        // Grid mode: route keystrokes to search + arrow nav. Forward `effective`
        // so held hold-to-summon modifiers (e.g. Left `⌥` or `⌥⌘`) do not block
        // arrow nav, Return/Space commit, Backspace, or ALL ⌘ shortcuts, while
        // system chords (⌃Space IME, ⌘Space, ⌃←/⌃→ Spaces, modified Return) still
        // pass through and raw Option chords never inject dead-key glyphs into search.
        // ESC and Tab were handled above.
        if state.isGridMode {
            switch grid.handleKeyDown(event, effectiveModifiers: effective) {
            case .commitRequested:
                guard GridKeyRouting.allowsDiscreteCommit(isRepeat: event.isARepeat) else {
                    return nil
                }
                handlers.commit()
                return nil
            case .handled:
                return nil
            case .passThrough:
                return event
            }
        }
        // ⌘P → pin / unpin the hovered slot's app in the active profile.
        // Uses `effective` (with held summon modifiers stripped) and the shared
        // layout-aware shortcut resolver so holding Left `⌥` + pressing `⌘P`
        // still pins cleanly, while holding `⌥⌘Space` and bumping `P` does not.
        if WheelKeyRouting.isPlainCommand(effective),
           KeyboardLayoutResolver.commandShortcutLetter(
               characters: WheelKeyRouting.commandShortcutCharacters(
                   characters: event.characters,
                   rawHasOption: hasOption,
                   rawHasControl: hasControl,
                   effective: effective
               ),
               charactersIgnoringModifiers: event.charactersIgnoringModifiers,
               keyCode: keyCode
           ) == "p" {
            guard WheelKeyRouting.allowsPinToggleShortcut(isRepeat: event.isARepeat) else {
                return nil
            }
            togglePinUnderCursor()
            return nil
        }
        if WheelKeyRouting.allowsArrowKey(hasControl: effective.hasControl, hasOption: effective.hasOption) {
            // Action Arc with 2+ window capsules: ↑/↓ move keyboard focus
            // across the capsules; ←/→ fall through to `advanceSelection`, which
            // closes `activeArc` (and clears `arcSelectedWindowIndex` and `arcHoverChip`).
            if state.activeArc != nil {
                if keyCode == 126, state.stepArcWindowSelection(by: -1) { return nil }
                if keyCode == 125, state.stepArcWindowSelection(by: 1) { return nil }
            }
            // ←↑ cycle -1, →↓ cycle +1. Routes through `advanceSelection` so
            // the keyboard path honours `scrollAnchor` (frontmost slot) on the
            // first press, matching the scroll-wheel path.
            if keyCode == 123 || keyCode == 126 { state.advanceSelection(by: -1); return nil }
            if keyCode == 124 || keyCode == 125 { state.advanceSelection(by:  1); return nil }
        }
        // Guard digit keys against system modifier chords (⌃1–9 Desktops,
        // ⌥1–9, ⌘⇧3/4/5 Screenshots) and route Action Arc chips / Wheel
        // digit-key commits. While the Action Arc is open, digits 1–6 pick
        // the chip at that index (independent of `prefs.numberKeyCommit`)
        // and any unmatched digit key (out-of-range chip or 7–=) is swallowed
        // regardless of `prefs.numberKeyCommit`.
        if let digitIndex = KeyboardLayoutResolver.digitSlotIndex(forKeyCode: keyCode) {
            switch WheelKeyRouting.digitKeyAction(
                digitSlotIndex: digitIndex,
                activeArcChipCount: state.activeArc?.chips.count,
                wheelSlotCount: state.slotCount,
                numberKeyCommit: prefs.numberKeyCommit,
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption,
                hasShift: effective.hasShift,
                isRepeat: event.isARepeat
            ) {
            case .triggerArcChip(let chipIdx):
                let isCommitting: Bool
                if case .committing = state.phase {
                    isCommitting = true
                } else {
                    isCommitting = false
                }
                guard LauncherArcCommitPolicy.canTriggerDigitChip(
                    isCommitting: isCommitting,
                    hasActiveArc: state.activeArc != nil,
                    isChipAvailable: state.activeArc?.isChipAvailable(at: chipIdx) ?? false
                ) else {
                    return nil
                }
                state.arcSelectedWindowIndex = nil
                state.arcHoverChip = chipIdx
                handlers.commit()
                return nil
            case .commitSlot(let target):
                if case .committing(let committingSlot) = state.phase, committingSlot == target {
                    return nil
                }
                state.phase = .previewing(target)
                handlers.commit()
                return nil
            case .swallow:
                return nil
            case .passThrough:
                return event
            }
        }
        // Return / Space → commit whatever is highlighted (AppDelegate gives
        // keyboard-focused Action Arc window capsules priority #1), while
        // letting system shortcuts (⌃Space IME, ⌘Space, ⌥Space, modified Return)
        // pass through untouched even on key-repeat and swallowing Halo-owned repeats.
        switch WheelKeyRouting.commitKeyAction(
            keyCode: event.keyCode,
            hasCommand: effective.hasCommand,
            hasControl: effective.hasControl,
            hasOption: effective.hasOption,
            isRepeat: event.isARepeat
        ) {
        case .perform:
            handlers.commit()
            return nil
        case .swallow:
            return nil
        case .passThrough:
            return event
        }
    }

    private func togglePinUnderCursor() {
        guard !state.isGridMode, state.phase != .hidden else { return }
        if case .committing = state.phase { return }
        guard let slotID = state.currentHoverSlot,
              let slot = LauncherSlotLookupPolicy.slot(
                  withID: slotID,
                  in: state.slots,
                  slotCount: state.slotCount
              ),
              let bundleID = slot.app?.bundleID
        else { return }
        guard prefs.togglePinInActiveProfile(bundleID: bundleID, preferredSlot: slotID) != .unsupportedSlotSource else { return }
        if state.activeArc != nil {
            arc.hideArc()
        }
        LiveCurationFeedback.selectionTick()
        SoundEffectPlayer.shared.play(.slide)
    }

    // MARK: - Action Arc triggers

    /// ⇧ flagsChanged monitor. A ⇧ press (off→on edge) toggles the arc:
    /// show if it's hidden, hide if it's already up. Releasing ⇧ does
    /// nothing — the arc stays put until the user toggles it again, hits
    /// ESC, or commits via main-hotkey release.
    private func installFlagsMonitor() {
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            guard let self = self, self.state.phase != .hidden || self.state.isGridMode else { return event }
            let flags = event.modifierFlags
            let hasCommand = flags.contains(.command)
            let hasControl = flags.contains(.control)
            let hasOption = flags.contains(.option)
            let nowHeld = flags.contains(.shift)
            self.handlers.onModifierFlagsChanged(
                hasCommand,
                hasControl,
                hasOption,
                nowHeld
            )
            // Profile pill menu open: keep the ⇧ edge detector in sync so
            // a ⇧ pressed during the menu doesn't read as a fresh press
            // afterwards, but never toggle the arc underneath the menu.
            if self.state.isProfileMenuOpen {
                self.shiftHeld = nowHeld
                return event
            }
            // Action Arc is a wheel-only affordance — silence the ⇧
            // toggle while grid mode is up, while keeping `shiftHeld` in
            // sync so ⇧Tab or uppercase search never leaves it stale.
            if self.state.isGridMode {
                self.shiftHeld = nowHeld
                return event
            }
            // Strip Halo's active hold-to-summon trigger modifiers so holding
            // e.g. `⌥⌘Space` or double-tap-holding `⌥`/`⌘`/`⌃` and pressing `⇧`
            // still toggles Action Arc, while unrelated modifier chords
            // (`⌘⇧4`, `⌘⇧5`, `⌘⇧Tab`, `⌃⇧Tab`, `⌥⇧…`) do not accidentally
            // open or dismiss it.
            let heldMods = self.handlers.heldSummonModifiers(
                hasCommand,
                hasControl,
                hasOption,
                nowHeld
            )
            let effective = WheelKeyRouting.strippingHeldSummonModifiers(
                hasCommand: hasCommand,
                hasControl: hasControl,
                hasOption: hasOption,
                hasShift: nowHeld,
                heldSummonModifiers: heldMods
            )
            let previousShiftHeld = self.shiftHeld
            self.shiftHeld = nowHeld
            guard ArcExecutor.shouldToggleOnShiftEdge(
                previousShiftHeld: previousShiftHeld,
                nowShiftHeld: nowHeld,
                effectiveHasCommand: effective.hasCommand,
                effectiveHasControl: effective.hasControl,
                effectiveHasOption: effective.hasOption
            ) else {
                return event
            }
            self.arc.toggle()
            return event
        }
    }

    /// Right-mouse / two-finger-tap monitor. A press toggles the arc;
    /// release is ignored. Trackpad secondary click (System Settings →
    /// Trackpad → Secondary click = two-finger tap/click) is dispatched
    /// as `.rightMouseDown` by AppKit, so this single monitor catches
    /// both physical right-click and the trackpad gesture.
    private func installRightMouseMonitor() {
        rightMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.rightMouseDown]
        ) { [weak self] event in
            guard let self = self, self.state.phase != .hidden else { return event }
            // Right-click is for the Action Arc — wheel only. Let the
            // event flow normally in grid mode (the grid view doesn't
            // currently use right-click but might gain a context menu
            // later, and we don't want a global swallow here).
            if self.state.isGridMode { return event }
            if self.state.isProfileMenuOpen { return event }
            // Only intercept right-clicks aimed at the wheel panel itself so
            // open Settings / Practice / Studio windows keep normal context menus.
            guard event.window === self.wheel.panel else { return event }
            if case .committing = self.state.phase { return nil }
            // Right-click on the profile strip opens the pill context menu
            // (ProfileTabBar's secondary-click overlay) instead of the arc.
            // The strip is hit-test-disabled while the arc is up, so this
            // only applies with no arc showing.
            if self.state.activeArc == nil {
                let screenPoint = self.wheel.panel.convertPoint(toScreen: event.locationInWindow)
                if self.isInProfileStrip(screenPoint: screenPoint) {
                    return event
                }
            }
            self.arc.toggle()
            // Swallow so the right-click can't drop a context menu onto
            // whatever's behind Halo.
            return nil
        }
    }

    /// Whether `screenPoint` lies in the profile tab strip's corridor
    /// (past the visible disc rim on the strip's side). Mirrors the hover
    /// dead-zone in `HaloWindow.updateHoverFromCursor`; false with a
    /// single profile, where the strip is hidden.
    private func isInProfileStrip(screenPoint: CGPoint) -> Bool {
        let centered = RadialGeometry.centeredPoint(
            forScreenCursor: screenPoint,
            inPanelFrame: wheel.panel.frame,
            wheelScale: state.wheelScale
        )
        let wheelLayout = RadialGeometry.liveRingLayout(slotCount: state.slotCount)
        let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let corridorRadius = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: wheelLayout.visibleOuterRadius,
            envelopeVisibleOuterRadius: envelopeLayout.visibleOuterRadius,
            canvasDiameter: envelopeLayout.totalDiameter,
            edgeAnchor: state.edgeAnchor,
            visibleBounds: state.visibleCanvasBounds,
            deadzoneRadius: wheelLayout.deadzoneRadius
        )
        let stripHorizontalRange = RadialGeometry.profileStripHorizontalBounds(
            pills: state.profilePills,
            canvasDiameter: envelopeLayout.totalDiameter,
            visibleBounds: state.visibleCanvasBounds
        )
        let stripBandInnerRadius = RadialGeometry.profileStripBandInnerRadius(
            canvasDiameter: envelopeLayout.totalDiameter,
            edgeAnchor: state.edgeAnchor,
            visibleBounds: state.visibleCanvasBounds
        )
        return RadialGeometry.isInProfileStripCorridor(
            centeredPoint: centered,
            edgeAnchor: state.edgeAnchor,
            visibleOuterRadius: corridorRadius,
            profileCount: state.profilePills.count,
            hasActiveArc: state.activeArc != nil,
            stripHorizontalRange: stripHorizontalRange,
            stripBandInnerRadius: stripBandInnerRadius
        )
    }

    private func heldSummonModifiers(for flags: NSEvent.ModifierFlags) -> HotkeyModifiers {
        handlers.heldSummonModifiers(
            flags.contains(.command),
            flags.contains(.control),
            flags.contains(.option),
            flags.contains(.shift)
        )
    }

    // MARK: - Scroll and click-outside

    /// Local monitor that translates scrollWheel events into slot-cycle
    /// steps while Halo is up. Halo `NSApp.activate()`s on summon, so a
    /// local monitor catches both touchpad and mouse-wheel input.
    /// Accumulates `scrollingDeltaY` and ticks one slot per ±32 pixel-
    /// equivalents to ride out touchpad inertia (spec §2.3 deadband).
    private func installScrollMonitor() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self = self,
                  self.state.phase != .hidden || self.state.isGridMode
            else { return event }
            if self.state.isProfileMenuOpen || self.state.gridState.isContextMenuOpen { return event }

            // Grid mode: the grid pans / zooms its honeycomb and consumes
            // the scroll regardless of `scrollToSwitch`, but only when aimed
            // at the ALL panel (or within its display for window-less local
            // events). Gestures over Halo's secondary windows (Settings,
            // Studio, Practice, Pin Picker, Welcome) pass straight through.
            if self.state.isGridMode {
                let targetWindow = event.window
                let isTargetGridPanel = targetWindow.map {
                    $0 === self.grid.panel || $0.parent === self.grid.panel
                } ?? false
                guard LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
                    isProfileMenuOpen: self.state.isProfileMenuOpen,
                    hasTargetWindow: targetWindow != nil,
                    isTargetGridPanel: isTargetGridPanel,
                    gridPanelFrame: self.grid.panel.frame,
                    pointerScreenPoint: NSEvent.mouseLocation
                ) else {
                    return event
                }
                if event.timestamp > 0 {
                    self.lastGridScrollTimestamp = event.timestamp
                }
                let heldMods = self.heldSummonModifiers(for: event.modifierFlags)
                self.grid.handleScroll(event, heldSummonModifiers: heldMods)
                return nil
            }

            let targetWindow = event.window
            let isTargetWheelPanel = targetWindow.map {
                $0 === self.wheel.panel || $0.parent === self.wheel.panel
            } ?? false
            guard LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: self.state.phase != .hidden,
                isGridMode: self.state.isGridMode,
                isProfileMenuOpen: self.state.isProfileMenuOpen,
                scrollToSwitch: self.prefs.scrollToSwitch,
                hasTargetWindow: targetWindow != nil,
                isTargetWheelPanel: isTargetWheelPanel,
                wheelScreenFrame: self.wheelScreenFrame(),
                pointerScreenPoint: NSEvent.mouseLocation
            ) else {
                self.scrollAccumulator.reset()
                return event
            }
            if case .committing = self.state.phase { return nil }
            let isPhaseEnd = event.phase == .ended || event.phase == .cancelled
                || event.momentumPhase == .ended || event.momentumPhase == .cancelled
            let steps = self.scrollAccumulator.consume(
                delta: event.scrollingDeltaY,
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isPhaseEnd: isPhaseEnd
            )
            if steps != 0 {
                let direction = steps > 0 ? -1 : 1  // up → counter-clockwise, down → clockwise
                for _ in 0..<abs(steps) {
                    self.state.advanceSelection(by: direction)
                }
            }
            return nil   // Halo is overlay-focused; no one else needs this
        }
    }

    private func installMagnifyMonitor() {
        magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify]) { [weak self] event in
            guard let self, self.state.isGridMode else { return event }
            let targetWindow = event.window
            let isTargetGridPanel = targetWindow.map {
                $0 === self.grid.panel || $0.parent === self.grid.panel
            } ?? false
            guard LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: true,
                isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
                isProfileMenuOpen: self.state.isProfileMenuOpen,
                hasTargetWindow: targetWindow != nil,
                isTargetGridPanel: isTargetGridPanel,
                gridPanelFrame: self.grid.panel.frame,
                pointerScreenPoint: NSEvent.mouseLocation
            ) else {
                self.scrollAccumulator.reset()
                return event
            }
            if event.timestamp > 0 {
                self.lastGridMagnifyTimestamp = event.timestamp
            }
            self.grid.handleMagnify(event)
            return nil
        }
    }

    private func wheelScreenFrame() -> CGRect? {
        let screens = NSScreen.screens
        if let owning = wheel.panel.screen, screens.contains(where: { $0 === owning }) {
            return owning.frame
        }
        let panelFrame = wheel.panel.frame
        guard !panelFrame.isNull, !panelFrame.isInfinite, !panelFrame.isEmpty else {
            return nil
        }
        let center = CGPoint(x: panelFrame.midX, y: panelFrame.midY)
        guard let index = RadialPanelFrame.screenIndex(
            containing: center,
            in: screens.map(\.frame)
        ) else {
            return nil
        }
        return screens[index].frame
    }

    /// Global fallback for trackpad two-finger scroll and pinch while ALL is
    /// visible. On macOS 14+, cooperative `NSApp.activate()` on a
    /// `.nonactivatingPanel` can leave the previous app active, in which case
    /// gesture events can route outside Halo's local monitor. Pointer/scroll/
    /// gesture global monitors do not require Accessibility permission.
    ///
    /// Demand-mounted only while `isGridMode` is true and gated to the ALL
    /// panel's screen bounds so gestures over another display never pan or
    /// zoom ALL on the active display.
    private func installGridGestureGlobalMonitor() {
        gridGestureGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.scrollWheel, .magnify]
        ) { [weak self] event in
            let type = event.type
            let timestamp = event.timestamp
            let flags = event.modifierFlags
            let mouse = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self,
                      LauncherGlobalGridGesturePolicy.shouldRoute(
                          isGridMode: self.state.isGridMode,
                          isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
                          gridPanelFrame: self.grid.panel.frame,
                          pointerScreenPoint: mouse
                      )
                else { return }
                switch type {
                case .scrollWheel:
                    if timestamp > 0 {
                        guard timestamp != self.lastGridScrollTimestamp else { return }
                        self.lastGridScrollTimestamp = timestamp
                    }
                    let heldMods = self.heldSummonModifiers(for: flags)
                    self.grid.handleScroll(event, heldSummonModifiers: heldMods)
                case .magnify:
                    if timestamp > 0 {
                        guard timestamp != self.lastGridMagnifyTimestamp else { return }
                        self.lastGridMagnifyTimestamp = timestamp
                    }
                    self.grid.handleMagnify(event)
                default:
                    break
                }
            }
        }
    }

    /// Local monitor that dismisses an active Wheel or ALL overlay when the
    /// user clicks one of Halo's own secondary windows (Settings, Studio,
    /// Practice, Pin Picker, Welcome, or the menu bar status item). Global
    /// click-outside monitors never see clicks aimed at Halo's own windows.
    /// The click event is always returned untouched so it still lands on the
    /// target window.
    private func installLocalClickOutsideMonitor() {
        localClickOutsideMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            let isVisible = self.state.phase != .hidden || self.grid.isActive
            let clickTimestamp = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
            let targetWindow = event.window
            let isTargetLauncherPanel: Bool
            if let targetWindow {
                isTargetLauncherPanel = targetWindow === self.wheel.panel
                    || targetWindow.parent === self.wheel.panel
                    || (self.grid.isActive && (targetWindow === self.grid.panel || targetWindow.parent === self.grid.panel))
            } else {
                isTargetLauncherPanel = false
            }
            if LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: isVisible,
                isProfileMenuOpen: self.state.isProfileMenuOpen,
                isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
                clickTimestamp: clickTimestamp,
                profileMenuClosedAt: self.state.profileMenuClosedAt,
                gridContextMenuClosedAt: self.state.gridState.contextMenuClosedAt,
                hasTargetWindow: targetWindow != nil,
                isTargetLauncherPanel: isTargetLauncherPanel
            ) {
                self.handlers.dismissForLocalWindowInteraction()
            }
            return event
        }
    }

    private func installClickOutsideMonitor() {
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            // Hop to MainActor instead of `assumeIsolated`: global event
            // monitors are documented to fire on main, but
            // `assumeIsolated` is a runtime trap if that ever changes,
            // and Swift 6 strict concurrency wants explicit isolation.
            let mouse = NSEvent.mouseLocation
            let clickTimestamp = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
            Task { @MainActor in
                guard let self else { return }
                let isVisible = self.state.phase != .hidden || self.grid.isActive
                let activePanelFrame = self.grid.isActive ? self.grid.panel.frame : self.wheel.panel.frame
                if LauncherGlobalClickDismissPolicy.shouldDismiss(
                    isVisible: isVisible,
                    isProfileMenuOpen: self.state.isProfileMenuOpen,
                    isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
                    clickTimestamp: clickTimestamp,
                    profileMenuClosedAt: self.state.profileMenuClosedAt,
                    gridContextMenuClosedAt: self.state.gridState.contextMenuClosedAt,
                    activePanelFrame: activePanelFrame,
                    clickScreenPoint: mouse
                ) {
                    self.handlers.dismissForExternalClick()
                }
            }
        }
    }
}

private struct UncheckedMonitorListBox: @unchecked Sendable {
    let monitors: [Any]
}
