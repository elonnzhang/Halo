import AppKit
import SwiftUI
import Combine
import HaloCore
import HaloUI

/// Observable hotkey registration state shared between `AppDelegate` and
/// `ControlsSettings` so registration failures surface immediately inline.
@MainActor
final class HotkeyRegistrationStatus: ObservableObject {
    static let shared = HotkeyRegistrationStatus()

    @Published var failed = false

    private init() {}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = AppPreferences.shared
    private let state = HaloState()
    private var window: HaloWindow!
    /// Full-screen panel that replaces the wheel while the built-in
    /// "ALL" virtual profile is active. Lives alongside `window`; only
    /// one of the two is visible at a time. Wired up in
    /// `applicationDidFinishLaunching`, summoned/dismissed via
    /// `GridModeController` (`enterGridMode` / `leaveGridMode`).
    private var gridWindow: HaloGridWindow!
    private var menuBar: MenuBarController!
    private var mainMenuCoordinator: HaloMainMenuCoordinator?
    private var hotkey: HaloHotkey!
    private var onboarding = OnboardingOverlay()
    private var lastOnboardingAnchorSnapshot: OnboardingAnchorSnapshot?
    private var welcome = WelcomeWindowController()
    private var settingsWindowController: SettingsWindowController?
    private let studioStorage = StudioStorage()
    private var studioWindow: StudioWindowController?
    private var artworkProfileID: UUID?
    private var artworkLoad: Task<Void, Never>?
    private var artworkCache = ProfileArtworkCache()
    private var knownProfileIDs: Set<UUID> = []

    var activeArtwork: StudioArtwork { state.artwork }

    /// Return already-decoded `StudioArtwork` for `profileID` from the shared
    /// in-memory cache (or live `state.artwork` when loaded for that profile),
    /// avoiding redundant disk reads across secondary windows such as Practice Arena.
    func cachedArtwork(for profileID: UUID) -> StudioArtwork? {
        if let cached = artworkCache.artwork(for: profileID) {
            return cached
        }
        if artworkProfileID == profileID,
           artworkLoad == nil,
           !state.artwork.visuallyEquals(StudioArtwork()) {
            return state.artwork
        }
        return nil
    }

    private var lastFrontmostBundleID: String?
    private var autoSwitcher = ProfileAutoSwitcher()

    private let usageStore = UsageStore()
    /// Live in-memory usage store, so Diagnostics can read it instead of
    /// re-decoding `UserDefaults` on the main actor.
    var sharedUsageStore: UsageStore { usageStore }
    private let resolver = IdentityConflictResolver()
    private let extractor = DominantColorExtractor()
    private let switcher = Switcher.live()
    private let arcExecutor = ArcExecutor.live()
    private let accessibilityGuide = AccessibilityGuide()

    /// Built-in ALL grid: entry / exit, commit, and grid-mode input.
    private var grid: GridModeController!
    /// Action Arc (layer 2): chip snapshot, ⇧ / right-click toggle, commit.
    private var arc: ActionArcController!
    /// The five NSEvent monitors and their per-summon transient state.
    private var input: InputMonitorCoordinator!

    static let runningDockAppsDidChangeNotification = Notification.Name("halo.runningDockAppsDidChange")
    static let usageHistoryDidResetNotification = Notification.Name("halo.usageHistoryDidReset")
    static let studioArtworkDidChangeNotification = Notification.Name("halo.studioArtworkDidChange")
    static let studioArtworkProfileIDUserInfoKey = "profileID"

    private var prefsObserver: AnyCancellable?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var displaySwitchTask: Task<Void, Never>?
    /// Set when a display change arrives while the wheel or ALL is visible;
    /// `phaseObserver` replays the check once the launcher is hidden again.
    private var pendingDisplayTopologyCheck = false
    /// Set when an app activates while a cold-launch `.committing` dwell or
    /// visible Wheel / ALL overlay defers profile auto-switching; replayed
    /// once the launcher is fully hidden.
    private var pendingPostCommitActivationBundleID: String?
    /// Scoped to `dismissActiveLauncherForExternalClick()` while dismissing
    /// ALL Launchpad so `grid.onDidDismissForExternalAction` preserves any
    /// deferred external activation for post-hidden replay.
    private var preserveDeferredActivationOnGridDismiss = false
    /// Set when slot refresh work arrives during a cold-launch `.committing`
    /// dwell, while the Wheel is visible during an external activation, while
    /// ALL Launchpad is open, or during system suspend/lock; replayed once the
    /// launcher hides (or on wake/unlock / wheel return / re-summon).
    private var pendingSlotRefresh = false
    /// Set when a workspace launch/terminate event is deferred during system
    /// suspend/lock so secondary windows receive a single coalesced refresh on wake.
    private var pendingRunningAppsChangeNotification = false
    private var phaseObserver: AnyCancellable?
    private var isLaunchingScene = false
    /// Set while a profile pill context menu is opened so releasing a held
    /// summon chord / double-tap during or immediately after the menu does
    /// not commit or cancel the wheel behind the user's back.
    private var suppressNextHoldRelease = false
    private weak var activeProfileContextMenu: NSMenu?
    private var nameCache: [String: String] = [:]
    /// `nil` entries record icons with no chromatic pixels, so the observer
    /// does not re-extract them on every app activation.
    private var identityColorCache: [String: IdentityColor?] = [:]
    private var summonRunningIDs: Set<String>?
    private var summonGeneration = 0
    private var runningIDsPrefetchTask: Task<Void, Never>?
    private var lastSummonUptime: TimeInterval?
    private var launchCommitGeneration: UInt = 0
    private var launchCommitSlot: Int?
    private var launchCommitTask: Task<Void, Never>?
    private var runningCommitGeneration: UInt = 0
    private var runningCommitTask: Task<Void, Never>?
    private var sceneLaunchGeneration: UInt = 0
    private var sceneLaunchFallbackGeneration: UInt = 0
    private var sceneLaunchTask: Task<Void, Never>?
    private var slotIconWarmupTask: Task<Void, Never>?
    private var slotWarmupGeneration: UInt64 = 0
    private var inFlightIconWarmupTasks: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    private var allWarmupTask: Task<Void, Never>?
    private var systemSuspendState = SystemSuspendState()
    private var isSystemSuspended: Bool { systemSuspendState.isSuspended }
    private var pendingShakeOrigin: NSPoint?
    private var doubleTapMonitor: DoubleTapMonitor?
    /// Trigger modifiers that opened the current summon session; retained until
    /// the launcher dismisses so Tab cycling across Wheel ↔ ALL keeps working
    /// even if the user briefly lifts and re-presses their trigger modifier in ALL.
    private var sessionSummonModifiers: HotkeyModifiers = []
    /// Subset of `sessionSummonModifiers` still continuously held for non-Tab
    /// keys (Esc / arrows / digits / Return) so unrelated system chords pass
    /// through once the user lifts their trigger modifier in ALL.
    private var residualHeldSummonModifiers: HotkeyModifiers = []

    private enum SummonTriggerSource {
        case hotkey
        case doubleTap
    }

    private struct ProfileEnvelopeFingerprint: Equatable {
        let slotCount: Int
        let slotSource: ProfileSlotSource
        let runningPinnedBundleIDs: [String?]

        init(profile: BindingProfile) {
            self.slotCount = profile.slotCount
            self.slotSource = profile.slotSource
            self.runningPinnedBundleIDs = profile.slotSource == .runningDockApps
                ? profile.pinnedBundleIDs
                : []
        }
    }

    private struct SlotsPrefsFingerprint: Equatable {
        let activeProfileID: UUID
        let slotCount: Int
        let slotSource: ProfileSlotSource
        let frequencyProfile: FrequencyProfile
        let pinnedBundleIDs: [String?]
        let spatialMemoryMode: Bool
        let identityOverrides: [String: IdentityColor]
        let profileEnvelopes: [ProfileEnvelopeFingerprint]

        @MainActor
        init(prefs: AppPreferences) {
            let active = prefs.activeProfile
            self.activeProfileID = prefs.activeProfileID
            self.slotCount = active.slotCount
            self.slotSource = active.slotSource
            self.frequencyProfile = active.frequencyProfile
            self.pinnedBundleIDs = active.pinnedBundleIDs
            self.spatialMemoryMode = active.spatialMemoryMode
            self.identityOverrides = active.identityOverrides
            self.profileEnvelopes = prefs.profiles.map(ProfileEnvelopeFingerprint.init)
        }
    }

    /// Snapshots of prefs the hot-path needs without going through
    /// `AppPreferences` (which decodes JSON or hits UserDefaults). Rebuilt
    /// by `applyPreferences()` and read inside event-tap closures.
    private var whitelistSet: Set<String> = []
    private var lastRegisteredHotkeyKeyCode: UInt32?
    private var lastRegisteredHotkeyMods: HotkeyModifiers?
    private var lastAppliedAppearanceMode: AppearanceMode?
    private var lastAppliedHighContrast: Bool?
    private var lastSlotsPrefsFingerprint: SlotsPrefsFingerprint?
    private var pausedForOnboarding = false
    private var pausedForHotkeyCapture = false
    private var triggersPaused: Bool { pausedForOnboarding || pausedForHotkeyCapture }
    private var isCapturingHotkey: Bool {
        pausedForHotkeyCapture || (NSApp?.keyWindow?.firstResponder is KeyCaptureView)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        PerfSignpost.measure("applicationDidFinishLaunching") {
            applicationDidFinishLaunchingBody()
        }
    }

