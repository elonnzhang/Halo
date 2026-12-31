import AppKit
import Foundation
import SwiftUI
import HaloCore

/// Source of truth for what Halo renders. Owned by HaloApp; observed by RadialView.
@MainActor
public final class HaloState: ObservableObject {
    public enum Phase: Equatable {
        case hidden
        case idle              // Halo up, no slot under cursor
        case hovering(Int)     // < 120ms in slot
        case previewing(Int)   // ≥ 120ms in slot
        case committing(Int)
    }

    @Published public var phase: Phase = .hidden {
        didSet {
            if phase == .hidden || phase == .idle { inputOwnsSelection = false }
        }
    }
    @Published public var slots: [HaloSlot] = []
    @Published public var artwork = StudioArtwork()
    public let studioActivity = StudioActivity()

    /// Live wheel scale is governed solely by Settings → Appearance → Panel size.
    /// Studio themes customize visual style only and never alter wheel dimensions.
    public var wheelScale: CGFloat {
        min(1.5, max(0.65, HaloUI.Geometry.panelScale))
    }
    /// Currently-summoned Action Arc. When non-nil the RadialView overlays
    /// `ActionArcView` on top of layer 1. See
    /// `docs/superpowers/specs/2026-05-14-action-ring-design.md`.
    @Published public var activeArc: ActiveArc? {
        didSet {
            if activeArc == nil {
                activeArcOriginSlotIndex = nil
            }
        }
    }
    /// Slot index captured when `showArc(_:)` opened the current arc.
    /// Preserved across live slot shifts in `reconcileSelectionAndArcAfterSlotUpdate()`
    /// so in-flight AX fullscreen/window fetches that captured the opening slot index
    /// still match until the arc closes or re-shows.
    private var activeArcOriginSlotIndex: Int?
    /// Which chip (0..3) is currently hovered while an arc is up.
    /// `nil` = cursor is not on any chip.
    /// Chip hover, pointer window hover, and keyboard window focus are
    /// mutually exclusive: a non-nil chip clears both `arcSelectedWindowIndex`
    /// and `arcHoverWindowIndex`.
    @Published public var arcHoverChip: Int? {
        didSet {
            if arcHoverChip != nil {
                if arcSelectedWindowIndex != nil {
                    arcSelectedWindowIndex = nil
                }
                if arcHoverWindowIndex != nil {
                    arcHoverWindowIndex = nil
                }
            }
        }
    }
    /// Pointer-hovered window capsule, indexing the displayed windows
    /// `0..<min(activeArc.windows.count, WindowSwitcher.maxDisplayedWindows)`.
    /// `nil` = cursor is not on any window capsule. Mutually exclusive with
    /// `arcHoverChip` and `arcSelectedWindowIndex`.
    @Published public var arcHoverWindowIndex: Int? {
        didSet {
            if arcHoverWindowIndex != nil {
                if arcHoverChip != nil {
                    arcHoverChip = nil
                }
                if arcSelectedWindowIndex != nil {
                    arcSelectedWindowIndex = nil
                }
            }
        }
    }
    /// Keyboard-focused window capsule (`↑`/`↓`), indexing the displayed
    /// windows `0..<min(activeArc.windows.count, WindowSwitcher.maxDisplayedWindows)`.
    /// `nil` = no capsule focused. Mutually exclusive with `arcHoverChip`
    /// and `arcHoverWindowIndex`.
    @Published public var arcSelectedWindowIndex: Int? {
        didSet {
            if arcSelectedWindowIndex != nil {
                if arcHoverChip != nil {
                    arcHoverChip = nil
                }
                if arcHoverWindowIndex != nil {
                    arcHoverWindowIndex = nil
                }
            }
        }
    }
    /// Single source of truth for the currently highlighted Action Arc window
    /// capsule (keyboard focus or pointer hover).
    public var activeArcWindowIndex: Int? {
        arcSelectedWindowIndex ?? arcHoverWindowIndex
    }
    /// Effective slot count for the current draw. Pulled from
    /// `AppPreferences.slotCount` (the user-configured max, 4...12) by
    /// default, shrinking dynamically down to `apps + 1` (and as low as 1)
    /// in `.usageAndPins` mode when unpinned, or expanding dynamically up to
    /// `WheelSlotResolver.maxDynamicSlotCount` (36 across concentric rings)
    /// when mirroring open Dock apps in `.runningDockApps` mode.
    @Published public var slotCount: Int = 8 {
        didSet { precondition((1...WheelSlotResolver.maxDynamicSlotCount).contains(slotCount)) }
    }
    /// Maximum slot count across all profiles in the current summon session
    /// (e.g. a dual-ring "Dock Apps" profile alongside single-ring profiles).
    /// `HaloWindow` and `RadialView` anchor the panel bounds and `ProfileTabBar`
    /// to this envelope so switching profiles mid-summon lets the wheel grow or
    /// shrink around the same centre without ever shifting the tab bar.
    @Published public var layoutEnvelopeSlotCount: Int = 1 {
        didSet { precondition((1...WheelSlotResolver.maxDynamicSlotCount).contains(layoutEnvelopeSlotCount)) }
    }
    /// Effective envelope slot count used for panel framing and tab-bar
    /// placement. Always at least `slotCount` so callers that only configure
    /// `slotCount` retain exact single-profile sizing.
    public var effectiveEnvelopeSlotCount: Int {
        max(slotCount, layoutEnvelopeSlotCount)
    }
    /// Halo origin on screen, in window coordinates.
    @Published public var center: CGPoint = .zero
    /// Active ripple, when any.
    @Published public var activeRipple: RippleSignal?
    /// Bundle ID of the app that was frontmost *before* Halo summoned itself.
    /// RadialView renders this as the centre-hub icon when no slot is hovered,
    /// so the user sees "where you came from" rather than Halo's own icon
    /// (Halo activates itself on summon to receive ESC/arrow keystrokes, which
    /// makes `NSWorkspace.shared.frontmostApplication` return Halo).
    @Published public var summonOriginBundleID: String?

