import AppKit
import Combine
import SwiftUI
import HaloCore
import HaloUI

/// Drives the multi-step first-launch onboarding hosted by
/// `WelcomeWindowController`. Owns its own `HaloState` (never the live
/// wheel's) and its own `DoubleTapMonitor`, because the app's global
/// hotkey and double-tap monitor are paused while the overlay is up.
@MainActor
final class OnboardingModel: ObservableObject {
    /// One app from the live wheel, used by the intro constellation, the
    /// ALL demo, and the aurora tint.
    struct IconItem: Identifiable {
        let id: Int
        let bundleID: String
        let name: String
        let icon: NSImage?
        let color: IdentityColor
    }

    enum SummonPhase: Equatable {
        case waiting
        /// Second tap held down: the wheel is "up".
        case holding
        /// Gesture finished (released, or the chord was pressed).
        case done
    }

    /// One-shot identity-colour ripple; `id` restarts the animation.
    struct Burst: Equatable {
        let id: Int
        let color: IdentityColor?
    }

    @Published private(set) var flow: OnboardingFlow
    /// +1 when moving forward, -1 when going back; drives the page slide.
    @Published private(set) var travel: Int = 1
    @Published private(set) var icons: [IconItem] = []
    @Published private(set) var summonPhase: SummonPhase = .waiting
    @Published private(set) var burst: Burst?
    @Published private(set) var aimTarget: PracticeTarget?
    @Published private(set) var aimMissHint: String?
    @Published private(set) var isAimSettling = false
    @Published private(set) var missCount = 0
    @Published private(set) var accessibilityGranted: Bool
    /// Identity colour the backdrop leans toward (last hit / summon).
    @Published private(set) var focusColor: IdentityColor?
    @Published private(set) var isSystemSuspended = false

    let wheelState = HaloState()
    let prefs: AppPreferences

    /// Set by the controller: close the overlay.
    var onFinish: (() -> Void)?
    /// Set by the controller: drop / restore the overlay's window level so
    /// System Settings and the PermissionFlow panel can sit above it.
    var onLowerForExternalFlow: (() -> Void)?
    var onRestoreLevel: (() -> Void)?
    /// Host panel wired by `WelcomeWindowController.present()`. When set,
    /// local `keyDown` events are only handled for this window while no
    /// interactive child popover covers it.
    weak var hostWindow: NSWindow? {
        didSet {
            guard isRunning, oldValue !== hostWindow else { return }
            installHostWindowBecomeKeyObserver()
        }
    }

    private struct WheelFingerprint: Equatable {
        let activeProfileID: UUID
        let slotCount: Int
        let slotSource: ProfileSlotSource
        let pinnedBundleIDs: [String?]
        let spatialMemoryMode: Bool
        let identityOverrides: [String: IdentityColor]
        let frequencyProfile: FrequencyProfile
        let tint: IdentityColor?
    }

    private var targets: [PracticeTarget] = []
    private var pendingColorBundleIDs: [String] = []
    private var lastWheelSnapshot: WheelSlotSnapshot?
    private var attemptedNameWarmupBundleIDs: Set<String> = []
    private var fallbackNameCache: [String: String] = [:]
    private var loadedProfileID: UUID?
    private var loadedArtworkProfileID: UUID?
    private let studioStorage = StudioStorage()
    private var loadedWheelFingerprint: WheelFingerprint?
    private var pendingWheelReload = false
    private var pendingWheelReloadNeedsDockScan = false
    private var pendingRunningStateRefresh = false
    private var pendingArtworkProfileID: UUID?
    private var pendingIconWarmup = false
    private var pendingAimTargetAnnouncement = false
    private var systemSuspendState = SystemSuspendState()
    nonisolated(unsafe) private var tapMonitor: DoubleTapMonitor?
    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var axPoll: Timer?
    nonisolated(unsafe) private var prefsCancellable: AnyCancellable?
    nonisolated(unsafe) private var runningDockObserver: NSObjectProtocol?
    nonisolated(unsafe) private var usageHistoryObserver: NSObjectProtocol?
    nonisolated(unsafe) private var studioArtworkObserver: NSObjectProtocol?
    nonisolated(unsafe) private var hostWindowBecomeKeyObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceSystemObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var distributedSystemObservers: [NSObjectProtocol] = []
    private var burstCounter = 0
    nonisolated(unsafe) private var aimResetTask: Task<Void, Never>?
    private var aimResetGeneration = 0
    nonisolated(unsafe) private var aimMissHintTask: Task<Void, Never>?
    private var aimMissHintGeneration = 0
    nonisolated(unsafe) private var artworkTask: Task<Void, Never>?
    private var artworkLoadGeneration: UInt64 = 0
    nonisolated(unsafe) private var iconWarmupTask: Task<Void, Never>?
    private var iconWarmupGeneration: UInt64 = 0
    private var cachedRunningDockBundleIDs: [String]?
    nonisolated(unsafe) private var runningDockScanTask: Task<Void, Never>?
    private var runningDockScanGeneration: UInt64 = 0
    private var cachedRunningBundleIDs: Set<String> = []
    nonisolated(unsafe) private var runningStateRefreshTask: Task<Void, Never>?
    private var runningStateRefreshGeneration: UInt64 = 0
    @Published private var isRunning = false

    var canHandleUserAction: Bool {
        OnboardingFlow.canHandleUserAction(isRunning: isRunning)
    }

    private var shouldProcessBackgroundRefresh: Bool {
        OnboardingFlow.shouldProcessBackgroundRefresh(
            isRunning: isRunning,
            isSystemSuspended: isSystemSuspended
        )
    }

    init(prefs: AppPreferences) {
        self.prefs = prefs
        let trusted = AXPermissionGate.isTrusted
        self.accessibilityGranted = trusted
        self.flow = OnboardingFlow(accessibilityTrusted: trusted)
        wheelState.onCommit = { [weak self] in
            guard let self,
                  OnboardingFlow.canHandleUserAction(isRunning: self.isRunning),
                  let slot = self.wheelState.currentHoverSlot
            else { return }
            self.choose(slot: slot)
        }
        loadWheel()
    }

    private struct TeardownHandles: @unchecked Sendable {
        let axPoll: Timer?
        let keyMonitor: Any?
        let tapMonitor: DoubleTapMonitor?
        let prefsCancellable: AnyCancellable?
        let runningDockObserver: NSObjectProtocol?
        let usageHistoryObserver: NSObjectProtocol?
        let studioArtworkObserver: NSObjectProtocol?
        let hostWindowBecomeKeyObserver: NSObjectProtocol?
        let workspaceSystemObservers: [NSObjectProtocol]
        let distributedSystemObservers: [NSObjectProtocol]
    }

    deinit {
        aimResetTask?.cancel()
        aimMissHintTask?.cancel()
        artworkTask?.cancel()
        iconWarmupTask?.cancel()
        runningDockScanTask?.cancel()
        runningStateRefreshTask?.cancel()
        let handles = TeardownHandles(
            axPoll: axPoll,
            keyMonitor: keyMonitor,
            tapMonitor: tapMonitor,
            prefsCancellable: prefsCancellable,
            runningDockObserver: runningDockObserver,
            usageHistoryObserver: usageHistoryObserver,
            studioArtworkObserver: studioArtworkObserver,
            hostWindowBecomeKeyObserver: hostWindowBecomeKeyObserver,
            workspaceSystemObservers: workspaceSystemObservers,
            distributedSystemObservers: distributedSystemObservers
        )
        let cleanup: @MainActor () -> Void = {
            handles.axPoll?.invalidate()
            if let keyMonitor = handles.keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            handles.tapMonitor?.stop()
            handles.prefsCancellable?.cancel()
            if let runningDockObserver = handles.runningDockObserver {
                NotificationCenter.default.removeObserver(runningDockObserver)
            }
            if let usageHistoryObserver = handles.usageHistoryObserver {
                NotificationCenter.default.removeObserver(usageHistoryObserver)
            }
            if let studioArtworkObserver = handles.studioArtworkObserver {
                NotificationCenter.default.removeObserver(studioArtworkObserver)
            }
            if let hostWindowBecomeKeyObserver = handles.hostWindowBecomeKeyObserver {
                NotificationCenter.default.removeObserver(hostWindowBecomeKeyObserver)
            }
            let workspaceCenter = NSWorkspace.shared.notificationCenter
            for observer in handles.workspaceSystemObservers {
                workspaceCenter.removeObserver(observer)
            }
            let distributedCenter = DistributedNotificationCenter.default()
            for observer in handles.distributedSystemObservers {
                distributedCenter.removeObserver(observer)
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(cleanup)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(cleanup)
            }
        }
    }

