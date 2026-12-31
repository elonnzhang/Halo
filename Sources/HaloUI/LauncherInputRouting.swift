import CoreGraphics
import Foundation
import HaloCore

/// Pure summon suppression policy evaluated before opening the Wheel.
///
/// While Halo is running an app-modal dialog (`NSApp.modalWindow != nil`, e.g.
/// an open/save panel or modal alert), recording a hotkey in Settings → Controls,
/// or tracking an open Wheel profile menu or ALL Launchpad context menu,
/// summoning the Wheel is suppressed silently without recording a frontmost-app
/// whitelist suppression event.
public enum LauncherSummonGate {
    public enum SummonSuppressionDecision: Equatable, Sendable {
        case allow
        case suppressSilently
        case suppressWhitelisted(bundleID: String)
    }

    public static func shouldSuppressSummon(
        hasModalWindow: Bool,
        isProfileMenuOpen: Bool,
        isGridContextMenuOpen: Bool,
        isCapturingHotkey: Bool = false
    ) -> Bool {
        hasModalWindow || isProfileMenuOpen || isGridContextMenuOpen || isCapturingHotkey
    }

    public static func shouldSuppressForModalSession(hasModalWindow: Bool) -> Bool {
        shouldSuppressSummon(
            hasModalWindow: hasModalWindow,
            isProfileMenuOpen: false,
            isGridContextMenuOpen: false
        )
    }

    /// Unified summon suppression gate evaluated by both the Carbon hotkey and
    /// double-tap monitors before opening the Wheel.
    ///
    /// Order of precedence:
    /// 1. Modal dialog, active hotkey capture, or open launcher context/profile
    ///    menu → `.suppressSilently` (never records a whitelist suppression event).
    /// 2. Positive `frontmostPID == selfPID` → `.allow` (PID-first self-exclusion,
    ///    even when `selfBundleID` is nil or `frontmostBundleID` appears in `whitelist`).
    /// 3. Nil or whitespace-only frontmost bundle ID → `.allow`.
    /// 4. Case-insensitive match against Halo's own `selfBundleID` → `.allow`
    ///    (Halo never suppresses itself even if its bundle ID appears in `whitelist`).
    /// 5. Trimmed frontmost bundle ID matches `whitelist` case-insensitively →
    ///    `.suppressWhitelisted`.
    /// 6. Otherwise → `.allow`.
    public static func evaluate(
        hasModalWindow: Bool,
        isProfileMenuOpen: Bool,
        isGridContextMenuOpen: Bool,
        frontmostBundleID: String?,
        selfBundleID: String?,
        whitelist: Set<String>,
        isCapturingHotkey: Bool = false,
        frontmostPID: pid_t? = nil,
        selfPID: pid_t? = nil
    ) -> SummonSuppressionDecision {
        if shouldSuppressSummon(
            hasModalWindow: hasModalWindow,
            isProfileMenuOpen: isProfileMenuOpen,
            isGridContextMenuOpen: isGridContextMenuOpen,
            isCapturingHotkey: isCapturingHotkey
        ) {
            return .suppressSilently
        }
        if let frontPID = frontmostPID,
           let ownPID = selfPID,
           frontPID > 0,
           ownPID > 0,
           frontPID == ownPID {
            return .allow
        }
        guard let normalizedFrontmost = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalizedFrontmost.isEmpty
        else {
            return .allow
        }
        if let normalizedSelf = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !normalizedSelf.isEmpty,
           normalizedFrontmost.caseInsensitiveCompare(normalizedSelf) == .orderedSame {
            return .allow
        }
        if whitelist.contains(normalizedFrontmost)
            || whitelist.contains(normalizedFrontmost.lowercased())
            || whitelist.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(normalizedFrontmost) == .orderedSame
            }) {
            return .suppressWhitelisted(bundleID: normalizedFrontmost)
        }
        return .allow
    }
}

/// Pure gate evaluated before opening or redirecting Halo's secondary
/// windows (Settings, Action Editor, Studio, Practice Arena, Pin Picker, Welcome).
/// Blocks navigation while an app-modal panel or hotkey capture session
/// is active so Settings focus or modal state is never disrupted.
public enum LauncherSecondaryWindowGate {
    public static func canOpenSecondaryWindow(
        hasModalWindow: Bool,
        isCapturingHotkey: Bool
    ) -> Bool {
        !hasModalWindow && !isCapturingHotkey
    }
}

/// Pure routing decision for local mouse-down events inside Halo's own process.
///
/// AppKit's global event monitors never receive clicks aimed at Halo's own
/// secondary windows (Settings, Halo Studio, Practice Arena, Pin Picker,
/// Welcome, or the status bar item). Evaluating this policy from a local
/// monitor dismisses an active Wheel or ALL overlay before the click lands on
/// the secondary window, without interfering with clicks inside the launcher
/// panels themselves or open context menus.
public enum LauncherLocalClickDismissPolicy {
    public static func shouldDismiss(
        isVisible: Bool,
        isProfileMenuOpen: Bool,
        isGridContextMenuOpen: Bool,
        clickTimestamp: TimeInterval,
        profileMenuClosedAt: TimeInterval,
        gridContextMenuClosedAt: TimeInterval = 0,
        hasTargetWindow: Bool,
        isTargetLauncherPanel: Bool
    ) -> Bool {
        isVisible
            && !isProfileMenuOpen
            && !isGridContextMenuOpen
            && clickTimestamp > profileMenuClosedAt
            && clickTimestamp > gridContextMenuClosedAt
            && hasTargetWindow
            && !isTargetLauncherPanel
    }
}

/// Pure routing decision for global mouse-down events outside Halo's own
/// process (clicks aimed at other applications or the desktop, including on
/// secondary displays while ALL Launchpad covers the active display).
///
/// Dismisses an active Wheel or ALL overlay when the click lands outside the
/// active launcher panel's valid screen frame and is not part of opening or
/// closing a Wheel profile menu or ALL context menu.
public enum LauncherGlobalClickDismissPolicy {
    public static func shouldDismiss(
        isVisible: Bool,
        isProfileMenuOpen: Bool,
        isGridContextMenuOpen: Bool,
        clickTimestamp: TimeInterval,
        profileMenuClosedAt: TimeInterval,
        gridContextMenuClosedAt: TimeInterval = 0,
        activePanelFrame: CGRect,
        clickScreenPoint: CGPoint
    ) -> Bool {
        guard isVisible,
              !isProfileMenuOpen,
              !isGridContextMenuOpen,
              clickTimestamp > profileMenuClosedAt,
              clickTimestamp > gridContextMenuClosedAt,
              isValidFiniteRect(activePanelFrame),
              clickScreenPoint.x.isFinite,
              clickScreenPoint.y.isFinite
        else {
            return false
        }
        return !RadialPanelFrame.containsInclusive(activePanelFrame, point: clickScreenPoint)
    }
}

/// Pure routing decision for global trackpad scroll / magnify gestures while
/// ALL Launchpad is open.
///
/// Prevents trackpad gestures performed over another display (Display B) from
/// panning or zooming the ALL Launchpad grid on the active display (Display A),
/// and ignores gestures while ALL is inactive, a context menu is open, or the
/// panel frame / pointer coordinates are degenerate.
public enum LauncherGlobalGridGesturePolicy {
    public static func shouldRoute(
        isGridMode: Bool,
        isGridContextMenuOpen: Bool,
        gridPanelFrame: CGRect,
        pointerScreenPoint: CGPoint
    ) -> Bool {
        guard isGridMode,
              !isGridContextMenuOpen,
              isValidFiniteRect(gridPanelFrame),
              pointerScreenPoint.x.isFinite,
              pointerScreenPoint.y.isFinite
        else {
            return false
        }
        return RadialPanelFrame.containsInclusive(gridPanelFrame, point: pointerScreenPoint)
    }
}