    private func applicationDidFinishLaunchingBody() {
        HaloLog.lifecycle.info("Halo \(Halo.version) launching")
        // Prune usage timestamps older than the 7-day retention window once at
        // launch. This warms `UsageStore`'s in-memory cache (reused right below
        // by `applyPreferences` → `refreshSlots`) and writes asynchronously on
        // `UsageStore`'s utility save queue.
        usageStore.compact()
        installActivationObserver()
        installDisplayObserver()

        state.slotCount = prefs.slotCount
        state.onCommit = { [weak self] in self?.commitSelection() }
        // Tap handler for the wheel's top-strip profile pills. Routes
        // through the same path Tab / ⇧Tab uses so transient state
        // (scroll anchor, arc) gets reset.
        state.onSwitchProfile = { [weak self] id in
            guard let self, self.state.phase != .hidden || self.state.isGridMode else { return }
            // Built-in ALL profile: enter grid mode (no real prefs
            // mutation — `switchToProfile` would refuse the id since
            // it's not in `_profiles`). Cycle path goes through
            // `cycleProfileWhileSummoned` which handles the same case.
            if id == GridProfile.id {
                guard !self.state.isGridMode else { return }
                self.cancelPendingLaunchCommit()
                self.state.scrollAnchor = nil
                self.hideActiveArc(for: .gridModeTransition)
                self.state.phase = .idle
                self.enterGridMode()
                SoundEffectPlayer.shared.play(.slide)
                return
            }
            // Currently in grid mode and the user clicked a real
            // profile pill — leave grid mode and switch.
            if self.state.isGridMode {
                self.cancelPendingLaunchCommit()
                self.state.scrollAnchor = nil
                self.hideActiveArc(for: .gridModeTransition)
                self.state.phase = .idle
                self.leaveGridMode(switchingTo: id)
                if let name = self.prefs.profiles.first(where: { $0.id == id })?.name {
                    self.state.announceProfileSwitch(name)
                }
                SoundEffectPlayer.shared.play(.slide)
                return
            }
            guard id != self.prefs.activeProfileID,
                  self.prefs.profiles.contains(where: { $0.id == id }) else { return }
            let previousProfileID = self.prefs.activeProfileID
            self.autoSwitcher.noteManualSwitch(whileFrontmost: self.currentNonHaloFrontmostBundleID())
            self.prefs.switchToProfile(id)
            self.syncWheelAfterProfileSwitch(to: self.prefs.activeProfileID, from: previousProfileID)
            if let name = self.prefs.profiles.first(where: { $0.id == self.prefs.activeProfileID })?.name {
                self.state.announceProfileSwitch(name)
            }
            SoundEffectPlayer.shared.play(.slide)
        }
        state.onProfileContextMenu = { [weak self] id, screenPoint in
            self?.presentProfileContextMenu(for: id, at: screenPoint)
        }
        state.isControlSummonModifierHeld = { [weak self] in
            guard let self else { return false }
            let flags = NSEvent.modifierFlags
            return self.resolvedHeldSummonModifiers(
                hasCommand: flags.contains(.command),
                hasControl: flags.contains(.control),
                hasOption: flags.contains(.option),
                hasShift: flags.contains(.shift)
            ).contains(.control)
        }
        window = HaloWindow(state: state)
        gridWindow = HaloGridWindow(state: state)
        grid = GridModeController(
            state: state,
            prefs: prefs,
            wheel: window,
            gridWindow: gridWindow,
            switcher: switcher
        )
        grid.onDidDismissForExternalAction = { [weak self] in
            guard let self else { return }
            self.cancelPendingLaunchCommit(
                discardDeferredActivation: LauncherAutoSwitchDeferralPolicy
                    .shouldDiscardDeferredActivationOnGridExternalDismiss(
                        preservingForExternalClick: self.preserveDeferredActivationOnGridDismiss
                    )
            )
            self.cancelPendingRunningCommit()
            self.cancelPendingRunningIDsPrefetch()
            self.arc?.cancelPendingWindowRaise()
            self.hotkey?.resetHoldState()
            self.doubleTapMonitor?.resetState()
            self.sessionSummonModifiers = []
            self.residualHeldSummonModifiers = []
            self.dismissOnboardingOverlay()
            self.input.resetScrollAccumulator()
            self.state.scrollAnchor = nil
            self.refreshSlots()
        }
        arc = ActionArcController(
            state: state,
            prefs: prefs,
            wheel: window,
            arcExecutor: arcExecutor,
            accessibilityGuide: accessibilityGuide,
            openActionEditor: { [weak self] bundleID in
                self?.openActionEditor(forBundleID: bundleID) ?? false
            },
            canOpenSecondaryWindow: { [weak self] in
                guard let self else { return false }
                return LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: NSApp?.modalWindow != nil,
                    isCapturingHotkey: self.isCapturingHotkey
                )
            },
            isSystemSuspended: { [weak self] in
                self?.isSystemSuspended ?? false
            },
            onBeforeWindowCommit: { [weak self] in
                self?.cancelPendingLaunchCommit()
                self?.cancelPendingRunningCommit()
                self?.cancelPendingRunningIDsPrefetch()
                self?.grid?.cancelPendingCommit()
                self?.hotkey?.resetHoldState()
                self?.doubleTapMonitor?.resetState()
                self?.sessionSummonModifiers = []
                self?.residualHeldSummonModifiers = []
                self?.dismissOnboardingOverlay()
                self?.input.resetScrollAccumulator()
                self?.state.scrollAnchor = nil
            }
        )
        input = InputMonitorCoordinator(
            state: state,
            prefs: prefs,
            wheel: window,
            grid: grid,
            arc: arc,
            handlers: .init(
                cancel: { [weak self] in self?.cancel() },
                commit: { [weak self] in self?.commitSelection() },
                cycleProfile: { [weak self] delta in self?.cycleProfileWhileSummoned(by: delta) },
                dismissForLocalWindowInteraction: { [weak self] in _ = self?.dismissActiveLauncherForLocalWindow() },
                dismissForExternalClick: { [weak self] in self?.dismissActiveLauncherForExternalClick() },
                heldSummonModifiers: { [weak self] hasCommand, hasControl, hasOption, hasShift in
                    guard let self else { return [] }
                    return self.resolvedHeldSummonModifiers(
                        hasCommand: hasCommand,
                        hasControl: hasControl,
                        hasOption: hasOption,
                        hasShift: hasShift
                    )
                },
                tabSummonModifiers: { [weak self] in
                    self?.sessionSummonModifiers ?? []
                },
                onModifierFlagsChanged: { [weak self] hasCommand, hasControl, hasOption, hasShift in
                    guard let self else { return }
                    _ = self.resolvedHeldSummonModifiers(
                        hasCommand: hasCommand,
                        hasControl: hasControl,
                        hasOption: hasOption,
                        hasShift: hasShift
                    )
                }
            )
        )
        menuBar = MenuBarController(
            onSummon: { [weak self] in self?.summonFromMenu() },
            onSettings: { [weak self] in _ = self?.openSettings() },
            onProfileSelect: { [weak self] id in
                guard let self else { return }
                self.autoSwitcher.noteManualSwitch(whileFrontmost: self.currentNonHaloFrontmostBundleID())
                self.prefs.switchToProfile(id)
            },
            onToggleSuppressFocusApp: { [weak self] bundleID in
                self?.toggleSuppressApp(bundleID)
            },
            onLaunchActiveScene: { [weak self] in
                self?.launchActiveScene()
            },
            onTogglePresenterMode: { [weak self] in
                self?.togglePresenterMode()
            },
            onOpenStudio: { [weak self] in
                self?.openStudio()
            },
            onOpenPractice: { [weak self] in
                self?.openPractice()
            },
            onQuit: { NSApp.terminate(nil) }
        )
        menuBar.isCapturingHotkey = { [weak self] in
            self?.isCapturingHotkey ?? false
        }
        mainMenuCoordinator = HaloMainMenu.install(
            isLauncherOverlayActive: { [weak self] in
                guard let self else { return false }
                return !LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
                    isPhaseHidden: self.state.phase == .hidden,
                    isGridMode: self.state.isGridMode
                )
            },
            isCapturingHotkey: { [weak self] in
                self?.isCapturingHotkey ?? false
            },
            isWelcomePresented: { [weak self] in
                self?.welcome.isPresented ?? false
            },
            onOpenSettings: { [weak self] in
                _ = self?.openSettings()
            }
        )

        hotkey = HaloHotkey()
        registerHotkey()

        input.install()

        // Seed known profile IDs at startup so profile additions or no-op
        // preference updates trigger zero Studio storage disk I/O.
        knownProfileIDs = Set(prefs.profiles.map(\.id))

        // Re-react whenever the user touches prefs. `objectWillChange`
        // fires synchronously *before* the value changes, so we defer
        // through the MainActor queue to see the post-mutation state.
        prefsObserver = prefs.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.applyPreferences() }
        }
        applyPreferences()

        let monitor = DoubleTapMonitor(
            trigger: prefs.doubleTapTrigger,
            gap: prefs.cmdDoubleTapGap
        )
        monitor.onTriggered = { [weak self] in self?.summon(trigger: .doubleTap) }
        monitor.onReleased = { [weak self] in self?.commitFromHold() }
        // Runs once per completed double-tap (second press), not per poll
        // tick, so recording here can't flood the tracker.
        monitor.suppressionGate = { [weak self] in
            guard let self else {
                return LauncherSummonGate.shouldSuppressForModalSession(
                    hasModalWindow: NSApp?.modalWindow != nil
                )
            }
            return self.shouldSuppressSummon(trigger: .doubleTap)
        }
        doubleTapMonitor = monitor
        syncDoubleTapMonitorRunningState()

        // First-launch welcome card. Deferred one runloop tick so the menu
        // bar item finishes mounting and the user sees it referenced from
        // the card's "Customize" tip without it being absent from the bar.
        DispatchQueue.main.async { [weak self] in
            self?.welcome.showIfNeeded()
        }

        // Silently pre-index ALL apps and cooperatively pre-decode CGImage icons
        // once startup settles, so the first Tab into ALL opens instantaneously
        // without contending with an immediate post-launch summon.
        if prefs.showAllProfile {
            allWarmupTask = Task { @MainActor [weak self] in
                defer { self?.allWarmupTask = nil }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled,
                      let self,
                      !self.isSystemSuspended,
                      self.prefs.showAllProfile,
                      self.state.phase == .hidden
                else { return }
                let records = self.usageStore.allRecords().filter {
                    !Self.isBlocklistedSystemBundleID($0.app.bundleID)
                }
                let runningIDs = await Self.regularRunningBundleIDsOffMain()
                guard !Task.isCancelled,
                      !self.isSystemSuspended,
                      self.prefs.showAllProfile,
                      self.state.phase == .hidden
                else { return }
                self.state.gridState.warmUpIfNeeded(usageRecords: records, runningBundleIDs: runningIDs)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            workspaceCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        let distributedCenter = DistributedNotificationCenter.default()
        for token in distributedObservers {
            distributedCenter.removeObserver(token)
        }
        distributedObservers.removeAll()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        cancelActiveProfileContextMenu()
        grid?.cancelActiveContextMenu()
        displaySwitchTask?.cancel()
        displaySwitchTask = nil
        allWarmupTask?.cancel()
        allWarmupTask = nil
        state.gridState.cancelBackgroundWork()
        cancelPendingRunningIDsPrefetch()
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        cancelPendingSceneLaunch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        hideActiveArc(for: .appTermination)
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        cancelSlotIconWarmup()
        cancelAllIconWarmupTasks()
        artworkLoad?.cancel()
        artworkLoad = nil
        prefsObserver?.cancel()
        prefsObserver = nil
        phaseObserver?.cancel()
        phaseObserver = nil
        pinPickerController?.dismiss()
        input?.uninstall()
        doubleTapMonitor?.stop()
        hotkey?.unregister()
        accessibilityGuide.cancel()
        StudioCLI.terminateAllActiveProcessesForShutdown()
        HaloLog.flush()
        usageStore.flush()
    }

    /// Public so Settings → General can replay the welcome card on demand.
    func replayWelcome() {
        guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        ) else { return }
        handleSystemForegroundRecoveryIfNeeded()
        dismissActiveLauncherForLocalWindow(dismissWelcome: false)
        welcome.showAgain()
    }

    /// Suspend global hotkey + double-tap processing while the welcome
    /// card is up. Otherwise pressing the configured chord summons Halo
    /// and steals focus from the welcome window. Called by `WelcomeView`'s
    /// `onAppear` / `onDisappear`.
    func pauseHotkeyForOnboarding() {
        guard !pausedForOnboarding else { return }
        let wasPaused = triggersPaused
        pausedForOnboarding = true
        if !wasPaused {
            suspendTriggers()
        }
    }

    func resumeHotkey() {
        guard pausedForOnboarding else { return }
        pausedForOnboarding = false
        if !triggersPaused {
            restoreTriggers()
        }
    }

    /// Suspend global hotkey + double-tap processing while Settings → Controls
    /// is recording a new summon chord, so pressing the existing shortcut or
    /// double-tap trigger never summons Halo over the capture field. Composes
    /// with `pauseHotkeyForOnboarding()` so neither caller prematurely resumes
    /// triggers while the other pause is still active.
    func pauseTriggersForHotkeyCapture() {
        guard !pausedForHotkeyCapture else { return }
        let wasPaused = triggersPaused
        pausedForHotkeyCapture = true
        if !wasPaused {
            suspendTriggers()
        }
    }

    func resumeTriggersAfterHotkeyCapture() {
        guard pausedForHotkeyCapture else { return }
        pausedForHotkeyCapture = false
        if !triggersPaused {
            restoreTriggers()
        }
    }

    private func suspendTriggers() {
        hotkey?.unregister()
        syncDoubleTapMonitorRunningState()
    }

    private func restoreTriggers() {
        if hotkey != nil {
            registerHotkey()
        }
        syncDoubleTapMonitorRunningState()
    }

    private func syncDoubleTapMonitorRunningState() {
        guard let doubleTapMonitor else { return }
        if LauncherSuspendPolicy.shouldRunDoubleTapMonitor(
            isSystemSuspended: isSystemSuspended,
            triggersPaused: triggersPaused
        ) {
            doubleTapMonitor.start()
        } else {
            doubleTapMonitor.stop()
        }
    }

    /// Onboarding's optional Accessibility step. Same PermissionFlow guide
    /// the Action Arc opens for an untrusted process.
    func requestAccessibility() {
        accessibilityGuide.present(
            languageOverride: prefs.appLanguageOverride,
            isSystemSuspended: { [weak self] in
                self?.isSystemSuspended ?? false
            }
        )
    }

    func cancelAccessibilityRequest() {
        accessibilityGuide.cancel()
    }

    // MARK: - Preferences sync

    private func applyPreferences() {
        PerfSignpost.measure("applyPreferences") { applyPreferencesBody() }
    }

    private func applyPreferencesBody() {
        let currentProfileIDs = Set(prefs.profiles.map(\.id))
        let removedProfileIDs = knownProfileIDs.subtracting(currentProfileIDs)
        knownProfileIDs = currentProfileIDs
        artworkCache.prune(keeping: currentProfileIDs)
        state.studioActivity.prune(keeping: currentProfileIDs)
        if !removedProfileIDs.isEmpty {
            StudioModel.requestAssetPrune(storage: studioStorage, prefs: prefs)
        }
        pinPickerController?.reconcile(profiles: prefs.profiles)
        if artworkProfileID != prefs.activeProfileID { loadArtwork(for: prefs.activeProfileID) }
        // Push the active profile's ambient tint through to the wheel so
        // a profile switch or tint-picker edit lights the idle halo
        // immediately.
        let nextTint = prefs.activeProfile.tint
        if state.profileTint != nextTint {
            state.profileTint = nextTint
        }
        // Sync the top-strip pill model. Always rewrite when shape /
        // names / tints change; we compare via Equatable so a no-op
        // mutation doesn't churn the SwiftUI animation.
        var pills = prefs.profiles.map {
            ProfilePill(id: $0.id, name: $0.name, tint: $0.tint)
        }
        // Built-in "ALL" profile (watchOS-style honeycomb grid). When
        // the user has the toggle on, we prepend a virtual pill at
        // position 0 that the cycle / tap path special-cases — the id
        // is never written into `prefs.profiles`, so Settings, the
        // menu-bar Profile submenu, and serialization remain
        // unaffected.
        if prefs.showAllProfile {
            pills.insert(
                ProfilePill(id: GridProfile.id, name: GridProfile.displayName, tint: nil),
                at: 0
            )
        }
        if state.profilePills != pills {
            state.profilePills = pills
            refitOnboardingAnchorIfNeeded()
        }
        // While grid mode is on, leave `state.activeProfileID` pinned
        // to `GridProfile.id` so the pill highlight follows. Otherwise
        // any prefs mutation (Settings tint edit, slotCount slide)
        // would knock the highlight back to the real active profile.
        if state.isGridMode {
            // No-op for activeProfileID; we still want every other
            // mirroring above (tint, profile pills) to flow through so
            // the wheel is correctly configured for when the user
            // leaves grid mode (`leaveGridMode()` refreshes slots and
            // `state.slotCount`).
        } else if state.activeProfileID != prefs.activeProfileID {
            state.activeProfileID = prefs.activeProfileID
        }
        // If the user just turned `showAllProfile` off while ALL was
        // on screen, fall back to the real active profile so the
        // panel doesn't get stuck rendering a hidden pill's view.
        if state.isGridMode && !prefs.showAllProfile {
            leaveGridMode()
        }
        // Re-register the Carbon hotkey ONLY when the chord changed and
        // global triggers are not paused (onboarding or hotkey capture).
        // Pre-fix this fired on every prefs mutation (slider drag → 10
        // re-registrations per second), each one a short race where the
        // chord wasn't claimed and could leak to other apps.
        let summonHotkey = prefs.summonHotkey
        if !triggersPaused,
           (summonHotkey.keyCode != lastRegisteredHotkeyKeyCode
            || summonHotkey.modifiers != lastRegisteredHotkeyMods) {
            registerHotkey()
        }
        doubleTapMonitor?.gap = prefs.cmdDoubleTapGap
        doubleTapMonitor?.trigger = prefs.doubleTapTrigger
        syncDoubleTapMonitorRunningState()
        // Cache the whitelist as a Set so the hotkey/double-tap gates
        // don't decode JSON on every keypress. Prune session suppression
        // counts for any app removed from the exclusion list (whether via
        // Settings, menu bar, ALL context menu, or Config Doctor).
        whitelistSet = Set(prefs.whitelistedBundleIDs.map { $0.lowercased() })
        SuppressionMonitor.shared.prune(keeping: whitelistSet)
        applyAppearance()
        // Keep the menu-bar Profile submenu and summon shortcut hint in sync
        // with prefs. The submenu is hidden when there's only one profile so
        // users don't see a degenerate single-item switcher.
        menuBar.setSummonShortcut(summonShortcutLabel())
        menuBar.setProfiles(prefs.profiles.map {
            (id: $0.id, name: $0.name, isActive: $0.id == prefs.activeProfileID)
        })
        let activeProfile = prefs.activeProfile
        menuBar.setLaunchScene(
            profileName: activeProfile.name,
            hasPinnedApps: !activeProfile.launchablePinnedBundleIDs.isEmpty
        )
        menuBar.setPresenterMode(prefs.presenterModeEnabled)
        let slotsFingerprint = SlotsPrefsFingerprint(prefs: prefs)
        let slotsPrefsChanged = slotsFingerprint != lastSlotsPrefsFingerprint
        if slotsPrefsChanged || pendingSlotRefresh {
            let isCommittingPhase: Bool
            if case .committing = state.phase {
                isCommittingPhase = true
            } else {
                isCommittingPhase = false
            }
            let isWheelVisible = state.phase != .hidden && !state.isGridMode
            if LauncherSlotRefreshPolicy.shouldDeferPreferencesRefresh(
                slotsPrefsChanged: slotsPrefsChanged,
                isLaunchCommitInFlight: launchCommitTask != nil || isCommittingPhase,
                isGridMode: state.isGridMode,
                isWheelVisible: isWheelVisible
            ) {
                pendingSlotRefresh = true
            } else {
                refreshSlots()
            }
        }
        updateMenuBarFocusState()
    }

    // MARK: - Display-aware auto-switch & Scene Portal

    /// Observe macOS screen configuration changes (external monitor plug/unplug)
    /// with a 500ms debounce so wake-from-sleep burst notifications coalesce
    /// before checking display-triggered profile rules. Purely local, AX-free.
    private func installDisplayObserver() {
        // Seed initial topology and apply any matching display rule right away.
        applyDisplayAutoSwitch(for: Self.currentDisplayTopology())

        // `@Published` emits in willSet, so defer one main-actor hop until
        // `state.phase` and `state.isGridMode` reflect the post-mutation state.
        // Observing both covers every exit path (commit, cancel, Action Arc,
        // and ALL dismissals even if `phase` was already `.hidden` when
        // `isGridMode` flips `true -> false`).
        phaseObserver = Publishers.CombineLatest(state.$phase, state.$isGridMode)
            .map { phase, isGridMode in
                LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
                    isPhaseHidden: phase == .hidden,
                    isGridMode: isGridMode
                )
            }
            .removeDuplicates()
            .sink { [weak self] isFullyHidden in
                guard isFullyHidden else { return }
                Task { @MainActor [weak self] in
                    guard let self,
                          LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
                              isPhaseHidden: self.state.phase == .hidden,
                              isGridMode: self.state.isGridMode
                          ),
                          LauncherSuspendPolicy.shouldReplayDeferredWorkOnHidden(
                              isSystemSuspended: self.isSystemSuspended
                          )
                    else { return }
                    self.replayDeferredPostHiddenWork(includeDisplayCheck: true)
                }
            }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard LauncherSuspendPolicy.shouldHandleScreenParametersChange(
                    isSystemSuspended: self.isSystemSuspended
                ) else {
                    self.pendingDisplayTopologyCheck = true
                    return
                }
                self.scheduleDisplayTopologyCheck()
            }
        }
    }

    private func scheduleDisplayTopologyCheck() {
        displaySwitchTask?.cancel()
        displaySwitchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self,
                  !Task.isCancelled,
                  LauncherSuspendPolicy.shouldHandleScreenParametersChange(
                      isSystemSuspended: self.isSystemSuspended
                  )
            else { return }
            self.displaySwitchTask = nil
            self.applyDisplayAutoSwitch(for: Self.currentDisplayTopology())
        }
    }

    private func applyDisplayAutoSwitch(for topology: DisplayTopology) {
        // Don't mutate `autoSwitcher.lastTopology` while the wheel or ALL grid
        // is visible, otherwise a display change during summon would be marked
        // seen and permanently skipped. Defer the check until hidden instead.
        guard LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
            isPhaseHidden: state.phase == .hidden,
            isGridMode: state.isGridMode
        ) else {
            pendingDisplayTopologyCheck = true
            return
        }
        pendingDisplayTopologyCheck = false
        guard let targetID = autoSwitcher.targetProfile(
            forDisplayTopology: topology,
            profiles: prefs.profiles,
            activeProfileID: prefs.activeProfileID,
            isEnabled: prefs.autoSwitchProfileEnabled
        ) else { return }
        prefs.switchToProfile(targetID)
        if let name = prefs.profiles.first(where: { $0.id == targetID })?.name {
            HaloLog.settings.info("Display auto-switched to profile '\(name)' (screens=\(topology.screenCount), external=\(topology.hasExternalDisplay))")
        }
    }

    private static func currentDisplayTopology() -> DisplayTopology {
        let screens = NSScreen.screens
        let hasExternal = screens.contains { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return false
            }
            return CGDisplayIsBuiltin(id) == 0
        }
        return DisplayTopology(screenCount: screens.count, hasExternalDisplay: hasExternal)
    }

    /// Launch every non-running pinned app in the currently active profile.
    private func launchActiveScene() {
        guard !isLaunchingScene, !isCapturingHotkey else { return }
        handleSystemForegroundRecoveryIfNeeded()
        let fallbackApp = dismissActiveLauncherForLocalWindow()
        let profile = prefs.activeProfile
        let pinned = profile.launchablePinnedBundleIDs
        guard !pinned.isEmpty else {
            window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
            return
        }
        isLaunchingScene = true
        sceneLaunchGeneration &+= 1
        let generation = sceneLaunchGeneration
        let fallbackGeneration = sceneLaunchFallbackGeneration
        let sw = switcher
        let name = profile.name
        sceneLaunchTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.sceneLaunchGeneration == generation {
                    self.isLaunchingScene = false
                    self.sceneLaunchTask = nil
                }
            }
            let summary = await sw.launchScene(bundleIDs: pinned)
            guard let self,
                  !Task.isCancelled,
                  self.sceneLaunchGeneration == generation
            else { return }
            HaloLog.switcher.info("Menu bar launchScene '\(name)' → launched=\(summary.launched.count), running=\(summary.alreadyRunning.count), failed=\(summary.failed.count)")
            if summary.shouldRestorePreviousFront, self.sceneLaunchFallbackGeneration == fallbackGeneration {
                self.window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
            }
        }
    }

    // MARK: - Profile pill context menu

    private func cancelActiveProfileContextMenu() {
        guard LauncherContextMenuPolicy.shouldCancelTrackingOnLauncherDismiss(
            isMenuOpen: state.isProfileMenuOpen || activeProfileContextMenu != nil
        ) else { return }
        activeProfileContextMenu?.cancelTrackingWithoutAnimation()
    }

    /// Native right-click menu for a named profile pill on the summoned
    /// wheel. Zero-AX: NSMenu + NSWorkspace launches only. While the menu
    /// tracks, `isProfileMenuOpen` silences Halo's event monitors.
    private func presentProfileContextMenu(for profileID: UUID, at screenPoint: CGPoint) {
        if case .committing = state.phase { return }
        guard !isSystemSuspended,
              LauncherContextMenuPolicy.shouldExecuteWheelMenuAction(
                  isWheelVisible: state.phase != .hidden,
                  isGridMode: state.isGridMode
              ),
              state.activeArc == nil,
              !state.isProfileMenuOpen,
              let profile = prefs.profiles.first(where: { $0.id == profileID })
        else { return }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let pinned = profile.launchablePinnedBundleIDs
        if !pinned.isEmpty {
            menu.addItem(ProfileMenuItem(
                title: MenuBarFocusPresentation.launchSceneTitle(profileName: profile.name)
            ) { [weak self] in
                self?.launchSceneFromWheel(profileID: profileID)
            })
        }

        if profile.slotSource == .usageAndPins {
            let item = ProfileMenuItem(
                title: NSLocalizedString("Spatial memory mode", comment: "Profile pill context menu: toggle Spatial Memory Mode")
            ) { [weak self] in
                self?.toggleSpatialMemoryFromWheel(profileID: profileID)
            }
            item.state = profile.spatialMemoryMode ? .on : .off
            menu.addItem(item)
        }

        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ProfileMenuItem(
            title: NSLocalizedString("Edit in Settings…", comment: "Profile pill context menu: open Settings for this profile")
        ) { [weak self] in
            self?.editProfileInSettingsFromWheel(profileID: profileID)
        })

        suppressNextHoldRelease = true
        activeProfileContextMenu = menu
        state.isProfileMenuOpen = true
        defer {
            if activeProfileContextMenu === menu {
                activeProfileContextMenu = nil
            }
            state.profileMenuClosedAt = ProcessInfo.processInfo.systemUptime
            state.isProfileMenuOpen = false
        }
        menu.popUp(positioning: nil, at: screenPoint, in: nil)
    }

    /// Dismiss the wheel without restoring the previous app (the user is
    /// heading somewhere else), mirroring the grid's external-action path.
    @discardableResult
    private func dismissWheelForProfileMenuAction() -> NSRunningApplication? {
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        cancelPendingRunningIDsPrefetch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        hotkey?.resetHoldState()
        doubleTapMonitor?.resetState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        dismissOnboardingOverlay()
        input.resetScrollAccumulator()
        state.scrollAnchor = nil
        hideActiveArc(for: .profileMenuAction)
        return window.dismiss(animated: true, restorePreviousFront: false)
    }

    private func launchSceneFromWheel(profileID: UUID) {
        guard LauncherContextMenuPolicy.shouldExecuteWheelMenuAction(
            isWheelVisible: state.phase != .hidden,
            isGridMode: state.isGridMode
        ),
              !isLaunchingScene,
              let profile = prefs.profiles.first(where: { $0.id == profileID })
        else { return }
        let pinned = profile.launchablePinnedBundleIDs
        guard !pinned.isEmpty else { return }
        let fallbackApp = dismissWheelForProfileMenuAction()
        isLaunchingScene = true
        sceneLaunchGeneration &+= 1
        let generation = sceneLaunchGeneration
        let fallbackGeneration = sceneLaunchFallbackGeneration
        let sw = switcher
        let name = profile.name
        sceneLaunchTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.sceneLaunchGeneration == generation {
                    self.isLaunchingScene = false
                    self.sceneLaunchTask = nil
                }
            }
            let summary = await sw.launchScene(bundleIDs: pinned)
            guard let self,
                  !Task.isCancelled,
                  self.sceneLaunchGeneration == generation
            else { return }
            HaloLog.switcher.info("Wheel pill launchScene '\(name)' → launched=\(summary.launched.count), running=\(summary.alreadyRunning.count), failed=\(summary.failed.count)")
            if summary.shouldRestorePreviousFront, self.sceneLaunchFallbackGeneration == fallbackGeneration {
                self.window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
            }
        }
    }

    /// Toggle Spatial Memory Mode for `profileID`. `AppPreferences` only
    /// exposes the toggle for the active profile, so an inactive profile is
    /// first switched to through the pill-tap path. The wheel stays up.
    private func toggleSpatialMemoryFromWheel(profileID: UUID) {
        guard LauncherContextMenuPolicy.shouldExecuteWheelMenuAction(
            isWheelVisible: state.phase != .hidden,
            isGridMode: state.isGridMode
        ),
              prefs.profiles.contains(where: { $0.id == profileID })
        else { return }
        if prefs.activeProfileID != profileID {
            state.onSwitchProfile?(profileID)
            guard prefs.activeProfileID == profileID else { return }
        }
        prefs.spatialMemoryMode.toggle()
        HaloLog.settings.info("Wheel pill spatial memory mode \(self.prefs.spatialMemoryMode ? "on" : "off")")
    }

    private func editProfileInSettingsFromWheel(profileID: UUID) {
        guard LauncherContextMenuPolicy.shouldExecuteWheelMenuAction(
            isWheelVisible: state.phase != .hidden,
            isGridMode: state.isGridMode
        ),
              prefs.profiles.contains(where: { $0.id == profileID })
        else { return }
        let canOpenSecondary = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        )
        switch LauncherSecondaryWindowActionPolicy.resolveWheelProfileEdit(
            canOpenSecondaryWindow: canOpenSecondary
        ) {
        case .cancelAndRestoreFocus:
            cancel()
        case .openSettings:
            if lastFrontmostBundleID == nil, let front = currentNonHaloFrontmostBundleID() {
                lastFrontmostBundleID = front
            }
            if prefs.activeProfileID != profileID {
                autoSwitcher.noteManualSwitch(whileFrontmost: currentNonHaloFrontmostBundleID())
                prefs.switchToProfile(profileID)
            }
            let fallbackApp = dismissWheelForProfileMenuAction()
            if !openSettings(focusing: .apps) {
                window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
            }
        }
    }

    // MARK: - Focus-aware menu bar

    /// Menu bar quick toggle: add the app to the whitelist, or remove it
    /// if it's already there. The prefs observer then re-runs
    /// `applyPreferences()`, which refreshes `whitelistSet` and the menu.
    private func toggleSuppressApp(_ bundleID: String) {
        let result = MenuBarWhitelist.toggling(bundleID, in: prefs.whitelistedBundleIDs)
        prefs.whitelistedBundleIDs = result.list
        if !result.isSuppressed {
            SuppressionMonitor.shared.clear(bundleID: bundleID)
        }
        HaloLog.settings.info("Menu bar \(result.isSuppressed ? "suppressed" : "resumed") Halo in \(bundleID)")
    }

    /// Menu bar Presenter Mode toggle. The prefs observer syncs the check
    /// mark back through `applyPreferencesBody()`.
    private func togglePresenterMode() {
        prefs.presenterModeEnabled.toggle()
        HaloLog.settings.info("Menu bar presenter mode \(self.prefs.presenterModeEnabled ? "on" : "off")")
    }

    /// Push the most recent non-Halo frontmost app to the menu bar. Before
    /// the first activation notification arrives (right after launch),
    /// falls back to NSWorkspace's current frontmost app without touching
    /// `lastFrontmostBundleID`.
    private func updateMenuBarFocusState() {
        guard let menuBar else { return }
        var bundleID = lastFrontmostBundleID
        if bundleID == nil,
           let app = NSWorkspace.shared.frontmostApplication,
           let bid = GridState.normalizedLiveRegularBundleID(app) {
            bundleID = bid
            recordCachedName(app.localizedName, for: bid, overwriteExisting: false)
        }
        guard let bundleID else {
            menuBar.setFocusApp(nil)
            return
        }
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: bundleID,
            nameCache: nameCache,
            runningNames: [:],
            usageNames: [:]
        )
            ?? WheelSlotNameWarmupPolicy.normalizedDisplayName(
                NSWorkspaceArcRuntime.matchingRunningApplications(forTrimmedBundleID: trimmedBundleID)
                    .first?.localizedName,
                for: bundleID
            )
            ?? bundleID
        menuBar.setFocusApp(MenuBarFocusState(
            bundleID: bundleID,
            appName: name,
            isSuppressed: prefs.isHaloSuppressed(forFrontmost: bundleID)
        ))
    }

    /// Push `prefs.appearanceMode` onto `NSApp.appearance` so Settings, the
    /// Pin picker, alerts, and any other non-HUD window flip live (honoring
    /// macOS Increase Contrast high-contrast Aqua variants). The Halo wheel,
    /// ALL grid, and Welcome overlay manage their own dark `NSPanel.appearance`.
    private func applyAppearance() {
        let mode = prefs.appearanceMode
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard mode != lastAppliedAppearanceMode || highContrast != lastAppliedHighContrast else {
            return
        }
        lastAppliedAppearanceMode = mode
        lastAppliedHighContrast = highContrast
        NSApp.appearance = HaloAppearancePolicy.appearance(
            for: mode,
            highContrast: highContrast
        )
    }

    private func summonShortcutLabel() -> String {
        let summonHotkey = prefs.summonHotkey
        let modifiers = summonHotkey.modifiers.symbols
        let key = KeyName.label(for: summonHotkey.keyCode)
        return modifiers.isEmpty ? key : "\(modifiers) \(key)"
    }

    func retryHotkeyRegistrationIfFailed() {
        guard HotkeyRegistrationStatus.shared.failed, !triggersPaused else { return }
        registerHotkey()
    }

    private func registerHotkey() {
        let summonHotkey = prefs.summonHotkey
        let modifiers = summonHotkey.modifiers.carbonMask
        let keyCode = summonHotkey.keyCode
        // Seed the change-detection snapshot here so the launch-time
        // `applyPreferences()` doesn't unregister and re-register the
        // chord `applicationDidFinishLaunchingBody()` just claimed.
        lastRegisteredHotkeyKeyCode = keyCode
        lastRegisteredHotkeyMods = summonHotkey.modifiers
        let ok = hotkey.register(keyCode: keyCode, carbonModifiers: modifiers) { [weak self] event in
            guard let self = self else { return }
            switch event {
            case .holdEngaged:   self.summon(trigger: .hotkey)
            case .holdReleased:  self.commitFromHold()
            }
        }
        // Wire the whitelist gate on every (re)registration — Carbon
        // recreates the hotkey ref each time so the gate has to be
        // re-installed alongside the new listener. Reads the cached
        // `whitelistSet` instead of decoding prefs JSON on every press.
        hotkey.suppressionGate = { [weak self] in
            guard let self else {
                return LauncherSummonGate.shouldSuppressForModalSession(
                    hasModalWindow: NSApp?.modalWindow != nil
                )
            }
            return self.shouldSuppressSummon(trigger: .hotkey)
        }
        HotkeyRegistrationStatus.shared.failed = !ok
        let chord = "\(summonHotkey.modifiers.symbols)key:\(summonHotkey.keyCode)"
        if ok {
            HaloLog.hotkey.info("Registered hotkey \(chord)")
        } else {
            HaloLog.hotkey.error("Failed to register hotkey \(chord)")
        }
    }

    private func shouldSuppressSummon(trigger: SuppressionTrigger) -> Bool {
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        switch LauncherSummonGate.evaluate(
            hasModalWindow: NSApp?.modalWindow != nil,
            isProfileMenuOpen: state.isProfileMenuOpen,
            isGridContextMenuOpen: state.gridState.isContextMenuOpen,
            frontmostBundleID: frontmostApp?.bundleIdentifier,
            selfBundleID: Bundle.main.bundleIdentifier,
            whitelist: whitelistSet,
            isCapturingHotkey: isCapturingHotkey,
            frontmostPID: frontmostApp?.processIdentifier,
            selfPID: ProcessInfo.processInfo.processIdentifier
        ) {
        case .allow:
            return false
        case .suppressSilently:
            return true
        case .suppressWhitelisted(let bundleID):
            SuppressionMonitor.shared.record(bundleID: bundleID, trigger: trigger)
            HaloLog.summon.debug("suppressed trigger=\(trigger.rawValue) frontmost=\(bundleID)")
            return true
        }
    }

    // MARK: - Activation observer

    private func installActivationObserver() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        let activateToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            // Only record live external `.regular` GUI apps the user can switch
            // to. `loginwindow`, `WindowManager`, `Dock`, etc. emit activation
            // notifications during lock/unlock and lockscreen transitions; if
            // we count them they trend high enough to land in the MFU top-N.
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bid = GridState.normalizedLiveRegularBundleID(app),
                  let name = app.localizedName
            else { return }
            let bundleURL = app.bundleURL
            let activatedAt = ProcessInfo.processInfo.systemUptime
            // The notification fires on the queue we passed (.main), so
            // we're already on the main runloop. Sendable hop is the
            // Swift 6 idiom — extract primitives before crossing the
            // isolation boundary (Notification + NSRunningApplication
            // are not Sendable).
            Task { @MainActor in
                guard let self = self else { return }
                guard LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(
                    isSystemSuspended: self.isSystemSuspended
                ) else {
                    self.recordCachedName(name, for: bid)
                    self.lastFrontmostBundleID = bid
                    if let deferred = LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                        for: bid,
                        selfBundleID: Bundle.main.bundleIdentifier,
                        canAutoSwitch: false
                    ) {
                        self.pendingPostCommitActivationBundleID = deferred
                    }
                    self.pendingSlotRefresh = true
                    return
                }
                self.enqueueIconWarmup(bundleID: bid, url: bundleURL)
                PerfSignpost.measure("activation") {
                    self.handleActivation(bundleID: bid, name: name, activatedAt: activatedAt)
                }
            }
        }
        workspaceObservers.append(activateToken)

        let launchToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bid = GridState.normalizedExternalBundleID(app.bundleIdentifier)
            else { return }
            let isRegular = app.activationPolicy == .regular
            let isLaunchedRegularAlive = GridState.isLiveRegularRunningApp(app)
            let localizedName = app.localizedName
            let bundleURL = app.bundleURL
            Task { @MainActor in
                guard let self else { return }
                AppIconResolver.invalidateMissing(for: bid)
                let isOnWheel = self.state.slots.contains(where: {
                    LauncherActionArcAnchorPolicy.bundleIDsMatch($0.app?.bundleID, bid)
                })
                guard isRegular || isOnWheel else { return }
                self.recordCachedName(localizedName, for: bid)
                guard LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(
                    isSystemSuspended: self.isSystemSuspended
                ) else {
                    self.cancelPendingRunningIDsPrefetch()
                    self.pendingSlotRefresh = true
                    self.pendingRunningAppsChangeNotification = true
                    return
                }
                self.enqueueIconWarmup(bundleID: bid, url: bundleURL)
                if isRegular {
                    self.handleRunningAppsChanged(
                        launchedBundleID: bid,
                        isLaunchedRegularAlive: isLaunchedRegularAlive
                    )
                } else {
                    if LauncherSlotRefreshPolicy.shouldDeferRefresh(
                        isLaunchCommitInFlight: self.launchCommitTask != nil,
                        isGridMode: self.state.isGridMode
                    ) {
                        self.pendingSlotRefresh = true
                    } else {
                        self.refreshSlotRunStates()
                    }
                    NotificationCenter.default.post(
                        name: Self.runningDockAppsDidChangeNotification,
                        object: nil
                    )
                }
            }
        }
        workspaceObservers.append(launchToken)

        let terminateToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bid = GridState.normalizedExternalBundleID(app.bundleIdentifier)
            else { return }
            let isRegular = app.activationPolicy == .regular
            Task { @MainActor in
                guard let self else { return }
                guard isRegular
                    || LauncherActionArcAnchorPolicy.bundleIDsMatch(self.lastFrontmostBundleID, bid)
                    || self.state.slots.contains(where: {
                        LauncherActionArcAnchorPolicy.bundleIDsMatch($0.app?.bundleID, bid)
                    })
                    || (self.state.isGridMode && self.state.gridState.isRunning(bundleID: bid))
                else { return }
                guard LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(
                    isSystemSuspended: self.isSystemSuspended
                ) else {
                    self.cancelPendingRunningIDsPrefetch()
                    if LauncherActionArcAnchorPolicy.bundleIDsMatch(self.lastFrontmostBundleID, bid) {
                        self.lastFrontmostBundleID = nil
                    }
                    if LauncherActionArcAnchorPolicy.bundleIDsMatch(self.pendingPostCommitActivationBundleID, bid) {
                        self.pendingPostCommitActivationBundleID = nil
                    }
                    self.pendingSlotRefresh = true
                    self.pendingRunningAppsChangeNotification = true
                    return
                }
                self.handleRunningAppsChanged(terminatedBundleID: bid)
            }
        }
        workspaceObservers.append(terminateToken)

        let suspendNotifications: [(Notification.Name, SystemSuspendState)] = [
            (NSWorkspace.willSleepNotification, .systemAsleep),
            (NSWorkspace.screensDidSleepNotification, .displaysAsleep),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive),
        ]
        for (name, reason) in suspendNotifications {
            let token = workspaceCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemSuspend(reason: reason)
                }
            }
            workspaceObservers.append(token)
        }

        let resumeNotifications: [(Notification.Name, SystemSuspendState)] = [
            (NSWorkspace.didWakeNotification, .systemAsleep),
            (NSWorkspace.screensDidWakeNotification, .displaysAsleep),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive),
        ]
        for (name, reason) in resumeNotifications {
            let token = workspaceCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemResume(reason: reason)
                }
            }
            workspaceObservers.append(token)
        }

        let accessibilityToken = workspaceCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyAppearance()
            }
        }
        workspaceObservers.append(accessibilityToken)

        let distributedCenter = DistributedNotificationCenter.default()
        let screenLockedToken = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspend(reason: .screenLocked)
            }
        }
        distributedObservers.append(screenLockedToken)

        let screenUnlockedToken = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemResume(reason: .screenLocked)
            }
        }
        distributedObservers.append(screenUnlockedToken)
    }

    private func replayDeferredPostHiddenWork(includeDisplayCheck: Bool) {
        guard LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
            isPhaseHidden: state.phase == .hidden,
            isGridMode: state.isGridMode
        ) else { return }
        if includeDisplayCheck, pendingDisplayTopologyCheck {
            pendingDisplayTopologyCheck = false
            applyDisplayAutoSwitch(for: Self.currentDisplayTopology())
        }
        let deferredActivation = pendingPostCommitActivationBundleID
        let needsSlotRefresh = pendingSlotRefresh
        pendingPostCommitActivationBundleID = nil
        var switchedProfile = false
        if let bid = deferredActivation,
           LauncherAutoSwitchDeferralPolicy.shouldReplayDeferredActivation(
               isPhaseHidden: state.phase == .hidden,
               isGridMode: state.isGridMode,
               isSystemSuspended: isSystemSuspended,
               hasDeferredActivation: true
           ) {
            switchedProfile = applyFrontmostAutoSwitch(for: bid)
        }
        if !switchedProfile {
            pendingSlotRefresh = false
            if needsSlotRefresh {
                refreshSlots()
            }
        }
    }

    private func handleSystemSuspend(reason: SystemSuspendState) {
        guard systemSuspendState.suspend(reason) else { return }
        performSystemSuspend()
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard systemSuspendState.resume(reason) else { return }
        performSystemResume()
    }

    /// Explicit foreground interaction clears all suspend flags so a dropped
    /// macOS wake/unlock notification can never trap Halo in a suspended state.
    private func handleSystemForegroundRecoveryIfNeeded() {
        guard systemSuspendState.clearAll() else { return }
        performSystemResume()
    }

    private func performSystemSuspend() {
        cancelActiveProfileContextMenu()
        grid?.cancelActiveContextMenu()
        if displaySwitchTask != nil {
            displaySwitchTask?.cancel()
            displaySwitchTask = nil
            pendingDisplayTopologyCheck = true
        }
        allWarmupTask?.cancel()
        allWarmupTask = nil
        cancelPendingRunningIDsPrefetch()
        cancelSlotIconWarmup()
        cancelAllIconWarmupTasks()
        if artworkLoad != nil {
            artworkLoad?.cancel()
            artworkLoad = nil
            artworkProfileID = nil
        }
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        cancelPendingSceneLaunch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        if state.phase != .hidden || state.isGridMode {
            HaloLog.summon.debug("dismiss launcher on system suspend/lock")
            dismissOnboardingOverlay()
            input?.resetScrollAccumulator()
            state.scrollAnchor = nil
            arc?.hideArc()
            if state.isGridMode {
                // Defer slot refresh until wake/unlock or next summon, and
                // dismiss ALL immediately without fade or synchronous refresh
                // work during sleep/lock.
                pendingSlotRefresh = true
                grid?.dismissForSystemSuspend()
            } else {
                window?.dismiss(animated: false, restorePreviousFront: false)
            }
        }
        state.gridState.cancelBackgroundWork()
        accessibilityGuide.cancel()
        doubleTapMonitor?.resetState()
        syncDoubleTapMonitorRunningState()
        hotkey?.resetHoldState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
    }

    private func performSystemResume() {
        doubleTapMonitor?.resetState()
        syncDoubleTapMonitorRunningState()
        hotkey?.resetHoldState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        input?.syncShiftState()
        pendingDisplayTopologyCheck = false
        scheduleDisplayTopologyCheck()
        if LauncherSuspendPolicy.shouldReplayDeferredWorkOnResume(
            isLauncherHidden: state.phase == .hidden,
            isGridMode: state.isGridMode,
            hasPendingSlotRefresh: pendingSlotRefresh,
            hasDeferredActivation: pendingPostCommitActivationBundleID != nil
        ) {
            replayDeferredPostHiddenWork(includeDisplayCheck: false)
        }
        if pendingRunningAppsChangeNotification {
            pendingRunningAppsChangeNotification = false
            NotificationCenter.default.post(name: Self.runningDockAppsDidChangeNotification, object: nil)
        }
        updateMenuBarFocusState()
        if artworkProfileID == nil {
            loadArtwork(for: prefs.activeProfileID)
        }
    }

    private func handleRunningAppsChanged(
        launchedBundleID: String? = nil,
        isLaunchedRegularAlive: Bool = false,
        terminatedBundleID: String? = nil
    ) {
        cancelPendingRunningIDsPrefetch()
        if let bid = terminatedBundleID,
           LauncherActionArcAnchorPolicy.bundleIDsMatch(bid, lastFrontmostBundleID) {
            let stillRunning = NSWorkspaceArcRuntime.matchingRunningApplications(forTrimmedBundleID: bid)
                .contains { GridState.isLiveRegularRunningApp($0) }
            if !stillRunning {
                if let frontmost = NSWorkspace.shared.frontmostApplication,
                   let frontBid = GridState.normalizedLiveRegularBundleID(frontmost),
                   !LauncherActionArcAnchorPolicy.bundleIDsMatch(frontBid, bid) {
                    lastFrontmostBundleID = frontBid
                    recordCachedName(frontmost.localizedName, for: frontBid, overwriteExisting: false)
                } else {
                    lastFrontmostBundleID = nil
                }
                updateMenuBarFocusState()
            }
        }
        if state.isGridMode {
            if let bid = launchedBundleID {
                if isLaunchedRegularAlive
                    && !Self.isBlocklistedSystemBundleID(bid)
                    && !state.gridState.isRunning(bundleID: bid) {
                    state.gridState.runningBundleIDs.insert(bid)
                }
            } else if let bid = terminatedBundleID {
                if state.gridState.isRunning(bundleID: bid) {
                    let stillRunning = NSWorkspaceArcRuntime.matchingRunningApplications(forTrimmedBundleID: bid)
                        .contains { GridState.isLiveRegularRunningApp($0) }
                    if !stillRunning {
                        state.gridState.runningBundleIDs = NSWorkspaceArcRuntime.removingBundleID(
                            bid,
                            from: state.gridState.runningBundleIDs
                        )
                    }
                }
            } else {
                state.gridState.runningBundleIDs = Self.regularRunningBundleIDs()
            }
        }
        defer {
            NotificationCenter.default.post(name: Self.runningDockAppsDidChangeNotification, object: nil)
        }
        let isCommittingPhase: Bool
        if case .committing = state.phase {
            isCommittingPhase = true
        } else {
            isCommittingPhase = false
        }
        let isWheelVisible = state.phase != .hidden && !state.isGridMode
        let hasDynamicProfile = prefs.profiles.contains { $0.slotSource == .runningDockApps }
        let activeProfileIsDynamic = prefs.slotSource == .runningDockApps
        switch LauncherSlotRefreshPolicy.runningAppsRefreshAction(
            isLaunchCommitInFlight: launchCommitTask != nil || isCommittingPhase,
            isGridMode: state.isGridMode,
            isWheelVisible: isWheelVisible,
            hasDynamicProfile: hasDynamicProfile,
            activeProfileIsDynamic: activeProfileIsDynamic
        ) {
        case .deferRefresh:
            pendingSlotRefresh = true
        case .refreshSlots:
            refreshSlots()
        case .refreshEnvelopeAndRunStates:
            refreshLayoutEnvelope()
            refreshSlotRunStates()
        case .refreshRunStatesAndDeferEnvelope:
            pendingSlotRefresh = true
            refreshSlotRunStates()
        case .refreshRunStatesOnly:
            refreshSlotRunStates()
        }
    }

    /// Re-derive each occupied slot's running dot without re-resolving the
    /// wheel. Launch / terminate notifications don't otherwise touch
    /// `.usageAndPins` slots, and `summon()` skips `refreshSlots()`.
    /// `.launching` / `.failed` only advance to `.running`; they never fall
    /// back to `.launchable` while the app isn't running yet.
    private func refreshSlotRunStates() {
        if state.slots.contains(where: { $0.app != nil && $0.runState != .empty }) {
            var updated = state.slots
            var changed = false
            for index in updated.indices {
                guard let app = updated[index].app, updated[index].runState != .empty else { continue }
                let isRunning = NSRunningApplication.haloLiveInstance(forBundleID: app.bundleID) != nil
                let next: HaloSlot.RunState
                switch (updated[index].runState, isRunning) {
                case (_, true): next = .running
                case (.running, false): next = .launchable
                case (let current, false): next = current
                }
                if next != updated[index].runState {
                    updated[index].runState = next
                    changed = true
                }
            }
            if changed { state.slots = updated }
        }
        syncActiveArcRunningStateFromLiveTarget()
    }

    private func syncActiveArcRunningStateFromLiveTarget() {
        guard let activeArc = state.activeArc else { return }
        let livePID = NSWorkspaceArcRuntime.primaryArcTarget(forBundleID: activeArc.bundleID)?.processIdentifier
        let isRunning = LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: livePID)
        arc?.syncActiveArcRunningState(isRunning, forBundleID: activeArc.bundleID)
    }

    /// Reset transient `.launching` / `.failed` slot states back to `.running`
    /// or `.launchable` based on live process state so a cancelled or
    /// previously failed cold launch never lingers into the next summon.
    /// Leaves `.running`, `.launchable`, and `.empty` slots untouched.
    private func resetTransientSlotRunStates() {
        guard state.slots.contains(where: { $0.runState == .launching || $0.runState == .failed }) else {
            return
        }
        var updated = state.slots
        var changed = false
        for index in updated.indices {
            guard updated[index].runState == .launching || updated[index].runState == .failed else {
                continue
            }
            guard let app = updated[index].app else {
                updated[index].runState = .empty
                changed = true
                continue
            }
            let isRunning = NSRunningApplication.haloLiveInstance(forBundleID: app.bundleID) != nil
            updated[index].runState = isRunning ? .running : .launchable
            changed = true
        }
        if changed { state.slots = updated }
    }

    /// Single-pass O(1)-lookup snapshot of trimmed, lowercased live running
    /// bundle identifier keys matching
    /// `NSRunningApplication.haloLiveInstance(forBundleID:)` semantics
    /// (excluding terminated processes, non-positive PIDs, and `.prohibited`
    /// background helpers/daemons) without issuing one IPC query per wheel slot.
    private static func liveRunningBundleIDKeys(
        from runningApplications: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> Set<String> {
        NSRunningApplication.haloLiveRunningBundleIDKeys(from: runningApplications)
    }

    /// AX-free, stably ordered list of currently open regular Dock apps.
    /// Finder comes first (mirroring macOS Dock), followed by remaining open
    /// regular apps ordered by `launchDate` ascending (nil dates last),
    /// tie-broken by `bundleID` ascending, so switching apps never reshuffles
    /// slot positions.
    nonisolated static func orderedRunningDockBundleIDs(
        from runningApplications: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> [String] {
        let selfBundleID = Bundle.main.bundleIdentifier
        let candidates: [(bundleID: String, launchDate: Date?)] = runningApplications.compactMap { app in
            guard let bid = GridState.normalizedLiveRegularBundleID(
                app,
                excludingBundleID: selfBundleID
            ),
                  !Self.isBlocklistedSystemBundleID(bid)
            else { return nil }
            return (bid, app.launchDate)
        }
        return RunningDockOrder.orderedBundleIDs(from: candidates)
    }

    @discardableResult
    private func applyFrontmostAutoSwitch(for bundleID: String) -> Bool {
        guard let targetID = self.autoSwitcher.targetProfile(
            forFrontmostBundleID: bundleID,
            profiles: self.prefs.profiles,
            activeProfileID: self.prefs.activeProfileID,
            isEnabled: self.prefs.autoSwitchProfileEnabled
        ) else { return false }
        let profileName = self.prefs.profiles.first(where: { $0.id == targetID })?.name ?? targetID.uuidString
        self.prefs.switchToProfile(targetID)
        HaloLog.settings.info("Auto-switched profile to \(profileName) for \(bundleID)")
        return true
    }

    private func handleActivation(bundleID bid: String, name: String, activatedAt: TimeInterval) {
        let ref = AppRef(bundleID: bid, name: name)
        self.usageStore.recordActivation(of: ref)
        self.recordCachedName(name, for: bid)
        self.lastFrontmostBundleID = bid
        if LauncherSlotRefreshPolicy.shouldDeferRefresh(isLaunchCommitInFlight: launchCommitTask != nil) {
            pendingPostCommitActivationBundleID = bid
            pendingSlotRefresh = true
            self.updateMenuBarFocusState()
            return
        }
        let isCommitting: Bool
        if case .committing = self.state.phase {
            isCommitting = true
        } else {
            isCommitting = false
        }
        if LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
            isLauncherVisible: !LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
                isPhaseHidden: self.state.phase == .hidden,
                isGridMode: self.state.isGridMode
            ),
            isCommitting: isCommitting,
            isLaunchCommitInFlight: self.launchCommitTask != nil,
            isLaunchingScene: self.sceneLaunchTask != nil,
            isProfileMenuOpen: self.state.isProfileMenuOpen,
            isGridContextMenuOpen: self.state.gridState.isContextMenuOpen,
            activatedAt: activatedAt,
            lastSummonAt: self.lastSummonUptime
        ) {
            self.dismissActiveLauncherForExternalClick()
        }
        let canAutoSwitch: Bool
        if self.state.isGridMode {
            canAutoSwitch = false
        } else {
            switch self.state.phase {
            case .hidden, .committing:
                canAutoSwitch = true
            case .idle, .hovering, .previewing:
                canAutoSwitch = false
            }
        }
        if canAutoSwitch {
            pendingPostCommitActivationBundleID = nil
            self.applyFrontmostAutoSwitch(for: bid)
        } else {
            if let deferred = LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: bid,
                selfBundleID: Bundle.main.bundleIdentifier,
                canAutoSwitch: canAutoSwitch
            ) {
                pendingPostCommitActivationBundleID = deferred
            }
            self.autoSwitcher.noteFrontmostApp(bid)
        }
        let isCommittingPhase: Bool
        if case .committing = self.state.phase {
            isCommittingPhase = true
        } else {
            isCommittingPhase = false
        }
        let isWheelVisible = self.state.phase != .hidden && !self.state.isGridMode
        if LauncherSlotRefreshPolicy.shouldDeferActivationRefresh(
            isLaunchCommitInFlight: self.launchCommitTask != nil || isCommittingPhase,
            isGridMode: self.state.isGridMode,
            isWheelVisible: isWheelVisible
        ) {
            pendingSlotRefresh = true
        } else {
            self.refreshSlots()
        }
        self.updateMenuBarFocusState()
    }

    // MARK: - Slot refresh

    /// System processes that emit `didActivateApplicationNotification` during
    /// lock / unlock / Mission Control / Spotlight but aren't real apps the
    /// user can switch into. Filtered both at record time (above) and at
    /// rank time (below) so stale entries recorded before the activation-
    /// policy gate landed don't keep haunting the MFU.
    private static var systemBundleBlocklist: Set<String> {
        UsageInsights.systemBundleBlocklist
    }

    nonisolated private static let systemBundleBlocklistKeys: Set<String> = GridState.normalizedBundleIDKeys(
        UsageInsights.systemBundleBlocklist
    )

    nonisolated private static func normalizedBundleKey(_ bundleID: String) -> String? {
        GridState.normalizedBundleIDKey(bundleID)
    }

    nonisolated private static func isBlocklistedSystemBundleID(_ bundleID: String) -> Bool {
        guard let key = normalizedBundleKey(bundleID) else { return false }
        return systemBundleBlocklistKeys.contains(key)
    }

    /// Refresh the wheel slots after usage history is cleared from Settings
    /// or Diagnostics so auto-filled slots update immediately.
    func refreshSlotsAfterUsageReset() {
        NotificationCenter.default.post(name: Self.usageHistoryDidResetNotification, object: nil)
        let isCommittingPhase: Bool
        if case .committing = state.phase {
            isCommittingPhase = true
        } else {
            isCommittingPhase = false
        }
        let isWheelVisible = state.phase != .hidden && !state.isGridMode
        if LauncherSlotRefreshPolicy.shouldDeferActivationRefresh(
            isLaunchCommitInFlight: launchCommitTask != nil || isCommittingPhase,
            isGridMode: state.isGridMode,
            isWheelVisible: isWheelVisible
        ) {
            pendingSlotRefresh = true
            return
        }
        refreshSlots()
    }

    private func refreshSlots() {
        PerfSignpost.measure("refreshSlots") { refreshSlotsBody() }
    }

    /// Compute the active profile's live radial wheel snapshot using the exact
    /// same slot placement, dynamic slot count, and frequency-ranked OKLCH
    /// conflict resolution shown on the live wheel. Read-only: does not mutate
    /// `UsageStore` or switch apps.
    /// Pass `runningDockBundleIDs` to reuse a scan the caller already made.
    /// Pass `cachedColorsOnly: true` on UI-opening hot paths to read only
    /// in-memory caches without synchronous icon decoding, colour extraction,
    /// or LaunchServices/Bundle name lookup on `@MainActor`.
    func wheelSnapshot(
        profile: BindingProfile? = nil,
        runningDockBundleIDs: [String]? = nil,
        cachedColorsOnly: Bool = false
    ) -> WheelSlotSnapshot {
        let selected = profile ?? prefs.activeProfile
        let runningBundleIDs = selected.slotSource == .runningDockApps
            ? (runningDockBundleIDs ?? Self.orderedRunningDockBundleIDs())
            : []
        let usageRecords = usageStore.allRecords()
        let usageNames: [String: String]
        if cachedColorsOnly {
            var map: [String: String] = [:]
            map.reserveCapacity(usageRecords.count)
            for record in usageRecords {
                let bid = record.app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = record.app.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !bid.isEmpty, !name.isEmpty, name != bid else { continue }
                if map[bid] == nil {
                    map[bid] = name
                }
            }
            usageNames = map
        } else {
            usageNames = [:]
        }
        return WheelSlotResolver.resolve(
            slotCount: selected.slotCount,
            frequencyProfile: selected.frequencyProfile,
            pinnedBundleIDs: selected.pinnedBundleIDs,
            usageRecords: usageRecords,
            identityOverride: {
                ProfileCardModel.resolvedIdentityOverride(
                    for: $0,
                    in: selected.identityOverrides
                )
            },
            appRef: { [self] bundleID in
                if cachedColorsOnly {
                    let resolved = WheelSlotNameWarmupPolicy.resolvedCachedName(
                        for: bundleID,
                        nameCache: self.nameCache,
                        runningNames: [:],
                        usageNames: usageNames
                    ) ?? bundleID
                    return AppRef(bundleID: bundleID, name: resolved)
                }
                return self.appRef(forBundleID: bundleID)
            },
            extractColor: { [self] bundleID in
                guard let key = Self.normalizedBundleKey(bundleID) else { return nil }
                if let cached = self.identityColorCache[key] {
                    return cached
                }
                if cachedColorsOnly {
                    return nil
                }
                // No icon yet (pinned app not installed) stays uncached.
                guard let icon = AppIconResolver.icon(for: bundleID) else { return nil }
                let extracted = self.extractor.extract(from: icon)
                self.identityColorCache[key] = .some(extracted)
                return extracted
            },
            resolver: resolver,
            blocklist: Self.systemBundleBlocklist,
            slotSource: selected.slotSource,
            runningBundleIDs: runningBundleIDs,
            spatialMemoryMode: selected.isSpatialMemoryActive
        )
    }

    /// True when `identityColorCache` already holds a resolved entry (including
    /// a cached `nil` for greyscale icons) for `bundleID`.
    func hasCachedIdentityColor(for bundleID: String) -> Bool {
        guard let key = Self.normalizedBundleKey(bundleID) else { return false }
        return identityColorCache[key] != nil
    }

    /// True when `identityColorCache` holds a non-nil chromatic colour (not a cached greyscale `nil`).
    func hasCachedChromaticIdentityColor(for bundleID: String) -> Bool {
        guard let key = Self.normalizedBundleKey(bundleID) else { return false }
        if case .some(.some) = identityColorCache[key] { return true }
        return false
    }

    /// Merge off-main extracted identity colours into `identityColorCache`
    /// without overwriting existing entries, so subsequent `wheelSnapshot`
    /// calls immediately return warm OKLCH colours.
    func seedIdentityColorCache(_ colors: [String: IdentityColor?]) {
        for (bundleID, color) in colors {
            guard let key = Self.normalizedBundleKey(bundleID),
                  identityColorCache[key] == nil
            else { continue }
            identityColorCache.updateValue(color, forKey: key)
        }
    }

    private func recordCachedName(
        _ rawName: String?,
        for bundleID: String,
        overwriteExisting: Bool = true
    ) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = WheelSlotNameWarmupPolicy.normalizedDisplayName(rawName, for: key) else {
            return
        }
        guard overwriteExisting || !WheelSlotNameWarmupPolicy.hasCachedName(for: key, in: nameCache) else {
            return
        }
        let staleVariantKeys = nameCache.keys.filter { existingKey in
            existingKey != key && LauncherActionArcAnchorPolicy.bundleIDsMatch(existingKey, key)
        }
        for staleKey in staleVariantKeys {
            nameCache.removeValue(forKey: staleKey)
        }
        if nameCache[key] != normalized {
            nameCache[key] = normalized
        }
    }

    /// True when `nameCache` already holds a non-empty, non-placeholder resolved display name for `bundleID`.
    func hasCachedName(for bundleID: String) -> Bool {
        WheelSlotNameWarmupPolicy.hasCachedName(for: bundleID, in: nameCache)
    }

    /// Merge off-main resolved localized display names into `nameCache` without
    /// overwriting existing non-empty entries, so subsequent `wheelSnapshot` calls
    /// immediately return localized names.
    func seedNameCache(_ names: [String: String]) {
        for (rawBundleID, rawName) in names {
            recordCachedName(rawName, for: rawBundleID, overwriteExisting: false)
        }
    }

    private func refreshSlotsBody() {
        // Wheel slots aren't visible while the ALL grid is on — defer
        // the work so the activation observer doesn't churn through
        // identity-color extraction during a grid session, and replay
        // once ALL exits.
        guard !state.isGridMode else {
            pendingSlotRefresh = true
            return
        }
        pendingSlotRefresh = false
        lastSlotsPrefsFingerprint = SlotsPrefsFingerprint(prefs: prefs)
        // Scan running apps once and share the snapshot across the active
        // wheel, the cross-profile layout envelope, and slot run-state lookup.
        let needsRunningScan = prefs.activeProfile.slotSource == .runningDockApps
            || prefs.profiles.contains { $0.slotSource == .runningDockApps }
        let runningAppsSnapshot = needsRunningScan ? NSWorkspace.shared.runningApplications : nil
        if let runningAppsSnapshot {
            for app in runningAppsSnapshot {
                guard let bid = GridState.normalizedLiveRegularBundleID(app),
                      let rawName = app.localizedName
                else { continue }
                recordCachedName(rawName, for: bid)
            }
        }
        let runningDockBundleIDs = runningAppsSnapshot.map { Self.orderedRunningDockBundleIDs(from: $0) } ?? []
        let snapshot = wheelSnapshot(
            runningDockBundleIDs: runningDockBundleIDs,
            cachedColorsOnly: true
        )
        let displayN = snapshot.displaySlotCount

        if state.slotCount != displayN {
            state.slotCount = displayN
        }
        refreshLayoutEnvelope(activeDisplayCount: displayN, runningDockBundleIDs: runningDockBundleIDs)
        refitOnboardingAnchorIfNeeded()

        let showsPinState = prefs.activeProfile.slotSource == .usageAndPins
        // Reuse the running-app snapshot only when `.runningDockApps` already
        // paid for `NSWorkspace.shared.runningApplications`. On `.usageAndPins`
        // profiles, targeted per-slot `runningApplications(withBundleIdentifier:)`
        // lookups (~155 µs) stay ~30× faster than scanning every process (~4.8 ms).
        let liveRunningKeys = runningAppsSnapshot.map { Self.liveRunningBundleIDKeys(from: $0) }
        let nextSlots: [HaloSlot] = snapshot.slots.map { slot in
            if let app = slot.app {
                let isRunning: Bool
                if let liveRunningKeys {
                    isRunning = NSWorkspaceArcRuntime.containsBundleID(
                        app.bundleID,
                        inNormalizedKeys: liveRunningKeys
                    )
                } else {
                    isRunning = NSRunningApplication.haloLiveInstance(forBundleID: app.bundleID) != nil
                }
                let runState: HaloSlot.RunState = isRunning ? .running : .launchable
                return HaloSlot(
                    id: slot.index,
                    app: app,
                    identityColor: slot.identityColor,
                    runState: runState,
                    isPinned: showsPinState && slot.isPinned
                )
            }
            return HaloSlot.emptySlot(id: slot.index, fallback: slot.identityColor)
        }
        if state.slots != nextSlots {
            state.slots = nextSlots
        }
        state.reconcileSelectionAndArcAfterSlotUpdate()
        syncActiveArcRunningStateFromLiveTarget()

        // Pre-warm cold wheel slot icons, uncached OKLCH identity colours, and
        // uncached localized display names off-main so `refreshSlotsBody()` never
        // blocks `@MainActor` with synchronous icon decoding, dominant-colour
        // extraction, or LaunchServices/Bundle I/O.
        let missingColorBundleIDs = WheelSlotColorWarmupPolicy.missingColorBundleIDs(
            in: snapshot,
            identityOverrides: prefs.activeProfile.identityOverrides,
            isCached: { self.hasCachedIdentityColor(for: $0) }
        )
        let missingNameBundleIDs = WheelSlotNameWarmupPolicy.missingNameBundleIDs(
            in: snapshot,
            hasCachedName: { self.hasCachedName(for: $0) }
        )
        var seenCold: Set<String> = []
        var coldSlotBundleIDs: [String] = []
        for slot in state.slots {
            guard let bid = slot.app?.bundleID,
                  AppIconResolver.cachedIcon(for: bid) == nil,
                  inFlightIconWarmupTasks[bid] == nil,
                  seenCold.insert(bid).inserted
            else { continue }
            coldSlotBundleIDs.append(bid)
        }
        cancelSlotIconWarmup()
        if (!coldSlotBundleIDs.isEmpty || !missingColorBundleIDs.isEmpty || !missingNameBundleIDs.isEmpty)
            && LauncherSuspendPolicy.shouldStartIconWarmup(isSystemSuspended: isSystemSuspended) {
            let generation = slotWarmupGeneration
            let targetProfileID = prefs.activeProfileID
            let targetRunningDockBundleIDs = runningDockBundleIDs
            let coldIconsToWarm = coldSlotBundleIDs
            let colorsToWarm = missingColorBundleIDs
            let namesToWarm = missingNameBundleIDs
            slotIconWarmupTask = Task { @MainActor [weak self] in
                let worker = Task.detached(priority: .userInitiated) { () -> (colors: [String: IdentityColor?], names: [String: String]) in
                    var extracted: [String: IdentityColor?] = [:]
                    if !colorsToWarm.isEmpty {
                        let extractor = DominantColorExtractor()
                        extracted.reserveCapacity(colorsToWarm.count)
                        for bid in colorsToWarm {
                            if Task.isCancelled { return (extracted, [:]) }
                            guard let cg = AppIconResolver.cachedCGIcon(for: bid)
                                ?? AppIconResolver.cgIcon(for: bid)
                            else { continue }
                            extracted.updateValue(extractor.extract(from: cg), forKey: bid)
                        }
                    }
                    var resolvedNames: [String: String] = [:]
                    if !namesToWarm.isEmpty {
                        resolvedNames.reserveCapacity(namesToWarm.count)
                        for bid in namesToWarm {
                            if Task.isCancelled { return (extracted, resolvedNames) }
                            guard let url = AppIconResolver.applicationURL(for: bid) else { continue }
                            let rawName = AppIconResolver.localizedAppName(for: url)
                            if let localizedName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                                rawName,
                                for: bid
                            ) {
                                resolvedNames[bid] = localizedName
                            }
                        }
                    }
                    for bid in coldIconsToWarm {
                        if Task.isCancelled { return (extracted, resolvedNames) }
                        if AppIconResolver.cachedIcon(for: bid) == nil {
                            AppIconResolver.prefetchIcon(bundleID: bid)
                        }
                    }
                    return (extracted, resolvedNames)
                }
                let result = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard let self,
                      !Task.isCancelled,
                      self.slotWarmupGeneration == generation,
                      !self.isSystemSuspended
                else { return }
                self.slotIconWarmupTask = nil
                let extracted = result.colors
                let resolvedNames = result.names
                guard !extracted.isEmpty || !resolvedNames.isEmpty else { return }
                if !extracted.isEmpty {
                    self.seedIdentityColorCache(extracted)
                }
                var effectiveResolvedNames: [String: String] = [:]
                if !resolvedNames.isEmpty {
                    self.seedNameCache(resolvedNames)
                    effectiveResolvedNames.reserveCapacity(resolvedNames.count)
                    for (rawBid, rawName) in resolvedNames {
                        let bid = rawBid.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !bid.isEmpty else { continue }
                        if let existing = WheelSlotNameWarmupPolicy.resolvedCachedName(
                            for: bid,
                            nameCache: self.nameCache,
                            runningNames: [:],
                            usageNames: [:]
                        ) {
                            effectiveResolvedNames[bid] = existing
                        } else if let normalized = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                            rawName,
                            for: bid
                        ) {
                            effectiveResolvedNames[bid] = normalized
                        }
                    }
                }
                guard !self.state.isGridMode,
                      self.prefs.activeProfileID == targetProfileID
                else { return }

                let colorUpdates: [Int: IdentityColor]
                if !extracted.isEmpty {
                    let refreshed = self.wheelSnapshot(
                        runningDockBundleIDs: targetRunningDockBundleIDs,
                        cachedColorsOnly: true
                    )
                    let currentColorSlots = self.state.slots.map {
                        WheelSlotColorWarmupPolicy.SlotColorState(
                            slotID: $0.id,
                            bundleID: $0.app?.bundleID,
                            identityColor: $0.identityColor
                        )
                    }
                    colorUpdates = WheelSlotColorWarmupPolicy.resolvedColorUpdates(
                        currentSlots: currentColorSlots,
                        refreshedSnapshot: refreshed
                    )
                } else {
                    colorUpdates = [:]
                }

                let nameUpdates: [Int: String]
                if !effectiveResolvedNames.isEmpty {
                    let currentNameSlots = self.state.slots.map {
                        WheelSlotNameWarmupPolicy.SlotNameState(
                            slotID: $0.id,
                            bundleID: $0.app?.bundleID,
                            appName: $0.app?.name
                        )
                    }
                    nameUpdates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
                        currentSlots: currentNameSlots,
                        resolvedNames: effectiveResolvedNames
                    )
                } else {
                    nameUpdates = [:]
                }

                guard !colorUpdates.isEmpty || !nameUpdates.isEmpty else { return }
                self.state.applyWarmupSlotUpdates(
                    colorUpdates: colorUpdates,
                    nameUpdates: nameUpdates
                )
            }
        }
    }

    private func cancelSlotIconWarmup() {
        slotWarmupGeneration &+= 1
        slotIconWarmupTask?.cancel()
        slotIconWarmupTask = nil
    }

    private func cancelAllIconWarmupTasks() {
        let tasks = inFlightIconWarmupTasks.values.map(\.task)
        inFlightIconWarmupTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    /// Deduplicate concurrent background `NSImage` warmups (for example when
    /// `didLaunch` and `didActivate` fire back-to-back for the same app).
    private func enqueueIconWarmup(bundleID: String, url: URL?) {
        guard LauncherSuspendPolicy.shouldStartIconWarmup(isSystemSuspended: isSystemSuspended) else {
            return
        }
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty,
              AppIconResolver.cachedIcon(for: bid) == nil,
              inFlightIconWarmupTasks[bid] == nil
        else { return }
        let warmupID = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.inFlightIconWarmupTasks[bid]?.id == warmupID {
                    self.inFlightIconWarmupTasks.removeValue(forKey: bid)
                }
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return }
                AppIconResolver.prefetchIcon(bundleID: bid, url: url)
            }
            await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
        inFlightIconWarmupTasks[bid] = (id: warmupID, task: task)
    }

    private func refreshLayoutEnvelope(activeDisplayCount: Int? = nil, runningDockBundleIDs: [String]? = nil) {
        let hasDynamicProfile = prefs.profiles.contains { $0.slotSource == .runningDockApps }
        let runningIDs = hasDynamicProfile ? (runningDockBundleIDs ?? Self.orderedRunningDockBundleIDs()) : []
        let computed = WheelSlotResolver.maxEnvelopeSlotCount(
            across: prefs.profiles,
            runningBundleIDs: runningIDs,
            blocklist: Self.systemBundleBlocklist
        )
        let envelope = max(activeDisplayCount ?? state.slotCount, computed)
        if state.layoutEnvelopeSlotCount != envelope {
            state.layoutEnvelopeSlotCount = envelope
        }
    }

    private func appRef(forBundleID id: String) -> AppRef {
        let name = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: id,
            nameCache: nameCache,
            runningNames: [:],
            usageNames: [:]
        )
            ?? lookupAppName(bundleID: id)
            ?? id
        return AppRef(bundleID: id, name: name)
    }

    private func lookupAppName(bundleID: String) -> String? {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let url = AppIconResolver.applicationURL(for: key)
        else { return nil }
        let rawName = AppIconResolver.localizedAppName(for: url)
        guard let normalized = WheelSlotNameWarmupPolicy.normalizedDisplayName(rawName, for: key) else {
            return nil
        }
        recordCachedName(normalized, for: key)
        return normalized
    }

    // MARK: - Hotkey handlers

    private func screenContainingCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        return RadialPanelFrame.screenIndex(containing: mouse, in: screens.map(\.frame))
            .map { screens[$0] }
            ?? NSScreen.main
            ?? screens.first
    }

    private func resolvedHeldSummonModifiers(
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool
    ) -> HotkeyModifiers {
        let isHotkeyHeld = hotkey?.isHoldEngaged ?? false
        let isDoubleTapHeld = doubleTapMonitor?.isHolding ?? false
        if !residualHeldSummonModifiers.isEmpty {
            residualHeldSummonModifiers = WheelKeyRouting.remainingSessionSummonModifiers(
                sessionModifiers: residualHeldSummonModifiers,
                hasCommand: hasCommand,
                hasControl: hasControl,
                hasOption: hasOption,
                hasShift: hasShift
            )
        }
        return WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: isHotkeyHeld,
            hotkeyModifiers: prefs.summonHotkey.modifiers,
            isDoubleTapHeld: isDoubleTapHeld,
            doubleTapTrigger: prefs.doubleTapTrigger,
            residualSessionModifiers: residualHeldSummonModifiers,
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption,
            hasShift: hasShift
        )
    }

    private func summon(trigger: SummonTriggerSource = .hotkey) {
        HaloLog.summon.info("summon position=\(self.prefs.summonPosition.rawValue)")
        let origin: CGPoint?
        switch prefs.summonPosition {
        case .mouse:
            origin = nil  // window picks up mouse pos
        case .center:
            let frame = screenContainingCursor()?.visibleFrame ?? .zero
            origin = CGPoint(x: frame.midX, y: frame.midY)
        }
        let source: String
        let triggerModifiers: HotkeyModifiers
        switch trigger {
        case .hotkey:
            source = "hotkey"
            triggerModifiers = prefs.summonHotkey.modifiers
        case .doubleTap:
            source = "doubleTap"
            triggerModifiers = WheelKeyRouting.doubleTapTriggerModifiers(prefs.doubleTapTrigger)
        }
        summonWheel(at: origin, source: source, summonModifiers: triggerModifiers)
    }

    /// Shared summon path for the hotkey / double-tap and the menu bar.
    private func summonWheel(
        at origin: CGPoint?,
        source: String,
        summonModifiers: HotkeyModifiers = []
    ) {
        guard !LauncherSummonGate.shouldSuppressSummon(
            hasModalWindow: NSApp?.modalWindow != nil,
            isProfileMenuOpen: state.isProfileMenuOpen,
            isGridContextMenuOpen: state.gridState.isContextMenuOpen,
            isCapturingHotkey: isCapturingHotkey
        ) else {
            return
        }
        sessionSummonModifiers = summonModifiers
        residualHeldSummonModifiers = summonModifiers
        if LauncherWelcomeCoordinationPolicy.shouldDismissWelcomeOnSummon(
            isWelcomePresented: welcome.isPresented
        ) {
            welcome.dismiss(animated: false)
        }
        if LauncherAccessibilityGuidePolicy.shouldCancelOnLauncherTransition(isWheelSummon: true) {
            accessibilityGuide.cancel()
        }
        HaloLog.summon.debug("summon source=\(source)")
        let recoveredFromSuspend = systemSuspendState.clearAll()
        syncDoubleTapMonitorRunningState()
        if recoveredFromSuspend {
            pendingDisplayTopologyCheck = true
        }
        if pendingRunningAppsChangeNotification {
            pendingRunningAppsChangeNotification = false
            NotificationCenter.default.post(name: Self.runningDockAppsDidChangeNotification, object: nil)
        }
        if artworkProfileID == nil {
            loadArtwork(for: prefs.activeProfileID)
        }
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        // Slots are kept current by the activation observer and by prefs
        // changes; we don't need to re-extract dominant colors here — that
        // burns ~100ms/icon and makes Halo feel sluggish.
        // Always start a summon on layer 1 (the wheel), even if the
        // last session ended on the ALL grid. The user can Tab back
        // into ALL after summon if they want it.
        let wasGridMode = state.isGridMode
        if wasGridMode {
            grid.dismissForWheelResummon()
            // Sync slots in case the user pinned/unpinned apps via ⌘P or the
            // ALL context menu while `refreshSlotsBody` was deferred during grid mode.
            refreshSlots()
        } else if pendingSlotRefresh {
            refreshSlots()
        }
        suppressNextHoldRelease = false
        hideActiveArc(for: .wheelResummon)
        input.syncShiftState()
        lastSummonUptime = ProcessInfo.processInfo.systemUptime
        window.summon(at: origin, preservingFrontAppContext: wasGridMode)
        applyFrontmostHighlight()
        if prefs.showAllProfile {
            prefetchRunningIDs()
        } else {
            cancelPendingRunningIDsPrefetch()
        }
        input.resetScrollAccumulator()
        onboarding.showIfNeeded(
            over: window.panel,
            trigger: prefs.doubleTapTrigger,
            anchorRectProvider: { [weak self] panel in
                guard let self else { return panel.frame }
                let discLayout = RadialGeometry.liveRingLayout(slotCount: self.state.slotCount)
                let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: self.state.effectiveEnvelopeSlotCount)
                return OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: panel.frame,
                    discDiameter: discLayout.discDiameter,
                    wheelScale: self.state.wheelScale,
                    hasProfileStrip: self.state.profilePills.count > 1,
                    edgeAnchor: self.state.edgeAnchor,
                    canvasDiameter: envelopeLayout.totalDiameter,
                    visibleBounds: self.state.visibleCanvasBounds
                )
            }
        )
        lastOnboardingAnchorSnapshot = currentOnboardingAnchorSnapshot()
        SoundEffectPlayer.shared.play(.summon)
    }

    private func currentOnboardingAnchorSnapshot() -> OnboardingAnchorSnapshot {
        OnboardingAnchorSnapshot(
            slotCount: state.slotCount,
            effectiveEnvelopeSlotCount: state.effectiveEnvelopeSlotCount,
            hasProfileStrip: state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor
        )
    }

    private func dismissOnboardingOverlay() {
        lastOnboardingAnchorSnapshot = nil
        onboarding.dismiss()
    }

    private func refitOnboardingAnchorIfNeeded() {
        let next = currentOnboardingAnchorSnapshot()
        if OnboardingAnchorSyncPolicy.shouldRefit(
            previous: lastOnboardingAnchorSnapshot,
            next: next,
            isWheelVisible: state.phase != .hidden,
            isGridMode: state.isGridMode
        ) {
            onboarding.refitToAnchor()
        }
        if lastOnboardingAnchorSnapshot != nil {
            lastOnboardingAnchorSnapshot = next
        }
    }

    /// When Settings → Navigation → Highlight frontmost on summon is on,
    /// store the frontmost app's pinned slot as the scroll anchor so a
    /// single scroll tick lands on it. Does NOT write to `state.phase` —
    /// the 1/60s gap between this synchronous seed and the first cursor
    /// poll would otherwise drive the 0.14s sector animation through an
    /// unrelated slot before settling under the cursor (visible as a
    /// brief "next slot lights up" flash). The "highlight" is therefore
    /// virtual: it influences scroll routing only, never rendering.
    private func applyFrontmostHighlight() {
        // Search the rendered slots (pinned + freq-filled) rather than
        // only the pinned array — otherwise a frontmost app that's
        // showing up via the frequency model gets ignored and the
        // anchor falls back to slot 0. Prefer the synchronously captured
        // `summonOriginBundleID` over the cached `lastFrontmostBundleID`,
        // and store the matching slot's stable `slot.id`.
        state.scrollAnchor = LauncherScrollAnchorPolicy.resolveAnchor(
            highlightEnabled: prefs.highlightFrontmostOnSummon,
            summonOriginBundleID: state.summonOriginBundleID,
            lastFrontmostBundleID: lastFrontmostBundleID,
            slotCount: state.slotCount,
            slots: state.slots
        )
    }

    private func summonFromMenu() {
        // Use the screen where the mouse currently lives so multi-display users
        // see Halo where they expect it.
        let frame = screenContainingCursor()?.visibleFrame ?? .zero
        summonWheel(at: CGPoint(x: frame.midX, y: frame.midY), source: "menu")
    }

    private func loadArtwork(for id: UUID) {
        if artworkProfileID == id, artworkLoad != nil, artworkCache.artwork(for: id) == nil {
            return
        }
        artworkLoad?.cancel()
        artworkLoad = nil
        artworkProfileID = id

        switch ProfileArtworkTransition.resolve(
            for: id,
            currentArtwork: state.artwork,
            cache: artworkCache
        ) {
        case .keepCurrent:
            return
        case .applyCached(let cached):
            window.setArtwork(cached)
            return
        case .resetToDefaultAndLoad:
            window.setArtwork(StudioArtwork())
        case .loadWithoutReset:
            break
        }

        artworkLoad = Task { [weak self, studioStorage] in
            let nextArtwork: StudioArtwork
            let didLoadFromStorage: Bool
            do {
                let theme = try await studioStorage.load(id)
                if theme == StudioTheme() {
                    nextArtwork = StudioArtwork()
                } else {
                    nextArtwork = try await studioStorage.artwork(for: theme)
                }
                didLoadFromStorage = true
            } catch {
                HaloLog.settings.info("Studio artwork unavailable, using built-in appearance")
                nextArtwork = StudioArtwork()
                didLoadFromStorage = false
            }
            guard let self, !Task.isCancelled else { return }
            if self.artworkProfileID == id {
                self.artworkLoad = nil
            }
            guard self.artworkProfileID == id,
                  self.prefs.activeProfileID == id,
                  self.prefs.profiles.contains(where: { $0.id == id }) else { return }
            if didLoadFromStorage {
                self.artworkCache.store(nextArtwork, for: id)
            }
            if !self.state.artwork.visuallyEquals(nextArtwork) {
                self.window.setArtwork(nextArtwork)
            }
        }
    }

    /// Dismiss an active Wheel or ALL overlay without restoring
    /// `previousFrontApp`, so clicking or opening Halo's own secondary windows
    /// (Settings, Studio, Practice, Welcome, Pin Picker) or launching a scene
    /// from the menu bar never leaves a `.popUpMenu` launcher floating on top
    /// or yanks focus back to the pre-summon app.
    @discardableResult
    private func dismissActiveLauncherForLocalWindow(
        dismissWelcome: Bool = true,
        restoreAccessoryPolicy: Bool = true
    ) -> NSRunningApplication? {
        if LauncherWelcomeCoordinationPolicy.shouldDismissWelcome(
            isWelcomePresented: welcome.isPresented,
            isReplayingWelcome: !dismissWelcome
        ) {
            welcome.dismiss(animated: false, restoreAccessoryPolicy: restoreAccessoryPolicy)
        }
        if LauncherAccessibilityGuidePolicy.shouldCancelOnLauncherTransition(isLocalWindowOpen: true) {
            accessibilityGuide.cancel()
        }
        cancelActiveProfileContextMenu()
        grid?.cancelActiveContextMenu()
        cancelPendingRunningCommit()
        cancelPendingRunningIDsPrefetch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        guard state.phase != .hidden || state.isGridMode else { return nil }
        HaloLog.summon.debug("dismiss launcher for local window interaction")
        cancelPendingLaunchCommit()
        hotkey?.resetHoldState()
        doubleTapMonitor?.resetState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        dismissOnboardingOverlay()
        input.resetScrollAccumulator()
        state.scrollAnchor = nil
        hideActiveArc(for: .localWindowDismiss)
        if state.isGridMode {
            return grid.dismissForExternalAction()
        }
        return window.dismiss(animated: true, restorePreviousFront: false)
    }

    /// Dismiss an active Wheel or ALL overlay after an external mouse click
    /// (outside the Wheel on any display, or on another display while ALL is
    /// open) without restoring `previousFrontApp`, so the newly clicked app
    /// keeps focus instead of having focus yanked back to the pre-summon app.
    private func dismissActiveLauncherForExternalClick() {
        cancelActiveProfileContextMenu()
        grid?.cancelActiveContextMenu()
        cancelPendingRunningCommit()
        cancelPendingRunningIDsPrefetch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        guard state.phase != .hidden || state.isGridMode else { return }
        HaloLog.summon.debug("dismiss launcher for external click")
        cancelPendingLaunchCommit(discardDeferredActivation: false)
        hotkey?.resetHoldState()
        doubleTapMonitor?.resetState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        dismissOnboardingOverlay()
        input?.resetScrollAccumulator()
        state.scrollAnchor = nil
        hideActiveArc(for: .externalClickDismiss)
        if state.isGridMode {
            preserveDeferredActivationOnGridDismiss = true
            defer { preserveDeferredActivationOnGridDismiss = false }
            grid?.dismissForExternalAction()
            return
        }
        window?.dismiss(animated: true, restorePreviousFront: false)
    }

    func openStudio() {
        guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        ) else { return }
        handleSystemForegroundRecoveryIfNeeded()
        dismissActiveLauncherForLocalWindow(restoreAccessoryPolicy: false)
        if studioWindow == nil {
            studioWindow = StudioWindowController(prefs: prefs, storage: studioStorage,
                activity: state.studioActivity, snapshot: { [unowned self] profile, runningDockBundleIDs in
                    self.wheelSnapshot(
                        profile: profile,
                        runningDockBundleIDs: runningDockBundleIDs,
                        cachedColorsOnly: true
                    )
                }, applied: { [weak self] id, artwork in
                    guard let self, self.prefs.profiles.contains(where: { $0.id == id }) else { return }
                    self.artworkCache.store(artwork, for: id)
                    if self.artworkProfileID == id {
                        self.artworkLoad?.cancel()
                        self.artworkLoad = nil
                    }
                    if self.prefs.activeProfileID == id {
                        self.artworkLoad?.cancel()
                        self.artworkLoad = nil
                        self.artworkProfileID = id
                        self.window?.setArtwork(artwork)
                    }
                    NotificationCenter.default.post(
                        name: Self.studioArtworkDidChangeNotification,
                        object: nil,
                        userInfo: [Self.studioArtworkProfileIDUserInfoKey: id]
                    )
                })
        }
        studioWindow?.show()
    }

    func openPractice() {
        guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        ) else { return }
        handleSystemForegroundRecoveryIfNeeded()
        dismissActiveLauncherForLocalWindow(restoreAccessoryPolicy: false)
        PracticeWindowController.shared.show(prefs: prefs)
    }

    @discardableResult
    func openSettings(
        focusing section: SettingsSection? = nil,
        actionsBundleID: String? = nil
    ) -> Bool {
        guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        ) else { return false }
        handleSystemForegroundRecoveryIfNeeded()
        if lastFrontmostBundleID == nil, let front = currentNonHaloFrontmostBundleID() {
            lastFrontmostBundleID = front
        }
        dismissActiveLauncherForLocalWindow(restoreAccessoryPolicy: false)
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(prefs: prefs)
        }
        if let section,
           LauncherSecondaryWindowActionPolicy.shouldRequestSettingsFocus(didOpenSecondaryWindow: true) {
            SettingsFocusCoordinator.shared.requestFocus(section, bundleID: actionsBundleID)
        }
        settingsWindowController?.show()
        return true
    }

    /// Route Dock/Finder reopens through `LauncherReopenPolicy` so an active
    /// app-modal dialog stays undisturbed, an active Welcome Guide or existing /
    /// minimized secondary window (Studio, Practice, Pin Picker, Settings) is
    /// focused naturally by AppKit, and Settings opens only when Halo has no
    /// open or minimized windows.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let action = LauncherReopenPolicy.resolve(
            hasModalWindow: sender.modalWindow != nil,
            isWelcomePresented: welcome.isPresented,
            hasVisibleWindows: flag,
            hasSecondaryWindow: SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: nil,
                in: sender.windows,
                includeMiniaturized: true
            )
        )
        switch action {
        case .ignore, .focusExisting:
            break
        case .openSettings:
            openSettings()
        }
        return LauncherReopenPolicy.shouldReturnTrueToAppKit(for: action)
    }

    /// Hotkey hold-release path. The wheel uses release-to-commit
    /// (slot under cursor launches when the user lets go), but the
    /// grid is Launchpad-style browsing — the user needs the hand free
    /// to mouse around or arrow-key into a cell. Releasing the trigger
    /// in grid mode is a no-op: ESC, click-outside (handled by the
    /// grid view), Return, or clicking a cell are the dismiss paths.
    private func commitFromHold() {
        if !residualHeldSummonModifiers.isEmpty {
            let flags = NSEvent.modifierFlags
            residualHeldSummonModifiers = WheelKeyRouting.remainingSessionSummonModifiers(
                sessionModifiers: residualHeldSummonModifiers,
                hasCommand: flags.contains(.command),
                hasControl: flags.contains(.control),
                hasOption: flags.contains(.option),
                hasShift: flags.contains(.shift)
            )
        }
        if state.isGridMode || state.isProfileMenuOpen { return }
        if suppressNextHoldRelease {
            suppressNextHoldRelease = false
            return
        }
        commitSelection()
    }

    private func prepareForLauncherCommit(cancelPendingGridCommit: Bool) {
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        cancelPendingRunningIDsPrefetch()
        if cancelPendingGridCommit {
            grid?.cancelPendingCommit()
        }
        arc?.cancelPendingWindowRaise()
        hotkey?.resetHoldState()
        doubleTapMonitor?.resetState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        // Tear down the first-summon onboarding chip as soon as the user
        // commits — the lesson is over, no need to keep the hint floating.
        dismissOnboardingOverlay()
        input.resetScrollAccumulator()
        state.scrollAnchor = nil
    }

    private func commitSelection() {
        guard state.phase != .hidden || state.isGridMode else { return }

        // Grid mode (built-in ALL profile): resolve before running teardown so
        // empty keep-open commits (active search, Running-Only, or initial load)
        // and duplicate triggers during an in-flight `committingBundleID` fade
        // leave hotkey/onboarding/prefetch state and the active commit intact.
        if state.isGridMode {
            var didCommit = false
            grid.commitSelection(
                onWillCommit: {
                    didCommit = true
                    self.prepareForLauncherCommit(cancelPendingGridCommit: false)
                },
                onNoSelection: { self.cancel() }
            )
            if didCommit, !state.isGridMode {
                refreshSlots()
            }
            return
        }

        // Ignore repeat commits (Return/Space, hold-release, re-click, or
        // VoiceOver action) on a slot whose cold-launch dwell is already in
        // flight. Switching to a different slot, Esc, or switching profiles
        // still cancels the pending launch cleanly below.
        if launchCommitTask != nil,
           state.activeArc == nil,
           let committingSlot = launchCommitSlot,
           state.currentHoverSlot == committingSlot {
            if state.phase != .committing(committingSlot) {
                state.phase = .committing(committingSlot)
            }
            return
        }

        prepareForLauncherCommit(cancelPendingGridCommit: true)

        HaloLog.summon.debug("commit phase=\(String(describing: self.state.phase)) hover=\(String(describing: self.state.currentHoverSlot)) arc=\(self.state.activeArc != nil) chip=\(String(describing: self.state.arcHoverChip))")

        // Arc up. Priority:
        //   1. keyboard-selected window capsule → raise that window
        //   2. cursor on a chip → run the chip (arc commit)
        //   3. cursor on a slot → user changed their mind; dismiss the arc
        //      and fall through to the regular layer-1 slot commit
        //   4. nothing → cancel (handled by the existing layer-1 fallthrough)
        if let activeArc = state.activeArc {
            if let window = state.selectedArcWindow {
                arc.selectWindow(window.id, bundleID: activeArc.bundleID)
                return
            }
            if let chipIdx = state.arcHoverChip, activeArc.chips.indices.contains(chipIdx) {
                guard activeArc.isChipAvailable(at: chipIdx) else {
                    cancel()
                    return
                }
                arc.commitChip(chipIdx, arc: activeArc)
                return
            }
            // Drop the arc and let the layer-1 path below handle the slot.
            hideActiveArc(for: .layerOneCommitFallthrough)
        }
        guard let i = state.currentHoverSlot,
              let slot = state.slots.first(where: { $0.id == i })
        else {
            cancel()
            return
        }
        // Committing onto an empty slot → open a Pin picker so the user can
        // adopt this slot for a specific app (no switch happens this turn).
        guard let app = slot.app else {
            let canOpenSecondary = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                hasModalWindow: NSApp?.modalWindow != nil,
                isCapturingHotkey: isCapturingHotkey
            )
            switch LauncherEmptySlotCommitPolicy.resolve(
                canPinEmptySlot: prefs.activeProfile.canPinEmptySlot(at: i),
                canOpenSecondaryWindow: canOpenSecondary
            ) {
            case .openPinPicker:
                let fallbackApp = window.dismiss(animated: true)
                if !openPinPickerForEmptySlot(i) {
                    window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
                }
            case .cancelAndRestoreFocus:
                cancel()
            }
            return
        }

        SoundEffectPlayer.shared.play(.commit)
        state.phase = .committing(i)

        // If the app isn't running, mark the petal as launching, then
        // await the real `openApplication` outcome so a corrupt /
        // quarantined / moved bundle drops into shake-and-dismiss
        // instead of optimistic ripple-and-vanish. The Task suspends
        // while waiting; the main thread keeps drawing the fade-out.
        if slot.runState == .launchable {
            updateSlot(slotID: i) { $0.runState = .launching }
            let color = slot.identityColor
            let bundleID = app.bundleID
            let switcher = self.switcher
            let generation = launchCommitGeneration
            launchCommitSlot = i
            launchCommitTask = Task { @MainActor [weak self] in
                defer {
                    if let self, self.launchCommitGeneration == generation {
                        self.launchCommitTask = nil
                        self.launchCommitSlot = nil
                    }
                }
                // Hold Halo for ~0.9s so the spinner is visible even
                // when the launch resolves faster than that.
                async let dwell: () = Task.sleep(for: .milliseconds(900))
                async let outcome = switcher.switchToAsync(bundleID: bundleID)
                let result = await outcome
                _ = try? await dwell
                guard let self,
                      !Task.isCancelled,
                      self.launchCommitGeneration == generation,
                      self.state.phase == .committing(i),
                      !self.state.isGridMode
                else { return }
                if result == .failed {
                    self.updateSlot(slotID: i) { $0.runState = .failed }
                    await self.shakeAndDismiss(forSlot: i, generation: generation)
                } else {
                    self.window.fireRipple(color: color)
                    self.window.dismiss()
                }
            }
            return
        }

        // Running-app path: kick the fade-out BEFORE the switch so CoreAnimation
        // starts drawing immediately. The target app taking focus would yank
        // Halo off-screen otherwise, eating the fade.
        window.fireRipple(color: slot.identityColor)
        let fallbackApp = window.dismiss()
        let bundleID = app.bundleID
        let switcher = self.switcher
        let generation = runningCommitGeneration
        runningCommitTask = Task { @MainActor [weak self, switcher] in
            let outcome = await switcher.switchToAsync(bundleID: bundleID)
            guard let self,
                  !Task.isCancelled,
                  self.runningCommitGeneration == generation
            else { return }
            self.runningCommitTask = nil
            if outcome == .failed {
                HaloLog.switcher.info("running commit failed bundleID=\(bundleID)")
                self.window.restoreFallbackFrontApp(fallbackApp, requireHaloActive: true)
            }
        }
    }

    private func updateSlot(slotID: Int, mutator: (inout HaloSlot) -> Void) {
        guard let idx = state.slots.firstIndex(where: { $0.id == slotID }) else { return }
        var s = state.slots[idx]
        mutator(&s)
        state.slots[idx] = s
    }

    @discardableResult
    private func openActionEditor(forBundleID bundleID: String) -> Bool {
        openSettings(focusing: .actions, actionsBundleID: bundleID)
    }

    private func cancel() {
        HaloLog.summon.debug("cancel")
        cancelActiveProfileContextMenu()
        cancelPendingLaunchCommit()
        cancelPendingRunningCommit()
        cancelPendingRunningIDsPrefetch()
        grid?.cancelPendingCommit()
        arc?.cancelPendingWindowRaise()
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        dismissOnboardingOverlay()
        input.resetScrollAccumulator()
        hotkey?.resetHoldState()
        doubleTapMonitor?.resetState()
        sessionSummonModifiers = []
        residualHeldSummonModifiers = []
        state.scrollAnchor = nil
        hideActiveArc(for: .cancel)
        let wasGridMode = state.isGridMode
        if wasGridMode {
            grid.cancel()
            // Sync slots in case the user pinned/unpinned apps via ⌘P or the
            // ALL context menu while `refreshSlotsBody` was skipped during grid mode.
            refreshSlots()
            return
        }
        window.dismiss(animated: true, restorePreviousFront: true)
    }

    @discardableResult
    private func openPinPickerForEmptySlot(_ slot: Int) -> Bool {
        guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: isCapturingHotkey
        ) else { return false }
        let targetProfile = prefs.activeProfile
        guard targetProfile.canPinEmptySlot(at: slot) else { return false }
        if LauncherAccessibilityGuidePolicy.shouldCancelOnLauncherTransition(isPinPickerOpen: true) {
            accessibilityGuide.cancel()
        }
        let targetProfileID = targetProfile.id
        let targetProfileName = prefs.profiles.count > 1 ? targetProfile.name : nil
        let controller = pinPickerController ?? {
            let created = PinPickerWindowController()
            pinPickerController = created
            return created
        }()
        controller.show(forSlot: slot, profileID: targetProfileID, profileName: targetProfileName) { [weak self] picked in
            guard let self = self, let id = picked else { return }
            guard let liveProfile = self.prefs.profiles.first(where: { $0.id == targetProfileID }),
                  liveProfile.canPinEmptySlot(at: slot)
            else { return }
            self.prefs.setPinnedBundleID(id, at: slot, for: targetProfileID)
            self.refreshSlots()
        }
        return true
    }

    private var pinPickerController: PinPickerWindowController?

    private func cancelPendingLaunchCommit(discardDeferredActivation: Bool = true) {
        launchCommitGeneration &+= 1
        launchCommitTask?.cancel()
        launchCommitTask = nil
        launchCommitSlot = nil
        if discardDeferredActivation, let deferredBundleID = pendingPostCommitActivationBundleID {
            pendingPostCommitActivationBundleID = nil
            autoSwitcher.noteFrontmostApp(deferredBundleID)
        }
        if let origin = pendingShakeOrigin {
            pendingShakeOrigin = nil
            window?.panel.setFrameOrigin(origin)
        }
        resetTransientSlotRunStates()
    }

    private func cancelPendingRunningCommit() {
        runningCommitGeneration &+= 1
        sceneLaunchFallbackGeneration &+= 1
        runningCommitTask?.cancel()
        runningCommitTask = nil
    }

    private func cancelPendingSceneLaunch() {
        sceneLaunchGeneration &+= 1
        sceneLaunchTask?.cancel()
        sceneLaunchTask = nil
        isLaunchingScene = false
    }

    private func shakeAndDismiss(forSlot slotIndex: Int, generation: UInt) async {
        guard LauncherFailedCommitPolicy.shouldDismissAfterDwell(
            isTaskCancelled: Task.isCancelled,
            generationMatches: launchCommitGeneration == generation,
            phaseMatchesSlot: state.phase == .committing(slotIndex),
            isGridMode: state.isGridMode
        ) else { return }

        if !isSystemSuspended,
           let rawName = LauncherSlotLookupPolicy.slot(
               withID: slotIndex,
               in: state.slots,
               slotCount: state.slotCount
           )?.app?.name {
            let appName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !appName.isEmpty, let app = NSApp {
                let message = String(
                    format: NSLocalizedString("%@, failed to open", comment: "Slot a11y label"),
                    appName
                )
                NSAccessibility.post(
                    element: app,
                    notification: .announcementRequested,
                    userInfo: [
                        .announcement: message,
                        .priority: NSAccessibilityPriorityLevel.high.rawValue,
                    ]
                )
            }
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try? await Task.sleep(
                for: .milliseconds(LauncherFailedCommitPolicy.reduceMotionDwellMilliseconds)
            )
            guard LauncherFailedCommitPolicy.shouldDismissAfterDwell(
                isTaskCancelled: Task.isCancelled,
                generationMatches: launchCommitGeneration == generation,
                phaseMatchesSlot: state.phase == .committing(slotIndex),
                isGridMode: state.isGridMode
            ) else { return }
            let shouldRestore = LauncherFailedCommitPolicy.shouldRestorePreviousFront(
                isHaloActive: NSApp?.isActive ?? false,
                hasDeferredActivation: pendingPostCommitActivationBundleID != nil,
                hasVisibleSecondaryWindow: SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                    excluding: nil,
                    in: NSApp?.windows ?? [],
                    includeMiniaturized: false
                )
            )
            window.dismiss(animated: true, restorePreviousFront: shouldRestore)
            return
        }

        let origin = window.panel.frame.origin
        pendingShakeOrigin = origin
        defer {
            if let savedOrigin = pendingShakeOrigin {
                pendingShakeOrigin = nil
                window.panel.setFrameOrigin(savedOrigin)
            }
        }

        for step in 1...4 {
            guard LauncherFailedCommitPolicy.shouldDismissAfterDwell(
                isTaskCancelled: Task.isCancelled,
                generationMatches: launchCommitGeneration == generation,
                phaseMatchesSlot: state.phase == .committing(slotIndex),
                isGridMode: state.isGridMode
            ) else { return }
            let offset: CGFloat = (step % 2 == 0) ? 3 : -3
            window.panel.setFrameOrigin(NSPoint(x: origin.x + offset, y: origin.y))
            try? await Task.sleep(for: .milliseconds(40))
        }

        guard LauncherFailedCommitPolicy.shouldDismissAfterDwell(
            isTaskCancelled: Task.isCancelled,
            generationMatches: launchCommitGeneration == generation,
            phaseMatchesSlot: state.phase == .committing(slotIndex),
            isGridMode: state.isGridMode
        ) else { return }
        pendingShakeOrigin = nil
        window.panel.setFrameOrigin(origin)
        let shouldRestore = LauncherFailedCommitPolicy.shouldRestorePreviousFront(
            isHaloActive: NSApp?.isActive ?? false,
            hasDeferredActivation: pendingPostCommitActivationBundleID != nil,
            hasVisibleSecondaryWindow: SecondaryWindowPlacement.hasVisibleSecondaryWindow(
                excluding: nil,
                in: NSApp?.windows ?? [],
                includeMiniaturized: false
            )
        )
        window.dismiss(animated: true, restorePreviousFront: shouldRestore)
    }

    /// Cycle the active profile while Halo is summoned. Resets per-summon
    /// transient state (highlight phase, scroll anchor, arc) so the new
    /// profile's first slot lights up cleanly when the wheel re-renders
    /// at the new slot count.
    ///
    /// When `prefs.showAllProfile` is on, an extra virtual "ALL"
    /// position is prepended so Tab traverses `[ALL, Default, …]`. ALL
    /// can't go through `prefs.switchToProfile` (its id isn't in
    /// `_profiles`) so the AppDelegate handles entry / exit directly.
    private func cycleProfileWhileSummoned(by delta: Int) {
        guard state.phase != .hidden || state.isGridMode else { return }
        var ids: [UUID] = prefs.profiles.map(\.id)
        if prefs.showAllProfile {
            ids.insert(GridProfile.id, at: 0)
        }
        guard ids.count > 1 else { return }

        let currentID = state.isGridMode ? GridProfile.id : prefs.activeProfileID
        guard let idx = ids.firstIndex(of: currentID) else { return }
        let n = ids.count
        let next = ((idx + delta) % n + n) % n
        let nextID = ids[next]

        if nextID == GridProfile.id {
            cancelPendingLaunchCommit()
            state.scrollAnchor = nil
            hideActiveArc(for: .gridModeTransition)
            state.phase = .idle
            SoundEffectPlayer.shared.play(.slide)
            enterGridMode()
        } else if state.isGridMode {
            cancelPendingLaunchCommit()
            state.scrollAnchor = nil
            hideActiveArc(for: .gridModeTransition)
            state.phase = .idle
            SoundEffectPlayer.shared.play(.slide)
            leaveGridMode(switchingTo: nextID)
            if let name = prefs.profiles.first(where: { $0.id == nextID })?.name {
                state.announceProfileSwitch(name)
            }
        } else {
            let previousProfileID = prefs.activeProfileID
            autoSwitcher.noteManualSwitch(whileFrontmost: currentNonHaloFrontmostBundleID())
            prefs.switchToProfile(nextID)
            syncWheelAfterProfileSwitch(to: prefs.activeProfileID, from: previousProfileID)
            SoundEffectPlayer.shared.play(.slide)
            state.announceProfileSwitch(prefs.activeProfile.name)
        }
    }

    private func hideActiveArc(for trigger: LauncherArcTeardownTrigger) {
        switch LauncherArcTeardownPolicy.action(
            for: trigger,
            hasArcController: arc != nil
        ) {
        case .cancelFetchesAndHideArc:
            arc.hideArc()
        case .hideStateOnly:
            state.hideArc()
        }
    }

    /// Synchronously mirror a live Wheel profile switch into `HaloState`,
    /// Studio artwork, and resolved wheel slots on the same MainActor turn so
    /// rapid `NSEvent`s (`Tab → 1`, `Tab → Return`, hold-release) and
    /// `HaloWindow`'s 60 Hz cursor poll never read stale slots, `slotCount`,
    /// pill highlight, tint, or artwork while waiting for the async
    /// `prefs.objectWillChange` turn.
    private func syncWheelAfterProfileSwitch(
        to profileID: UUID,
        from previousProfileID: UUID? = nil
    ) {
        let targetProfile = prefs.profiles.first(where: { $0.id == profileID }) ?? prefs.activeProfile
        let resolvedProfileID = targetProfile.id
        let isWheelVisible = state.phase != .hidden && !state.isGridMode
        let plan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: isWheelVisible,
            isGridMode: state.isGridMode,
            previousProfileID: previousProfileID,
            targetProfileID: resolvedProfileID,
            currentStateProfileID: state.activeProfileID,
            currentArtworkProfileID: artworkProfileID,
            currentTint: state.profileTint,
            targetTint: targetProfile.tint,
            hasPendingSlotRefresh: pendingSlotRefresh
        )
        guard !plan.isNoOp else { return }
        if plan.shouldResetTransientSelection {
            cancelPendingLaunchCommit()
            input?.resetScrollAccumulator()
            state.scrollAnchor = nil
            hideActiveArc(for: .profileSwitch)
            if state.phase != .hidden {
                state.phase = .idle
            }
        }
        if plan.shouldSyncActiveProfileID {
            state.activeProfileID = resolvedProfileID
        }
        if plan.shouldSyncProfileTint {
            state.profileTint = targetProfile.tint
        }
        if plan.shouldLoadArtwork {
            loadArtwork(for: resolvedProfileID)
        }
        if plan.shouldClearPendingSlotRefresh {
            pendingSlotRefresh = false
        }
        if plan.shouldRefreshSlots {
            refreshSlots()
        }
    }

    /// Record an explicit manual profile switch initiated outside `AppDelegate`
    /// (for example from Settings → Apps' `ProfileBar`) so per-app auto-switch
    /// stays latched to the user's choice until another app activates.
    @MainActor
    func noteManualProfileSwitch() {
        autoSwitcher.noteManualSwitch(whileFrontmost: currentNonHaloFrontmostBundleID())
    }

    /// Frontmost non-Halo regular app bundle ID used to latch per-app
    /// manual profile overrides. Falls back to `NSWorkspace.frontmostApplication`
    /// if no activation notification has arrived yet since launch.
    private func currentNonHaloFrontmostBundleID() -> String? {
        if let lastFrontmostBundleID { return lastFrontmostBundleID }
        if let origin = GridState.normalizedExternalBundleID(state.summonOriginBundleID) {
            return origin
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return GridState.normalizedLiveRegularBundleID(app)
    }

    // MARK: - Grid mode (built-in ALL profile)

    /// Hand the wheel over to the ALL grid. Gathers the usage records and
    /// running apps the grid ranks; `GridModeController.enter` does the
    /// cross-fade. Idempotent: a no-op when grid mode is already on.
    private func enterGridMode() {
        PerfSignpost.measure("enterGridMode") { enterGridModeBody() }
    }

    private func enterGridModeBody() {
        guard !state.isGridMode else { return }
        cancelActiveProfileContextMenu()
        cancelPendingLaunchCommit()
        if LauncherOnboardingTransitionPolicy.shouldDismissOverlay(enteringGridMode: true) {
            dismissOnboardingOverlay()
        }
        // Trigger an app scan on first entry. Subsequent entries reuse
        // the cached list so cycle Tab → ALL → Tab → ALL doesn't churn
        // the disk.
        let records = usageStore.allRecords().filter {
            !Self.isBlocklistedSystemBundleID($0.app.bundleID)
        }
        let cachedRunningIDs = summonRunningIDs
        cancelPendingRunningIDsPrefetch()
        let runningIDs = PerfSignpost.measure("grid.running") {
            cachedRunningIDs ?? Self.regularRunningBundleIDs()
        }
        grid.enter(usageRecords: records, runningBundleIDs: runningIDs)
        state.announceProfileSwitch(GridProfile.displayName)
    }

    /// Regular apps that are not system processes. Reading every running
    /// app's properties costs ~13 ms after a run-loop turn, so callers
    /// that can wait read it off main.
    nonisolated private static func regularRunningBundleIDs() -> Set<String> {
        GridState.liveRegularRunningBundleIDs(
            from: NSWorkspace.shared.runningApplications,
            excludingBundleID: Bundle.main.bundleIdentifier,
            blocklist: UsageInsights.systemBundleBlocklist
        )
    }

    private static func regularRunningBundleIDsOffMain() async -> Set<String> {
        guard !Task.isCancelled else { return [] }
        let worker = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return Set<String>() }
            return regularRunningBundleIDs()
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func cancelPendingRunningIDsPrefetch(clearSnapshot: Bool = true) {
        summonGeneration &+= 1
        runningIDsPrefetchTask?.cancel()
        runningIDsPrefetchTask = nil
        if clearSnapshot {
            summonRunningIDs = nil
        }
    }

    /// Read at each summon so a Tab into ALL finds the set ready; cancelling
    /// or bumping the generation drops a read that lands after dismiss,
    /// suspend, ALL entry, or a newer summon.
    private func prefetchRunningIDs() {
        cancelPendingRunningIDsPrefetch()
        guard LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(
            isSystemSuspended: isSystemSuspended
        ) else {
            return
        }
        let generation = summonGeneration
        runningIDsPrefetchTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.summonGeneration == generation {
                    self.runningIDsPrefetchTask = nil
                }
            }
            let ids = await Self.regularRunningBundleIDsOffMain()
            guard let self,
                  LauncherSuspendPolicy.shouldStorePrefetchedRunningIDs(
                      isSystemSuspended: self.isSystemSuspended,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingGeneration: self.summonGeneration == generation
                  )
            else { return }
            self.summonRunningIDs = ids
        }
    }

    /// Restore the wheel and dismiss the grid. Idempotent.
    private func leaveGridMode() {
        grid.leave(beforeOrderFront: { [self] in
            let targetTint = self.prefs.activeProfile.tint
            if LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: self.state.profileTint,
                activeProfileTint: targetTint
            ) {
                self.state.profileTint = targetTint
            }
            // Synchronously refresh slots, slotCount, and layout envelope before
            // `prepareForGridReturn()` / `orderFrontRegardless()` so the returning
            // wheel never flashes stale slots, geometry, or tint from before ALL.
            self.refreshSlots()
        })
    }

    /// Leave the ALL grid directly into `profileID`. Updating the active
    /// profile and starting its artwork transition before `leaveGridMode()`
    /// orders the wheel back on screen prevents the previous profile's
    /// backdrop or pill highlight from flashing for a frame, and avoids a
    /// duplicate load when `applyPreferences()` runs on the next turn.
    private func leaveGridMode(switchingTo profileID: UUID) {
        autoSwitcher.noteManualSwitch(whileFrontmost: currentNonHaloFrontmostBundleID())
        prefs.switchToProfile(profileID)
        if artworkProfileID != prefs.activeProfileID {
            loadArtwork(for: prefs.activeProfileID)
        }
        leaveGridMode()
    }
}

/// `NSMenuItem` that runs a closure, for the transient profile pill menu.
@MainActor
private final class ProfileMenuItem: NSMenuItem {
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