    var step: OnboardingStep { flow.step }

    var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Aurora palette: the wheel's chromatic identity colours, falling
    /// back to a calm blue/violet/teal trio on an empty wheel.
    var paletteColors: [Color] {
        let chromatic = icons.map(\.color).filter { $0.chroma > 0.04 }
        if chromatic.count >= 3 {
            return chromatic.prefix(4).map(\.swiftUIColor)
        }
        return [
            Color(red: 0.36, green: 0.42, blue: 1.00),
            Color(red: 0.70, green: 0.36, blue: 0.98),
            Color(red: 0.18, green: 0.80, blue: 0.86),
            Color(red: 1.00, green: 0.45, blue: 0.62),
        ]
    }

    var hotkeyDisplay: String {
        let summonHotkey = prefs.summonHotkey
        return "\(summonHotkey.modifiers.symbols)\(KeyName.label(for: summonHotkey.keyCode))"
    }

    /// Cached icon for a wheel slot from the pre-loaded `icons` snapshot.
    func icon(forSlot index: Int) -> NSImage? {
        icons.first { $0.id == index }?.icon
    }

    // MARK: Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true
        _ = systemSuspendState.clearAll()
        isSystemSuspended = false
        pendingWheelReload = false
        pendingWheelReloadNeedsDockScan = false
        pendingRunningStateRefresh = false
        pendingArtworkProfileID = nil
        pendingIconWarmup = false
        pendingAimTargetAnnouncement = false
        (NSApp.delegate as? AppDelegate)?.pauseHotkeyForOnboarding()

        installSystemLifecycleObservers()

