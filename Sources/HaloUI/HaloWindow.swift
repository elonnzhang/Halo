import AppKit
import Combine
import SwiftUI
import HaloCore

/// Transparent floating panel that hosts the radial Halo. While visible, a
/// 60 fps cursor timer polls `NSEvent.mouseLocation` and drives
/// `state.updateHover(slot:)` — that's the primary hover mechanism, because
/// `.onContinuousHover` / mouse-moved events don't reliably fire for
/// non-activating panels.
///
/// On summon we activate Halo (`NSApp.activate(ignoringOtherApps: true)`) so
/// local `NSEvent` monitors receive keystrokes (ESC, Return, digits). The
/// previous frontmost app is remembered and restored on cancel; on commit the
/// Switcher activates the target app directly.
@MainActor
public final class HaloWindow {
    public let panel: NSPanel
    private let state: HaloState
    private let prefs: AppPreferences
    nonisolated(unsafe) private var cursorTimer: Timer?
    /// Bumped whenever a summon ends or the grid takes the cursor, so a tick
    /// from an older session can never perform a hover transition after the
    /// target app has become frontmost.
    private var cursorGeneration: UInt = 0
    private var pointerGate = PointerReclaimGate()
    internal var previousFrontApp: NSRunningApplication?
    /// One ripple panel reused by every commit: building a panel and its
    /// hosting view costs ~1.6 ms on the path between release and switch.
    /// Stored behind an optional backing field so teardown/cancel paths never
    /// lazily instantiate an AppKit panel.
    nonisolated(unsafe) private var ripplePanelStorage: NSPanel?
    internal var ripplePanel: NSPanel {
        if let existing = ripplePanelStorage {
            return existing
        }
        let panel = makeRipplePanel()
        ripplePanelStorage = panel
        return panel
    }
    internal var hasAllocatedRipplePanel: Bool {
        ripplePanelStorage != nil
    }
    internal var hasActiveRippleDismissTask: Bool {
        rippleDismissTask != nil
    }
    private let rippleHost = NSHostingView(rootView: AnyView(EmptyView()))
    private var rippleGeneration: UInt = 0
    nonisolated(unsafe) private var rippleDismissTask: Task<Void, Never>?
    /// Halo windows other than the Halo panel that were visible at summon
    /// time and have been ordered-out to keep them from riding up with the
    /// overlay on macOS 12 / 13. macOS 14+ uses the targeted `NSApp.activate()`
    /// instead and leaves this empty. Ordered front on cancel; ordered back on
    /// commit so open Halo windows are never left orphaned (`isVisible == false`).
    internal private(set) var hiddenForSummon: [NSWindow] = []
    /// Bumped on every summon. A dismiss fade that finishes after Halo was
    /// summoned again must neither hide the new wheel nor collapse its
    /// summon animation back to the hub.
    private var presentation: UInt = 0
    private var pendingDismissPresentation: UInt?
    nonisolated(unsafe) private var dismissDeadlineTask: Task<Void, Never>?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    internal let backdrop = StudioBackdropPanel()

    private var isDismissing: Bool { pendingDismissPresentation != nil }
    /// Original un-clamped anchor and edge-anchor captured at summon time so
    /// switching between profiles with different wheel scales or slot counts
    /// always re-clamps from the same origin and never flips the profile tab
    /// bar between top and bottom mid-summon.
    internal var summonAnchor: CGPoint?
    internal var summonEdgeAnchor: SummonEdgeAnchor?
    private var slotCountObserver: AnyCancellable?
    private var prefsLayoutObserver: AnyCancellable?
    nonisolated(unsafe) private var prefsLayoutRefitTask: Task<Void, Never>?
    nonisolated(unsafe) private var slotCountSyncTask: Task<Void, Never>?
    private var lastAppliedLayoutKey: WheelPanelLayoutKey?
    private var lastObservedSlotCount: Int
    private var lastObservedEnvelope: Int
    private var lastObservedHasProfileStrip: Bool
    private var lastObservedProfileStripSignature: [ProfileStripSignatureEntry]
    private var hapticPhaseObserver: AnyCancellable?
    private var hapticArcObserver: AnyCancellable?
    private var hapticArcChipObserver: AnyCancellable?
    private var hapticArcWindowObserver: AnyCancellable?
    /// Last hovered slot reported to haptics, so `hovering → previewing`
    /// transitions on the same slot don't double-tick.
    private var lastHapticSlot: Int?
    /// Last Action Arc target bundle ID that produced an `arcToggle()` tick.
    /// Tracking bundle ID instead of slot index avoids spurious haptics when a
    /// live background slot refresh shifts the open arc to an adjacent slot.
    private var lastHapticArcBundleID: String?
    /// Last hovered Action Arc chip that produced a `selectionTick()`.
    private var lastHapticArcChip: Int?
    /// Last highlighted Action Arc window capsule (keyboard focus or pointer
    /// hover) that produced a `selectionTick()`.
    private var lastHapticArcWindow: Int?
    internal private(set) var isBackdropPresented = false
    internal private(set) var panelFrameUpdateCount = 0
    internal var hasActiveDismissDeadlineTask: Bool {
        dismissDeadlineTask != nil
    }
    /// Test hook mirroring `StudioBackdropPanel.reduceMotionOverride` so unit
    /// tests can exercise both normal and Reduce Motion paths deterministically.
    internal var reduceMotionOverride: Bool?
    /// Test hook mirroring `reduceMotionOverride` so unit tests can exercise
    /// both normal and Reduce Transparency paths deterministically.
    internal var reduceTransparencyOverride: Bool?
    /// Test hook mirroring `reduceMotionOverride` so unit tests can exercise
    /// active/inactive activation-yield paths deterministically without
    /// changing host app focus.
    internal var isHaloActiveOverride: Bool?
    /// Test hook for yielding app activation when no fallback frontmost app
    /// can be reactivated. Defaults to `NSApp?.hide(nil)`.
    internal var yieldActivation: @MainActor () -> Void = { NSApp?.hide(nil) }

    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var isHaloCurrentlyActive: Bool {
        isHaloActiveOverride ?? (NSApp?.isActive == true)
    }

    internal enum HiddenWindowRestoreAction: Equatable, Sendable {
        case orderFront
        case orderBack
    }

    internal static func hiddenWindowRestoreAction(restoreToFront: Bool) -> HiddenWindowRestoreAction {
        restoreToFront ? .orderFront : .orderBack
    }

    /// Filters `NSApp.windows` down to visible top-level standard windows
    /// (e.g. Settings, Studio, Practice) that should be ordered out around
    /// macOS 13 activation. Excludes panels, `NSStatusBarWindow` (borderless,
    /// `.statusBar` level), sheets, child windows, popovers, and non-normal
    /// level windows.
    @MainActor
    internal static func windowsToHideForSummon(from windows: [NSWindow]) -> [NSWindow] {
        windows.filter {
            !($0 is NSPanel)
                && $0.isVisible
                && $0.sheetParent == nil
                && $0.parent == nil
                && $0.styleMask.contains(.titled)
                && $0.level == .normal
        }
    }