/// Pure routing decision for local `.scrollWheel` and `.magnify` events
/// delivered inside Halo's own process while Wheel or ALL is visible.
///
/// Isolates multi-display secondary Halo windows (Settings, Halo Studio,
/// Practice Arena, Pin Picker, Welcome) on Display B so scrolling or pinching
/// over them passes straight through instead of panning/zooming ALL or cycling
/// the Wheel on Display A, while preserving normal same-screen Wheel scrolling
/// (including `.center` summons where the cursor may sit over a background Halo
/// window on Display A).
public enum LauncherLocalGestureRoutingPolicy {
    public static func shouldRouteGridGesture(
        isGridMode: Bool,
        isGridContextMenuOpen: Bool,
        isProfileMenuOpen: Bool,
        hasTargetWindow: Bool,
        isTargetGridPanel: Bool,
        gridPanelFrame: CGRect?,
        pointerScreenPoint: CGPoint
    ) -> Bool {
        guard isGridMode,
              !isGridContextMenuOpen,
              !isProfileMenuOpen
        else {
            return false
        }
        if hasTargetWindow {
            return isTargetGridPanel
        }
        guard let gridPanelFrame,
              isValidFiniteRect(gridPanelFrame),
              pointerScreenPoint.x.isFinite,
              pointerScreenPoint.y.isFinite
        else {
            return false
        }
        return RadialPanelFrame.containsInclusive(gridPanelFrame, point: pointerScreenPoint)
    }

    public static func shouldRouteWheelScroll(
        isWheelVisible: Bool,
        isGridMode: Bool,
        isProfileMenuOpen: Bool,
        scrollToSwitch: Bool,
        hasTargetWindow: Bool,
        isTargetWheelPanel: Bool,
        wheelScreenFrame: CGRect?,
        pointerScreenPoint: CGPoint
    ) -> Bool {
        guard isWheelVisible,
              !isGridMode,
              !isProfileMenuOpen,
              scrollToSwitch
        else {
            return false
        }
        if hasTargetWindow && isTargetWheelPanel {
            return true
        }
        guard let wheelScreenFrame,
              isValidFiniteRect(wheelScreenFrame),
              pointerScreenPoint.x.isFinite,
              pointerScreenPoint.y.isFinite
        else {
            return false
        }
        return RadialPanelFrame.containsInclusive(wheelScreenFrame, point: pointerScreenPoint)
    }
}

/// Pure dismissal policy for external `.regular` application activations
/// (such as `⌘Tab`, `⌘Space`, `⌃←`/`⌃→`, or Mission Control) while the Wheel
/// or ALL Launchpad is visible.
///
/// Dismisses the visible launcher without stealing focus back to the
/// pre-summon app once an external app takes focus after the brief summon
/// grace window, while leaving in-flight cold-launch commits, scene launches,
/// and active context menus untouched.
public enum LauncherExternalActivationPolicy {
    public static let defaultSummonGraceWindow: TimeInterval = 0.25

    public static func shouldDismissVisibleLauncher(
        isLauncherVisible: Bool,
        isCommitting: Bool,
        isLaunchCommitInFlight: Bool,
        isLaunchingScene: Bool,
        isProfileMenuOpen: Bool,
        isGridContextMenuOpen: Bool,
        activatedAt: TimeInterval,
        lastSummonAt: TimeInterval?,
        graceWindow: TimeInterval = defaultSummonGraceWindow
    ) -> Bool {
        guard isLauncherVisible,
              !isCommitting,
              !isLaunchCommitInFlight,
              !isLaunchingScene,
              !isProfileMenuOpen,
              !isGridContextMenuOpen,
              activatedAt.isFinite,
              graceWindow.isFinite
        else {
            return false
        }
        if let lastSummonAt {
            guard lastSummonAt.isFinite else { return false }
            if activatedAt - lastSummonAt < max(0, graceWindow) {
                return false
            }
        }
        return true
    }
}

/// Pure coordination policy for dismissing the fullscreen `.modalPanel`
/// `WelcomeWindowController` when local Halo actions open another window,
/// launch a scene, or summon the live Wheel.
public enum LauncherWelcomeCoordinationPolicy {
    public static func shouldDismissWelcome(
        isWelcomePresented: Bool,
        isReplayingWelcome: Bool
    ) -> Bool {
        isWelcomePresented && !isReplayingWelcome
    }

    public static func shouldDismissWelcomeOnSummon(
        isWelcomePresented: Bool
    ) -> Bool {
        isWelcomePresented
    }
}

/// Pure Dock/Finder reopen policy for `AppDelegate.applicationShouldHandleReopen`.
///
/// Prevents clicking Halo's Dock icon from opening Settings over an active
/// app-modal dialog (`NSOpenPanel` / `NSSavePanel` / `NSAlert`), tearing down
/// an active Welcome Guide (including Step 5 when its overlay level is lowered
/// to `.normal`), or hijacking already-open or Dock-minimized secondary windows
/// (Halo Studio, Practice Arena, Pin Picker).
public enum LauncherReopenPolicy {
    public enum Action: Equatable, Sendable {
        case ignore
        case focusExisting
        case openSettings
    }

    public static func resolve(
        hasModalWindow: Bool,
        isWelcomePresented: Bool,
        hasVisibleWindows: Bool,
        hasSecondaryWindow: Bool
    ) -> Action {
        if hasModalWindow {
            return .ignore
        }
        if isWelcomePresented || hasVisibleWindows || hasSecondaryWindow {
            return .focusExisting
        }
        return .openSettings
    }

    public static func shouldReturnTrueToAppKit(for action: Action) -> Bool {
        switch action {
        case .focusExisting:
            return true
        case .ignore, .openSettings:
            return false
        }
    }
}

/// Pure deferral policy for wheel slot refreshes while a cold-launch
/// `.committing` dwell is in flight, while fullscreen ALL Launchpad is open,
/// or while the Wheel itself is visible during an external app activation.
///
/// Rebuilding slots (`refreshSlots()`) or recomputing run states during a
/// cold-launch dwell would overwrite the committing petal's `.launching`
/// feedback back to `.launchable` before the target app launches. While ALL
/// Launchpad (`isGridMode`) is open, the wheel is hidden and slot mutations
/// (`⌘P` pin/unpin, `⌘Q` quit, background app launches/exits, usage resets)
/// must defer with `pendingSlotRefresh = true` rather than being dropped, so
/// they replay on every exit path (including `dismissForExternalAction()`).
/// While the Wheel is visible (`isWheelVisible`), external app activations
/// that do not dismiss the Wheel must also defer `refreshSlots()` so unpinned
/// slots do not silently reshuffle underneath the user's hovered/previewed
/// index before release. Similarly, unrelated preference changes while the
/// live Wheel is visible must keep an already-pending slot refresh deferred
/// until the Wheel hides, while explicit slot edits (`slotsPrefsChanged`)
/// still refresh immediately.
public enum LauncherSlotRefreshPolicy {
    public enum RunningAppsRefreshAction: Equatable, Sendable {
        case deferRefresh
        case refreshSlots
        case refreshEnvelopeAndRunStates
        case refreshRunStatesAndDeferEnvelope
        case refreshRunStatesOnly
    }

    public static func shouldDeferRefresh(
        isLaunchCommitInFlight: Bool,
        isGridMode: Bool = false
    ) -> Bool {
        isLaunchCommitInFlight || isGridMode
    }

    public static func shouldDeferActivationRefresh(
        isLaunchCommitInFlight: Bool,
        isGridMode: Bool,
        isWheelVisible: Bool
    ) -> Bool {
        isLaunchCommitInFlight || isGridMode || isWheelVisible
    }

    public static func shouldDeferPreferencesRefresh(
        slotsPrefsChanged: Bool,
        isLaunchCommitInFlight: Bool,
        isGridMode: Bool,
        isWheelVisible: Bool
    ) -> Bool {
        isLaunchCommitInFlight || isGridMode || (!slotsPrefsChanged && isWheelVisible)
    }

    public static func runningAppsRefreshAction(
        isLaunchCommitInFlight: Bool,
        isGridMode: Bool,
        isWheelVisible: Bool,
        hasDynamicProfile: Bool,
        activeProfileIsDynamic: Bool
    ) -> RunningAppsRefreshAction {
        if isLaunchCommitInFlight || isGridMode {
            return .deferRefresh
        }
        if activeProfileIsDynamic {
            return isWheelVisible ? .refreshRunStatesAndDeferEnvelope : .refreshSlots
        }
        if hasDynamicProfile {
            return isWheelVisible ? .refreshRunStatesAndDeferEnvelope : .refreshEnvelopeAndRunStates
        }
        return .refreshRunStatesOnly
    }
}