    /// Ambient tint of the currently-active profile. `nil` when the user
    /// hasn't chosen one — `RadialView` then renders no idle halo glow.
    /// AppDelegate.applyPreferences pushes this on every prefs mutation
    /// (profile switch, tint edit).
    @Published public var profileTint: IdentityColor?

    /// Profile pills rendered above the wheel. Mirrors `prefs.profiles`
    /// (id + display name only — the view doesn't need pin or override
    /// data). AppDelegate.applyPreferences pushes this on every prefs
    /// mutation so creating / renaming / deleting profiles re-flows the
    /// top strip.
    @Published public var profilePills: [ProfilePill] = []

    /// Currently-active profile id. The top strip highlights the
    /// matching pill; `Tab` / `⇧Tab` shortcut and pill taps both feed
    /// through `onSwitchProfile` below.
    @Published public var activeProfileID: UUID?

    /// Announce a profile switch to VoiceOver. Visually, the highlighted pill
    /// in `ProfileTabBar` already shows the active profile.
    public func announceProfileSwitch(_ profileName: String) {
        let text = String(
            format: NSLocalizedString("Profile: %@", comment: "VoiceOver profile-switch announcement"),
            profileName
        )
        if let app = NSApp {
            NSAccessibility.post(
                element: app,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: text,
                    .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ]
            )
        }
    }

    /// Tap handler for the profile pill strip. AppDelegate wires this to
    /// `prefs.switchToProfile(...)`. `nil` outside of the HaloApp host
    /// (e.g. previews / tests) so taps are inert.
    public var onSwitchProfile: ((UUID) -> Void)?

    /// Secondary-click handler for named (non-ALL) profile pills, called
    /// with `(profileID, screenPoint)` in Cocoa screen coordinates.
    /// AppDelegate wires this to the native profile context menu.
    public var onProfileContextMenu: ((UUID, CGPoint) -> Void)?

    /// True while the profile pill context menu's `NSMenu` tracking loop
    /// runs. Not `@Published` (mirrors `GridState.isContextMenuOpen`'s role):
    /// event monitors read it to stay silent so the menu owns keys and the
    /// dismissing click doesn't cancel the wheel.
    public var isProfileMenuOpen: Bool = false

    /// `ProcessInfo.processInfo.systemUptime` stamped when `ProfileTabBar`'s
    /// native menu finishes tracking, so an asynchronous `clickOutsideMonitor`
    /// Task fired by the menu-dismissing click never cancels the wheel.
    public var profileMenuClosedAt: TimeInterval = 0

    /// Where this summon ended up against the screen edge after clamp.
    /// Drives the profile tab strip's placement — at the top edge the
    /// strip flips below the wheel so it isn't slammed against the
    /// menu bar (and inversely at the bottom edge).
    @Published public var edgeAnchor: SummonEdgeAnchor = .none

    /// Part of the panel canvas that lies inside the screen's
    /// `visibleFrame`, in unscaled canvas points with the origin at the
    /// wheel centre and SwiftUI's y-down axis. `nil` means the whole canvas
    /// is visible. Set by `HaloWindow` after each panel placement; the
    /// Action Arc's window capsules stay inside it when the panel pokes
    /// past a screen edge.
    @Published public var visibleCanvasBounds: CGRect?

    /// Drives the summon "explosion from centre" animation (motion ①):
    /// 0 = collapsed at the hub, 1 = full radius. `HaloWindow.summon`
    /// sets this 0→1 inside a `withAnimation` block; `RadialView` reads
    /// it to scale icons, the wheel disc, and the halo glow.
    @Published public var summonProgress: Double = 0

    /// Drives the commit "launch & fly away" animation (motion ⑤):
    /// 0 = wheel at rest, 1 = scaled out + faded. AppDelegate latches
    /// this 0→1 on commit so the wheel plays scale-up + opacity-drop in
    /// lockstep with the panel's alphaValue fade.
    @Published public var dismissProgress: Double = 0

    /// True while the built-in "ALL" virtual profile is on screen — the
    /// radial wheel is hidden and `HaloGridWindow` shows a watchOS-style
    /// honeycomb grid of every installed app.
    ///
    /// AppDelegate flips this in `enterGridMode` / `leaveGridMode`. The
    /// wheel-side render path is unchanged; the grid window reads the
    /// flag (and `gridState`) to decide what to show.
    @Published public var isGridMode: Bool = false

    /// State for the honeycomb grid (apps, zoom, pan, selection). Lives
    /// on `HaloState` so the AppDelegate (commit / dismiss / cycle) and
    /// the grid view share a single source of truth.
    public let gridState: GridState = GridState()

    /// Invoked when the user decides to commit — mouse click, keyboard Return,
    /// digit hotkey, or hotkey release. Set by the AppDelegate; not @Published
    /// because nothing in the view layer needs to observe it.
    public var onCommit: (() -> Void)?

    /// Invoked with `(windowID, bundleID)` when the user clicks a window
    /// capsule beside the Action Arc. Set by `ActionArcController`.
    public var onSelectArcWindow: ((Int, String) -> Void)?

    /// Returns `true` when `⌃ Control` is currently held as an active
    /// hold-to-summon modifier, so secondary-click catchers (`ProfileTabBar`
    /// and `HoneycombLensView`) let `⌃+left-click` fall through as a normal
    /// left-click instead of opening a context menu. Set by `AppDelegate`.
    public var isControlSummonModifierHeld: (() -> Bool)?

    public init() {}

    public var currentHoverSlot: Int? {
        switch phase {
        case .hovering(let i), .previewing(let i), .committing(let i): return i
        case .idle, .hidden: return nil
        }
    }

    /// Drives `.hidden → idle → hovering(i) → previewing(i) → committing(i)`
    /// transitions from a single "what slot is under the cursor right now"
    /// input. Owned here so both the cursor timer (HaloWindow) and the
    /// fallback DragGesture (RadialView) push through the same gate.

    /// Optional anchor slot for the first `advanceSelection` of a summon.
    /// Set by AppDelegate when "Highlight frontmost on summon" is enabled
    /// so a single scroll tick lands on the previous frontmost app's slot.
    /// Not @Published — this is consumed by scroll logic, never rendered;
    /// writing to phase here would flash an unrelated sector through the
    /// 0.14s sector animation before the cursor poll clears it.
    public var scrollAnchor: Int?

    /// True while the highlighted slot was chosen by the scroll wheel or the
    /// arrow keys rather than the pointer. The cursor poll re-samples the
    /// sector under the cursor every frame, so without this a parked cursor
    /// undoes the slot the user just scrolled to (it clears to idle in the
    /// hub, or snaps back to the slot under the cursor). It ends when the
    /// pointer really moves, or when the wheel hides or resets to idle.
    /// Not @Published — only the poll reads it, nothing renders it.
    public private(set) var inputOwnsSelection = false

    /// Bumped on every wheel or arrow step so the cursor poll re-measures
    /// pointer movement from where the cursor was at the latest step.
    /// Not @Published for the same reason as `inputOwnsSelection`.
    public private(set) var inputSelectionGeneration: UInt = 0

    /// Move the highlighted slot by `delta` (positive = clockwise, in
    /// natural slot-index order), wrapping modulo `slotCount`. Dismisses any
    /// open Action Arc before advancing. Called by AppDelegate's scrollWheel
    /// monitor when Settings → Navigation → Scroll to switch slots is on, and
    /// by the arrow keys. No-op when Halo is hidden or empty.
    ///
    /// Anchor priority lives in `SlotCycle.nextIndex` (pure, tested).
    public func advanceSelection(by delta: Int) {
        guard slotCount > 0, phase != .hidden else { return }
        if case .committing = phase { return }
        let next = SlotCycle.nextIndex(
            delta: delta,
            slotCount: slotCount,
            currentHover: currentHoverSlot,
            scrollAnchor: scrollAnchor
        )
        if SlotCycle.consumedScrollAnchor(
            currentHover: currentHoverSlot,
            scrollAnchor: scrollAnchor,
            slotCount: slotCount
        ) {
            scrollAnchor = nil
        }
        let previous = currentHoverSlot
        if activeArc != nil {
            hideArc()
        } else {
            arcHoverChip = nil
            arcHoverWindowIndex = nil
            arcSelectedWindowIndex = nil
        }
        phase = .hovering(next)
        inputOwnsSelection = true
        inputSelectionGeneration &+= 1
        if previous != next {
            SoundEffectPlayer.shared.play(.slide)
        }
    }

    /// Summon the Action Arc for the given slot. No-op when Halo is hidden
    /// or `arc.chips.isEmpty`. Caller is responsible for snapshotting the
    /// app's fullscreen + AX state before calling so the renderer can
    /// pick the right toggle icon.
    public func showArc(_ arc: ActiveArc) {
        guard phase != .hidden, !arc.chips.isEmpty else { return }
        if case .committing = phase { return }
        var presented = ActiveArc(
            slotIndex: arc.slotIndex,
            bundleID: arc.bundleID,
            appName: arc.appName,
            chips: arc.chips,
            appIsFullscreen: arc.appIsFullscreen,
            axGranted: arc.axGranted,
            isAppRunning: arc.isAppRunning,
            sessionID: UUID()
        )
        presented.windows = arc.windows
        presented.onSelectWindow = { [weak self] windowID, bundleID in
            self?.onSelectArcWindow?(windowID, bundleID)
        }
        activeArcOriginSlotIndex = presented.slotIndex
        activeArc = presented
        arcHoverChip = nil
        arcHoverWindowIndex = nil
        arcSelectedWindowIndex = nil
    }

    /// Apply an asynchronously-read fullscreen state to the arc. Ignored
    /// when the arc has since closed, the app is no longer running, the arc
    /// session / slot / app no longer matches, or the value is unchanged.
    /// When `sessionID` is provided, matching uses `arc.sessionID == sessionID`
    /// instead of `slotIndex` so multi-step live slot relocations (`0 → 2 → 3`)
    /// succeed while stale fetches from an earlier presentation on the same
    /// slot/bundle are rejected.
    public func updateActiveArcFullscreen(
        _ isFullscreen: Bool,
        forBundleID bundleID: String,
        slotIndex: Int,
        sessionID: UUID? = nil
    ) {
        guard let arc = activeArc,
              arc.isAppRunning,
              LauncherActionArcAnchorPolicy.bundleIDsMatch(arc.bundleID, bundleID),
              arc.appIsFullscreen != isFullscreen
        else { return }
        if let sessionID {
            guard arc.sessionID == sessionID else { return }
        } else {
            guard arc.slotIndex == slotIndex || activeArcOriginSlotIndex == slotIndex else { return }
        }
        // `ActiveArc.appIsFullscreen` is a `let`; rebuild the snapshot and
        // preserve its presentation `sessionID` and mutable fields.
        var updated = ActiveArc(
            slotIndex: arc.slotIndex,
            bundleID: arc.bundleID,
            appName: arc.appName,
            chips: arc.chips,
            appIsFullscreen: isFullscreen,
            axGranted: arc.axGranted,
            isAppRunning: arc.isAppRunning,
            sessionID: arc.sessionID
        )
        updated.windows = arc.windows
        updated.onSelectWindow = arc.onSelectWindow
        activeArc = updated
    }

    /// Updates `activeArc.isAppRunning` when the anchored app launches or quits
    /// while the Action Arc is open. Preserves `sessionID` so `ActionArcView`
    /// stays mounted without replaying its entrance animation. When the app
    /// transitions `true -> false`, clears `windows`, `appIsFullscreen`, window
    /// hover/focus, and any hover on a now-unavailable chip while leaving hover
    /// on `.custom` / `.emptyCustom` chips intact.
    public func updateActiveArcRunningState(
        _ isRunning: Bool,
        forBundleID bundleID: String
    ) {
        guard let arc = activeArc,
              LauncherActionArcAnchorPolicy.bundleIDsMatch(arc.bundleID, bundleID),
              arc.isAppRunning != isRunning
        else { return }
        var updated = ActiveArc(
            slotIndex: arc.slotIndex,
            bundleID: arc.bundleID,
            appName: arc.appName,
            chips: arc.chips,
            appIsFullscreen: isRunning ? arc.appIsFullscreen : false,
            axGranted: arc.axGranted,
            isAppRunning: isRunning,
            sessionID: arc.sessionID
        )
        updated.windows = isRunning ? arc.windows : []
        updated.onSelectWindow = arc.onSelectWindow
        activeArc = updated
        if !isRunning {
            if arcSelectedWindowIndex != nil {
                arcSelectedWindowIndex = nil
            }
            if arcHoverWindowIndex != nil {
                arcHoverWindowIndex = nil
            }
            if let hovered = arcHoverChip, !updated.isChipAvailable(at: hovered) {
                arcHoverChip = nil
            }
        }
    }

    /// Attach asynchronously-fetched window capsules to the arc. Ignored
    /// when the arc has since closed, the app is no longer running, or the
    /// arc session / slot / app no longer matches, so a slow fetch can never
    /// decorate a stale or non-running arc. When `sessionID` is provided,
    /// matching uses `arc.sessionID == sessionID` instead of `slotIndex` so
    /// multi-step live slot relocations (`0 → 2 → 3`) succeed while stale
    /// fetches from an earlier presentation on the same slot/bundle are
    /// rejected.
    public func updateActiveArcWindows(
        _ windows: [AppWindowSummary],
        forBundleID bundleID: String,
        slotIndex: Int,
        sessionID: UUID? = nil
    ) {
        guard let arc = activeArc,
              arc.isAppRunning,
              LauncherActionArcAnchorPolicy.bundleIDsMatch(arc.bundleID, bundleID),
              arc.windows != windows
        else { return }
        if let sessionID {
            guard arc.sessionID == sessionID else { return }
        } else {
            guard arc.slotIndex == slotIndex || activeArcOriginSlotIndex == slotIndex else { return }
        }
        let previousWindows = arc.windows
        let previousDisplayed = Self.displayedArcWindowCount(previousWindows)
        let previousSelectedWindow: AppWindowSummary?
        if let idx = arcSelectedWindowIndex,
           previousDisplayed >= 2,
           (0..<previousDisplayed).contains(idx) {
            previousSelectedWindow = previousWindows[idx]
        } else {
            previousSelectedWindow = nil
        }
        let previousHoveredWindow: AppWindowSummary?
        if let idx = arcHoverWindowIndex,
           previousDisplayed >= 2,
           (0..<previousDisplayed).contains(idx) {
            previousHoveredWindow = previousWindows[idx]
        } else {
            previousHoveredWindow = nil
        }
        activeArc?.windows = windows
        let displayed = Self.displayedArcWindowCount(windows)
        if arcSelectedWindowIndex != nil {
            let reconciled = previousSelectedWindow.flatMap {
                Self.reconcileArcWindowIndex(
                    previousWindow: $0,
                    in: windows,
                    displayedCount: displayed
                )
            }
            if arcSelectedWindowIndex != reconciled {
                arcSelectedWindowIndex = reconciled
            }
        }
        if arcHoverWindowIndex != nil {
            let reconciled = previousHoveredWindow.flatMap {
                Self.reconcileArcWindowIndex(
                    previousWindow: $0,
                    in: windows,
                    displayedCount: displayed
                )
            }
            if arcHoverWindowIndex != reconciled {
                arcHoverWindowIndex = reconciled
            }
        }
    }

    /// Reconciles a previously selected or hovered Action Arc window capsule
    /// against an updated window snapshot. Positional AX window indices shift
    /// whenever an earlier window opens or closes, so reconciliation matches:
    /// 1. Exact `(id, normalizedTitle)` first.
    /// 2. Normalized title when non-empty, breaking duplicate-title ties by
    ///    overflow-safe unsigned `id` distance (and earliest index on exact
    ///    distance ties). Returns `nil` when a titled window is no longer
    ///    present rather than jumping onto a successor that inherited its `id`.
    /// 3. `id` fallback only when the previous window had an empty title.
    internal static func reconcileArcWindowIndex(
        previousWindow: AppWindowSummary,
        in windows: [AppWindowSummary],
        displayedCount: Int
    ) -> Int? {
        guard displayedCount >= 2 else { return nil }
        let displayed = windows.prefix(displayedCount)
        guard displayed.count >= 2 else { return nil }

        let previousTitle = previousWindow.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = displayed.firstIndex(where: {
            $0.id == previousWindow.id
                && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == previousTitle
        }) {
            return exact
        }

        if !previousTitle.isEmpty {
            let titleMatches = displayed.indices.filter {
                displayed[$0].title.trimmingCharacters(in: .whitespacesAndNewlines) == previousTitle
            }
            guard !titleMatches.isEmpty else { return nil }
            if titleMatches.count == 1 {
                return titleMatches[0]
            }
            var bestIndex = titleMatches[0]
            var bestDistance = unsignedIDDistance(displayed[bestIndex].id, previousWindow.id)
            for idx in titleMatches.dropFirst() {
                let candidateDistance = unsignedIDDistance(displayed[idx].id, previousWindow.id)
                if candidateDistance < bestDistance {
                    bestIndex = idx
                    bestDistance = candidateDistance
                }
            }
            return bestIndex
        }

        return displayed.firstIndex(where: { $0.id == previousWindow.id })
    }

    private static func unsignedIDDistance(_ lhs: Int, _ rhs: Int) -> UInt {
        lhs >= rhs
            ? UInt(bitPattern: lhs &- rhs)
            : UInt(bitPattern: rhs &- lhs)
    }

    /// Drop the arc back to the slot ring. Caller decides whether this is
    /// a cancel (trigger released without commit) or a post-commit cleanup.
    public func hideArc() {
        activeArcOriginSlotIndex = nil
        activeArc = nil
        arcHoverChip = nil
        arcHoverWindowIndex = nil
        arcSelectedWindowIndex = nil
    }

    /// Applies asynchronously resolved identity-color and display-name warmup
    /// patches to `slots`. Returns `true` when at least one slot changed.
    /// When any slot's app display name changes, reconciles `activeArc` in
    /// place so an open Action Arc picks up the resolved name without resetting
    /// its session, windows, or selection state.
    @discardableResult
    public func applyWarmupSlotUpdates(
        colorUpdates: [Int: IdentityColor],
        nameUpdates: [Int: String]
    ) -> Bool {
        guard !colorUpdates.isEmpty || !nameUpdates.isEmpty else { return false }
        var patchedSlots = slots
        var colorChanged = false
        var nameChanged = false
        for idx in patchedSlots.indices {
            let slotID = patchedSlots[idx].id
            if let updatedColor = colorUpdates[slotID],
               patchedSlots[idx].identityColor != updatedColor {
                patchedSlots[idx].identityColor = updatedColor
                colorChanged = true
            }
            if let updatedName = nameUpdates[slotID],
               let app = patchedSlots[idx].app,
               app.name != updatedName {
                patchedSlots[idx].app = AppRef(bundleID: app.bundleID, name: updatedName)
                nameChanged = true
            }
        }
        guard colorChanged || nameChanged else { return false }
        slots = patchedSlots
        if nameChanged {
            reconcileSelectionAndArcAfterSlotUpdate()
        }
        return true
    }

    /// Reconcile `activeArc`, `phase`, and `scrollAnchor` after `slotCount`
    /// and/or `slots` change live (for example when an app launches or quits
    /// while the wheel or Action Arc is open).
    public func reconcileSelectionAndArcAfterSlotUpdate() {
        if let arc = activeArc {
            if (0..<slotCount).contains(arc.slotIndex),
               let inPlaceSlot = slots.first(where: { $0.id == arc.slotIndex }),
               let inPlaceApp = inPlaceSlot.app,
               LauncherActionArcAnchorPolicy.bundleIDsMatch(inPlaceApp.bundleID, arc.bundleID) {
                let normalizedBundleID = inPlaceApp.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedAppName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    inPlaceApp.name,
                    for: normalizedBundleID
                ) ?? arc.appName
                if normalizedBundleID != arc.bundleID || resolvedAppName != arc.appName {
                    var updated = ActiveArc(
                        slotIndex: arc.slotIndex,
                        bundleID: normalizedBundleID,
                        appName: resolvedAppName,
                        chips: arc.chips,
                        appIsFullscreen: arc.appIsFullscreen,
                        axGranted: arc.axGranted,
                        isAppRunning: arc.isAppRunning,
                        sessionID: arc.sessionID
                    )
                    updated.windows = arc.windows
                    updated.onSelectWindow = arc.onSelectWindow
                    activeArc = updated
                }
            } else if let movedSlot = slots.first(where: {
                (0..<slotCount).contains($0.id)
                    && LauncherActionArcAnchorPolicy.bundleIDsMatch($0.app?.bundleID, arc.bundleID)
            }),
            let movedApp = movedSlot.app {
                let newSlotID = movedSlot.id
                let normalizedBundleID = movedApp.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedAppName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    movedApp.name,
                    for: normalizedBundleID
                ) ?? arc.appName
                var updated = ActiveArc(
                    slotIndex: newSlotID,
                    bundleID: normalizedBundleID,
                    appName: resolvedAppName,
                    chips: arc.chips,
                    appIsFullscreen: arc.appIsFullscreen,
                    axGranted: arc.axGranted,
                    isAppRunning: arc.isAppRunning,
                    sessionID: arc.sessionID
                )
                updated.windows = arc.windows
                updated.onSelectWindow = arc.onSelectWindow
                activeArc = updated
                // The arc chips and window shelf relocated to a new bearing, so
                // the pointer is no longer over the previously hovered target.
                arcHoverChip = nil
                arcHoverWindowIndex = nil
                switch phase {
                case .hovering(let idx) where idx == arc.slotIndex:
                    phase = .hovering(newSlotID)
                case .previewing(let idx) where idx == arc.slotIndex:
                    phase = .previewing(newSlotID)
                default:
                    break
                }
            } else {
                hideArc()
            }
        } else if arcHoverWindowIndex != nil {
            arcHoverWindowIndex = nil
        }

        switch phase {
        case .hovering(let idx) where !(0..<slotCount).contains(idx),
             .previewing(let idx) where !(0..<slotCount).contains(idx):
            phase = .idle
        case .hidden, .idle, .hovering, .previewing, .committing:
            break
        }

        if let anchor = scrollAnchor, !(0..<slotCount).contains(anchor) {
            scrollAnchor = nil
        }
    }

    /// The window capsule currently focused by keyboard (`↑`/`↓`) or hovered
    /// by the pointer, if any.
    public var selectedArcWindow: AppWindowSummary? {
        guard let arc = activeArc else { return nil }
        let displayed = Self.displayedArcWindowCount(arc.windows)
        guard displayed >= 2,
              let index = activeArcWindowIndex,
              (0..<displayed).contains(index)
        else { return nil }
        return arc.windows[index]
    }

    /// Moves keyboard focus across the arc's window capsules, wrapping at
    /// both ends. The first press lands on the top capsule for `delta >= 0`
    /// and the bottom capsule otherwise. Returns `false` without changing
    /// state when Halo is hidden, no arc is up, or fewer than two
    /// capsules are displayed.
    @discardableResult
    public func stepArcWindowSelection(by delta: Int) -> Bool {
        guard phase != .hidden, let arc = activeArc else { return false }
        if case .committing = phase { return false }
        let displayed = Self.displayedArcWindowCount(arc.windows)
        guard displayed >= 2 else { return false }
        let next: Int
        if let current = activeArcWindowIndex, (0..<displayed).contains(current) {
            next = SlotCycle.nextIndex(
                delta: delta,
                slotCount: displayed,
                currentHover: current,
                scrollAnchor: nil
            )
        } else {
            next = delta >= 0 ? 0 : displayed - 1
        }
        // Assign `arcSelectedWindowIndex` before clearing `arcHoverChip` /
        // `arcHoverWindowIndex` (handled by `didSet`) so `CombineLatest` over
        // `($arcSelectedWindowIndex, $arcHoverWindowIndex)` transitions without
        // a transient `nil` on pointer → keyboard handoffs. Haptics fire
        // centrally via `HaloWindow.hapticArcWindowObserver`.
        arcSelectedWindowIndex = next
        inputSelectionGeneration &+= 1
        SoundEffectPlayer.shared.play(.slide)
        return true
    }

    private static func displayedArcWindowCount(_ windows: [AppWindowSummary]) -> Int {
        min(windows.count, WindowSwitcher.maxDisplayedWindows)
    }

    /// Updates `arcHoverChip` / `arcHoverWindowIndex` from the pointer while
    /// respecting keyboard window-capsule focus and keyboard/scroll slot
    /// selection: a parked cursor (`pointerMoved == false`) leaves keyboard /
    /// scroll ownership untouched, whereas real pointer movement releases
    /// keyboard/scroll focus even when the cursor isn't over a chip or capsule.
    public func updateArcPointer(
        chip: Int?,
        windowIndex: Int? = nil,
        pointerMoved: Bool
    ) {
        guard phase != .hidden else { return }
        if case .committing = phase { return }
        if arcSelectedWindowIndex != nil || inputOwnsSelection {
            guard pointerMoved else { return }
            inputOwnsSelection = false
        }
        let effectiveChip = chip.flatMap { idx -> Int? in
            guard let arc = activeArc else { return idx }
            return arc.isChipAvailable(at: idx) ? idx : nil
        }
        if let chip = effectiveChip {
            if arcHoverChip != chip {
                arcHoverChip = chip
            } else {
                if arcSelectedWindowIndex != nil {
                    arcSelectedWindowIndex = nil
                }
                if arcHoverWindowIndex != nil {
                    arcHoverWindowIndex = nil
                }
            }
        } else {
            if arcHoverChip != nil {
                arcHoverChip = nil
            }
            let validWindowIndex: Int?
            if let windowIndex,
               let arc = activeArc {
                let displayed = Self.displayedArcWindowCount(arc.windows)
                validWindowIndex = (displayed >= 2 && (0..<displayed).contains(windowIndex))
                    ? windowIndex
                    : nil
            } else {
                validWindowIndex = nil
            }
            if let validWindowIndex {
                // Assign `arcHoverWindowIndex` before clearing `arcSelectedWindowIndex`
                // (handled by `didSet`) so `CombineLatest` never emits a transient
                // `nil` during keyboard → pointer handoffs.
                if arcHoverWindowIndex != validWindowIndex {
                    arcHoverWindowIndex = validWindowIndex
                } else if arcSelectedWindowIndex != nil {
                    arcSelectedWindowIndex = nil
                }
            } else {
                if arcSelectedWindowIndex != nil {
                    arcSelectedWindowIndex = nil
                }
                if arcHoverWindowIndex != nil {
                    arcHoverWindowIndex = nil
                }
            }
        }
    }

    /// Two-stage `Esc` decision for the launcher: when ALL Launchpad is open
    /// with a non-empty search query, clear the search first and keep ALL open;
    /// otherwise cancel and dismiss.
    public enum EscapeAction: Equatable, Sendable {
        case clearGridSearch
        case cancel
    }

    public func resolveEscapeAction() -> EscapeAction {
        if isGridMode, gridState.hasActiveSearchQuery {
            return .clearGridSearch
        }
        return .cancel
    }

    /// Consumes `Esc` to clear the ALL search query when searching.
    /// Returns `true` when `Esc` cleared the search (caller should keep ALL
    /// open), or `false` when the caller should cancel/dismiss as usual.
    @discardableResult
    public func handleGridEscapeIfSearching() -> Bool {
        guard resolveEscapeAction() == .clearGridSearch else { return false }
        gridState.clearSearch()
        return true
    }

    /// - Parameter pointerMoved: pass `false` when the cursor has not moved
    ///   since the last sample (the 60 Hz poll re-reading a parked cursor).
    ///   While the wheel, arrow keys, or keyboard window-capsule focus own the
    ///   selection such a sample is ignored; real pointer movement, the drag
    ///   gesture, and the default `true` hand the highlight back to the pointer.
    public func updateHover(slot: Int?, pointerMoved: Bool = true) {
        guard phase != .hidden else { return }
        if case .committing = phase { return }
        if inputOwnsSelection || arcSelectedWindowIndex != nil {
            guard pointerMoved else { return }
            inputOwnsSelection = false
            if arcSelectedWindowIndex != nil {
                arcSelectedWindowIndex = nil
            }
        }
        let resolvedSlot = slot.flatMap { (0..<slotCount).contains($0) ? $0 : nil }
        switch (phase, resolvedSlot) {
        case (.hidden, _):
            return
        // Latch committing BEFORE the nil-fallback case — otherwise a
        // cursor move during the brief commit-dismiss animation would
        // drop phase back to .idle and visually lose the scaled "slot
        // is committing" treatment. Coverage: HaloStateHoverTests.
        case (.committing, _):
            return
        case (_, nil):
            if phase != .idle {
                // Wrap in withAnimation so the `.transition()` modifiers
                // on haloGlow / labelChip / centerHubIcon (which are
                // structural conditional views) animate when they
                // disappear. Without this, the structural change pops
                // and clashes with the sector fill's own implicit
                // animation — that mismatch was the "jolt" the user
                // saw when the cursor crossed in/out of a slot.
                withAnimation(Animation.Halo.snap(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                    phase = .idle
                }
            }
        case (.idle, .some(let i)),
             (.hovering, .some(let i)),
             (.previewing, .some(let i)):
            if case .hovering(let prev) = phase, prev == i { return }
            if case .previewing(let prev) = phase, prev == i { return }
            withAnimation(Animation.Halo.snap(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                phase = .hovering(i)
            }
            SoundEffectPlayer.shared.play(.slide)
        }
    }
}

public struct HaloSlot: Identifiable, Equatable {
    public let id: Int
    public var app: AppRef?
    public var identityColor: IdentityColor
    public var runState: RunState
    public var isPinned: Bool

    public enum RunState: Equatable {
        case empty
        case running
        case launchable
        case launching
        case failed
    }

    public init(
        id: Int,
        app: AppRef?,
        identityColor: IdentityColor,
        runState: RunState,
        isPinned: Bool = false
    ) {
        self.id = id
        self.app = app
        self.identityColor = identityColor
        self.runState = runState
        self.isPinned = isPinned
    }

    public static func emptySlot(id: Int, fallback: IdentityColor) -> HaloSlot {
        HaloSlot(id: id, app: nil, identityColor: fallback, runState: .empty, isPinned: false)
    }
}

/// Which screen edge the Halo panel ended up flush against after
/// `RadialPanelFrame` clamping. The profile tab strip uses this to
/// decide whether to render above or below the wheel — at the top
/// edge the strip flips downward (it would otherwise sit on the
/// menu bar); inversely at the bottom edge.
public enum SummonEdgeAnchor: String, Sendable, Equatable {
    case none
    case top
    case bottom
}

/// Lightweight projection of a `BindingProfile` for the Halo top-strip
/// renderer — name + id + optional tint colour. Avoids dragging pin
/// arrays through `@Published` (they change frequently and the strip
/// doesn't care).
public struct ProfilePill: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let tint: IdentityColor?
    public init(id: UUID, name: String, tint: IdentityColor?) {
        self.id = id
        self.name = name
        self.tint = tint
    }
}

public struct RippleSignal: Equatable {
    public let color: IdentityColor
    public let startedAt: Date
    public init(color: IdentityColor, startedAt: Date = Date()) {
        self.color = color
        self.startedAt = startedAt
    }
}

extension ActiveArc {
    /// Resolves an Action Arc's initial `isAppRunning` state strictly from a
    /// live, non-self target process identifier so stale `.running` slot state
    /// or Halo's own process never misclassifies a non-running target.
    public static func resolveInitialRunningState(liveProcessIdentifier: pid_t?) -> Bool {
        liveProcessIdentifier != nil
    }
}