    /// Restore Halo windows that were ordered-out on macOS 13 summon so they
    /// remain reachable in Mission Control and `⌘\`` instead of staying orphaned
    /// (`isVisible == false`) after commit.
    internal static func restoreHiddenWindows(
        _ windows: [NSWindow],
        restoreToFront: Bool,
        perform: ((NSWindow, HiddenWindowRestoreAction) -> Void)? = nil
    ) {
        let action = hiddenWindowRestoreAction(restoreToFront: restoreToFront)
        for win in windows {
            if let perform {
                perform(win, action)
            } else {
                switch action {
                case .orderFront:
                    win.orderFront(nil)
                case .orderBack:
                    win.orderBack(nil)
                }
            }
        }
    }

    /// Atomically drains the macOS 13 `hiddenForSummon` list and clears storage
    /// so `GridModeController` can transfer ownership across Wheel ↔ ALL
    /// transitions without restoring any window twice.
    public func takeHiddenForSummon() -> [NSWindow] {
        let taken = hiddenForSummon
        hiddenForSummon.removeAll()
        return taken
    }

    /// Merges windows into the macOS 13 `hiddenForSummon` list without wiping
    /// existing entries or duplicating windows by object identity (`===`). Used
    /// both on summon and during Wheel ↔ ALL handoffs in `GridModeController`.
    public func mergeHiddenForSummon(_ windows: [NSWindow]) {
        hiddenForSummon = HaloGridWindow.mergeHiddenWindows(
            existing: hiddenForSummon,
            newlyVisible: windows
        )
    }