/// Pure metadata-fetch transition policy when an open Action Arc's target
/// application changes running state in the background.
public enum LauncherActionArcSyncPolicy {
    public enum MetadataFetchAction: Equatable, Sendable {
        case none
        case cancelInFlight
        case startFetches
    }

    public static func metadataFetchAction(
        wasAppRunning: Bool,
        isAppRunning: Bool,
        axGranted: Bool
    ) -> MetadataFetchAction {
        if wasAppRunning && !isAppRunning {
            return .cancelInFlight
        }
        if !wasAppRunning && isAppRunning && axGranted {
            return .startFetches
        }
        return .none
    }
}

/// Pure live running-state sync policy for an active Layer-2 Action Arc.
///
/// Mirrors `ActionArcController.buildArc` (`ActiveArc.resolveInitialRunningState`)
/// using `NSWorkspaceArcRuntime.primaryArcTarget(forBundleID:)` so live
/// refreshes exclude Halo's own bundle ID, `.prohibited` helpers, terminated
/// processes, and transient `.launching`/`.failed` slot states identically.
public enum LauncherLiveArcRunningPolicy {
    public static func isTargetRunning(liveArcTargetPID: pid_t?) -> Bool {
        ActiveArc.resolveInitialRunningState(liveProcessIdentifier: liveArcTargetPID)
    }
}

/// Pure commit decision policy when confirming an empty Wheel slot.
///
/// Evaluates slot pinnability together with `LauncherSecondaryWindowGate`
/// before dismissing the Wheel so a blocked Pin Picker never strands focus
/// without opening Pin Picker or restoring the pre-summon frontmost app.
public enum LauncherEmptySlotCommitPolicy {
    public enum Decision: Equatable, Sendable {
        case openPinPicker
        case cancelAndRestoreFocus
    }

    public static func resolve(
        canPinEmptySlot: Bool,
        canOpenSecondaryWindow: Bool
    ) -> Decision {
        (canPinEmptySlot && canOpenSecondaryWindow) ? .openPinPicker : .cancelAndRestoreFocus
    }
}

/// Pure policy evaluated before Wheel profile-menu "Edit in Settings…" and
/// Layer-2 Action Arc `.emptyCustom` (`+ Add`) actions dismiss the launcher or
/// mutate active profile / `SettingsFocusCoordinator` state.
///
/// Mirrors `LauncherEmptySlotCommitPolicy`: when `LauncherSecondaryWindowGate`
/// blocks secondary windows (an app-modal panel or hotkey capture session is
/// active), the launcher cancels and restores the pre-summon frontmost app
/// without switching profiles or polluting `SettingsFocusCoordinator`.
public enum LauncherSecondaryWindowActionPolicy {
    public enum WheelSettingsActionDecision: Equatable, Sendable {
        case openSettings
        case cancelAndRestoreFocus
    }

    public enum ArcEmptyCustomDecision: Equatable, Sendable {
        case openActionEditor
        case cancelAndRestoreFocus
    }

    public static func resolveWheelProfileEdit(
        canOpenSecondaryWindow: Bool
    ) -> WheelSettingsActionDecision {
        canOpenSecondaryWindow ? .openSettings : .cancelAndRestoreFocus
    }

    public static func resolveArcEmptyCustom(
        canOpenSecondaryWindow: Bool
    ) -> ArcEmptyCustomDecision {
        canOpenSecondaryWindow ? .openActionEditor : .cancelAndRestoreFocus
    }

    public static func shouldRequestSettingsFocus(
        didOpenSecondaryWindow: Bool
    ) -> Bool {
        didOpenSecondaryWindow
    }
}

/// Pure commit-resolution policy for `GridModeController.commitSelection` and
/// `AppDelegate.commitSelection()`.
///
/// Resolves an ALL Launchpad commit request before any launcher teardown runs:
/// an in-flight `committingBundleID` switch is ignored without cancelling its
/// task, a selected bundle commits, an empty commit with no active search /
/// Running-Only filter / catalog load dismisses ALL, and an empty commit while
/// filtered or loading keeps ALL open with zero side effects.
public enum LauncherGridCommitPolicy {
    public enum Action: Equatable, Sendable {
        case ignoreInFlightCommit
        case commit(String)
        case dismissEmpty
        case keepOpen
    }

    public static func resolve(
        committingBundleID: String?,
        selectedBundleID: String?,
        hasActiveSearch: Bool,
        runningOnlyFilter: Bool,
        isLoading: Bool
    ) -> Action {
        if committingBundleID != nil {
            return .ignoreInFlightCommit
        }
        if let bundleID = selectedBundleID {
            return .commit(bundleID)
        }
        if GridKeyRouting.shouldDismissOnEmptyCommit(
            hasActiveSearch: hasActiveSearch,
            runningOnlyFilter: runningOnlyFilter,
            isLoading: isLoading
        ) {
            return .dismissEmpty
        }
        return .keepOpen
    }
}

/// Pure synchronization policy when transitioning from fullscreen ALL Launchpad
/// back to the Layer-1 Wheel (`GridModeController.leave`).
///
/// Ensures the target profile's slots, `slotCount`, layout envelope, and
/// ambient `profileTint` are updated synchronously once `isGridMode` clears
/// and BEFORE `prepareForGridReturn()` / `orderFrontRegardless()`, preventing
/// a one-frame flash of stale slots, panel sizing, or tint.
public enum LauncherGridReturnPolicy {
    public static func shouldRefreshBeforeOrderFront(isGridModeAfterLeave: Bool) -> Bool {
        !isGridModeAfterLeave
    }

    public static func shouldSyncProfileTint(
        currentTint: IdentityColor?,
        activeProfileTint: IdentityColor?
    ) -> Bool {
        currentTint != activeProfileTint
    }
}

/// Pure synchronous wheel-update policy when switching profiles while the
/// Layer-1 Wheel is visible (`Tab` / `⇧Tab` cycle or top-strip pill click).
///
/// `prefs.switchToProfile(_:)` schedules `applyPreferences()` on the next
/// MainActor turn via `objectWillChange`. Without a synchronous sync on the
/// same turn, immediate `NSEvent`s (`Tab → 1`, `Tab → 5`, `Tab → Return`,
/// hold-release) and `HaloWindow`'s 60 Hz cursor poll read the previous
/// profile's stale `slotCount` and `slots`, and SwiftUI flashes one frame of
/// the previous profile's pill highlight, tint, artwork, and petals.
public enum LauncherProfileSwitchPolicy {
    public struct SyncPlan: Equatable, Sendable {
        public let shouldResetTransientSelection: Bool
        public let shouldSyncActiveProfileID: Bool
        public let shouldSyncProfileTint: Bool
        public let shouldLoadArtwork: Bool
        public let shouldRefreshSlots: Bool
        public let shouldClearPendingSlotRefresh: Bool

        public init(
            shouldResetTransientSelection: Bool,
            shouldSyncActiveProfileID: Bool,
            shouldSyncProfileTint: Bool,
            shouldLoadArtwork: Bool,
            shouldRefreshSlots: Bool,
            shouldClearPendingSlotRefresh: Bool
        ) {
            self.shouldResetTransientSelection = shouldResetTransientSelection
            self.shouldSyncActiveProfileID = shouldSyncActiveProfileID
            self.shouldSyncProfileTint = shouldSyncProfileTint
            self.shouldLoadArtwork = shouldLoadArtwork
            self.shouldRefreshSlots = shouldRefreshSlots
            self.shouldClearPendingSlotRefresh = shouldClearPendingSlotRefresh
        }

        public static let none = SyncPlan(
            shouldResetTransientSelection: false,
            shouldSyncActiveProfileID: false,
            shouldSyncProfileTint: false,
            shouldLoadArtwork: false,
            shouldRefreshSlots: false,
            shouldClearPendingSlotRefresh: false
        )

        public var isNoOp: Bool {
            self == .none
        }
    }