        let monitor = DoubleTapMonitor(trigger: prefs.doubleTapTrigger, gap: prefs.cmdDoubleTapGap)
        monitor.suppressionGate = { [weak self] in
            !(self?.canHandleDoubleTapGesture() ?? false)
        }
        monitor.onTriggered = { [weak self] in self?.gestureHeld() }
        monitor.onReleased = { [weak self] in self?.gestureReleased() }
        tapMonitor = monitor
        syncDoubleTapMonitorForCurrentStep()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.shouldHandleKeyEvent(event) else { return event }
            return self.handleKey(event) ? nil : event
        }

        prefsCancellable = prefs.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.handlePreferencesDidChange()
            }
        }

        runningDockObserver = NotificationCenter.default.addObserver(
            forName: AppDelegate.runningDockAppsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                let action = StudioSlotRunStatePolicy.runningNotificationAction(for: self.prefs.activeProfile.slotSource)
                guard self.shouldProcessBackgroundRefresh else {
                    switch action {
                    case .refreshSlotsAndDock:
                        self.pendingWheelReload = true
                        self.pendingWheelReloadNeedsDockScan = true
                    case .refreshRunningStatesOnly:
                        self.pendingRunningStateRefresh = true
                    }
                    return
                }
                switch action {
                case .refreshSlotsAndDock:
                    self.scheduleRunningDockScan()
                case .refreshRunningStatesOnly:
                    self.refreshRunningStatesForCurrentSlots()
                }
            }
        }

        usageHistoryObserver = NotificationCenter.default.addObserver(
            forName: AppDelegate.usageHistoryDidResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning,
                      self.prefs.activeProfile.slotSource == .usageAndPins
                else { return }
                guard self.shouldProcessBackgroundRefresh else {
                    self.pendingWheelReload = true
                    return
                }
                if self.isAimSettling {
                    self.pendingWheelReload = true
                } else {
                    self.loadWheel(triggerDockScan: false, preservePresentation: true)
                }
            }
        }

        let studioArtworkProfileIDKey = AppDelegate.studioArtworkProfileIDUserInfoKey
        studioArtworkObserver = NotificationCenter.default.addObserver(
            forName: AppDelegate.studioArtworkDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let profileID = note.userInfo?[studioArtworkProfileIDKey] as? UUID else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.syncAppliedStudioArtwork(for: profileID)
            }
        }

        handlePreferencesDidChange()
        if OnboardingFlow.shouldReloadArtworkOnStart(
            loadedArtworkProfileID: loadedArtworkProfileID,
            targetProfileID: prefs.activeProfile.id,
            hasInFlightArtworkTask: artworkTask != nil
        ) {
            loadArtwork(for: prefs.activeProfile.id)
        }
        warmMissingIconsIfNeeded()
        if (NSApp?.delegate as? AppDelegate) != nil,
           prefs.activeProfile.slotSource == .runningDockApps,
           cachedRunningDockBundleIDs == nil,
           runningDockScanTask == nil {
            scheduleRunningDockScan()
        }
        if runningStateRefreshTask == nil {
            refreshRunningStatesForCurrentSlots()
        }
        enter(flow.step)
    }

    func stop() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkLoadGeneration &+= 1
        loadedArtworkProfileID = nil
        iconWarmupTask?.cancel()
        iconWarmupTask = nil
        iconWarmupGeneration &+= 1
        cancelRunningDockScan()
        cancelRunningStateRefresh()
        prefsCancellable?.cancel()
        prefsCancellable = nil
        if let observer = runningDockObserver {
            NotificationCenter.default.removeObserver(observer)
            runningDockObserver = nil
        }
        if let observer = usageHistoryObserver {
            NotificationCenter.default.removeObserver(observer)
            usageHistoryObserver = nil
        }
        if let observer = studioArtworkObserver {
            NotificationCenter.default.removeObserver(observer)
            studioArtworkObserver = nil
        }
        removeSystemLifecycleObservers()
        _ = systemSuspendState.clearAll()
        isSystemSuspended = false
        pendingWheelReload = false
        pendingWheelReloadNeedsDockScan = false
        pendingRunningStateRefresh = false
        pendingArtworkProfileID = nil
        pendingIconWarmup = false
        pendingAimTargetAnnouncement = false
        guard isRunning else { return }
        isRunning = false
        tapMonitor?.stop()
        tapMonitor = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        // Tear the current step down (aim reset task, AX polling, lowered
        // window level) so Esc / Skip from any step leaves nothing behind.
        leave(flow.step)
        isAimSettling = false
        (NSApp.delegate as? AppDelegate)?.resumeHotkey()
    }

    // MARK: Navigation

    func next() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        leave(flow.step)
        travel = 1
        if flow.next() {
            enter(flow.step)
        } else {
            onFinish?()
        }
    }

    func back() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        guard !flow.isFirst else { return }
        leave(flow.step)
        travel = -1
        flow.back()
        enter(flow.step)
    }

    func skipAll() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        onFinish?()
    }

    func openPractice() {
        guard OnboardingFlow.canHandleUserAction(
            isRunning: isRunning,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return }
        PracticeWindowController.shared.show(prefs: prefs)
        onFinish?()
    }

    private func installHostWindowBecomeKeyObserver() {
        if let observer = hostWindowBecomeKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            hostWindowBecomeKeyObserver = nil
        }
        guard let hostWindow else { return }
        hostWindowBecomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: hostWindow,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recoverFromSystemSuspendIfNeeded()
                self?.flushPendingAimTargetAnnouncementIfReady()
            }
        }
    }

    private func installSystemLifecycleObservers() {
        removeSystemLifecycleObservers()
        installHostWindowBecomeKeyObserver()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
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
            workspaceSystemObservers.append(token)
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
            workspaceSystemObservers.append(token)
        }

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
        distributedSystemObservers.append(screenLockedToken)

        let screenUnlockedToken = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemResume(reason: .screenLocked)
            }
        }
        distributedSystemObservers.append(screenUnlockedToken)
    }

    private func removeSystemLifecycleObservers() {
        if let observer = hostWindowBecomeKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            hostWindowBecomeKeyObserver = nil
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceSystemObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceSystemObservers.removeAll()
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedSystemObservers {
            distributedCenter.removeObserver(observer)
        }
        distributedSystemObservers.removeAll()
    }

    private func handleSystemSuspend(reason: SystemSuspendState) {
        guard isRunning else { return }
        guard systemSuspendState.suspend(reason) else { return }
        isSystemSuspended = true
        performSystemSuspend()
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard isRunning else { return }
        guard systemSuspendState.resume(reason) else { return }
        isSystemSuspended = false
        performSystemResume()
    }

    private func performSystemSuspend() {
        tapMonitor?.resetState()
        syncDoubleTapMonitorForCurrentStep()
        stopAXPolling()
        if runningDockScanTask != nil {
            cancelRunningDockScan()
            pendingWheelReload = true
            pendingWheelReloadNeedsDockScan = true
        }
        if runningStateRefreshTask != nil {
            cancelRunningStateRefresh()
            pendingRunningStateRefresh = true
        }
        if iconWarmupTask != nil {
            iconWarmupTask?.cancel()
            iconWarmupTask = nil
            iconWarmupGeneration &+= 1
            pendingIconWarmup = true
        }
        if artworkTask != nil {
            artworkTask?.cancel()
            artworkTask = nil
            artworkLoadGeneration &+= 1
            pendingArtworkProfileID = loadedProfileID ?? prefs.activeProfile.id
        }
        if summonPhase == .holding {
            summonPhase = flow.isCompleted(.summon) ? .done : .waiting
            wheelState.phase = .idle
            wheelState.scrollAnchor = nil
        } else if flow.step == .aim, !isAimSettling {
            wheelState.phase = .idle
            wheelState.scrollAnchor = nil
        }
    }

    private func performSystemResume() {
        if let tapMonitor {
            if tapMonitor.trigger != prefs.doubleTapTrigger {
                tapMonitor.trigger = prefs.doubleTapTrigger
            }
            if tapMonitor.gap != prefs.cmdDoubleTapGap {
                tapMonitor.gap = prefs.cmdDoubleTapGap
            }
            tapMonitor.resetState()
        }
        syncDoubleTapMonitorForCurrentStep()
        if flow.step == .permission {
            pollAX()
            syncAXPolling()
        }
        flushDeferredRefreshOnResume()
        flushPendingAimTargetAnnouncementIfReady()
    }

    private func flushDeferredRefreshOnResume() {
        guard shouldProcessBackgroundRefresh else { return }
        if pendingWheelReload {
            if !isAimSettling {
                let needsDockScan = pendingWheelReloadNeedsDockScan
                pendingWheelReload = false
                pendingWheelReloadNeedsDockScan = false
                pendingRunningStateRefresh = false
                pendingArtworkProfileID = nil
                pendingIconWarmup = false
                loadWheel(triggerDockScan: needsDockScan, preservePresentation: true)
                return
            }
        }
        if pendingRunningStateRefresh {
            pendingRunningStateRefresh = false
            refreshRunningStatesForCurrentSlots()
        }
        if pendingIconWarmup {
            pendingIconWarmup = false
            warmMissingIconsIfNeeded()
        }
        if let artworkProfileID = pendingArtworkProfileID {
            pendingArtworkProfileID = nil
            syncAppliedStudioArtwork(for: artworkProfileID)
        }
    }

    private func recoverFromSystemSuspendIfNeeded() {
        guard isRunning else { return }
        let didResume = systemSuspendState.clearAll()
        guard didResume || isSystemSuspended else { return }
        isSystemSuspended = false
        performSystemResume()
    }

    private func enter(_ step: OnboardingStep) {
        recoverFromSystemSuspendIfNeeded()
        switch step {
        case .summon:
            summonPhase = flow.isCompleted(.summon) ? .done : .waiting
            wheelState.phase = .idle
            wheelState.summonProgress = flow.isCompleted(.summon) ? 1 : 0.55
        case .aim:
            wheelState.phase = .idle
            bloomWheel()
            if !flow.isCompleted(.aim) { pickTarget() }
        case .permission:
            accessibilityGranted = AXPermissionGate.isTrusted
            if accessibilityGranted {
                flow.markCompleted(.permission)
            }
            syncAXPolling()
        case .finish:
            fireBurst(color: focusColor)
        case .intro, .trigger, .tour:
            break
        }
        syncDoubleTapMonitorForCurrentStep()
    }

    private func leave(_ step: OnboardingStep) {
        switch step {
        case .summon:
            tapMonitor?.resetState()
            if summonPhase == .holding {
                summonPhase = flow.isCompleted(.summon) ? .done : .waiting
            }
        case .aim:
            tapMonitor?.resetState()
            // A cancelled task returns before clearing itself, and a
            // non-nil task makes `choose(slot:)` ignore every click.
            aimResetTask?.cancel()
            aimResetTask = nil
            aimResetGeneration &+= 1
            isAimSettling = false
            pendingAimTargetAnnouncement = false
            clearAimMissHint()
            wheelState.phase = .idle
            if isRunning {
                flushPendingWheelReloadIfNeeded()
            }
        case .permission:
            (NSApp.delegate as? AppDelegate)?.cancelAccessibilityRequest()
            stopAXPolling()
            onRestoreLevel?()
        default:
            break
        }
        syncDoubleTapMonitorForCurrentStep()
    }

    private func canHandleDoubleTapGesture() -> Bool {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return false }
        guard let hostWindow else {
            return OnboardingFlow.allowsDoubleTapGesture(
                step: flow.step,
                hasHostWindow: false,
                isKeyWindow: false,
                hasAttachedSheet: false,
                hasInteractiveChild: false
            )
        }
        let hasAttachedSheet = hostWindow.attachedSheet != nil || !hostWindow.sheets.isEmpty
        let hasInteractiveChild = (hostWindow.childWindows ?? []).contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.canBecomeKey
        }
        return OnboardingFlow.allowsDoubleTapGesture(
            step: flow.step,
            hasHostWindow: true,
            isKeyWindow: hostWindow.isKeyWindow,
            hasAttachedSheet: hasAttachedSheet,
            hasInteractiveChild: hasInteractiveChild
        )
    }

    private func syncDoubleTapMonitorForCurrentStep() {
        guard let tapMonitor else { return }
        if OnboardingFlow.shouldRunDoubleTapMonitor(
            isRunning: isRunning,
            step: flow.step,
            isSystemSuspended: isSystemSuspended
        ) {
            tapMonitor.start()
        } else {
            tapMonitor.stop()
        }
    }

    // MARK: Trigger choice

    func setTrigger(_ trigger: DoubleTapTrigger) {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        recoverFromSystemSuspendIfNeeded()
        guard prefs.doubleTapTrigger != trigger else { return }
        prefs.doubleTapTrigger = trigger
        tapMonitor?.trigger = trigger
        // A new trigger means the user should prove it again.
        flow.resetCompletion(.summon)
    }

    // MARK: Summon detection

    private func gestureHeld() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        guard canHandleDoubleTapGesture() else { return }
        switch flow.step {
        case .summon:
            withAnimation(motion(.spring(response: 0.42, dampingFraction: 0.72))) {
                summonPhase = .holding
            }
            celebrateSummon()
        default:
            break
        }
    }

    private func gestureReleased() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        switch flow.step {
        case .summon where summonPhase == .holding:
            // Lower `.holding` even if the host window lost focus mid-hold so
            // summon state never stays stuck in `.holding`.
            withAnimation(motion(.spring(response: 0.42, dampingFraction: 0.72))) {
                summonPhase = .done
            }
        case .aim:
            guard canHandleDoubleTapGesture() else { return }
            // The real gesture: hold, point, release to commit.
            if let slot = wheelState.currentHoverSlot { choose(slot: slot) }
        default:
            break
        }
    }

    private func chordPressed() {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        guard flow.step == .summon else { return }
        celebrateSummon()
        withAnimation(motion(.spring(response: 0.42, dampingFraction: 0.72))) {
            summonPhase = .done
        }
    }

    private func celebrateSummon() {
        let first = !flow.isCompleted(.summon)
        flow.markCompleted(.summon)
        bloomWheel()
        if first { SoundEffectPlayer.shared.play(.summon) }
        announce(NSLocalizedString("Gesture detected", comment: "Onboarding summon status"))
        let color = icons.first?.color
        withAnimation(motion(.easeOut(duration: 0.6))) { focusColor = color }
        fireBurst(color: color)
    }

    private func bloomWheel() {
        if reduceMotion {
            wheelState.summonProgress = 1
            return
        }
        wheelState.summonProgress = 0.55
        withAnimation(.timingCurve(0.2, 0.7, 0.2, 1.05, duration: 0.42)) {
            wheelState.summonProgress = 1
        }
    }

    // MARK: Aim step

    func choose(slot: Int) {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return }
        recoverFromSystemSuspendIfNeeded()
        guard flow.step == .aim, let target = aimTarget, aimResetTask == nil, !isAimSettling else { return }
        pendingAimTargetAnnouncement = false
        if slot == target.slotIndex {
            clearAimMissHint()
            SoundEffectPlayer.shared.play(.commit)
            wheelState.phase = .committing(slot)
            withAnimation(motion(.spring(response: 0.36, dampingFraction: 0.78))) {
                flow.recordAimHit()
            }
            if flow.isCompleted(.aim) {
                announce(NSLocalizedString("Muscle memory unlocked", comment: "Onboarding aim completed announcement"))
            } else {
                announce(String(
                    format: NSLocalizedString("%d of %d hits", comment: "Onboarding aim hit progress"),
                    flow.aimHits, OnboardingFlow.aimHitsRequired
                ))
            }
            let color = wheelState.slots.first { $0.id == slot }?.identityColor
            withAnimation(motion(.easeOut(duration: 0.6))) { focusColor = color }
            fireBurst(color: color)
            scheduleAimReset(after: 0.42, pickNext: !flow.isCompleted(.aim))
        } else {
            wheelState.phase = .idle
            let missMessage = String(
                format: NSLocalizedString("Try %@", comment: "Onboarding aim wrong-slot feedback under Reduce Motion"),
                target.appName
            )
            announce(missMessage)
            if reduceMotion {
                missCount += 1
                showAimMissHint(message: missMessage)
            } else {
                withAnimation(.linear(duration: 0.42)) { missCount += 1 }
            }
        }
    }

    private func showAimMissHint(message: String) {
        aimMissHintTask?.cancel()
        aimMissHintGeneration &+= 1
        let generation = aimMissHintGeneration
        aimMissHint = message
        aimMissHintTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.aimMissHintGeneration == generation {
                    self.aimMissHintTask = nil
                }
            }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.aimMissHintGeneration == generation {
                self.aimMissHint = nil
            }
        }
    }

    private func clearAimMissHint() {
        aimMissHintTask?.cancel()
        aimMissHintTask = nil
        aimMissHintGeneration &+= 1
        aimMissHint = nil
    }

    private func scheduleAimReset(after seconds: Double, pickNext: Bool) {
        aimResetTask?.cancel()
        aimResetGeneration &+= 1
        let generation = aimResetGeneration
        isAimSettling = true
        aimResetTask = Task { @MainActor [weak self] in
            // Clear only our own handle: a newer reset may already be queued.
            defer {
                if let self, self.aimResetGeneration == generation {
                    self.aimResetTask = nil
                    self.isAimSettling = false
                }
            }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled, self.aimResetGeneration == generation else { return }
            self.aimResetTask = nil
            self.isAimSettling = false
            withAnimation(self.motion(.easeInOut(duration: 0.2))) {
                self.wheelState.phase = .idle
                if pickNext {
                    self.pickTarget()
                } else {
                    self.aimTarget = nil
                    self.pendingAimTargetAnnouncement = false
                }
            }
            self.flushPendingWheelReloadIfNeeded()
        }
    }

    private func pickTarget() {
        let apps = targets.filter(\.isApp)
        let pool = apps.isEmpty ? targets : apps
        guard !pool.isEmpty else {
            aimTarget = nil
            pendingAimTargetAnnouncement = false
            return
        }
        let candidateSlots = Set(
            OnboardingFlow.candidateAimSlots(
                from: pool.map(\.slotIndex),
                avoiding: aimTarget?.slotIndex
            )
        )
        let candidates = pool.filter { candidateSlots.contains($0.slotIndex) }
        aimTarget = candidates.randomElement()
        if let target = aimTarget {
            pendingAimTargetAnnouncement = !announce(aimTargetAnnouncement(for: target))
        } else {
            pendingAimTargetAnnouncement = false
        }
    }

    private func aimTargetAnnouncement(for target: PracticeTarget) -> String {
        String(
            format: NSLocalizedString("Target: %@", comment: "Onboarding aim target VoiceOver announcement"),
            target.appName
        )
    }

    private func flushPendingAimTargetAnnouncementIfReady() {
        guard pendingAimTargetAnnouncement else { return }
        guard flow.step == .aim, !flow.isCompleted(.aim), let target = aimTarget else {
            pendingAimTargetAnnouncement = false
            return
        }
        guard !isAimSettling else { return }
        if announce(aimTargetAnnouncement(for: target)) {
            pendingAimTargetAnnouncement = false
        }
    }

    /// Practice overlay for the embedded real `RadialView`.
    func wheelOverlay(fitDiameter: CGFloat, interactive: Bool) -> RadialPracticeOverlay {
        let canInteract = OnboardingFlow.allowsAimWheelInteraction(
            isRunning: isRunning,
            interactive: interactive,
            isAimSettling: isAimSettling,
            isSystemSuspended: isSystemSuspended
        )
        return RadialPracticeOverlay(
            fitDiameter: fitDiameter,
            // Disabling interaction while a hit settles, after `stop()`, or
            // during system suspend keeps clicks and VoiceOver actions from
            // firing on a settling, fading, or suspended wheel.
            interactive: canInteract,
            pulsingTargetSlot: (canInteract && !flow.isCompleted(.aim)) ? aimTarget?.slotIndex : nil,
            suppressCompactLabels: prefs.activeProfile.isSpatialMemoryActive && !prefs.presenterModeEnabled,
            slotSource: prefs.slotSource,
            isAnimationPaused: !isRunning || isSystemSuspended
        )
    }

    /// 1-based digit (or `0`/`-`/`=`) that commits the current target, or `nil`
    /// when number-key commit is disabled or the slot has no single-key label.
    var aimTargetKeyLabel: String? {
        guard prefs.numberKeyCommit, let slot = aimTarget?.slotIndex else { return nil }
        return OnboardingFlow.aimTargetKeyLabel(forSlot: slot)
    }

    // MARK: Accessibility step

    func requestAccessibility() {
        guard OnboardingFlow.canHandleUserAction(
            isRunning: isRunning,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return }
        recoverFromSystemSuspendIfNeeded()
        onLowerForExternalFlow?()
        (NSApp.delegate as? AppDelegate)?.requestAccessibility()
    }

    private func syncAXPolling() {
        if OnboardingFlow.shouldRunAXPolling(
            isRunning: isRunning,
            step: flow.step,
            accessibilityGranted: accessibilityGranted,
            isSystemSuspended: isSystemSuspended
        ) {
            startAXPolling()
        } else {
            stopAXPolling()
        }
    }

    private func startAXPolling() {
        guard OnboardingFlow.shouldRunAXPolling(
            isRunning: isRunning,
            step: flow.step,
            accessibilityGranted: accessibilityGranted,
            isSystemSuspended: isSystemSuspended
        ) else {
            stopAXPolling()
            return
        }
        guard axPoll == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAX() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        axPoll = timer
    }

    private func stopAXPolling() {
        axPoll?.invalidate()
        axPoll = nil
    }

    private func pollAX() {
        let trusted = AXPermissionGate.isTrusted
        guard trusted != accessibilityGranted else { return }
        withAnimation(motion(.spring(response: 0.42, dampingFraction: 0.72))) {
            accessibilityGranted = trusted
        }
        if trusted {
            stopAXPolling()
            flow.markCompleted(.permission)
            SoundEffectPlayer.shared.play(.commit)
            (NSApp?.delegate as? AppDelegate)?.cancelAccessibilityRequest()
            onRestoreLevel?()
        }
    }

    // MARK: Keys

    private func shouldHandleKeyEvent(_ event: NSEvent) -> Bool {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return false }
        guard let hostWindow else { return true }
        guard event.window === hostWindow, hostWindow.isKeyWindow else { return false }
        guard hostWindow.attachedSheet == nil, hostWindow.sheets.isEmpty else { return false }
        let hasInteractiveChild = (hostWindow.childWindows ?? []).contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.canBecomeKey
        }
        return !hasInteractiveChild
    }

    private static func isFocusedInteractiveControl(_ responder: NSResponder?) -> Bool {
        if let control = responder as? NSControl {
            return control.isEnabled && !control.isHiddenOrHasHiddenAncestor
        }
        if let textView = responder as? NSTextView {
            return !textView.isHiddenOrHasHiddenAncestor
        }
        return false
    }

    private static func isFocusedArrowNavigableControl(_ responder: NSResponder?) -> Bool {
        if let segmented = responder as? NSSegmentedControl {
            return segmented.isEnabled && !segmented.isHiddenOrHasHiddenAncestor
        }
        if let popUp = responder as? NSPopUpButton {
            return popUp.isEnabled && !popUp.isHiddenOrHasHiddenAncestor
        }
        if let textView = responder as? NSTextView {
            return !textView.isHiddenOrHasHiddenAncestor
        }
        return false
    }

    /// Returns true when the key was consumed.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard OnboardingFlow.canHandleUserAction(isRunning: isRunning) else { return false }
        recoverFromSystemSuspendIfNeeded()
        let code = Int(event.keyCode)
        let hasCommand = event.modifierFlags.contains(.command)
        let hasOptionOrControl = !event.modifierFlags.intersection([.option, .control]).isEmpty
        let hasShift = event.modifierFlags.contains(.shift)
        // Under Full Keyboard Access, let AppKit activate a focused button or
        // control when plain Return/Enter (or Space on `.aim`) is pressed, and
        // pass ←/→ through to arrow-navigable controls (segmented pickers,
        // pop-ups, text views) instead of hijacking them for step/wheel navigation.
        let responder = hostWindow?.firstResponder
        let activatesFocusedControl = (code == 36 || code == 76) || (flow.step == .aim && code == 49)
        if activatesFocusedControl, !hasCommand, !hasOptionOrControl, !hasShift,
           Self.isFocusedInteractiveControl(responder) {
            return false
        }
        if (code == 123 || code == 124), !hasCommand, !hasOptionOrControl, !hasShift,
           Self.isFocusedArrowNavigableControl(responder) {
            return false
        }
        let mods = HotkeyModifiers(nsEventFlags: event.modifierFlags)
        let summonHotkey = prefs.summonHotkey
        let input = OnboardingKeyInput(
            keyCode: code,
            hasCommand: hasCommand,
            hasOtherModifiers: hasOptionOrControl,
            hasShift: hasShift,
            matchesSummonChord: UInt32(code) == summonHotkey.keyCode && mods == summonHotkey.modifiers,
            numberKeyCommitEnabled: prefs.numberKeyCommit,
            slotCount: wheelState.slotCount,
            currentHoverSlot: wheelState.currentHoverSlot,
            digitSlot: PracticeArenaModel.digitSlot(forKeyCode: code),
            isRepeat: event.isARepeat
        )
        let hasHighlightedAimSlot = !flow.isCompleted(.aim)
            && wheelState.currentHoverSlot != nil
            && aimTarget != nil
        switch flow.routeKey(
            input,
            hasHighlightedAimSlot: hasHighlightedAimSlot,
            isAimSettling: isAimSettling
        ) {
        case .ignore:
            return false
        case .swallow:
            return true
        case .skipAll:
            skipAll()
            return true
        case .chordPressed:
            chordPressed()
            return true
        case .advanceSelection(let delta):
            wheelState.advanceSelection(by: delta)
            return true
        case .chooseHoveredSlot, .commitHighlighted:
            if let slot = wheelState.currentHoverSlot { choose(slot: slot) }
            return true
        case .chooseDigitSlot(let slot):
            wheelState.updateHover(slot: slot)
            choose(slot: slot)
            return true
        case .next:
            next()
            return true
        case .back:
            back()
            return true
        }
    }

    // MARK: Helpers

    @discardableResult
    private func announce(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let app = NSApp,
              OnboardingFlow.shouldAnnounce(
                  isRunning: isRunning,
                  isSystemSuspended: isSystemSuspended,
                  isHostWindowKey: hostWindow?.isKeyWindow ?? true,
                  isAppActive: app.isActive
              )
        else { return false }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: trimmed,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ]
        )
        return true
    }

    private func motion(_ standard: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.05) : standard
    }

    private func fireBurst(color: IdentityColor?) {
        guard !reduceMotion else { return }
        burstCounter &+= 1
        burst = Burst(id: burstCounter, color: color)
    }

    private func cancelRunningDockScan() {
        runningDockScanTask?.cancel()
        runningDockScanTask = nil
        runningDockScanGeneration &+= 1
    }

    private func cancelRunningStateRefresh() {
        runningStateRefreshTask?.cancel()
        runningStateRefreshTask = nil
        runningStateRefreshGeneration &+= 1
    }

    private func refreshRunningStatesForCurrentSlots() {
        cancelRunningStateRefresh()
        guard OnboardingFlow.shouldStartBackgroundWork(
            isRunning: isRunning,
            isSystemSuspended: isSystemSuspended
        ) else {
            if isRunning && isSystemSuspended {
                pendingRunningStateRefresh = true
            }
            return
        }
        var seen = Set<String>()
        var distinctIDs: [String] = []
        for slot in wheelState.slots {
            guard let bundleID = slot.app?.bundleID, !bundleID.isEmpty else { continue }
            if seen.insert(bundleID).inserted {
                distinctIDs.append(bundleID)
            }
        }
        guard !distinctIDs.isEmpty else { return }
        let bundleIDs = distinctIDs
        let generation = runningStateRefreshGeneration
        let targetProfileID = loadedProfileID
        runningStateRefreshTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .utility) { () -> Set<String> in
                var live = Set<String>()
                live.reserveCapacity(bundleIDs.count)
                for bundleID in bundleIDs {
                    if Task.isCancelled { return live }
                    if NSRunningApplication.haloLiveInstance(forBundleID: bundleID) != nil {
                        live.insert(bundleID)
                    }
                }
                return live
            }
            let liveInBatch = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.runningStateRefreshGeneration == generation,
                  self.loadedProfileID == targetProfileID
            else { return }
            self.runningStateRefreshTask = nil
            guard OnboardingFlow.shouldStartBackgroundWork(
                isRunning: self.isRunning,
                isSystemSuspended: self.isSystemSuspended
            ) else {
                if self.isRunning && self.isSystemSuspended {
                    self.pendingRunningStateRefresh = true
                }
                return
            }
            self.cachedRunningBundleIDs.subtract(bundleIDs)
            self.cachedRunningBundleIDs.formUnion(liveInBatch)
            if let nextSlots = PracticeArenaModel.applyRunningBundleIDs(
                self.cachedRunningBundleIDs,
                to: self.wheelState.slots
            ) {
                self.wheelState.slots = nextSlots
            }
        }
    }

    private func scheduleRunningDockScan() {
        guard prefs.activeProfile.slotSource == .runningDockApps else { return }
        guard OnboardingFlow.shouldStartBackgroundWork(
            isRunning: isRunning,
            isSystemSuspended: isSystemSuspended
        ) else {
            if isRunning && isSystemSuspended {
                pendingWheelReload = true
                pendingWheelReloadNeedsDockScan = true
            }
            return
        }
        cancelRunningDockScan()
        let generation = runningDockScanGeneration
        let targetProfileID = prefs.activeProfile.id
        runningDockScanTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                AppDelegate.orderedRunningDockBundleIDs()
            }
            let scanned = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.runningDockScanGeneration == generation
            else { return }
            self.runningDockScanTask = nil
            guard OnboardingFlow.shouldStartBackgroundWork(
                isRunning: self.isRunning,
                isSystemSuspended: self.isSystemSuspended
            ) else {
                if self.isRunning && self.isSystemSuspended {
                    self.pendingWheelReload = true
                    self.pendingWheelReloadNeedsDockScan = true
                }
                return
            }
            let previousScanned = self.cachedRunningDockBundleIDs
            self.cachedRunningDockBundleIDs = scanned
            guard self.prefs.activeProfile.id == targetProfileID,
                  self.prefs.activeProfile.slotSource == .runningDockApps
            else { return }
            if scanned != (previousScanned ?? []) {
                if self.isAimSettling {
                    self.pendingWheelReload = true
                } else {
                    self.loadWheel(triggerDockScan: false, preservePresentation: true)
                }
            }
        }
    }

    private static func wheelFingerprint(for profile: BindingProfile) -> WheelFingerprint {
        WheelFingerprint(
            activeProfileID: profile.id,
            slotCount: profile.slotCount,
            slotSource: profile.slotSource,
            pinnedBundleIDs: profile.pinnedBundleIDs,
            spatialMemoryMode: profile.spatialMemoryMode,
            identityOverrides: profile.identityOverrides,
            frequencyProfile: profile.frequencyProfile,
            tint: profile.tint
        )
    }

    private func handlePreferencesDidChange() {
        guard isRunning else { return }
        guard shouldProcessBackgroundRefresh else {
            let activeProfile = prefs.activeProfile
            let nextFingerprint = Self.wheelFingerprint(for: activeProfile)
            if nextFingerprint != loadedWheelFingerprint {
                let needsDockScan = activeProfile.slotSource == .runningDockApps
                    && (loadedWheelFingerprint?.slotSource != .runningDockApps
                        || cachedRunningDockBundleIDs == nil
                        || loadedProfileID != activeProfile.id)
                pendingWheelReload = true
                pendingWheelReloadNeedsDockScan = pendingWheelReloadNeedsDockScan || needsDockScan
            }
            return
        }
        if let tapMonitor {
            if tapMonitor.trigger != prefs.doubleTapTrigger {
                tapMonitor.trigger = prefs.doubleTapTrigger
            }
            if tapMonitor.gap != prefs.cmdDoubleTapGap {
                tapMonitor.gap = prefs.cmdDoubleTapGap
            }
        }

        let activeProfile = prefs.activeProfile
        let nextFingerprint = Self.wheelFingerprint(for: activeProfile)
        guard nextFingerprint != loadedWheelFingerprint else { return }

        let needsDockScan = activeProfile.slotSource == .runningDockApps
            && (loadedWheelFingerprint?.slotSource != .runningDockApps
                || cachedRunningDockBundleIDs == nil
                || loadedProfileID != activeProfile.id)
        if isAimSettling {
            pendingWheelReload = true
            pendingWheelReloadNeedsDockScan = pendingWheelReloadNeedsDockScan || needsDockScan
            return
        }
        loadWheel(triggerDockScan: needsDockScan, preservePresentation: true)
    }

    private func flushPendingWheelReloadIfNeeded() {
        guard pendingWheelReload, shouldProcessBackgroundRefresh else { return }
        let needsDockScan = pendingWheelReloadNeedsDockScan
        pendingWheelReload = false
        pendingWheelReloadNeedsDockScan = false
        pendingRunningStateRefresh = false
        pendingArtworkProfileID = nil
        pendingIconWarmup = false
        loadWheel(triggerDockScan: needsDockScan, preservePresentation: true)
    }

    private func syncAppliedStudioArtwork(for profileID: UUID) {
        guard PracticeArtworkSyncPolicy.shouldApplyStudioArtworkUpdate(
            updatedProfileID: profileID,
            practicedProfileID: loadedProfileID
        ) else { return }
        guard shouldProcessBackgroundRefresh else {
            if isRunning {
                pendingArtworkProfileID = profileID
            }
            return
        }
        loadArtwork(for: profileID)
    }

    private func loadArtwork(for targetProfileID: UUID) {
        artworkTask?.cancel()
        artworkTask = nil
        artworkLoadGeneration &+= 1
        guard OnboardingFlow.shouldStartBackgroundWork(
            isRunning: isRunning,
            isSystemSuspended: isSystemSuspended
        ) else {
            if isRunning && isSystemSuspended {
                pendingArtworkProfileID = targetProfileID
            }
            return
        }
        let cached = (NSApp?.delegate as? AppDelegate)?.cachedArtwork(for: targetProfileID)
        if PracticeArtworkSyncPolicy.shouldUseCachedArtwork(hasCachedArtwork: cached != nil),
           let cached {
            if !wheelState.artwork.visuallyEquals(cached) {
                wheelState.artwork = cached
            }
            loadedArtworkProfileID = targetProfileID
            return
        }
        if ProfileArtworkTransition.shouldResetBeforeReload(
            loadedProfileID: loadedArtworkProfileID,
            targetProfileID: targetProfileID,
            currentArtwork: wheelState.artwork
        ) {
            wheelState.artwork = StudioArtwork()
            loadedArtworkProfileID = nil
        }
        let generation = artworkLoadGeneration
        let storage = studioStorage
        artworkTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.artworkLoadGeneration == generation {
                    self.artworkTask = nil
                }
            }
            let nextArtwork: StudioArtwork
            let didLoad: Bool
            do {
                let theme = try await storage.load(targetProfileID)
                if theme == StudioTheme() {
                    nextArtwork = StudioArtwork()
                } else {
                    nextArtwork = try await storage.artwork(for: theme)
                }
                didLoad = true
            } catch {
                nextArtwork = StudioArtwork()
                didLoad = false
            }
            guard let self,
                  !Task.isCancelled,
                  self.artworkLoadGeneration == generation,
                  self.prefs.activeProfile.id == targetProfileID
            else { return }
            guard OnboardingFlow.shouldStartBackgroundWork(
                isRunning: self.isRunning,
                isSystemSuspended: self.isSystemSuspended
            ) else {
                if self.isRunning && self.isSystemSuspended {
                    self.pendingArtworkProfileID = targetProfileID
                }
                return
            }
            self.loadedArtworkProfileID = didLoad ? targetProfileID : nil
            if !self.wheelState.artwork.visuallyEquals(nextArtwork) {
                self.wheelState.artwork = nextArtwork
            }
        }
    }

    private func loadWheel(triggerDockScan: Bool = true, preservePresentation: Bool = false) {
        iconWarmupTask?.cancel()
        iconWarmupTask = nil
        iconWarmupGeneration &+= 1
        cancelRunningStateRefresh()

        let activeProfile = prefs.activeProfile
        loadedProfileID = activeProfile.id
        loadedWheelFingerprint = Self.wheelFingerprint(for: activeProfile)
        let delegate = NSApp?.delegate as? AppDelegate
        let snapshot: WheelSlotSnapshot
        if let delegate {
            let dockBundleIDs: [String]?
            if activeProfile.slotSource == .runningDockApps {
                dockBundleIDs = cachedRunningDockBundleIDs ?? []
            } else {
                cancelRunningDockScan()
                dockBundleIDs = nil
            }
            snapshot = delegate.wheelSnapshot(
                profile: activeProfile,
                runningDockBundleIDs: dockBundleIDs,
                cachedColorsOnly: true
            )
        } else {
            cancelRunningDockScan()
            // No live wheel to mirror: resolve one from prefs alone, which
            // always yields at least one (empty) slot.
            let cachedNames = fallbackNameCache
            snapshot = WheelSlotResolver.resolve(
                slotCount: activeProfile.slotCount,
                frequencyProfile: activeProfile.frequencyProfile,
                pinnedBundleIDs: activeProfile.pinnedBundleIDs,
                usageRecords: [],
                identityOverride: { _ in nil },
                appRef: { bundleID in
                    let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolved = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                        cachedNames[key],
                        for: key
                    ) ?? bundleID
                    return AppRef(bundleID: bundleID, name: resolved)
                },
                extractColor: { _ in nil },
                slotSource: activeProfile.slotSource,
                runningBundleIDs: activeProfile.slotSource == .runningDockApps ? (cachedRunningDockBundleIDs ?? []) : [],
                spatialMemoryMode: activeProfile.isSpatialMemoryActive
            )
        }
        lastWheelSnapshot = snapshot
        attemptedNameWarmupBundleIDs.removeAll()
        loadArtwork(for: activeProfile.id)
        let previousSummonProgress = wheelState.summonProgress
        let precomputedRunning = OnboardingFlow.seededRunningBundleIDs(
            slotSource: activeProfile.slotSource,
            cachedRunningDockBundleIDs: cachedRunningDockBundleIDs,
            cachedRunningBundleIDs: cachedRunningBundleIDs
        )
        let built = PracticeArenaModel.buildVisuals(
            from: snapshot,
            synchronousIcons: false,
            precomputedRunningBundleIDs: precomputedRunning
        )
        targets = built.targets
        // `slotCount` traps outside 1...36; never hand it an empty count.
        wheelState.slotCount = OnboardingGeometry.safeSlotCount(snapshot.displaySlotCount)
        wheelState.profileTint = activeProfile.tint
        wheelState.slots = built.haloSlots
        wheelState.scrollAnchor = nil
        if !preservePresentation {
            wheelState.phase = .idle
            wheelState.summonProgress = 0.55
        } else {
            if !isAimSettling {
                wheelState.phase = .idle
            }
            wheelState.summonProgress = previousSummonProgress
        }

        let slotByIndex = Dictionary(
            snapshot.slots.map { ($0.index, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        icons = built.visuals.compactMap { visual in
            guard visual.target.isApp else { return nil }
            let slot = slotByIndex[visual.target.slotIndex]
            let color = slot?.identityColor ?? IdentityColor(lightness: 0.7, chroma: 0, hue: 0)
            let bundleID = slot?.app?.bundleID ?? visual.target.bundleID ?? ""
            return IconItem(
                id: visual.target.slotIndex,
                bundleID: bundleID,
                name: visual.target.appName,
                icon: visual.icon,
                color: color
            )
        }
        if let delegate {
            let overrides = activeProfile.identityOverrides
            var seenColorIDs = Set<String>()
            pendingColorBundleIDs = snapshot.slots.compactMap { slot -> String? in
                guard let bundleID = slot.app?.bundleID,
                      !bundleID.isEmpty,
                      overrides[bundleID] == nil,
                      !delegate.hasCachedIdentityColor(for: bundleID),
                      seenColorIDs.insert(bundleID).inserted
                else { return nil }
                return bundleID
            }
        } else {
            pendingColorBundleIDs = []
        }
        if preservePresentation, flow.step == .aim, !flow.isCompleted(.aim), !isAimSettling {
            let currentTargetStillValid = aimTarget.map { current in
                targets.contains { $0.slotIndex == current.slotIndex && $0.bundleID == current.bundleID }
            } ?? false
            if !currentTargetStillValid {
                pickTarget()
            }
        }
        warmMissingIconsIfNeeded()
        refreshRunningStatesForCurrentSlots()
        if delegate != nil, activeProfile.slotSource == .runningDockApps, triggerDockScan {
            scheduleRunningDockScan()
        }
    }

    private func applyResolvedColorsInPlace(
        extractedColors: [String: IdentityColor?],
        delegate: AppDelegate?
    ) {
        let activeProfile = prefs.activeProfile
        guard activeProfile.id == loadedProfileID else { return }
        var resolvedBySlot: [Int: (color: IdentityColor, hasCandidate: Bool)] = [:]
        if let delegate {
            let currentBundleIDs = wheelState.slots.compactMap { $0.app?.bundleID }
            let refreshedSnapshot = delegate.wheelSnapshot(
                profile: activeProfile,
                runningDockBundleIDs: activeProfile.slotSource == .runningDockApps ? currentBundleIDs : nil,
                cachedColorsOnly: true
            )
            let byIndex = Dictionary(
                refreshedSnapshot.slots.map { ($0.index, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for slot in wheelState.slots {
                guard let bundleID = slot.app?.bundleID else { continue }
                if let fresh = byIndex[slot.id], fresh.app?.bundleID == bundleID {
                    resolvedBySlot[slot.id] = (fresh.identityColor, fresh.hasCandidateColor)
                } else if let extracted = extractedColors[bundleID], let color = extracted {
                    resolvedBySlot[slot.id] = (color.sanitized(), true)
                }
            }
        } else {
            for slot in wheelState.slots {
                guard let bundleID = slot.app?.bundleID,
                      let extracted = extractedColors[bundleID],
                      let color = extracted
                else { continue }
                resolvedBySlot[slot.id] = (color.sanitized(), true)
            }
        }
        guard !resolvedBySlot.isEmpty else { return }

        // Mutate a local copy and assign `wheelState.slots` once so active
        // `wheelState.phase` and `.committing` settlement stay undisturbed
        // without per-slot `objectWillChange` churn.
        var updatedSlots = wheelState.slots
        var didUpdateSlots = false
        for index in updatedSlots.indices {
            let slotID = updatedSlots[index].id
            if let resolved = resolvedBySlot[slotID],
               updatedSlots[index].identityColor != resolved.color {
                updatedSlots[index].identityColor = resolved.color
                didUpdateSlots = true
            }
        }
        if didUpdateSlots {
            wheelState.slots = updatedSlots
        }
        for index in targets.indices where targets[index].isApp {
            let slotIndex = targets[index].slotIndex
            if let resolved = resolvedBySlot[slotIndex] {
                let targetColor: IdentityColor? = resolved.hasCandidate ? resolved.color : nil
                if targets[index].color != targetColor {
                    targets[index].color = targetColor
                }
            }
        }
        if var activeTarget = aimTarget,
           activeTarget.isApp,
           let resolved = resolvedBySlot[activeTarget.slotIndex] {
            let targetColor: IdentityColor? = resolved.hasCandidate ? resolved.color : nil
            if activeTarget.color != targetColor {
                activeTarget.color = targetColor
                aimTarget = activeTarget
            }
        }
        var updatedIcons = false
        let refreshedIcons = icons.map { item -> IconItem in
            guard let resolved = resolvedBySlot[item.id], resolved.color != item.color else {
                return item
            }
            updatedIcons = true
            return IconItem(
                id: item.id,
                bundleID: item.bundleID,
                name: item.name,
                icon: item.icon,
                color: resolved.color
            )
        }
        if updatedIcons {
            icons = refreshedIcons
        }
    }

    private func applyResolvedNamesInPlace(_ resolvedNames: [String: String]) {
        guard !resolvedNames.isEmpty else { return }
        var normalizedNames: [String: String] = [:]
        normalizedNames.reserveCapacity(resolvedNames.count)
        for (rawBundleID, rawName) in resolvedNames {
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let name = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                rawName,
                for: bundleID
            ) else { continue }
            normalizedNames[bundleID] = name
        }
        guard !normalizedNames.isEmpty else { return }

        let currentNameSlots = wheelState.slots.map {
            WheelSlotNameWarmupPolicy.SlotNameState(
                slotID: $0.id,
                bundleID: $0.app?.bundleID,
                appName: $0.app?.name
            )
        }
        let nameUpdates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentNameSlots,
            resolvedNames: normalizedNames
        )
        if !nameUpdates.isEmpty {
            var updatedSlots = wheelState.slots
            var didUpdateSlots = false
            for index in updatedSlots.indices {
                let slotID = updatedSlots[index].id
                if let updatedName = nameUpdates[slotID],
                   let app = updatedSlots[index].app,
                   app.name != updatedName {
                    updatedSlots[index].app = AppRef(bundleID: app.bundleID, name: updatedName)
                    didUpdateSlots = true
                }
            }
            if didUpdateSlots {
                wheelState.slots = updatedSlots
            }
        }

        for index in targets.indices where targets[index].isApp {
            guard let rawBundleID = targets[index].bundleID else { continue }
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if let updatedName = normalizedNames[bundleID], targets[index].appName != updatedName {
                targets[index].appName = updatedName
            }
        }
        if var activeTarget = aimTarget,
           activeTarget.isApp,
           let rawBundleID = activeTarget.bundleID {
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if let updatedName = normalizedNames[bundleID], activeTarget.appName != updatedName {
                activeTarget.appName = updatedName
                aimTarget = activeTarget
            }
        }
        var updatedIcons = false
        let refreshedIcons = icons.map { item -> IconItem in
            let bundleID = item.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let updatedName = normalizedNames[bundleID], updatedName != item.name else {
                return item
            }
            updatedIcons = true
            return IconItem(
                id: item.id,
                bundleID: item.bundleID,
                name: updatedName,
                icon: item.icon,
                color: item.color
            )
        }
        if updatedIcons {
            icons = refreshedIcons
        }
    }

    private func warmMissingIconsIfNeeded() {
        guard OnboardingFlow.shouldStartBackgroundWork(
            isRunning: isRunning,
            isSystemSuspended: isSystemSuspended
        ) else {
            if isRunning && isSystemSuspended {
                pendingIconWarmup = true
            }
            return
        }
        guard iconWarmupTask == nil else { return }
        // First pick up any icons that arrived in the shared cache since
        // `buildVisuals` ran (e.g., via `AppDelegate` background warmup).
        var immediatelyHydrated = false
        let hydrated = icons.map { item -> IconItem in
            guard item.icon == nil,
                  !item.bundleID.isEmpty,
                  let cached = AppIconResolver.cachedIcon(for: item.bundleID)
            else { return item }
            immediatelyHydrated = true
            return IconItem(id: item.id, bundleID: item.bundleID, name: item.name, icon: cached, color: item.color)
        }
        if immediatelyHydrated {
            icons = hydrated
        }

        let delegate = NSApp?.delegate as? AppDelegate
        let overrides = prefs.activeProfile.identityOverrides
        let missingColorBundleIDs: [String]
        if let delegate, !pendingColorBundleIDs.isEmpty {
            var remaining: [String] = []
            var hadCachedColorsSinceLoad = false
            for bundleID in pendingColorBundleIDs {
                if overrides[bundleID] != nil {
                    continue
                }
                if delegate.hasCachedIdentityColor(for: bundleID) {
                    hadCachedColorsSinceLoad = true
                } else {
                    remaining.append(bundleID)
                }
            }
            pendingColorBundleIDs = remaining
            missingColorBundleIDs = remaining
            if hadCachedColorsSinceLoad {
                applyResolvedColorsInPlace(extractedColors: [:], delegate: delegate)
            }
        } else {
            missingColorBundleIDs = []
        }

        if let delegate,
           prefs.activeProfile.id == loadedProfileID,
           wheelState.slots.contains(where: { slot in
               guard let app = slot.app else { return false }
               return WheelSlotNameWarmupPolicy.normalizedDisplayName(
                   app.name,
                   for: app.bundleID
               ) == nil && delegate.hasCachedName(for: app.bundleID)
           }) {
            let activeProfile = prefs.activeProfile
            let currentBundleIDs = wheelState.slots.compactMap { $0.app?.bundleID }
            let refreshedSnapshot = delegate.wheelSnapshot(
                profile: activeProfile,
                runningDockBundleIDs: activeProfile.slotSource == .runningDockApps ? currentBundleIDs : nil,
                cachedColorsOnly: true
            )
            var hydratedNames: [String: String] = [:]
            for slot in refreshedSnapshot.slots {
                guard let app = slot.app,
                      let normalizedName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                          app.name,
                          for: app.bundleID
                      )
                else { continue }
                hydratedNames[app.bundleID] = normalizedName
            }
            if !hydratedNames.isEmpty {
                applyResolvedNamesInPlace(hydratedNames)
            }
        }

        let missingNameBundleIDs: [String]
        if let snapshot = lastWheelSnapshot {
            missingNameBundleIDs = WheelSlotNameWarmupPolicy.missingNameBundleIDs(
                in: snapshot,
                hasCachedName: { [self] bid in
                    if self.attemptedNameWarmupBundleIDs.contains(bid) { return true }
                    if let delegate {
                        return delegate.hasCachedName(for: bid)
                    }
                    return WheelSlotNameWarmupPolicy.normalizedDisplayName(
                        self.fallbackNameCache[bid],
                        for: bid
                    ) != nil
                }
            )
        } else {
            missingNameBundleIDs = []
        }

        var seenCold = Set<String>()
        let coldBundleIDs = icons.compactMap { item -> String? in
            guard item.icon == nil,
                  !item.bundleID.isEmpty,
                  seenCold.insert(item.bundleID).inserted
            else { return nil }
            return item.bundleID
        }
        guard !coldBundleIDs.isEmpty || !missingColorBundleIDs.isEmpty || !missingNameBundleIDs.isEmpty else {
            return
        }

        iconWarmupGeneration &+= 1
        let generation = iconWarmupGeneration
        let colorsToWarm = missingColorBundleIDs
        let namesToWarm = missingNameBundleIDs
        let iconsToWarm = coldBundleIDs
        iconWarmupTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> (colors: [String: IdentityColor?], names: [String: String]) in
                var extracted: [String: IdentityColor?] = [:]
                if !colorsToWarm.isEmpty {
                    let extractor = DominantColorExtractor()
                    extracted.reserveCapacity(colorsToWarm.count)
                    for bundleID in colorsToWarm {
                        if Task.isCancelled { return (extracted, [:]) }
                        guard let cg = AppIconResolver.cachedCGIcon(for: bundleID)
                            ?? AppIconResolver.cgIcon(for: bundleID)
                        else { continue }
                        extracted.updateValue(extractor.extract(from: cg), forKey: bundleID)
                    }
                }
                var resolvedNames: [String: String] = [:]
                if !namesToWarm.isEmpty {
                    resolvedNames.reserveCapacity(namesToWarm.count)
                    for bundleID in namesToWarm {
                        if Task.isCancelled { return (extracted, resolvedNames) }
                        guard let url = AppIconResolver.applicationURL(for: bundleID) else { continue }
                        let rawName = AppIconResolver.localizedAppName(for: url)
                        if let localizedName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                            rawName,
                            for: bundleID
                        ) {
                            resolvedNames[bundleID] = localizedName
                        }
                    }
                }
                for bundleID in iconsToWarm {
                    if Task.isCancelled { return (extracted, resolvedNames) }
                    if AppIconResolver.cachedIcon(for: bundleID) == nil {
                        AppIconResolver.prefetchIcon(bundleID: bundleID)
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
                  self.iconWarmupGeneration == generation
            else { return }
            self.iconWarmupTask = nil
            guard OnboardingFlow.shouldStartBackgroundWork(
                isRunning: self.isRunning,
                isSystemSuspended: self.isSystemSuspended
            ) else {
                if self.isRunning && self.isSystemSuspended {
                    self.pendingIconWarmup = true
                }
                return
            }
            if !colorsToWarm.isEmpty {
                let processed = Set(colorsToWarm)
                self.pendingColorBundleIDs.removeAll { processed.contains($0) }
            }
            self.attemptedNameWarmupBundleIDs.formUnion(namesToWarm)
            let delegate = NSApp?.delegate as? AppDelegate
            let extractedColors = result.colors
            let resolvedNames = result.names
            if !extractedColors.isEmpty {
                delegate?.seedIdentityColorCache(extractedColors)
                self.applyResolvedColorsInPlace(extractedColors: extractedColors, delegate: delegate)
            }
            if !resolvedNames.isEmpty {
                if let delegate {
                    delegate.seedNameCache(resolvedNames)
                } else {
                    for (rawBundleID, rawName) in resolvedNames {
                        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let name = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                            rawName,
                            for: bundleID
                        ),
                        WheelSlotNameWarmupPolicy.normalizedDisplayName(
                            self.fallbackNameCache[bundleID],
                            for: bundleID
                        ) == nil else { continue }
                        self.fallbackNameCache[bundleID] = name
                    }
                }
                self.applyResolvedNamesInPlace(resolvedNames)
            }
            var updatedAny = false
            let refreshed = self.icons.map { item -> IconItem in
                guard item.icon == nil,
                      !item.bundleID.isEmpty,
                      let icon = AppIconResolver.cachedIcon(for: item.bundleID)
                else { return item }
                updatedAny = true
                return IconItem(id: item.id, bundleID: item.bundleID, name: item.name, icon: icon, color: item.color)
            }
            if updatedAny {
                self.icons = refreshed
            }
        }
    }
}