    internal static func summonFadeDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.12
    }

    internal static func dismissFadeDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.18
    }

    internal static func isSelfApplication(
        frontmostPID: pid_t?,
        frontmostBundleID: String?,
        selfPID: pid_t,
        selfBundleID: String?
    ) -> Bool {
        if let frontmostPID, frontmostPID > 0, selfPID > 0, frontmostPID == selfPID {
            return true
        }
        guard let front = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !front.isEmpty,
              let own = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !own.isEmpty else {
            return false
        }
        return front.caseInsensitiveCompare(own) == .orderedSame
    }

    /// Determines whether an existing `previousFrontApp` should be preserved
    /// when `summon(at:)` fires while Halo itself is already frontmost (for
    /// example, re-summoning the Wheel while the Wheel or ALL grid is open).
    internal static func shouldPreservePreviousFrontApp(
        liveFrontIsSelf: Bool,
        isLauncherActive: Bool,
        existingIsTerminated: Bool
    ) -> Bool {
        liveFrontIsSelf && isLauncherActive && !existingIsTerminated
    }

    internal static func shouldImmediatelyHideBackdropWhenInactive(isBackdropHiding: Bool) -> Bool {
        !isBackdropHiding
    }

    public func setArtwork(_ artwork: StudioArtwork) {
        state.artwork = artwork
        guard isWheelActivelyPresented else {
            isBackdropPresented = false
            if Self.shouldImmediatelyHideBackdropWhenInactive(isBackdropHiding: backdrop.isHiding) {
                hideBackdrop(animated: false)
            }
            return
        }
        guard let screen = activeScreen(for: currentAnchorPoint()) else {
            hideBackdrop(animated: false)
            return
        }
        syncVisiblePresentation(on: screen)
    }

    internal struct WheelPanelLayoutKey: Equatable, Sendable {
        static let defaultPanelScale: CGFloat = 1.0
        static let defaultHaloDiameter: CGFloat = 380
        static let defaultIconSize: CGFloat = 48
        static let defaultDeadzoneDiameter: CGFloat = 112
        static let defaultVisibleOuterFactor: CGFloat = 0.84

        let envelopeSlotCount: Int
        let panelScale: CGFloat
        let haloDiameter: CGFloat
        let iconSize: CGFloat
        let iconRadius: CGFloat

        init(
            envelopeSlotCount: Int,
            panelScale: CGFloat,
            haloDiameter: CGFloat,
            iconSize: CGFloat,
            iconRadius: CGFloat
        ) {
            let safeEnvelope = max(1, min(WheelSlotResolver.maxDynamicSlotCount, envelopeSlotCount))
            let safeScale: CGFloat = (panelScale.isFinite && panelScale > 0) ? panelScale : Self.defaultPanelScale
            let safeDiameter: CGFloat = (haloDiameter.isFinite && haloDiameter > 0)
                ? haloDiameter
                : Self.defaultHaloDiameter
            let safeIconSize: CGFloat = (iconSize.isFinite && iconSize > 0)
                ? iconSize
                : Self.defaultIconSize
            let defaultRadius = (safeDiameter / 2 * Self.defaultVisibleOuterFactor + Self.defaultDeadzoneDiameter / 2) / 2
            let safeIconRadius: CGFloat = (iconRadius.isFinite && iconRadius > 0)
                ? iconRadius
                : defaultRadius

            self.envelopeSlotCount = safeEnvelope
            self.panelScale = safeScale
            self.haloDiameter = safeDiameter
            self.iconSize = safeIconSize
            self.iconRadius = safeIconRadius
        }

        @MainActor
        static func capture(envelopeSlotCount: Int, prefs: AppPreferences) -> WheelPanelLayoutKey {
            WheelPanelLayoutKey(
                envelopeSlotCount: envelopeSlotCount,
                panelScale: prefs.panelScale,
                haloDiameter: prefs.haloDiameter,
                iconSize: prefs.iconSize,
                iconRadius: prefs.iconRadius
            )
        }
    }

    nonisolated internal static func shouldRefitPanelForLayoutChange(
        previous: WheelPanelLayoutKey?,
        next: WheelPanelLayoutKey,
        isWheelActivelyPresented: Bool,
        isDismissing: Bool
    ) -> Bool {
        isWheelActivelyPresented && !isDismissing && previous != next
    }

    internal enum SlotEnvelopeSyncAction: Equatable, Sendable {
        case none
        case syncBackdropOnly
        case refitPanelAndBackdrop
    }

    internal struct ProfileStripSignatureEntry: Equatable, Sendable {
        let isAllPill: Bool
        let name: String
    }

    nonisolated internal static func profileStripSignature(for pills: [ProfilePill]) -> [ProfileStripSignatureEntry] {
        guard pills.count > 1 else { return [] }
        return pills.map { ProfileStripSignatureEntry(isAllPill: $0.id == GridProfile.id, name: $0.name) }
    }

    nonisolated internal static func slotEnvelopeSyncAction(
        previousSlotCount: Int,
        previousEnvelope: Int,
        previousHasProfileStrip: Bool = false,
        nextSlotCount: Int,
        nextEnvelope: Int,
        nextHasProfileStrip: Bool = false,
        profileStripLayoutChanged: Bool = false,
        isBackdropPresented: Bool
    ) -> SlotEnvelopeSyncAction {
        let prevEffective = max(previousSlotCount, previousEnvelope)
        let nextEffective = max(nextSlotCount, nextEnvelope)
        if prevEffective != nextEffective {
            return .refitPanelAndBackdrop
        }
        if (previousSlotCount != nextSlotCount
            || previousHasProfileStrip != nextHasProfileStrip
            || profileStripLayoutChanged)
            && isBackdropPresented {
            return .syncBackdropOnly
        }
        return .none
    }

    public init(state: HaloState, prefs: AppPreferences = .shared) {
        self.state = state
        self.prefs = prefs
        let initialStripSignature = Self.profileStripSignature(for: state.profilePills)
        self.lastObservedSlotCount = state.slotCount
        self.lastObservedEnvelope = state.layoutEnvelopeSlotCount
        self.lastObservedHasProfileStrip = !initialStripSignature.isEmpty
        self.lastObservedProfileStripSignature = initialStripSignature
        self.lastAppliedLayoutKey = WheelPanelLayoutKey.capture(
            envelopeSlotCount: state.effectiveEnvelopeSlotCount,
            prefs: prefs
        )
        let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let size = layout.totalDiameter * state.wheelScale
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        // HaloOverlayPanel forces `canBecomeKey` — a borderless
        // `.nonactivatingPanel` otherwise refuses key focus, so keyDown for
        // Cmd+digit while the user is still holding Cmd from the double-tap
        // would route to the previously-frontmost app and fire its
        // shortcuts instead of reaching our local monitor.
        let panel = HaloOverlayPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = false
        // Inherit appearance from NSApp.appearance (driven by
        // AppPreferences.appearanceMode) so the wheel flips with the
        // user's theme choice. Pre-fix this was pinned to .darkAqua.

        let host = NSHostingView(rootView: RadialView(state: state))
        host.frame = rect
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        self.panel = panel

        // Keep panel bounds and Studio backdrop reserved geometry in lockstep
        // when the session envelope grows/shrinks, the active profile crosses
        // ring boundaries inside a fixed envelope, or the profile strip appears,
        // disappears, resizes, or renames while visible.
        self.slotCountObserver = Publishers.CombineLatest3(
            state.$slotCount,
            state.$layoutEnvelopeSlotCount,
            state.$profilePills.map { Self.profileStripSignature(for: $0) }
        )
            .removeDuplicates(by: ==)
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleSlotEnvelopeSync()
                }
            }

        // Refit panel bounds, visibleCanvasBounds, and Studio backdrop live
        // when Wheel layout preferences mutate while the Wheel is visible.
        self.prefsLayoutObserver = prefs.objectWillChange
            .sink { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.schedulePrefsLayoutRefit()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.schedulePrefsLayoutRefit()
                    }
                }
            }

        // Haptics. `HaloState.phase` carries every selection source — the
        // 60 Hz cursor poll, scroll wheel, arrow keys, digit commit, and
        // Action Arc chip commits — so observing it here covers them all
        // without touching the HaloApp call sites. Values are mapped to
        // Sendable structs before hopping back onto the main actor.
        self.hapticPhaseObserver = state.$phase
            .map { phase -> HapticPhaseEvent in
                switch phase {
                case .hovering(let i), .previewing(let i):
                    return HapticPhaseEvent(slot: i, isCommitting: false)
                case .committing(let i):
                    return HapticPhaseEvent(slot: i, isCommitting: true)
                case .idle, .hidden:
                    return HapticPhaseEvent(slot: nil, isCommitting: false)
                }
            }
            .sink { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleHapticPhase(event)
                }
            }
        self.hapticArcObserver = state.$activeArc
            .map { HapticArcEvent(bundleID: $0?.bundleID) }
            .sink { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleHapticArc(event)
                }
            }
        self.hapticArcChipObserver = state.$arcHoverChip
            .sink { [weak self] chip in
                MainActor.assumeIsolated {
                    self?.handleHapticArcChip(chip)
                }
            }
        self.hapticArcWindowObserver = Publishers.CombineLatest(
            state.$arcSelectedWindowIndex,
            state.$arcHoverWindowIndex
        )
            .map { Self.resolvedHapticArcWindowIndex(selected: $0, hovered: $1) }
            .removeDuplicates()
            .sink { [weak self] windowIndex in
                MainActor.assumeIsolated {
                    self?.handleHapticArcWindow(windowIndex)
                }
            }

        self.screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refitToCurrentScreen()
            }
        }
    }

    private struct TeardownHandles: @unchecked Sendable {
        let timer: Timer?
        let screenObserver: NSObjectProtocol?
        let ripplePanel: NSPanel?
    }

    deinit {
        dismissDeadlineTask?.cancel()
        rippleDismissTask?.cancel()
        prefsLayoutRefitTask?.cancel()
        slotCountSyncTask?.cancel()
        let handles = TeardownHandles(
            timer: cursorTimer,
            screenObserver: screenObserver,
            ripplePanel: ripplePanelStorage
        )
        guard handles.timer != nil || handles.screenObserver != nil || handles.ripplePanel != nil else { return }
        let cleanup: @MainActor () -> Void = {
            if let observer = handles.screenObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            handles.timer?.invalidate()
            handles.ripplePanel?.orderOut(nil)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(cleanup)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(cleanup)
            }
        }
    }

    // MARK: - Haptic routing

    private struct HapticPhaseEvent: Sendable {
        let slot: Int?
        let isCommitting: Bool
    }

    private struct HapticArcEvent: Sendable {
        let bundleID: String?
    }

    private func handleHapticPhase(_ event: HapticPhaseEvent) {
        if event.isCommitting {
            HapticFeedback.commit()
        }
        guard event.slot != lastHapticSlot else { return }
        lastHapticSlot = event.slot
        if event.slot != nil, !event.isCommitting {
            HapticFeedback.selectionTick()
        }
    }

    private func handleHapticArc(_ event: HapticArcEvent) {
        guard let bundleID = event.bundleID else {
            lastHapticArcBundleID = nil
            return
        }
        guard bundleID != lastHapticArcBundleID else { return }
        lastHapticArcBundleID = bundleID
        HapticFeedback.arcToggle()
    }

    private func handleHapticArcChip(_ chip: Int?) {
        guard let chip else {
            lastHapticArcChip = nil
            return
        }
        guard chip != lastHapticArcChip else { return }
        lastHapticArcChip = chip
        HapticFeedback.selectionTick()
    }

    nonisolated internal static func resolvedHapticArcWindowIndex(
        selected: Int?,
        hovered: Int?
    ) -> Int? {
        selected ?? hovered
    }

    nonisolated internal static func shouldFireHapticArcWindowTick(
        previous: Int?,
        next: Int?
    ) -> Bool {
        next != nil && next != previous
    }

    private func handleHapticArcWindow(_ windowIndex: Int?) {
        let shouldFire = Self.shouldFireHapticArcWindowTick(
            previous: lastHapticArcWindow,
            next: windowIndex
        )
        lastHapticArcWindow = windowIndex
        if shouldFire {
            HapticFeedback.selectionTick()
        }
    }

    // MARK: - Summon / dismiss

    public func summon(at origin: CGPoint? = nil, preservingFrontAppContext: Bool = false) {
        cursorGeneration &+= 1
        prefsLayoutRefitTask?.cancel()
        prefsLayoutRefitTask = nil
        slotCountSyncTask?.cancel()
        slotCountSyncTask = nil
        let wasLauncherActive = preservingFrontAppContext || state.phase != .hidden || state.isGridMode
        // Recompute scaled size each summon — `panelScale` and theme scale can
        // change at runtime without an app restart.
        let cursor = origin ?? NSEvent.mouseLocation
        guard let screen = screenContaining(cursor) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        summonAnchor = cursor
        summonEdgeAnchor = nil
        let placement = applyPanelPlacement(forAnchor: cursor, on: screen, forceFrameUpdate: true)
        summonEdgeAnchor = placement.edgeAnchor

        // Always warp the cursor to the panel centre on summon. When the
        // summon was already cursor-anchored AND no edge clamp happened
        // this is a no-op; on edge clamps or menu-bar summons it pulls
        // the cursor into the deadzone so the user can immediately point
        // out toward a slot. User directive: 鼠标始终在 Halo 圆心.
        warpCursorToPanelCentre(frame: placement.frame)

        let liveFront = NSWorkspace.shared.frontmostApplication
        let liveFrontIsSelf = Self.isSelfApplication(
            frontmostPID: liveFront?.processIdentifier,
            frontmostBundleID: liveFront?.bundleIdentifier,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            selfBundleID: Bundle.main.bundleIdentifier
        )
        if liveFrontIsSelf {
            let existingIsTerminated = previousFrontApp?.isTerminated ?? true
            if !Self.shouldPreservePreviousFrontApp(
                liveFrontIsSelf: true,
                isLauncherActive: wasLauncherActive,
                existingIsTerminated: existingIsTerminated
            ) {
                previousFrontApp = nil
            }
        } else {
            previousFrontApp = liveFront
        }
        // Publish to the view layer so the centre hub can render the
        // pre-summon app's icon. Captured BEFORE NSApp.activate flips
        // frontmost to Halo itself.
        state.summonOriginBundleID = previousFrontApp?.bundleIdentifier

        let reduceMotion = self.reduceMotion
        // Reset the SwiftUI-side progress and any stale arc/hover selection
        // BEFORE the panel is visible. Under normal motion we start collapsed
        // at the centre (0) so the explosion animation always starts from 0 —
        // a stale 1.0 from a previous dismiss would otherwise race the panel
        // fade-in and the wheel would appear pre-settled. Under Reduce Motion
        // we skip the scale explosion (0.40 → 1.00) and rely on the panel's
        // 50ms fade.
        state.hideArc()
        state.phase = .idle
        state.summonProgress = reduceMotion ? 1 : 0
        state.dismissProgress = 0

        cancelRipple()
        cancelDismissDeadline()
        pendingDismissPresentation = nil
        presentation &+= 1
        panel.ignoresMouseEvents = false
        panel.alphaValue = 0
        if NSApp?.isHidden == true {
            NSApp?.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        presentBackdrop(on: screen, measureSignpost: true)
        // Activate without pulling every Halo window to the front. On
        // macOS 14+ the new `NSApp.activate()` honours that intent —
        // local NSEvent monitors still fire (we need ESC / arrow / digit)
        // but an open Settings window stays where it was. macOS 12 / 13
        // only have the older `activate(ignoringOtherApps:)` which raises
        // ALL windows, so on those systems we explicitly order other Halo
        // windows out around the activation and restore them on cancel.
        // Only regular windows (Settings, the pin picker) are hidden; panels
        // such as a fading ALL grid stay put, as they do on macOS 14+.
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            let newlyHidden = Self.windowsToHideForSummon(from: NSApp.windows)
            mergeHiddenForSummon(newlyHidden)
            for win in newlyHidden {
                win.orderOut(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        // Force key focus onto the overlay panel. Without this, the
        // previously-frontmost app stays the key window from the OS's
        // keystroke-routing perspective; Cmd+digit while the user keeps
        // Cmd held from the double-tap then fires that app's shortcut
        // instead of being delivered to our local keyDown monitor.
        panel.makeKey()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.summonFadeDuration(reduceMotion: reduceMotion)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        installCursorTimer()

        // Kick the "explode from centre" animation under normal motion.
        // Done after the panel order-front so the first frame of the curve
        // is the collapsed wheel sitting at the hub; running it earlier
        // would mean SwiftUI evaluates the animation on a host that isn't
        // on screen yet, and the curve plays during the panel's 0.12s
        // alpha fade instead of being seen by the user. Under Reduce
        // Motion `summonProgress` is already 1 so the panel fades in at
        // full scale over 50ms without a scale zoom.
        if !reduceMotion {
            withAnimation(.Halo.summon(reduceMotion: false)) {
                state.summonProgress = 1
            }
        }
    }

    /// Pure decision helper governing whether a failed commit / launch / arc /
    /// window-raise path should reactivate the pre-summon frontmost app so a
    /// windowless Halo process does not stay frontmost.
    public static func shouldRestoreFallbackFrontApp(
        isLauncherHidden: Bool,
        isGridMode: Bool,
        targetTerminated: Bool,
        requireHaloActive: Bool,
        haloIsActive: Bool,
        hasVisibleSecondaryWindow: Bool = false
    ) -> Bool {
        isLauncherHidden
            && !isGridMode
            && !targetTerminated
            && !hasVisibleSecondaryWindow
            && (!requireHaloActive || haloIsActive)
    }

    /// Pure decision helper governing whether Halo should yield activation
    /// (`NSApp.hide(nil)`) after cancel or failed-commit focus restoration
    /// could not reactivate a fallback frontmost app, preventing a windowless
    /// Halo process from staying active.
    public static func shouldYieldActivationAfterRestoreFallback(
        isLauncherHidden: Bool,
        isGridMode: Bool,
        haloIsActive: Bool,
        hasVisibleSecondaryWindow: Bool,
        didActivateTarget: Bool
    ) -> Bool {
        isLauncherHidden && !isGridMode && haloIsActive && !hasVisibleSecondaryWindow && !didActivateTarget
    }

    /// Reactivate `app` after a failed switch/launch/action when Halo is
    /// hidden and (if `requireHaloActive` is set) still the active app. If no
    /// fallback app can be reactivated while Halo remains active with no
    /// visible secondary window, yield activation so windowless Halo never
    /// stays stuck frontmost.
    public func restoreFallbackFrontApp(
        _ app: NSRunningApplication?,
        isGridMode: Bool = false,
        requireHaloActive: Bool = false
    ) {
        let isLauncherHidden = state.phase == .hidden
        let effectiveIsGridMode = isGridMode || state.isGridMode
        let haloIsActive = isHaloCurrentlyActive
        let hasSecondaryWindow = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
            excluding: panel,
            in: NSApp?.windows ?? [],
            includeMiniaturized: false
        )
        let didActivate: Bool
        if let app,
           Self.shouldRestoreFallbackFrontApp(
               isLauncherHidden: isLauncherHidden,
               isGridMode: effectiveIsGridMode,
               targetTerminated: app.isTerminated,
               requireHaloActive: requireHaloActive,
               haloIsActive: haloIsActive,
               hasVisibleSecondaryWindow: hasSecondaryWindow
           ) {
            didActivate = app.activate(options: [])
        } else {
            didActivate = false
        }
        if !didActivate,
           Self.shouldYieldActivationAfterRestoreFallback(
               isLauncherHidden: isLauncherHidden,
               isGridMode: effectiveIsGridMode,
               haloIsActive: haloIsActive,
               hasVisibleSecondaryWindow: hasSecondaryWindow,
               didActivateTarget: false
           ) {
            yieldActivation()
        }
    }

    @discardableResult
    public func dismiss(animated: Bool = true, restorePreviousFront: Bool = false) -> NSRunningApplication? {
        let wasHidden = state.phase == .hidden
        prefsLayoutRefitTask?.cancel()
        prefsLayoutRefitTask = nil
        slotCountSyncTask?.cancel()
        slotCountSyncTask = nil
        hideBackdrop(animated: animated)
        summonAnchor = nil
        summonEdgeAnchor = nil
        cursorGeneration &+= 1
        uninstallCursorTimer()
        state.phase = .hidden
        state.summonOriginBundleID = nil
        let captured = previousFrontApp
        previousFrontApp = nil
        let restore = restorePreviousFront ? captured : nil
        let fallback = (restorePreviousFront || wasHidden) ? nil : captured

        // Restore any Halo windows we hid on summon (macOS 12 / 13 path).
        // On cancel, bring them back with `orderFront(nil)`; on commit, return
        // them to the window list behind other windows with `orderBack(nil)` so
        // Settings / Studio / Practice never vanish from Mission Control / `⌘\``
        // while keeping focus on the newly activated target app.
        let hidden = takeHiddenForSummon()
        Self.restoreHiddenWindows(hidden, restoreToFront: restorePreviousFront)

        if animated {
            panel.ignoresMouseEvents = true
            presentation &+= 1
            let presentation = self.presentation
            pendingDismissPresentation = presentation
            let reduceMotion = self.reduceMotion
            let duration = Self.dismissFadeDuration(reduceMotion: reduceMotion)
            // Motion ⑤: SwiftUI-side scale-up + fade-out runs in parallel
            // with the panel's alpha animation. The state-driven curve
            // is the visible part (wheel flies outward 1.00→1.55, opacity
            // 1→0 over 180ms); the panel's NSAnimationContext alpha is
            // a defensive backstop so any stuck SwiftUI compositing path
            // still ends in an invisible window before orderOut. Under
            // Reduce Motion we skip the outward scale zoom and let the
            // 50ms alpha fade handle dismissal cleanly.
            if !reduceMotion {
                withAnimation(.Halo.dismiss(reduceMotion: false)) {
                    state.dismissProgress = 1
                }
            }
            let fadingPanel = self.panel
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                fadingPanel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak fadingPanel] in
                // Completion handler is called on main; hop explicitly
                // so the @MainActor isolation is statically verified.
                Task { @MainActor in
                    guard let self else {
                        fadingPanel?.orderOut(nil)
                        return
                    }
                    self.finishDismiss(presentation: presentation)
                }
            })
            cancelDismissDeadline()
            dismissDeadlineTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((duration + 0.06) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.finishDismiss(presentation: presentation)
            }
        } else {
            // Bump presentation first so any in-flight animated dismiss
            // completion handler is invalidated before cancelling its fade.
            cancelRipple()
            cancelDismissDeadline()
            pendingDismissPresentation = nil
            presentation &+= 1
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                panel.animator().alphaValue = 1
            }
            panel.alphaValue = 1
            state.summonProgress = 0
            state.dismissProgress = 0
        }

        if restorePreviousFront {
            let didActivate = restore.map { !$0.isTerminated && $0.activate(options: []) } ?? false
            if !didActivate {
                let hasSecondaryWindow = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                    excluding: panel,
                    in: NSApp?.windows ?? [],
                    includeMiniaturized: false
                )
                if Self.shouldYieldActivationAfterRestoreFallback(
                    isLauncherHidden: state.phase == .hidden,
                    isGridMode: state.isGridMode,
                    haloIsActive: isHaloCurrentlyActive,
                    hasVisibleSecondaryWindow: hasSecondaryWindow,
                    didActivateTarget: false
                ) {
                    yieldActivation()
                }
            }
        }
        return fallback
    }

    private func finishDismiss(presentation: UInt) {
        guard pendingDismissPresentation == presentation, self.presentation == presentation else { return }
        pendingDismissPresentation = nil
        cancelDismissDeadline()
        panel.orderOut(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        // Reset both progress knobs so the next summon
        // starts from a clean "collapsed at centre" pose.
        state.summonProgress = 0
        state.dismissProgress = 0
    }

    private func cancelDismissDeadline() {
        dismissDeadlineTask?.cancel()
        dismissDeadlineTask = nil
    }

    // MARK: - Ripple

    public func fireRipple(color: IdentityColor) {
        guard RippleView.shouldRender(
            rippleEnabled: state.artwork.theme.ripple,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency
        ) else { return }
        rippleDismissTask?.cancel()
        rippleDismissTask = nil
        let rippleSize: CGFloat = 1200
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let rect = NSRect(x: center.x - rippleSize / 2,
                          y: center.y - rippleSize / 2,
                          width: rippleSize, height: rippleSize)

        let win = ripplePanel
        win.setFrame(rect, display: false)
        rippleGeneration &+= 1
        let generation = rippleGeneration
        // A fresh identity restarts RippleView's animation from its first frame.
        rippleHost.rootView = AnyView(RippleView(color: color).id(generation))
        win.orderFrontRegardless()

        rippleDismissTask = Task { @MainActor [weak self, weak win] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled else { return }
            guard let self else {
                win?.orderOut(nil)
                return
            }
            guard self.rippleGeneration == generation else { return }
            self.rippleDismissTask = nil
            win?.orderOut(nil)
        }
    }

    internal func cancelRipple() {
        rippleDismissTask?.cancel()
        rippleDismissTask = nil
        rippleGeneration &+= 1
        if let existing = ripplePanelStorage {
            existing.orderOut(nil)
        }
    }

    private func makeRipplePanel() -> NSPanel {
        let win = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        win.level = .popUpMenu
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.hidesOnDeactivate = false
        win.canHide = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.contentView = rippleHost
        return win
    }

    // MARK: - Cursor timer

    private func installCursorTimer() {
        cursorTimer?.invalidate()
        let generation = cursorGeneration
        // Runs synchronously on the main run loop: hopping through a `Task`
        // per tick would allocate 60 times a second and let a tick queued
        // just before dismiss land after it.
        let guardedTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.cursorGeneration == generation else { return }
                self.updateHoverFromCursor()
            }
        }
        RunLoop.main.add(guardedTimer, forMode: .common)
        cursorTimer = guardedTimer
    }

    private func uninstallCursorTimer() {
        cursorTimer?.invalidate()
        cursorTimer = nil
    }

    /// Stop hover tracking while the full-screen ALL grid owns the cursor.
    /// The wheel panel is kept alive for the cross-fade, so merely ordering it
    /// out is not enough to prevent stale hit-tests against its old frame.
    public func pauseCursorTracking() {
        hideBackdrop(animated: true)
        cursorGeneration &+= 1
        uninstallCursorTimer()
    }

    /// Resume hover tracking after returning from the ALL grid. Reconciles any
    /// artwork scale, display-topology, or edge-anchor change that occurred
    /// while the wheel was hidden behind ALL, without re-summoning or warping
    /// the cursor.
    public func resumeCursorTracking() {
        guard isWheelActivelyPresented else {
            isBackdropPresented = false
            if Self.shouldImmediatelyHideBackdropWhenInactive(isBackdropHiding: backdrop.isHiding) {
                hideBackdrop(animated: false)
            }
            return
        }
        panel.ignoresMouseEvents = false
        refitToCurrentScreen()
        cursorGeneration &+= 1
        installCursorTimer()
    }

    private func updateHoverFromCursor() {
        updateHover(forScreenCursor: NSEvent.mouseLocation)
    }

    internal struct ArcPointerHitResolution: Equatable, Sendable {
        let chip: Int?
        let window: Int?
        let clearSlotHover: Bool
    }

    internal static func resolveArcPointerHit(
        rawChipIndex: Int?,
        rawWindowIndex: Int?,
        arc: ActiveArc
    ) -> ArcPointerHitResolution {
        if let rawChip = rawChipIndex {
            if arc.isChipAvailable(at: rawChip) {
                return ArcPointerHitResolution(chip: rawChip, window: nil, clearSlotHover: false)
            }
            return ArcPointerHitResolution(chip: nil, window: nil, clearSlotHover: true)
        }
        if let rawWindow = rawWindowIndex {
            return ArcPointerHitResolution(chip: nil, window: rawWindow, clearSlotHover: false)
        }
        return ArcPointerHitResolution(chip: nil, window: nil, clearSlotHover: false)
    }

    internal func updateHover(forScreenCursor mouse: CGPoint) {
        guard isWheelActivelyPresented, !state.isProfileMenuOpen else { return }
        // Panel frame is screen coords, y-up. The SwiftUI root inside the
        // panel is `scaleEffect(wheelScale)`-ed, so divide the cursor offset
        // from panel centre by `wheelScale` to obtain math-convention coords
        // (y-up, origin at wheel centre).
        let centered = RadialGeometry.centeredPoint(
            forScreenCursor: mouse,
            inPanelFrame: panel.frame,
            wheelScale: state.wheelScale
        )

        let layout = RadialGeometry.liveRingLayout(slotCount: state.slotCount)
        let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)

        // A parked cursor must not undo a slot or window capsule chosen with
        // the wheel or arrow keys; only real movement hands the highlight back
        // to the pointer.
        let pointerMoved = pointerGate.pointerMoved(
            to: mouse,
            inputOwnsSelection: state.inputOwnsSelection || state.arcSelectedWindowIndex != nil,
            generation: state.inputSelectionGeneration
        )

        // Arc active: hit-test chips first, then window capsules. Both sit
        // outside the wheel's arc-mode reach radius and would never register
        // on the slot path. A parked cursor leaves keyboard window-capsule
        // focus intact; real pointer movement hands focus back to the pointer
        // even off-chip/off-capsule.
        if let arc = state.activeArc {
            let rawChipIdx = ActionArcGeometry.chipIndex(
                forCenteredPoint: centered,
                slotIndex: arc.slotIndex,
                layout: layout,
                chipCount: arc.chips.count,
                canvasDiameter: envelopeLayout.totalDiameter,
                visibleBounds: state.visibleCanvasBounds
            )
            let rawWindowIdx: Int?
            if rawChipIdx == nil && arc.windows.count >= 2 {
                let angle = layout.bearingRadians(forSlot: arc.slotIndex)
                let discRadius = layout.visibleOuterRadius
                let chipCenters = (0..<arc.chips.count).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: arc.slotIndex,
                        layout: layout,
                        chipCount: arc.chips.count,
                        canvasDiameter: envelopeLayout.totalDiameter,
                        visibleBounds: state.visibleCanvasBounds
                    )
                }
                rawWindowIdx = ArcWindowShelfLayout.windowIndex(
                    forCenteredPoint: centered,
                    slotAngle: angle,
                    windowCount: arc.windows.count,
                    canvasDiameter: envelopeLayout.totalDiameter,
                    visibleBounds: state.visibleCanvasBounds,
                    discRadius: discRadius,
                    chipCenters: chipCenters
                )
            } else {
                rawWindowIdx = nil
            }
            let resolution = Self.resolveArcPointerHit(
                rawChipIndex: rawChipIdx,
                rawWindowIndex: rawWindowIdx,
                arc: arc
            )
            state.updateArcPointer(
                chip: resolution.chip,
                windowIndex: resolution.window,
                pointerMoved: pointerMoved
            )
            if resolution.clearSlotHover {
                state.updateHover(slot: nil, pointerMoved: pointerMoved)
                return
            }
            if resolution.chip != nil || resolution.window != nil {
                return
            }
        }

        // outerRadius uses `reachRadius` (0.75× disc) by default so the
        // cursor counts as hovering a sector anywhere within that wider
        // invisible cushion. While the arc is up we shrink to the visible
        // outer rim so the cursor moving outward to a chip doesn't also
        // drag the underlying slot hover around — the arc stays anchored
        // to its slot, and chip hover takes priority.
        let outerRadius: CGFloat = state.activeArc == nil
            ? layout.reachRadius
            : layout.visibleOuterRadius

        // Profile tab strip dead-zone. The strip lives just outside
        // the wheel — above the wheel when the panel is centred or
        // anchored to the screen's bottom edge, below the wheel when
        // anchored to the top edge. Cursor positions that have passed
        // the visible disc rim *in that direction* would otherwise
        // stay inside the 1.5× reach cushion and keep the closest
        // slot (12 o'clock or 6 o'clock) lit even though the user is
        // clearly heading for the strip. Treat that corridor as "no
        // sector hover" so the wedge releases before the cursor
        // reaches the pill row. Only kicks in when the strip is
        // actually rendered (≥2 profiles).
        let corridorRadius = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: envelopeLayout.visibleOuterRadius,
            canvasDiameter: envelopeLayout.totalDiameter,
            edgeAnchor: state.edgeAnchor,
            visibleBounds: state.visibleCanvasBounds,
            deadzoneRadius: layout.deadzoneRadius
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
        let inStripCorridor = state.activeArc == nil && RadialGeometry.isInProfileStripCorridor(
            centeredPoint: centered,
            edgeAnchor: state.edgeAnchor,
            visibleOuterRadius: corridorRadius,
            profileCount: state.profilePills.count,
            hasActiveArc: false,
            stripHorizontalRange: stripHorizontalRange,
            stripBandInnerRadius: stripBandInnerRadius
        )

        let index: Int?
        if inStripCorridor {
            index = nil
        } else {
            index = layout.sectorIndex(
                for: centered,
                outerReachRadius: outerRadius
            )
        }
        state.updateHover(slot: index, pointerMoved: pointerMoved)
    }

    // MARK: - Panel layout & backdrop sync

    private var hasActiveWheelSession: Bool {
        state.phase != .hidden && !state.isGridMode
    }

    private var isWheelActivelyPresented: Bool {
        panel.isVisible && hasActiveWheelSession
    }

    private func currentAnchorPoint() -> CGPoint {
        if let summonAnchor { return summonAnchor }
        return state.center == .zero
            ? CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            : state.center
    }

    private func activeScreen(for anchor: CGPoint) -> NSScreen? {
        if let containing = screenContaining(anchor) {
            return containing
        }
        if let owning = panel.screen, NSScreen.screens.contains(where: { $0 === owning }) {
            return owning
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    internal static func refitAnchor(
        currentAnchor: CGPoint,
        containingScreenExists: Bool,
        targetVisibleFrame: CGRect
    ) -> CGPoint {
        let isValidFrame = !targetVisibleFrame.isNull
            && !targetVisibleFrame.isInfinite
            && targetVisibleFrame.origin.x.isFinite
            && targetVisibleFrame.origin.y.isFinite
            && targetVisibleFrame.size.width.isFinite
            && targetVisibleFrame.size.height.isFinite
            && targetVisibleFrame.size.width > 0
            && targetVisibleFrame.size.height > 0
            && targetVisibleFrame.minX.isFinite
            && targetVisibleFrame.maxX.isFinite
            && targetVisibleFrame.minY.isFinite
            && targetVisibleFrame.maxY.isFinite
            && targetVisibleFrame.midX.isFinite
            && targetVisibleFrame.midY.isFinite

        guard isValidFrame else {
            return (currentAnchor.x.isFinite && currentAnchor.y.isFinite) ? currentAnchor : .zero
        }

        guard containingScreenExists, currentAnchor.x.isFinite, currentAnchor.y.isFinite else {
            return CGPoint(x: targetVisibleFrame.midX, y: targetVisibleFrame.midY)
        }

        return CGPoint(
            x: min(max(currentAnchor.x, targetVisibleFrame.minX), targetVisibleFrame.maxX),
            y: min(max(currentAnchor.y, targetVisibleFrame.minY), targetVisibleFrame.maxY)
        )
    }

    /// Recompute and refit wheel placement to the live display topology before
    /// ordering the wheel panel back to the front on `ALL → Wheel` return.
    /// Runs even when `panel.isVisible` is `false` (ordered out while ALL owned
    /// the screen) so `orderFrontRegardless()` never flashes a stale/off-screen
    /// frame; backdrop presentation is deferred until `resumeCursorTracking()`.
    public func prepareForGridReturn() {
        guard hasActiveWheelSession, !isDismissing else { return }
        refitPanelToLiveScreen(syncPresentation: false)
    }

    internal func refitToCurrentScreen() {
        guard isWheelActivelyPresented, !isDismissing else { return }
        refitPanelToLiveScreen(syncPresentation: true)
    }

    private func refitPanelToLiveScreen(syncPresentation: Bool) {
        let anchor = currentAnchorPoint()
        guard let screen = activeScreen(for: anchor) else {
            if syncPresentation {
                hideBackdrop(animated: false)
            }
            return
        }
        let containingScreenExists = NSScreen.screens.contains {
            RadialPanelFrame.containsInclusive($0.frame, point: anchor)
        }
        let nextAnchor = Self.refitAnchor(
            currentAnchor: anchor,
            containingScreenExists: containingScreenExists,
            targetVisibleFrame: screen.visibleFrame
        )
        summonAnchor = nextAnchor
        summonEdgeAnchor = nil
        let placement = applyPanelPlacement(
            forAnchor: nextAnchor,
            on: screen,
            forceFrameUpdate: false
        )
        summonEdgeAnchor = placement.edgeAnchor
        if syncPresentation {
            presentBackdrop(on: screen)
        }
    }

    private static func framesMatch(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= tolerance
            && abs(lhs.origin.y - rhs.origin.y) <= tolerance
            && abs(lhs.size.width - rhs.size.width) <= tolerance
            && abs(lhs.size.height - rhs.size.height) <= tolerance
    }

    private func scheduleSlotEnvelopeSync() {
        slotCountSyncTask?.cancel()
        slotCountSyncTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self else { return }
            self.slotCountSyncTask = nil
            let slotCount = self.state.slotCount
            let envelope = self.state.layoutEnvelopeSlotCount
            let profileStripSignature = Self.profileStripSignature(for: self.state.profilePills)
            let hasProfileStrip = !profileStripSignature.isEmpty
            let profileStripLayoutChanged = profileStripSignature != self.lastObservedProfileStripSignature
            let action = Self.slotEnvelopeSyncAction(
                previousSlotCount: self.lastObservedSlotCount,
                previousEnvelope: self.lastObservedEnvelope,
                previousHasProfileStrip: self.lastObservedHasProfileStrip,
                nextSlotCount: slotCount,
                nextEnvelope: envelope,
                nextHasProfileStrip: hasProfileStrip,
                profileStripLayoutChanged: profileStripLayoutChanged,
                isBackdropPresented: self.isBackdropPresented
            )
            self.lastObservedSlotCount = slotCount
            self.lastObservedEnvelope = envelope
            self.lastObservedHasProfileStrip = hasProfileStrip
            self.lastObservedProfileStripSignature = profileStripSignature
            guard self.isWheelActivelyPresented, !self.isDismissing else { return }
            let anchor = self.currentAnchorPoint()
            switch action {
            case .refitPanelAndBackdrop:
                if let screen = self.activeScreen(for: anchor) {
                    self.applyPanelPlacement(forAnchor: anchor, on: screen, forceFrameUpdate: false)
                    if self.isBackdropPresented {
                        self.backdrop.syncGeometry(behind: self.panel, on: screen)
                    }
                }
            case .syncBackdropOnly:
                if self.isBackdropPresented, let screen = self.activeScreen(for: anchor) {
                    self.backdrop.syncGeometry(behind: self.panel, on: screen)
                }
            case .none:
                break
            }
        }
    }

    private func schedulePrefsLayoutRefit() {
        prefsLayoutRefitTask?.cancel()
        prefsLayoutRefitTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self else { return }
            self.prefsLayoutRefitTask = nil
            let nextKey = WheelPanelLayoutKey.capture(
                envelopeSlotCount: self.state.effectiveEnvelopeSlotCount,
                prefs: self.prefs
            )
            guard Self.shouldRefitPanelForLayoutChange(
                previous: self.lastAppliedLayoutKey,
                next: nextKey,
                isWheelActivelyPresented: self.isWheelActivelyPresented,
                isDismissing: self.isDismissing
            ) else { return }
            let anchor = self.currentAnchorPoint()
            guard let screen = self.activeScreen(for: anchor) else { return }
            self.applyPanelPlacement(forAnchor: anchor, on: screen, forceFrameUpdate: false)
            if self.isBackdropPresented {
                self.backdrop.syncGeometry(behind: self.panel, on: screen)
            }
        }
    }

    @discardableResult
    private func applyPanelPlacement(
        forAnchor anchor: CGPoint,
        on screen: NSScreen,
        forceFrameUpdate: Bool = false
    ) -> RadialPanelPlacement {
        let scale = state.wheelScale
        let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let panelSize = layout.totalDiameter * scale
        let discSize = layout.discDiameter * scale
        let placement = RadialPanelFrame.placement(
            forAnchor: anchor,
            in: screen.visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )
        var frame = placement.frame
        let resolvedEdgeAnchor: SummonEdgeAnchor
        if let locked = summonEdgeAnchor {
            // Keep the profile tab bar on the same side for the whole summon
            // session so pressing Tab across profiles with different Studio
            // scales never teleports the tab bar between top and bottom, while
            // never clipping the visible wheel disc off-screen.
            resolvedEdgeAnchor = locked
            frame = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: frame,
                edgeAnchor: locked,
                in: screen.visibleFrame,
                panelSize: panelSize,
                discSize: discSize,
                stripClearance: 12 * scale
            )
        } else {
            resolvedEdgeAnchor = placement.edgeAnchor
        }

        // Publish placement geometry BEFORE `panel.setFrame(_:display:)` so
        // synchronous first-frame draws and `NSWindow.didMoveNotification` /
        // `NSWindow.didResizeNotification` observers read the target placement
        // rather than stale geometry from a previous summon or refit.
        if state.edgeAnchor != resolvedEdgeAnchor {
            state.edgeAnchor = resolvedEdgeAnchor
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if state.center != center {
            state.center = center
        }
        let visibleBounds = Self.visibleCanvasBounds(
            visibleFrame: screen.visibleFrame,
            panelFrame: frame,
            wheelScale: scale,
            canvasDiameter: layout.totalDiameter
        )
        if state.visibleCanvasBounds != visibleBounds {
            state.visibleCanvasBounds = visibleBounds
        }
        lastAppliedLayoutKey = WheelPanelLayoutKey.capture(
            envelopeSlotCount: state.effectiveEnvelopeSlotCount,
            prefs: prefs
        )
        let profileStripSignature = Self.profileStripSignature(for: state.profilePills)
        lastObservedSlotCount = state.slotCount
        lastObservedEnvelope = state.layoutEnvelopeSlotCount
        lastObservedHasProfileStrip = !profileStripSignature.isEmpty
        lastObservedProfileStripSignature = profileStripSignature

        if forceFrameUpdate || !Self.framesMatch(panel.frame, frame) {
            panel.setFrame(frame, display: true)
            panelFrameUpdateCount &+= 1
        }
        return RadialPanelPlacement(frame: frame, edgeAnchor: resolvedEdgeAnchor)
    }

    /// The part of the panel canvas inside `visibleFrame`, in unscaled
    /// canvas points (origin at the wheel centre, SwiftUI y-down). Returns
    /// nil when the whole canvas is on screen, when none of it is, or when
    /// any input geometry is non-finite or non-positive.
    static func visibleCanvasBounds(
        visibleFrame: CGRect,
        panelFrame: CGRect,
        wheelScale: CGFloat,
        canvasDiameter: CGFloat
    ) -> CGRect? {
        guard !visibleFrame.isNull,
              !visibleFrame.isInfinite,
              visibleFrame.origin.x.isFinite,
              visibleFrame.origin.y.isFinite,
              visibleFrame.size.width.isFinite,
              visibleFrame.size.height.isFinite,
              visibleFrame.size.width > 0,
              visibleFrame.size.height > 0,
              !panelFrame.isNull,
              !panelFrame.isInfinite,
              panelFrame.origin.x.isFinite,
              panelFrame.origin.y.isFinite,
              panelFrame.size.width.isFinite,
              panelFrame.size.height.isFinite,
              panelFrame.size.width > 0,
              panelFrame.size.height > 0,
              wheelScale.isFinite,
              wheelScale > 0,
              canvasDiameter.isFinite,
              canvasDiameter > 0
        else { return nil }
        let scale = max(wheelScale, 0.001)
        let half = canvasDiameter / 2
        let canvas = CGRect(x: -half, y: -half, width: canvasDiameter, height: canvasDiameter)
        // Cocoa screen coords are y-up; flip into the canvas's y-down space.
        let minX = (visibleFrame.minX - panelFrame.midX) / scale
        let maxX = (visibleFrame.maxX - panelFrame.midX) / scale
        let minY = (panelFrame.midY - visibleFrame.maxY) / scale
        let maxY = (panelFrame.midY - visibleFrame.minY) / scale
        guard minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else { return nil }
        let spanW = maxX - minX
        let spanH = maxY - minY
        guard spanW.isFinite, spanH.isFinite else { return nil }
        let visible = CGRect(x: minX, y: minY, width: spanW, height: spanH)
            .intersection(canvas)
        guard !visible.isNull,
              !visible.isEmpty,
              visible.origin.x.isFinite,
              visible.origin.y.isFinite,
              visible.width.isFinite,
              visible.height.isFinite
        else { return nil }
        let tolerance: CGFloat = 0.5
        let coversCanvas = visible.minX <= canvas.minX + tolerance
            && visible.maxX >= canvas.maxX - tolerance
            && visible.minY <= canvas.minY + tolerance
            && visible.maxY >= canvas.maxY - tolerance
        return coversCanvas ? nil : visible
    }

    private func syncVisiblePresentation(on screen: NSScreen) {
        applyPanelPlacement(forAnchor: currentAnchorPoint(), on: screen, forceFrameUpdate: false)
        presentBackdrop(on: screen)
    }

    private func presentBackdrop(on screen: NSScreen, measureSignpost: Bool = false) {
        guard state.artwork.theme.needsBackdrop else {
            hideBackdrop(animated: true)
            return
        }
        if measureSignpost {
            PerfSignpost.measure("studio.backdrop") {
                backdrop.present(behind: panel, on: screen, state: state)
            }
        } else {
            backdrop.present(behind: panel, on: screen, state: state)
        }
        isBackdropPresented = true
    }

    private func hideBackdrop(animated: Bool = true) {
        backdrop.hide(animated: animated)
        isBackdropPresented = false
    }

    // MARK: - Screen helpers

    private func screenContaining(_ point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        guard let index = RadialPanelFrame.screenIndex(
            containing: point,
            in: screens.map(\.frame)
        ) else { return nil }
        return screens[index]
    }

    /// Move the system cursor to the panel's geometric centre.
    /// `CGWarpMouseCursorPosition` takes global display coordinates
    /// (origin at the top-left of NSScreen[0], y-down), so we flip the
    /// Cocoa y-up frame.midY against the primary screen's height.
    private func warpCursorToPanelCentre(frame: NSRect) {
        let centreCocoa = CGPoint(x: frame.midX, y: frame.midY)
        // Smoke tests isolate pointer state in-process so the user's real
        // mouse cursor is never hijacked during automated UI runs.
        if ProcessInfo.processInfo.environment["HALO_VIRTUAL_POINTER"] == "1" {
            NotificationCenter.default.post(
                name: Notification.Name("com.halo.smoke.virtualWarp"),
                object: nil,
                userInfo: ["x": centreCocoa.x, "y": centreCocoa.y]
            )
            return
        }
        guard let primary = NSScreen.screens.first else { return }
        let globalY = primary.frame.height - centreCocoa.y
        CGWarpMouseCursorPosition(CGPoint(x: centreCocoa.x, y: globalY))
        // Re-associate after warp so subsequent movement deltas are
        // applied — `CGWarpMouseCursorPosition` documents that the mouse
        // and cursor stay associated by default, but a defensive call
        // here also resets any prior dissociate state.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

/// A borderless `.nonactivatingPanel` defaults `canBecomeKey` to false,
/// which prevents our local keyDown monitor from receiving events while
/// the user keeps Cmd held from the double-tap summon. Forcing the
/// override (same trick `WelcomeOverlayPanel` uses) lets the panel take
/// key focus without flipping activation policy or stealing the dock.
final class HaloOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