    public static func plan(
        isWheelVisible: Bool,
        isGridMode: Bool,
        previousProfileID: UUID?,
        targetProfileID: UUID,
        currentStateProfileID: UUID?,
        currentArtworkProfileID: UUID?,
        currentTint: IdentityColor?,
        targetTint: IdentityColor?,
        hasPendingSlotRefresh: Bool = false
    ) -> SyncPlan {
        guard isWheelVisible, !isGridMode else { return .none }
        let didSwitchProfile = previousProfileID != targetProfileID
        let stateOutOfSync = currentStateProfileID != targetProfileID
        guard didSwitchProfile || stateOutOfSync else { return .none }

        return SyncPlan(
            shouldResetTransientSelection: true,
            shouldSyncActiveProfileID: stateOutOfSync,
            shouldSyncProfileTint: currentTint != targetTint,
            shouldLoadArtwork: currentArtworkProfileID != targetProfileID,
            shouldRefreshSlots: true,
            shouldClearPendingSlotRefresh: hasPendingSlotRefresh
        )
    }
}

/// Pure synchronization and cache-reuse policy for Studio artwork displayed in
/// Practice Arena (`PracticeArenaModel`).
///
/// Reuses `AppDelegate`'s shared in-memory `ProfileArtworkCache` across all
/// profiles instead of re-reading and re-decoding from disk, and applies live
/// Studio updates only when the updated profile matches the currently
/// practiced profile.
public enum PracticeArtworkSyncPolicy {
    public static func shouldApplyStudioArtworkUpdate(
        updatedProfileID: UUID,
        practicedProfileID: UUID?
    ) -> Bool {
        practicedProfileID == updatedProfileID
    }

    public static func shouldUseCachedArtwork(hasCachedArtwork: Bool) -> Bool {
        hasCachedArtwork
    }
}

/// Pure dismissal policy for the Wheel-specific onboarding overlay during
/// launcher mode transitions.
///
/// Entering fullscreen ALL Launchpad (`enterGridModeBody`) orders out the
/// Wheel panel, so any active Wheel-specific `OnboardingOverlay` (floating
/// above the ALL panel level) must be dismissed immediately instead of
/// lingering over the grid.
public enum LauncherOnboardingTransitionPolicy {
    public static func shouldDismissOverlay(enteringGridMode: Bool) -> Bool {
        enteringGridMode
    }
}

/// Pure deferral/replay policy for launcher background work across system
/// suspend/lock and wake/unlock transitions.
///
/// While the system is suspended or screen-locked (`isSystemSuspended == true`),
/// dismissing the launcher sets `state.phase = .hidden`, which schedules
/// `phaseObserver` on the next MainActor turn, and macOS may still emit screen
/// parameter or workspace lifecycle notifications during sleep/lock transitions.
/// Gating display-topology checks, workspace lifecycle work, icon warmups, and
/// deferred post-hidden replays keeps suspend/lock zero-work while queueing
/// dirty flags to replay cleanly on resume/unlock (or next summon) once the
/// launcher is hidden and outside ALL Launchpad.
public enum LauncherSuspendPolicy {
    public static func shouldReplayDeferredWorkOnHidden(isSystemSuspended: Bool) -> Bool {
        !isSystemSuspended
    }

    public static func shouldHandleScreenParametersChange(isSystemSuspended: Bool) -> Bool {
        !isSystemSuspended
    }

    public static func shouldHandleWorkspaceLifecycleEvent(isSystemSuspended: Bool) -> Bool {
        !isSystemSuspended
    }

    public static func shouldStartIconWarmup(isSystemSuspended: Bool) -> Bool {
        !isSystemSuspended
    }

    public static func shouldStorePrefetchedRunningIDs(
        isSystemSuspended: Bool,
        isTaskCancelled: Bool,
        isMatchingGeneration: Bool
    ) -> Bool {
        !isSystemSuspended && !isTaskCancelled && isMatchingGeneration
    }

    public static func shouldReplayDeferredWorkOnResume(
        isLauncherHidden: Bool,
        isGridMode: Bool,
        hasPendingSlotRefresh: Bool,
        hasDeferredActivation: Bool
    ) -> Bool {
        isLauncherHidden && !isGridMode && (hasPendingSlotRefresh || hasDeferredActivation)
    }

    public static func shouldRunDoubleTapMonitor(
        isSystemSuspended: Bool,
        triggersPaused: Bool
    ) -> Bool {
        !isSystemSuspended && !triggersPaused
    }
}

/// Pure deferral, preservation, and replay policy for frontmost-app profile
/// auto-switching across Wheel and ALL Launchpad lifecycle transitions.
///
/// While the Wheel or ALL Launchpad is visible (`canAutoSwitch == false`),
/// frontmost-app activations (such as clicking an external app or pressing
/// `⌘Tab`) must be deferred instead of dropped so they replay once the
/// launcher is fully hidden. When an external click dismisses ALL Launchpad,
/// `onDidDismissForExternalAction` preserves that deferred activation instead
/// of wiping it before the post-hidden observer replays it.
public enum LauncherAutoSwitchDeferralPolicy {
    public static func shouldDeferActivation(canAutoSwitch: Bool) -> Bool {
        !canAutoSwitch
    }

    public static func deferredBundleID(
        for bundleID: String,
        selfBundleID: String?,
        canAutoSwitch: Bool
    ) -> String? {
        guard shouldDeferActivation(canAutoSwitch: canAutoSwitch) else { return nil }
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selfID.isEmpty,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return nil
        }
        return trimmed
    }

    public static func shouldDiscardDeferredActivationOnGridExternalDismiss(
        preservingForExternalClick: Bool
    ) -> Bool {
        !preservingForExternalClick
    }

    public static func isLauncherFullyHidden(
        isPhaseHidden: Bool,
        isGridMode: Bool
    ) -> Bool {
        isPhaseHidden && !isGridMode
    }

    public static func shouldReplayDeferredActivation(
        isPhaseHidden: Bool,
        isGridMode: Bool,
        isSystemSuspended: Bool,
        hasDeferredActivation: Bool
    ) -> Bool {
        isLauncherFullyHidden(isPhaseHidden: isPhaseHidden, isGridMode: isGridMode)
            && !isSystemSuspended
            && hasDeferredActivation
    }
}

/// Pure presentation and cancellation policy for `AccessibilityGuide`
/// (PermissionFlow) across launcher transitions and system state.
///
/// `ActionArcController.commitChip` hides the Wheel before scheduling the
/// 200 ms delayed `AccessibilityGuide` presentation. Presentation is allowed
/// only when Accessibility is not already granted, no app-modal panel is
/// blocking Halo, and the system is not suspended/locked (checked both before
/// and after the 200 ms settle delay). Re-summoning the Wheel, opening a local
/// Halo window (Settings, Studio, Practice, Welcome, or a menu-bar scene), or
/// opening the Pin Picker cancels any pending or active guide so System
/// Settings / PermissionFlow does not appear over Halo.
public enum LauncherAccessibilityGuidePolicy {
    public static func shouldPresent(
        isAXTrusted: Bool,
        hasModalWindow: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isAXTrusted && !hasModalWindow && !isSystemSuspended
    }

    public static func shouldCancelOnLauncherTransition(
        isWheelSummon: Bool = false,
        isLocalWindowOpen: Bool = false,
        isPinPickerOpen: Bool = false
    ) -> Bool {
        isWheelSummon || isLocalWindowOpen || isPinPickerOpen
    }
}

/// Pure commit re-entrancy and failure-fallback focus policy for the Layer-2
/// Action Arc (`ActionArcController`).
///
/// Prevents duplicate chip/window commits once `state.phase` enters
/// `.committing` or after the arc closes, and requires Halo to remain active
/// before restoring the pre-summon fallback app on a failed chip execution so
/// a failed chip never hijacks focus from another foreground application.
public enum LauncherArcCommitPolicy {
    public static func canCommit(
        isCommitting: Bool,
        hasActiveArc: Bool
    ) -> Bool {
        !isCommitting && hasActiveArc
    }

    public static func canTriggerDigitChip(
        isCommitting: Bool,
        hasActiveArc: Bool,
        isChipAvailable: Bool
    ) -> Bool {
        !isCommitting && hasActiveArc && isChipAvailable
    }

    public static func canCommitChip(
        isCommitting: Bool,
        activeArcSessionID: UUID?,
        targetArcSessionID: UUID,
        chipIndex: Int,
        chipCount: Int,
        isChipAvailable: Bool
    ) -> Bool {
        guard !isCommitting,
              let activeArcSessionID,
              activeArcSessionID == targetArcSessionID,
              chipCount > 0,
              (0..<chipCount).contains(chipIndex),
              isChipAvailable else {
            return false
        }
        return true
    }

    /// Resolves and validates a Layer-2 Action Arc window-capsule commit
    /// against the live `ActiveArc` snapshot before `ActionArcController`
    /// transitions into `.committing` or calls `WindowSwitcher.raise`.
    ///
    /// Rejects re-entrant commits, missing/non-running/non-AX arcs, mismatched
    /// bundle IDs, negative window IDs, arcs with fewer than 2 displayed
    /// capsules, overflow windows beyond `maxDisplayedWindows`, stale/absent
    /// window IDs, and blank/whitespace window titles.
    public static func resolvedWindowCommit(
        isCommitting: Bool,
        activeArc: ActiveArc?,
        windowID: Int,
        bundleID: String,
        maxDisplayedWindows: Int = WindowSwitcher.maxDisplayedWindows
    ) -> AppWindowSummary? {
        guard !isCommitting,
              let arc = activeArc,
              arc.isAppRunning,
              arc.axGranted,
              windowID >= 0,
              maxDisplayedWindows >= 2,
              LauncherActionArcAnchorPolicy.bundleIDsMatch(arc.bundleID, bundleID) else {
            return nil
        }
        let displayed = arc.windows.prefix(maxDisplayedWindows)
        guard displayed.count >= 2,
              let target = displayed.first(where: { $0.id == windowID }),
              !target.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return target
    }

    public static func shouldRequireHaloActiveForFallbackRestore() -> Bool {
        true
    }
}

public enum LauncherArcTeardownTrigger: Equatable, Sendable, CaseIterable {
    case cancel
    case layerOneCommitFallthrough
    case wheelResummon
    case profileMenuAction
    case appTermination
    case profileSwitch
    case gridModeTransition
    case localWindowDismiss
    case externalClickDismiss
}

public enum LauncherArcTeardownAction: Equatable, Sendable {
    case cancelFetchesAndHideArc
    case hideStateOnly
}

public enum LauncherArcTeardownPolicy {
    /// Every launcher dismissal, resummon, fallthrough commit, or shutdown
    /// transition must cancel in-flight Action Arc AX metadata fetches via
    /// `ActionArcController.hideArc()` whenever the controller is live.
    public static func action(
        for trigger: LauncherArcTeardownTrigger,
        hasArcController: Bool
    ) -> LauncherArcTeardownAction {
        hasArcController ? .cancelFetchesAndHideArc : .hideStateOnly
    }
}

/// Pure stable-ID slot lookup policy for wheel actions starting from a
/// hovered/committed slot ID (`currentHoverSlot`).
///
/// Looks up the matching `HaloSlot` by its stable `slot.id` within
/// `0..<slotCount` rather than indexing `slots[id]` positionally, so sparse or
/// out-of-order slot arrays never resolve the wrong app or index out of bounds.
public enum LauncherSlotLookupPolicy {
    public static func slot(
        withID id: Int,
        in slots: [HaloSlot],
        slotCount: Int
    ) -> HaloSlot? {
        guard slotCount > 0, (0..<slotCount).contains(id) else { return nil }
        return slots.first { $0.id == id }
    }
}

/// Pure anchor and re-anchor slot resolution policy for the Layer-2 Action Arc
/// (`ActionArcController`).
///
/// When the cursor hovers a slot (`hoveredSlotID != nil`), only that exact
/// in-range slot (`0..<slotCount`) may anchor the arc — hovering an empty `+`
/// slot or an out-of-range slot returns `nil` immediately instead of falling
/// through to `summonOriginBundleID`. Falling back to the trimmed
/// `summonOriginBundleID` is strictly reserved for the center deadzone
/// (`hoveredSlotID == nil`).
public enum LauncherActionArcAnchorPolicy {
    /// Trimmed, case-insensitive bundle ID equality. Returns `false` when
    /// either value is nil, empty, or whitespace-only so blank strings never
    /// match each other.
    public static func bundleIDsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let left = lhs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !left.isEmpty,
              let right = rhs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !right.isEmpty else {
            return false
        }
        return left.caseInsensitiveCompare(right) == .orderedSame
    }

    public static func resolveAnchorSlot(
        hoveredSlotID: Int?,
        slots: [HaloSlot],
        slotCount: Int,
        summonOriginBundleID: String?
    ) -> HaloSlot? {
        guard slotCount > 0 else { return nil }
        if let hoveredID = hoveredSlotID {
            guard let slot = LauncherSlotLookupPolicy.slot(
                withID: hoveredID,
                in: slots,
                slotCount: slotCount
            ), slot.app != nil else {
                return nil
            }
            return slot
        }
        guard let trimmedOrigin = summonOriginBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedOrigin.isEmpty else {
            return nil
        }
        return slots.first {
            (0..<slotCount).contains($0.id)
                && Self.bundleIDsMatch($0.app?.bundleID, trimmedOrigin)
        }
    }

    public static func resolveReanchorSlot(
        hoveredSlotID: Int?,
        currentArcSlotIndex: Int,
        slots: [HaloSlot],
        slotCount: Int
    ) -> HaloSlot? {
        guard slotCount > 0,
              let hoveredID = hoveredSlotID,
              hoveredID != currentArcSlotIndex else {
            return nil
        }
        guard let slot = LauncherSlotLookupPolicy.slot(
            withID: hoveredID,
            in: slots,
            slotCount: slotCount
        ), slot.app != nil else {
            return nil
        }
        return slot
    }
}

/// Pure scroll-anchor resolution policy for `AppDelegate.applyFrontmostHighlight()`.
///
/// Prefers the summon-origin bundle ID captured synchronously when the Wheel
/// opens (`state.summonOriginBundleID`), falling back to the cached
/// `lastFrontmostBundleID`, and returns the matching slot's stable `slot.id`
/// within `0..<slotCount` rather than its positional index in `slots`.
public enum LauncherScrollAnchorPolicy {
    public static func resolveAnchor(
        highlightEnabled: Bool,
        summonOriginBundleID: String?,
        lastFrontmostBundleID: String?,
        slotCount: Int,
        slots: [HaloSlot]
    ) -> Int? {
        guard highlightEnabled, slotCount > 0 else { return nil }
        let trimmedOrigin = summonOriginBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedLast = lastFrontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let target = !trimmedOrigin.isEmpty ? trimmedOrigin : trimmedLast
        guard !target.isEmpty else { return nil }
        return slots.first(where: {
            (0..<slotCount).contains($0.id)
                && LauncherActionArcAnchorPolicy.bundleIDsMatch($0.app?.bundleID, target)
        })?.id
    }
}

private func isValidFiniteRect(_ rect: CGRect) -> Bool {
    !rect.isNull
        && !rect.isInfinite
        && !rect.isEmpty
        && rect.origin.x.isFinite
        && rect.origin.y.isFinite
        && rect.size.width.isFinite
        && rect.size.height.isFinite
        && rect.size.width > 0
        && rect.size.height > 0
        && rect.minX.isFinite
        && rect.minY.isFinite
        && rect.maxX.isFinite
        && rect.maxY.isFinite
}

/// Pure keyboard routing policy for the full-screen ALL Launchpad grid.
///
/// Guards modifier combinations so macOS system shortcuts — especially
/// `⌃Space` (IME switch), `⌘Space` (Spotlight / launcher), `⌥Space`, modified
/// `Return`/`Enter`, and `⌃←`/`⌃→` (Spaces) — pass straight through instead of
/// committing an app or being swallowed.
public enum GridKeyRouting {
    public enum Action: Equatable, Sendable {
        case commit
        case stepArrow
        case passThrough
        case continueHandling
    }

    public enum BackspaceAction: Equatable, Sendable {
        case clearAll
        case deleteOne
        case passThrough
    }

    public enum UnmatchedModifierOutcome: Equatable, Sendable {
        case handled
        case passThrough
    }

    public static func classify(
        keyCode: UInt16,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool,
        searchIsEmpty: Bool
    ) -> Action {
        switch keyCode {
        case 49: // Space
            if hasControl || hasCommand || hasOption {
                return .passThrough
            }
            if searchIsEmpty {
                return hasShift ? .passThrough : .commit
            }
            return .continueHandling
        case 36, 76: // Return / keypad Enter
            return (!hasCommand && !hasControl && !hasOption) ? .commit : .passThrough
        case 123, 124, 125, 126: // ← → ↓ ↑
            return (!hasCommand && !hasControl && !hasOption) ? .stepArrow : .passThrough
        default:
            return .continueHandling
        }
    }

    /// Routing policy for Backspace (`keyCode == 51`) in ALL Launchpad.
    /// Pure `⌘⌫` clears the search query, bare or `⇧⌫` deletes one character,
    /// and all other modified Backspace chords (`⌃⌫`, `⌥⌫`, `⌘⇧⌫`, `⌘⌥⌫`, …)
    /// pass through to macOS instead of mutating the search query.
    public static func backspaceAction(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> BackspaceAction {
        if hasCommand && !hasControl && !hasOption && !hasShift {
            return .clearAll
        }
        if !hasCommand && !hasControl && !hasOption {
            return .deleteOne
        }
        return .passThrough
    }

    /// Guards discrete ALL command shortcuts (`⌘L`, `⌘P`, `⌘R`, `⌘Q`) against
    /// OS key-repeat floods when held down. Returning `false` lets the caller
    /// swallow the repeat without re-running the action, while keeping zoom
    /// (`⌘+`/`⌘-`) and arrow navigation repeatable.
    public static func allowsDiscreteCommandShortcut(isRepeat: Bool) -> Bool {
        !isRepeat
    }

    /// Guards ALL zoom shortcuts (`⌘+`/`⌘=`, `⌘-`, `⌘0`) against key-repeat
    /// spam where appropriate: `.zoomIn` and `.zoomOut` remain repeatable while
    /// held, whereas discrete `.reset` (`⌘0`) fires once per physical press.
    public static func allowsZoomShortcut(
        action: KeyboardLayoutResolver.GridZoomAction,
        isRepeat: Bool
    ) -> Bool {
        switch action {
        case .zoomIn, .zoomOut:
            return true
        case .reset:
            return allowsDiscreteCommandShortcut(isRepeat: isRepeat)
        }
    }

    /// Normalizes the bundle ID used to keep the current selection centered on
    /// `⌘0` reset zoom, returning `nil` for empty or whitespace-only values.
    public static func resetZoomCenterBundleID(
        selectedBundleID: String?
    ) -> String? {
        guard let trimmed = selectedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Guards discrete ALL commit keys (`Return`, keypad `Enter`, and empty-search
    /// `Space`) against OS key-repeat floods when held down. Returning `false`
    /// lets the caller swallow the repeat without re-running the commit.
    public static func allowsDiscreteCommit(isRepeat: Bool) -> Bool {
        !isRepeat
    }

    /// Whether committing with an empty selection (`selectedBundleID == nil`)
    /// should dismiss ALL Launchpad. Keeps ALL open while an active search
    /// query, Running-Only filter, or initial catalog load explains the empty
    /// selection.
    public static func shouldDismissOnEmptyCommit(
        hasActiveSearch: Bool,
        runningOnlyFilter: Bool,
        isLoading: Bool
    ) -> Bool {
        !(hasActiveSearch || runningOnlyFilter || isLoading)
    }

    /// Returns `true` only when no raw Command, Control, or Option modifier is
    /// physically held on the key event.
    ///
    /// Even when a hold-to-summon trigger modifier (such as Left `⌥`) is
    /// stripped for navigation and command shortcuts in ALL Launchpad, macOS
    /// still composes Option dead-key / symbol glyphs (e.g. `⌥q` → `œ`,
    /// `⌥s` → `ß`) into `NSEvent.characters`. Gating search text input on raw
    /// modifiers guarantees held summon keys never pollute the search query.
    public static func allowsSearchTextInput(
        rawHasCommand: Bool,
        rawHasControl: Bool,
        rawHasOption: Bool
    ) -> Bool {
        !rawHasCommand && !rawHasControl && !rawHasOption
    }

    /// Routing policy for unmatched modifier chords in ALL Launchpad after
    /// dedicated ALL shortcuts (`⌘P`, `⌘L`, `⌘R`, `⌘Q`, `⌘+`/`⌘-`/`⌘0`) have
    /// already been evaluated. Pure single-`⌘` stays `.handled` so background
    /// Halo windows (e.g. Settings) do not receive stray `⌘W`/`⌘,`, while
    /// system chords (`⌘⇧3/4/5`, `⌘⌃Q`, `⌘⌥Esc`, `⌃1–9`, `⌥` chords) pass through.
    public static func unmatchedModifierOutcome(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> UnmatchedModifierOutcome {
        if hasControl || hasOption || (hasCommand && hasShift) {
            return .passThrough
        }
        return .handled
    }

    public enum UnmatchedInputOutcome: Equatable, Sendable {
        case appendSearchText
        case handled
        case passThrough
    }

    /// Combined fallback routing for ALL Launchpad keystrokes that did not
    /// match navigation, commit, Backspace, or dedicated ALL shortcuts.
    ///
    /// - Search text input is gated on raw modifier flags (`allowsSearchTextInput`)
    ///   so held summon modifiers (e.g. Left `⌥`) never inject macOS Option
    ///   dead-key / symbol glyphs (`œ`, `ß`) into the search query.
    /// - All remaining non-search keystrokes are evaluated against `effective`
    ///   (post-summon-stripping) modifiers via `unmatchedModifierOutcome`, so
    ///   held summon keys + letters or held Left `⌥` + `⌘W`/`⌘,` stay `.handled`
    ///   while effective system chords (`⌘⇧4`, `⌃1`, `⌥⌘Esc`, …) pass through.
    public static func unmatchedInputOutcome(
        rawHasCommand: Bool,
        rawHasControl: Bool,
        rawHasOption: Bool,
        effective: WheelKeyRouting.EffectiveModifiers
    ) -> UnmatchedInputOutcome {
        if allowsSearchTextInput(
            rawHasCommand: rawHasCommand,
            rawHasControl: rawHasControl,
            rawHasOption: rawHasOption
        ) {
            return .appendSearchText
        }
        switch unmatchedModifierOutcome(
            hasCommand: effective.hasCommand,
            hasControl: effective.hasControl,
            hasOption: effective.hasOption,
            hasShift: effective.hasShift
        ) {
        case .handled:
            return .handled
        case .passThrough:
            return .passThrough
        }
    }
}

/// Pure scroll-wheel and trackpad gesture routing policy for the full-screen
/// ALL Launchpad grid.
///
/// - Precise / phased scroll events (trackpads and smooth-scroll mice) pan 1:1
///   in 2D; holding `⇧` maps vertical scrolling to horizontal panning while
///   preserving events whose axis macOS or the mouse driver already swapped
///   into `deltaX`.
/// - Classic discrete mouse wheels zoom continuously anchored at the pointer
///   on vertical ticks, and pan horizontally on horizontal tilt or whenever
///   `⇧` is held.
public enum GridScrollRouting {
    public enum Action: Equatable, Sendable {
        case pan(delta: CGSize, usesDiscreteEndPhase: Bool)
        case zoom(factor: CGFloat)
        case ignore
    }

    /// Strips `⇧` when it is currently held solely as part of an active
    /// hold-to-summon trigger chord (e.g. `⇧⌘Space` or `⇧⌥Space`), so
    /// vertical trackpad pan and discrete wheel zoom stay natural while
    /// holding the summon chord. An independently pressed `⇧` (when
    /// `heldSummonModifiers` does not contain `.shift`) remains active for
    /// horizontal panning.
    public static func effectiveHasShift(
        rawHasShift: Bool,
        heldSummonModifiers: HotkeyModifiers
    ) -> Bool {
        rawHasShift && !heldSummonModifiers.contains(.shift)
    }

    public static func resolve(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        hasPhase: Bool,
        hasMomentumPhase: Bool,
        hasShift: Bool,
        heldSummonModifiers: HotkeyModifiers = []
    ) -> Action {
        guard deltaX.isFinite, deltaY.isFinite else { return .ignore }
        let effectiveShift = effectiveHasShift(
            rawHasShift: hasShift,
            heldSummonModifiers: heldSummonModifiers
        )
        let isTrackpadGesture = hasPreciseScrollingDeltas || hasPhase || hasMomentumPhase

        if isTrackpadGesture {
            let scale: CGFloat = hasPreciseScrollingDeltas ? 1 : 12
            if effectiveShift {
                let horizontal = abs(deltaX) > abs(deltaY) ? deltaX : deltaY
                return .pan(
                    delta: CGSize(width: horizontal * scale, height: 0),
                    usesDiscreteEndPhase: false
                )
            }
            return .pan(
                delta: CGSize(width: deltaX * scale, height: deltaY * scale),
                usesDiscreteEndPhase: false
            )
        }

        if effectiveShift {
            let horizontal = abs(deltaX) > abs(deltaY) ? deltaX : deltaY
            guard horizontal != 0 else { return .ignore }
            return .pan(
                delta: CGSize(width: horizontal * 28, height: 0),
                usesDiscreteEndPhase: true
            )
        }

        if abs(deltaY) >= abs(deltaX), deltaY != 0 {
            let clamped = min(max(deltaY, -5), 5)
            return .zoom(factor: exp(clamped * 0.11))
        }
        if deltaX != 0 {
            return .pan(
                delta: CGSize(width: deltaX * 28, height: 0),
                usesDiscreteEndPhase: true
            )
        }
        return .ignore
    }
}

/// Pure keyboard routing guards for the Layer-1 Wheel and Action Arc.
///
/// Prevents modified `Esc` / `Tab` / `Space` / `Return` / arrow / digit
/// shortcuts (`⌘⌥Esc` Force Quit, `⌃Tab`, `⌥Tab`, `⌘Tab`, `⌃Space` IME,
/// `⌘Space`, `⌥Space`, `⌃←`/`⌃→` Spaces, `⌥←`/`⌥→`, `⌃1–9` Desktops, `⌥1–9`,
/// `⌘⇧3`/`⌘⇧4`/`⌘⇧5` Screenshots) from being hijacked while keeping bare /
/// `⇧`-held `Esc` dismissal, bare / `⇧`-held `Tab` profile cycling, bare commit
/// keys, bare or `⌘`-held arrow navigation, and bare / `⌘`-held / `⇧`-held
/// digit keys working.
public enum WheelKeyRouting {
    public struct EffectiveModifiers: Equatable, Sendable {
        public let hasCommand: Bool
        public let hasControl: Bool
        public let hasOption: Bool
        public let hasShift: Bool

        public init(
            hasCommand: Bool,
            hasControl: Bool,
            hasOption: Bool,
            hasShift: Bool
        ) {
            self.hasCommand = hasCommand
            self.hasControl = hasControl
            self.hasOption = hasOption
            self.hasShift = hasShift
        }
    }

    /// Maps a `DoubleTapTrigger` to its corresponding modifier flag (empty for
    /// `.middleMouse`).
    public static func doubleTapTriggerModifiers(_ trigger: DoubleTapTrigger) -> HotkeyModifiers {
        switch trigger {
        case .leftOption, .rightOption:
            return [.option]
        case .command:
            return [.command]
        case .control:
            return [.control]
        case .middleMouse:
            return []
        }
    }

    /// Narrows `sessionModifiers` to only the summon modifier keys that are
    /// still physically held. Once the user lifts a summon modifier (for
    /// example releasing `⌥⌘` after entering ALL to browse free-hand), that
    /// modifier stops being stripped and normal system chords pass through;
    /// while `⌥⌘` remains held after releasing `Space` in ALL, `⌥⌘` stays
    /// stripped so `Tab` continues cycling out of ALL cleanly.
    public static func remainingSessionSummonModifiers(
        sessionModifiers: HotkeyModifiers,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> HotkeyModifiers {
        var remaining: HotkeyModifiers = []
        if sessionModifiers.contains(.command), hasCommand { remaining.insert(.command) }
        if sessionModifiers.contains(.control), hasControl { remaining.insert(.control) }
        if sessionModifiers.contains(.option), hasOption { remaining.insert(.option) }
        if sessionModifiers.contains(.shift), hasShift { remaining.insert(.shift) }
        return remaining
    }

    /// Returns the modifier key(s) currently held solely because the user is
    /// holding Halo's active hold-to-summon trigger (either the primary Carbon
    /// hotkey chord, a keyboard double-tap-and-hold trigger, or residual
    /// summon modifiers still physically held after entering ALL).
    public static func heldSummonModifiers(
        isHotkeyHeld: Bool,
        hotkeyModifiers: HotkeyModifiers,
        isDoubleTapHeld: Bool,
        doubleTapTrigger: DoubleTapTrigger,
        sessionSummonModifiers: HotkeyModifiers = []
    ) -> HotkeyModifiers {
        var held = sessionSummonModifiers
        if isHotkeyHeld {
            held.formUnion(hotkeyModifiers)
        }
        if isDoubleTapHeld {
            held.formUnion(doubleTapTriggerModifiers(doubleTapTrigger))
        }
        return held
    }

    /// Returns the summon modifier key(s) that are both part of the active
    /// hold-to-summon / residual session set AND still physically held right
    /// now. Intersecting with the live modifier flags ensures a released
    /// trigger key (for example lifting `⌘` during `DoubleTapMonitor`'s
    /// 0–40 ms poll lag after entering ALL) is never stripped from subsequent
    /// shortcuts.
    public static func activeHeldSummonModifiers(
        isHotkeyHeld: Bool,
        hotkeyModifiers: HotkeyModifiers,
        isDoubleTapHeld: Bool,
        doubleTapTrigger: DoubleTapTrigger,
        residualSessionModifiers: HotkeyModifiers,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> HotkeyModifiers {
        let candidate = heldSummonModifiers(
            isHotkeyHeld: isHotkeyHeld,
            hotkeyModifiers: hotkeyModifiers,
            isDoubleTapHeld: isDoubleTapHeld,
            doubleTapTrigger: doubleTapTrigger,
            sessionSummonModifiers: residualSessionModifiers
        )
        return remainingSessionSummonModifiers(
            sessionModifiers: candidate,
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption,
            hasShift: hasShift
        )
    }

    /// Returns the summon modifier mask stripped specifically for `Tab`/`⇧Tab`
    /// profile cycling.
    ///
    /// Non-Shift summon modifiers from `sessionSummonModifiers` remain
    /// strippable across the entire summon session so releasing and re-pressing
    /// a trigger modifier (such as `⌥`, `⌘`, `⌃`, or `⌥⌘`) inside ALL Launchpad
    /// keeps cycling cleanly. `.shift` is stripped only when it is actively held
    /// from the summon chord (`activeHeldModifiers`), so free-hand `⇧Tab` still
    /// cycles backward (`-1`) even when the summon hotkey includes `⇧` (e.g.
    /// `⇧⌘Space`).
    public static func tabSummonModifiers(
        activeHeldModifiers: HotkeyModifiers,
        sessionSummonModifiers: HotkeyModifiers
    ) -> HotkeyModifiers {
        activeHeldModifiers.union(sessionSummonModifiers.subtracting(.shift))
    }

    /// Removes the active hold-to-summon trigger's modifier flags from a key
    /// event so hold-to-summon users can press `Tab`/`⇧Tab`, `Esc`, arrows,
    /// digits, or `Return` while still holding their summon key (`⌥`, `⌥⌘`,
    /// `⌃`, `⌘`), while non-summon system chords remain untouched.
    public static func strippingHeldSummonModifiers(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool,
        heldSummonModifiers: HotkeyModifiers
    ) -> EffectiveModifiers {
        EffectiveModifiers(
            hasCommand: hasCommand && !heldSummonModifiers.contains(.command),
            hasControl: hasControl && !heldSummonModifiers.contains(.control),
            hasOption: hasOption && !heldSummonModifiers.contains(.option),
            hasShift: hasShift && !heldSummonModifiers.contains(.shift)
        )
    }

    public enum DiscreteKeyAction: Equatable, Sendable {
        /// Execute the Halo-owned discrete key action.
        case perform
        /// Swallow a key-repeat of a Halo-owned discrete key without re-running it.
        case swallow
        /// Let the event pass through untouched (system modifier chords or unowned keys).
        case passThrough
    }

    public static func allowsEscapeKey(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool
    ) -> Bool {
        !hasCommand && !hasControl && !hasOption
    }

    public static func escapeKeyAction(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        isRepeat: Bool = false
    ) -> DiscreteKeyAction {
        guard allowsEscapeKey(
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption
        ) else {
            return .passThrough
        }
        return isRepeat ? .swallow : .perform
    }

    public static func allowsProfileCycleTab(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool
    ) -> Bool {
        !hasCommand && !hasControl && !hasOption
    }

    public static func profileCycleTabAction(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        isRepeat: Bool = false
    ) -> DiscreteKeyAction {
        guard allowsProfileCycleTab(
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption
        ) else {
            return .passThrough
        }
        return isRepeat ? .swallow : .perform
    }

    public static func allowsCommitKey(
        keyCode: UInt16,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool
    ) -> Bool {
        switch keyCode {
        case 36, 49, 76:
            return !hasCommand && !hasControl && !hasOption
        default:
            return false
        }
    }

    public static func commitKeyAction(
        keyCode: UInt16,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        isRepeat: Bool = false
    ) -> DiscreteKeyAction {
        guard allowsCommitKey(
            keyCode: keyCode,
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption
        ) else {
            return .passThrough
        }
        return isRepeat ? .swallow : .perform
    }

    /// Returns `true` when `⌘` is the only active modifier in `modifiers`
    /// (after stripping any held hold-to-summon trigger modifiers).
    ///
    /// Allows Wheel `⌘P` pin toggling while holding a non-`⌘` summon key such
    /// as double-tap-and-hold Left `⌥`, while preventing accidental pin toggles
    /// when `⌘` itself is only held as part of the summon chord (e.g. `⌥⌘Space`).
    public static func isPlainCommand(_ modifiers: EffectiveModifiers) -> Bool {
        modifiers.hasCommand && !modifiers.hasShift && !modifiers.hasOption && !modifiers.hasControl
    }

    /// Returns the `characters` string to pass into `KeyboardLayoutResolver`
    /// when evaluating a `⌘` shortcut after hold-to-summon modifier stripping.
    ///
    /// Free-hand shortcuts preserve `NSEvent.characters` untouched so layouts
    /// like `Dvorak - QWERTY ⌘` honor their Command layer. When a held `⌥` or
    /// `⌃` summon modifier was stripped, macOS has already contaminated
    /// `NSEvent.characters` with Control ASCII (`"\u{10}"`) or Option-composed
    /// symbols (`"æ"`, `"@"`, `"}"`, `"±"`, `"–"`), so returning `nil` lets
    /// `KeyboardLayoutResolver` resolve directly from
    /// `charactersIgnoringModifiers` (falling back to ANSI keyCodes only for
    /// non-Latin/empty IMEs).
    public static func commandShortcutCharacters(
        characters: String?,
        rawHasOption: Bool,
        rawHasControl: Bool,
        effective: EffectiveModifiers
    ) -> String? {
        let strippedOptionOrControl = (rawHasOption && !effective.hasOption)
            || (rawHasControl && !effective.hasControl)
        return strippedOptionOrControl ? nil : characters
    }

    /// Guards the Wheel `⌘P` pin toggle against OS key-repeat floods when held
    /// down. Returning `false` lets the caller swallow the repeat without
    /// toggling pin state repeatedly.
    public static func allowsPinToggleShortcut(isRepeat: Bool) -> Bool {
        !isRepeat
    }

    public static func allowsArrowKey(
        hasControl: Bool,
        hasOption: Bool
    ) -> Bool {
        !hasControl && !hasOption
    }

    public enum DigitKeyAction: Equatable, Sendable {
        /// Select and commit an Action Arc chip at the given index (`0..<6`).
        case triggerArcChip(Int)
        /// Commit the Wheel slot at the given index (`0..<wheelSlotCount`).
        case commitSlot(Int)
        /// Swallow the digit key without triggering an action (e.g. out-of-range
        /// chip index or keys `7–=` while the Action Arc is open).
        case swallow
        /// Let the event pass through untouched (system chords such as
        /// `⌃1–9`, `⌥1–9`, `⌘⇧3/4/5`, or unrouted digits on the Wheel).
        case passThrough
    }

    public static func allowsDigitKey(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> Bool {
        !hasControl && !hasOption && !(hasCommand && hasShift)
    }

    /// Unified digit-key (`1–9 0 - =`, indices `0..<12`) routing policy for
    /// the Wheel and Action Arc.
    ///
    /// System modifier chords (`⌃1–9`, `⌥1–9`, `⌘⇧3/4/5`) always pass through
    /// even on key-repeat. While the Action Arc is open (`activeArcChipCount != nil`),
    /// indices in `0..<min(chipCount, 6)` trigger that chip on initial press
    /// (swallowing key-repeats) and all remaining digit keys are swallowed
    /// regardless of `numberKeyCommit`. When the Action Arc is closed,
    /// `numberKeyCommit` commits in-range Wheel slots on initial press
    /// (swallowing key-repeats) and leaves other digits untouched even on repeat.
    public static func digitKeyAction(
        digitSlotIndex: Int,
        activeArcChipCount: Int?,
        wheelSlotCount: Int,
        numberKeyCommit: Bool,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool,
        isRepeat: Bool = false
    ) -> DigitKeyAction {
        guard allowsDigitKey(
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption,
            hasShift: hasShift
        ) else {
            return .passThrough
        }

        if let chipCount = activeArcChipCount {
            if !isRepeat, digitSlotIndex >= 0, digitSlotIndex < min(chipCount, 6) {
                return .triggerArcChip(digitSlotIndex)
            }
            return .swallow
        }

        if numberKeyCommit, digitSlotIndex >= 0, digitSlotIndex < wheelSlotCount {
            return isRepeat ? .swallow : .commitSlot(digitSlotIndex)
        }
        return .passThrough
    }
}

/// Pure dismissal and callback-validity policy for native Wheel profile-pill
/// and ALL Launchpad right-click `NSMenu` sessions.
///
/// Dismissing or suspending the launcher while an `NSMenu.popUp(...)` modal
/// tracking loop is running must explicitly cancel menu tracking so the menu
/// cannot remain floating as an orphan above another app or lock screen.
/// Menu-item callbacks are additionally guarded against stale launcher state
/// so a cancelled or late-delivered action cannot mutate preferences or launch
/// apps after the Wheel or ALL overlay has already been torn down.
public enum LauncherContextMenuPolicy {
    public static func shouldCancelTrackingOnLauncherDismiss(isMenuOpen: Bool) -> Bool {
        isMenuOpen
    }

    public static func shouldExecuteWheelMenuAction(
        isWheelVisible: Bool,
        isGridMode: Bool
    ) -> Bool {
        isWheelVisible && !isGridMode
    }

    public static func shouldExecuteGridMenuAction(isGridMode: Bool) -> Bool {
        isGridMode
    }
}

/// Pure failure-feedback dwell, race-guard, and focus-restoration policy for
/// cold-launch commits that fail after the `.launching` dwell
/// (`AppDelegate.shakeAndDismiss(forSlot:generation:)`).
///
/// Under Reduce Motion, the Wheel stays completely stationary (zero shake) for
/// a brief dwell so the red `.failed` diamond and `"Failed to open"` floating
/// chip remain legible before dismissing. Both Reduce Motion and standard
/// shake paths share the same post-dwell guard and focus-restoration predicate.
public enum LauncherFailedCommitPolicy {
    public static let reduceMotionDwellMilliseconds: Int = 360

    public static func shouldDismissAfterDwell(
        isTaskCancelled: Bool,
        generationMatches: Bool,
        phaseMatchesSlot: Bool,
        isGridMode: Bool
    ) -> Bool {
        !isTaskCancelled && generationMatches && phaseMatchesSlot && !isGridMode
    }

    public static func shouldRestorePreviousFront(
        isHaloActive: Bool,
        hasDeferredActivation: Bool,
        hasVisibleSecondaryWindow: Bool
    ) -> Bool {
        isHaloActive && !hasDeferredActivation && !hasVisibleSecondaryWindow
    }
}
