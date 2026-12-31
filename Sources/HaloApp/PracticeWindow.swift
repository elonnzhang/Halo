import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Practice Arena: a regular titled window hosting the REAL `RadialView`
/// (same Liquid Glass disc, specular arc, feathered edge, identity glow,
/// recessed center hub, floating glass label chip, and gestures as live Halo)
/// isolated on its own `HaloState`. Everything stays in-process: no
/// Accessibility, no global hotkey, no app switching, no UsageStore writes.
@MainActor
final class PracticeWindowController: NSObject, NSWindowDelegate {
    static let shared = PracticeWindowController()

    private var window: NSWindow?
    private var model: PracticeArenaModel?
    private var systemSuspendState = SystemSuspendState()
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceSystemObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var distributedSystemObservers: [NSObjectProtocol] = []
    private var scrollAccumulator = SlotScrollAccumulator()
    private var pendingInitialAnnouncement = false
    private var didRefreshOnDeminiaturize = false

    private static let preferredContentSize = CGSize(width: 640, height: 780)
    private static let minimumContentSize = CGSize(width: 480, height: 360)
    private static let screenMargin: CGFloat = 12

    fileprivate static let verticalScrollThreshold: CGFloat = 560

    private struct TeardownHandles: @unchecked Sendable {
        let screenObserver: NSObjectProtocol?
        let workspaceSystemObservers: [NSObjectProtocol]
        let distributedSystemObservers: [NSObjectProtocol]
    }

    deinit {
        let handles = TeardownHandles(
            screenObserver: screenObserver,
            workspaceSystemObservers: workspaceSystemObservers,
            distributedSystemObservers: distributedSystemObservers
        )
        guard handles.screenObserver != nil
            || !handles.workspaceSystemObservers.isEmpty
            || !handles.distributedSystemObservers.isEmpty
        else { return }
        let cleanup: @MainActor () -> Void = {
            if let observer = handles.screenObserver {
                NotificationCenter.default.removeObserver(observer)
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

    private func installScreenObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clampToScreenIfNeeded()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func handleSystemSuspend(reason: SystemSuspendState) {
        guard window != nil, let model else { return }
        guard systemSuspendState.suspend(reason) else { return }
        model.setSystemSuspended(true)
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard window != nil else { return }
        guard systemSuspendState.resume(reason) else { return }
        model?.setSystemSuspended(false)
    }

    @discardableResult
    private func clearSystemSuspendIfNeeded() -> Bool {
        let didResume = systemSuspendState.clearAll()
        guard didResume || model?.isSystemSuspended == true else { return false }
        return model?.setSystemSuspended(false) == true
    }

    private func installSystemLifecycleObservers() {
        guard workspaceSystemObservers.isEmpty && distributedSystemObservers.isEmpty else { return }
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

    private func clampToScreenIfNeeded() {
        guard let window, !window.isMiniaturized else { return }
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            window,
            defaultMinContentSize: Self.minimumContentSize
        )
    }

    func show(prefs: AppPreferences) {
        if let window {
            NSApp.setActivationPolicy(.regular)
            let beforeAnnouncementCount = model?.announcementCount ?? 0
            didRefreshOnDeminiaturize = false
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            let refreshedOnResume = didRefreshOnDeminiaturize
                || (model?.setMiniaturized(false) == true)
                || clearSystemSuspendIfNeeded()
            didRefreshOnDeminiaturize = false
            if !refreshedOnResume {
                // Reopening picks up latest wheel state unless a run, feedback, or summary is active.
                model?.refreshIfNotMidRound(announce: false)
            }
            window.makeKeyAndOrderFront(nil)
            clampToScreenIfNeeded()
            installScreenObserver()
            installSystemLifecycleObservers()
            activateApp()
            if (model?.announcementCount ?? 0) == beforeAnnouncementCount {
                announceInitialTargetWhenReady()
            } else {
                pendingInitialAnnouncement = false
            }
            return
        }

        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let chrome = SecondaryWindowPlacement.chromeSize(for: styleMask)
        let fittedFrame: CGRect? = screen.map { targetScreen in
            SecondaryWindowPlacement.fittedFrame(
                preferredContentSize: Self.preferredContentSize,
                minContentSize: Self.minimumContentSize,
                chromeSize: chrome,
                in: targetScreen.visibleFrame,
                margin: Self.screenMargin
            )
        }
        let initialContentSize: NSSize
        if let fittedFrame {
            initialContentSize = NSSize(
                width: max(0, fittedFrame.width - chrome.width),
                height: max(0, fittedFrame.height - chrome.height)
            )
        } else {
            initialContentSize = NSSize(
                width: Self.preferredContentSize.width,
                height: Self.preferredContentSize.height
            )
        }

        let model = PracticeArenaModel(prefs: prefs)
        model.canAnnounce = { [weak self] in
            self?.window?.isKeyWindow == true && NSApp.isActive
        }
        model.onRunStarted = { [weak self] in
            self?.scrollAccumulator.reset()
        }
        let host = NSHostingController(rootView: PracticeArenaView(model: model, prefs: prefs))
        host.sizingOptions = []
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialContentSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        w.title = NSLocalizedString("Practice Arena — Halo", comment: "Practice window title")
        w.contentViewController = host
        w.contentMinSize = fittedFrame.map {
            SecondaryWindowPlacement.clampedContentMinSize(
                defaultMinContentSize: Self.minimumContentSize,
                clampedFrameSize: $0.size,
                chromeSize: chrome
            )
        } ?? Self.minimumContentSize
        w.setContentSize(initialContentSize)
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.delegate = self

        if let fittedFrame {
            w.setFrame(fittedFrame, display: false)
        }

        _ = systemSuspendState.clearAll()
        self.window = w
        self.model = model
        installMonitors(prefs: prefs)
        installScreenObserver()
        installSystemLifecycleObservers()

        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        activateApp()
        announceInitialTargetWhenReady()
    }

    private func announceInitialTargetWhenReady() {
        if model?.flushPendingAnnouncementOnResume() == true {
            pendingInitialAnnouncement = false
            return
        }
        if model?.canAnnounce() == true {
            pendingInitialAnnouncement = false
            model?.announceCurrentTarget(priority: .medium)
        } else {
            pendingInitialAnnouncement = true
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        model?.setMiniaturized(true)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        let refreshedAfterDeminiaturize = model?.setMiniaturized(false) == true
        let refreshedAfterResume = clearSystemSuspendIfNeeded()
        didRefreshOnDeminiaturize = refreshedAfterDeminiaturize || refreshedAfterResume
        clampToScreenIfNeeded()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let keyWindow = notification.object as? NSWindow,
              keyWindow === window
        else { return }
        let beforeAnnouncementCount = model?.announcementCount ?? 0
        _ = clearSystemSuspendIfNeeded()
        let flushed = model?.flushPendingAnnouncementOnResume() == true
        if flushed || (model?.announcementCount ?? 0) != beforeAnnouncementCount {
            pendingInitialAnnouncement = false
            return
        }
        guard pendingInitialAnnouncement else { return }
        pendingInitialAnnouncement = false
        model?.announceCurrentTarget(priority: .medium)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        pendingInitialAnnouncement = false
        didRefreshOnDeminiaturize = false
        _ = systemSuspendState.clearAll()
        removeScreenObserver()
        removeSystemLifecycleObservers()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        keyMonitor = nil
        scrollMonitor = nil
        scrollAccumulator.reset()
        model?.onRunStarted = nil
        model?.canAnnounce = { false }
        model?.stop()
        model = nil
        window = nil
        // Settings may still be open (Practice is launched from there);
        // only drop back to a menu-bar-only app when nothing else is up.
        if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: closing) {
            if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                NSColorPanel.shared.orderOut(nil)
            }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func hasBlockingChildWindow(on window: NSWindow) -> Bool {
        if window.attachedSheet != nil || !window.sheets.isEmpty {
            return true
        }
        return (window.childWindows ?? []).contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.canBecomeKey
        }
    }

    private static func modeShortcut(for event: NSEvent) -> PracticeMode? {
        guard let index = KeyboardLayoutResolver.practiceModeIndex(
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: Int(event.keyCode)
        ) else { return nil }
        switch index {
        case 0: return .guided
        case 1: return .speedDrill
        case 2: return .colorMemory
        default: return nil
        }
    }

    private static func profileCycleShortcut(for event: NSEvent) -> Int? {
        KeyboardLayoutResolver.profileCycleDelta(
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: Int(event.keyCode)
        )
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

    private func installMonitors(prefs: AppPreferences) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only this window's key events, and never behind an open sheet,
            // confirmation dialog, or menu popover; Settings and other windows
            // keep their arrow / digit keys.
            guard let self,
                  let window = self.window,
                  event.window === window,
                  window.isKeyWindow,
                  !self.hasBlockingChildWindow(on: window)
            else { return event }

            // While paused (miniaturized/system-suspended) or presenting the
            // reset-confirmation dialog, pass key events (including Esc to
            // dismiss the confirmation dialog) through to AppKit/SwiftUI.
            if let model = self.model,
               !PracticeSession.allowsWindowCommand(
                   isPaused: !model.isLiveRefreshAllowed,
                   isConfirmingReset: model.isConfirmingReset
               ) {
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            if mods == .command {
                if let targetMode = Self.modeShortcut(for: event) {
                    if !event.isARepeat, let model = self.model, model.mode != targetMode {
                        self.scrollAccumulator.reset()
                        model.start(mode: targetMode)
                    }
                    return nil
                }
                if prefs.profiles.count > 1, let profileDelta = Self.profileCycleShortcut(for: event) {
                    if !event.isARepeat, let model = self.model {
                        self.scrollAccumulator.reset()
                        model.cycleProfile(by: profileDelta)
                    }
                    return nil
                }
                let isRestartKey = KeyboardLayoutResolver.commandShortcutLetter(
                    characters: event.characters,
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                    keyCode: Int(event.keyCode)
                ) == "r"
                if isRestartKey,
                   let model = self.model,
                   PracticeSession.allowsRestartShortcut(showsSummary: model.showsSummary) {
                    if !event.isARepeat {
                        self.scrollAccumulator.reset()
                        model.playAgain()
                    }
                    return nil
                }
                // Leave other ⌘-shortcuts (⌘W, ⌘Q, ⌘M, and summary ⌘R / ⌘C) to the responder/menu chain.
                return event
            }

            // Never swallow multi-modifier ⌘ chords (⌘⇧3/4/5 Screenshots,
            // ⌘⌥Esc Force Quit, ⌘⌃Q Lock Screen, etc.).
            guard !mods.contains(.command) else { return event }

            let keyCode = Int(event.keyCode)
            let isDigitSlotKey = PracticeArenaModel.digitSlot(forKeyCode: keyCode) != nil
            let hasShift = mods.contains(.shift)

            // Never swallow ⌃ / ⌥ / non-digit ⇧ / multi-modifier system
            // shortcuts (⌃Space, ⌃←/→, ⌥←/→, ⌥1, ⇧Space, etc.); allow pure
            // ⇧ + top-row digit slot keys during an active round when
            // `numberKeyCommit` is enabled (e.g. AZERTY layouts).
            guard PracticeSession.allowsNonCommandKeyEvent(
                hasOption: mods.contains(.option),
                hasControl: mods.contains(.control),
                hasShift: hasShift,
                isDigitSlotKey: isDigitSlotKey,
                numberKeyCommit: prefs.numberKeyCommit,
                showsSummary: self.model?.showsSummary ?? false,
                isUnavailable: self.model?.session.isUnavailable ?? true
            ) else { return event }

            if !hasShift, keyCode == 53 { // Esc
                if !event.isARepeat || PracticeSession.allowsKeyRepeat(forKeyCode: event.keyCode) {
                    window.performClose(nil)
                }
                return nil
            }

            // Under Full Keyboard Access, let AppKit handle activation and
            // navigation keys when a control (segmented picker, button, menu,
            // text view) has keyboard focus instead of hijacking them for wheel
            // navigation or play-again.
            let isControlKey = keyCode == 36 || keyCode == 76 || keyCode == 49
                || (123...126).contains(keyCode)
            if !hasShift, isControlKey, Self.isFocusedInteractiveControl(window.firstResponder) {
                return event
            }

            return self.model?.handleKey(keyCode: keyCode, isRepeat: event.isARepeat) == true ? nil : event
        }

        // Scroll wheel slot cycling — shares `SlotScrollAccumulator` with
        // `InputMonitorCoordinator` and honors `prefs.scrollToSwitch`.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if self.hasBlockingChildWindow(on: window) {
                self.scrollAccumulator.reset()
                return event
            }
            guard let model = self.model else {
                self.scrollAccumulator.reset()
                return event
            }
            switch PracticeSession.scrollWheelRoutingDecision(
                scrollToSwitch: prefs.scrollToSwitch,
                showsSummary: model.showsSummary,
                isUnavailable: model.session.isUnavailable,
                isPaused: !model.isLiveRefreshAllowed,
                isConfirmingReset: model.isConfirmingReset,
                isWindowTallEnough: window.contentLayoutRect.height >= Self.verticalScrollThreshold,
                canInteractWithWheel: model.canInteractWithWheel
            ) {
            case .passThrough:
                self.scrollAccumulator.reset()
                return event
            case .swallow:
                self.scrollAccumulator.reset()
                return nil
            case .route:
                break
            }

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
                    model.advanceSelection(by: direction)
                }
            }
            return nil
        }
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

// MARK: - Model

/// Short-lived result shown after each submission before the next round.
struct PracticeFeedback: Equatable {
    let attempt: PracticeAttempt
}

/// One wheel slot plus its resolved icon, snapshotted when a run starts.
struct PracticeSlotVisual {
    let target: PracticeTarget
    let icon: NSImage?
    /// N / NE / … for slots on a compass point, else the 1-based number.
    let directionLabel: String
}

/// One-shot identity-color ripple played inside the Practice stage on a hit.
struct PracticeRippleBurst: Equatable {
    let id: Int
    let color: IdentityColor
}

@MainActor
final class PracticeArenaModel: ObservableObject {
    @Published private(set) var mode: PracticeMode = .guided
    @Published private(set) var practicedProfileID: UUID
    @Published private(set) var profileName: String = ""
    @Published private(set) var session: PracticeSession
    @Published private(set) var visuals: [PracticeSlotVisual] = []
    @Published private(set) var directionLabels: [Int: String] = [:]
    @Published private(set) var feedback: PracticeFeedback?
    @Published private(set) var lastReactionMs: Int?
    /// Bumped on every miss; drives the wheel's shake animation.
    @Published private(set) var missCount = 0
    /// Brief identity-color ripple ring on hit, echoing Halo's commit ripple.
    @Published private(set) var rippleBurst: PracticeRippleBurst?
    /// Stored personal bests for the active mode, refreshed on mode switch,
    /// run completion and reset.
    @Published private(set) var statsRecord: PracticeModeRecord?
    /// What the run shown on the summary page changed, captured once when the
    /// final round landed. `nil` outside a finished run (or after a reset).
    @Published private(set) var lastRunDelta: PracticeRecordDelta?
    @Published private(set) var isAwaitingInitialDockScan = false
    @Published private(set) var isWarmingUpColors = false

    /// Dedicated isolated `HaloState` driving the real `RadialView` inside
    /// Practice Arena — never shares state with live `AppDelegate`.
    let wheelState = HaloState()

    /// VoiceOver announcements only fire while Practice Arena owns the active
    /// key window so background profile edits from Settings never intrude.
    var canAnnounce: () -> Bool = { false }
    /// Notifies `PracticeWindowController` whenever a fresh run starts (mode
    /// switch, profile switch, play again, or structural profile update) so
    /// partial scroll state is always cleared.
    var onRunStarted: (() -> Void)?

    private let prefs: AppPreferences
    private let statsStore: PracticeStatsStore
    private let snapshotProvider: (() -> (profileName: String, tint: IdentityColor?, snapshot: WheelSlotSnapshot))?
    private var roundClock = PracticeRoundClock()
    private enum PendingAnnouncement: Equatable {
        case target(priority: NSAccessibilityPriorityLevel)
        case complete
    }
    private var pendingAnnouncementOnResume: PendingAnnouncement?
    private(set) var announcementCount: UInt64 = 0
    private nonisolated(unsafe) var feedbackTask: Task<Void, Never>?
    private var rippleCounter = 0
    /// Guards against submitting the same completed session twice.
    private var didSubmitCurrentRun = false
    /// Snapshot of the `BindingProfile` most recently applied by `start(mode:)`,
    /// preventing redundant restarts when SwiftUI fires `syncPracticedProfileUpdate`
    /// right after a local profile switch.
    private var lastAppliedProfile: BindingProfile?

    /// Subset of `BindingProfile` fields that affect the wheel's rendered
    /// slots, labels, colours, or ambient tint. Pure metadata edits (profile
    /// name, auto-switch trigger apps, display triggers) leave this unchanged
    /// so they never reshuffle an open round or wipe a completed summary.
    private struct WheelStructureSignature: Equatable {
        let slotCount: Int
        let slotSource: ProfileSlotSource
        let pinnedBundleIDs: [String?]
        let overflowPinnedBundleIDs: [String]
        let frequencyProfile: FrequencyProfile
        let spatialMemoryMode: Bool
        let tint: IdentityColor?
        let identityOverrides: [String: IdentityColor]

        init(_ profile: BindingProfile) {
            self.slotCount = profile.slotCount
            self.slotSource = profile.slotSource
            self.pinnedBundleIDs = profile.pinnedBundleIDs
            self.overflowPinnedBundleIDs = profile.overflowPinnedBundleIDs
            self.frequencyProfile = profile.frequencyProfile
            self.spatialMemoryMode = profile.spatialMemoryMode
            self.tint = profile.tint
            self.identityOverrides = profile.identityOverrides
        }
    }

    init(
        prefs: AppPreferences,
        snapshotProvider: (() -> (profileName: String, tint: IdentityColor?, snapshot: WheelSlotSnapshot))? = nil,
        statsStore: PracticeStatsStore = PracticeStatsStore()
    ) {
        self.prefs = prefs
        self.practicedProfileID = prefs.activeProfileID
        self.snapshotProvider = snapshotProvider
        self.statsStore = statsStore
        self.session = PracticeSession(mode: .guided, slots: [], seed: 0)
        self.wheelState.onCommit = { [weak self] in
            self?.commitHoveredWheelSlot()
        }
        start(mode: .guided, announce: false)
    }

    private let studioStorage = StudioStorage()
    private var loadedArtworkProfileID: UUID?
    private nonisolated(unsafe) var artworkTask: Task<Void, Never>?
    private var artworkLoadGeneration: UInt64 = 0
    private nonisolated(unsafe) var iconWarmupTask: Task<Void, Never>?
    private var iconWarmupGeneration: UInt64 = 0
    private var lastWheelSnapshot: WheelSlotSnapshot?
    private var fallbackNameCache: [String: String] = [:]
    private var attemptedNameWarmupBundleIDs: Set<String> = []
    private var cachedRunningDockBundleIDs: [String]?
    private nonisolated(unsafe) var runningDockScanTask: Task<Void, Never>?
    private var runningDockScanGeneration: UInt64 = 0
    private var cachedRunningBundleIDs: Set<String> = []
    private nonisolated(unsafe) var runningStateRefreshTask: Task<Void, Never>?
    private var runningStateRefreshGeneration: UInt64 = 0

    @Published private(set) var isMiniaturized = false
    @Published private(set) var isSystemSuspended = false
    @Published private(set) var isConfirmingReset = false
    private var pendingProfileSync = false
    private var pendingProfileOrSessionRefresh = false
    private var pendingRunningStateRefresh = false
    @Published private var pendingIconOrColorWarmup = false
    private var pendingArtworkProfileID: UUID?

    private var isPendingInitialDockScan: Bool {
        PracticeSession.isPendingInitialDockScan(
            slotSource: practicedProfile.slotSource,
            hasCachedRunningDockBundleIDs: cachedRunningDockBundleIDs != nil,
            hasSnapshotProvider: snapshotProvider != nil
        )
    }

    var isLiveRefreshAllowed: Bool {
        PracticeSession.shouldProcessLiveRefresh(
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    var canHandleWindowCommand: Bool {
        PracticeSession.allowsWindowCommand(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        )
    }

    var canPerformSummaryAction: Bool {
        PracticeSession.allowsSummaryAction(
            showsSummary: showsSummary,
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        )
    }

    var canPerformUnavailableAction: Bool {
        PracticeSession.allowsUnavailableAction(
            isUnavailable: unavailableReason != nil,
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        )
    }

    var canOpenRecordResetMenu: Bool {
        PracticeSession.allowsRecordResetMenu(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset,
            hasFeedback: feedback != nil
        )
    }

    private var isRoundClockPaused: Bool {
        PracticeSession.shouldPauseRoundClock(
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isConfirmingReset: isConfirmingReset
        )
    }

    @discardableResult
    func setMiniaturized(_ miniaturized: Bool) -> Bool {
        guard isMiniaturized != miniaturized else { return false }
        let wasLive = isLiveRefreshAllowed
        let wasClockPaused = isRoundClockPaused
        isMiniaturized = miniaturized
        return handlePauseStateTransition(wasLive: wasLive, wasClockPaused: wasClockPaused)
    }

    @discardableResult
    func setSystemSuspended(_ suspended: Bool) -> Bool {
        guard isSystemSuspended != suspended else { return false }
        let wasLive = isLiveRefreshAllowed
        let wasClockPaused = isRoundClockPaused
        isSystemSuspended = suspended
        return handlePauseStateTransition(wasLive: wasLive, wasClockPaused: wasClockPaused)
    }

    func setConfirmingReset(_ confirming: Bool) {
        guard isConfirmingReset != confirming else { return }
        let wasClockPaused = isRoundClockPaused
        isConfirmingReset = confirming
        if confirming {
            switch wheelState.phase {
            case .committing, .idle:
                break
            default:
                wheelState.phase = .idle
            }
        }
        syncRoundClockPauseTransition(wasPaused: wasClockPaused)
        if !confirming && isLiveRefreshAllowed {
            let didRestartSession = flushDeferredRefreshesOnResume()
            if !didRestartSession {
                flushPendingAnnouncementOnResume()
            }
        }
    }

    private func syncRoundClockPauseTransition(wasPaused: Bool) {
        let isPaused = isRoundClockPaused
        guard wasPaused != isPaused else { return }
        if isPaused {
            roundClock.pause(at: ProcessInfo.processInfo.systemUptime)
        } else {
            roundClock.resume(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    @discardableResult
    private func handlePauseStateTransition(wasLive: Bool, wasClockPaused: Bool) -> Bool {
        syncRoundClockPauseTransition(wasPaused: wasClockPaused)
        let isLive = isLiveRefreshAllowed
        guard wasLive != isLive else { return false }
        if !isLive {
            pauseBackgroundTasks()
            return false
        }
        let didRestartSession = flushDeferredRefreshesOnResume()
        if !didRestartSession {
            flushPendingAnnouncementOnResume()
        }
        return didRestartSession
    }

    @discardableResult
    func flushPendingAnnouncementOnResume() -> Bool {
        guard PracticeSession.shouldAnnounce(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        ),
              canAnnounce(),
              let pending = pendingAnnouncementOnResume
        else { return false }
        pendingAnnouncementOnResume = nil
        switch pending {
        case .complete:
            guard showsSummary else { return false }
            announcePracticeComplete(priority: .medium)
            return true
        case .target(let priority):
            guard !showsSummary,
                  !isAwaitingInitialDockScan,
                  !session.isCompleted,
                  !session.isUnavailable,
                  session.currentTarget != nil
            else { return false }
            if isPendingInitialDockScan {
                return false
            }
            announceCurrentTarget(priority: priority)
            return true
        }
    }

    private func pauseBackgroundTasks() {
        // Cancel display-only background work while preserving in-progress
        // round state (`isMidRound`), `showsSummary`, and short-lived
        // `feedbackTask`.
        if runningDockScanTask != nil {
            runningDockScanTask?.cancel()
            runningDockScanTask = nil
            runningDockScanGeneration &+= 1
            isAwaitingInitialDockScan = isPendingInitialDockScan
            pendingProfileOrSessionRefresh = true
        } else if isAwaitingInitialDockScan {
            isAwaitingInitialDockScan = isPendingInitialDockScan
            if isAwaitingInitialDockScan {
                pendingProfileOrSessionRefresh = true
            }
        }
        if runningStateRefreshTask != nil {
            cancelRunningStateRefresh()
            pendingRunningStateRefresh = true
        }
        if iconWarmupTask != nil {
            iconWarmupTask?.cancel()
            iconWarmupTask = nil
            iconWarmupGeneration &+= 1
            isWarmingUpColors = false
            pendingIconOrColorWarmup = true
        }
        if artworkTask != nil {
            artworkTask?.cancel()
            artworkTask = nil
            artworkLoadGeneration &+= 1
            pendingArtworkProfileID = practicedProfileID
        }
    }

    /// Coalesces any updates missed while Dock-minimized or system-suspended
    /// into a single catch-up pass. Returns `true` if a full `start(...)` ran.
    private func flushDeferredRefreshesOnResume() -> Bool {
        guard isLiveRefreshAllowed else { return false }

        if !prefs.profiles.contains(where: { $0.id == practicedProfileID }) {
            if isConfirmingReset {
                pendingProfileSync = true
            } else {
                practicedProfileID = prefs.activeProfileID
                start(mode: mode, announce: false)
                return true
            }
        }

        if pendingProfileSync, !isConfirmingReset {
            pendingProfileSync = false
            let current = practicedProfile
            if profileName != current.name {
                profileName = current.name
            }
            let structureChanged = lastAppliedProfile.map {
                WheelStructureSignature($0) != WheelStructureSignature(current)
            } ?? true
            if structureChanged {
                pendingProfileOrSessionRefresh = true
            } else {
                lastAppliedProfile = current
            }
        }

        if pendingProfileOrSessionRefresh {
            if PracticeSession.canRefreshIdleSession(
                isMidRound: isMidRound,
                showsSummary: showsSummary,
                hasFeedback: feedback != nil,
                isConfirmingReset: isConfirmingReset
            ) {
                pendingProfileOrSessionRefresh = false
                start(mode: mode, announce: false)
                return true
            } else if !isConfirmingReset {
                pendingProfileOrSessionRefresh = false
            }
        }

        if isAwaitingInitialDockScan {
            if isPendingInitialDockScan {
                if runningDockScanTask == nil {
                    scheduleRunningDockScan(announceIfChanged: false)
                }
            } else {
                isAwaitingInitialDockScan = false
            }
        }

        if pendingRunningStateRefresh {
            pendingRunningStateRefresh = false
            refreshRunningStatesForCurrentSlots()
        }
        if pendingIconOrColorWarmup, !isConfirmingReset {
            pendingIconOrColorWarmup = false
            scheduleIconAndColorWarmupIfNeeded(for: practicedProfile)
        }
        if let artID = pendingArtworkProfileID {
            pendingArtworkProfileID = nil
            syncAppliedStudioArtwork(for: artID)
        }
        return false
    }

    deinit {
        feedbackTask?.cancel()
        artworkTask?.cancel()
        iconWarmupTask?.cancel()
        runningDockScanTask?.cancel()
        runningStateRefreshTask?.cancel()
    }

    /// Profile currently being practiced in this window (local to Practice
    /// Arena; never mutates `prefs.activeProfileID`). Falls back to
    /// `prefs.activeProfile` if the previously chosen profile was deleted.
    var practicedProfile: BindingProfile {
        if let match = prefs.profiles.first(where: { $0.id == practicedProfileID }) {
            return match
        }
        return prefs.activeProfile
    }

    var slotCount: Int { session.slotCount }

    /// True once the user has answered at least one round and hasn't finished
    /// yet. Within a run the wheel snapshot stays frozen.
    var isMidRound: Bool {
        !session.attempts.isEmpty && !session.isCompleted && !session.isUnavailable
    }

    /// Slot the UI should point at: the just-answered target while feedback
    /// is on screen, otherwise the live round's target.
    var displayedTarget: PracticeTarget? {
        let base: PracticeTarget?
        if let feedback, session.slots.indices.contains(feedback.attempt.targetSlot) {
            base = session.slots[feedback.attempt.targetSlot]
        } else {
            base = session.currentTarget
        }
        guard var target = base else { return nil }
        if target.isApp,
           visuals.indices.contains(target.slotIndex),
           visuals[target.slotIndex].target.bundleID == target.bundleID,
           let resolvedColor = visuals[target.slotIndex].target.color {
            target.color = resolvedColor
        }
        return target
    }

    var showsSummary: Bool { session.isCompleted && feedback == nil }

    var unavailableReason: PracticeUnavailableReason? { session.unavailableReason }

    var isDeferringUnavailableBanner: Bool {
        PracticeSession.shouldDeferUnavailableBanner(
            reason: unavailableReason,
            isAwaitingInitialDockScan: isAwaitingInitialDockScan,
            isWarmingUpColors: isWarmingUpColors,
            hasPendingColorWarmup: pendingIconOrColorWarmup
        )
    }

    var summary: PracticeSummary? {
        if case .completed(let summary) = session.state { return summary }
        return nil
    }

    /// 1-based round shown in the HUD. While feedback is on screen it stays
    /// on the round just answered.
    var displayedRound: Int {
        let total = session.targets.count
        let round = feedback != nil ? session.attempts.count : session.attempts.count + 1
        return max(1, min(round, total))
    }

    var hasAnyApps: Bool { session.appCount > 0 }
    var hasEmptySlots: Bool { session.slots.contains { !$0.isApp } }
    var canPlaySpeedDrill: Bool { session.appCount >= 2 }
    var hasColoredApps: Bool {
        max(session.coloredAppCount, visuals.filter { $0.target.hasChromaticColor }.count) >= 2
    }

    /// Personal bests for the current mode, if the user has ever finished a
    /// run in it.
    var hasStatsRecord: Bool { statsRecord != nil }

    var canInteractWithWheel: Bool {
        PracticeSession.allowsWheelInteraction(
            isAwaitingInitialDockScan: isAwaitingInitialDockScan,
            hasFeedback: feedback != nil,
            isCompleted: session.isCompleted,
            isUnavailable: session.isUnavailable,
            isConfirmingReset: isConfirmingReset,
            isPaused: !isLiveRefreshAllowed
        )
    }

    /// Build the `RadialPracticeOverlay` passed into the real `RadialView`.
    func practiceOverlay(fitDiameter: CGFloat, interactive: Bool) -> RadialPracticeOverlay {
        var revealed: Set<Int> = []
        if let feedback {
            revealed.insert(feedback.attempt.targetSlot)
            revealed.insert(feedback.attempt.chosenSlot)
        }
        let wrongSlot: Int? = {
            guard let feedback, !feedback.attempt.isCorrect else { return nil }
            return feedback.attempt.chosenSlot
        }()
        return RadialPracticeOverlay(
            fitDiameter: fitDiameter,
            interactive: interactive && canInteractWithWheel,
            hideIdentities: mode == .colorMemory && interactive,
            revealedSlots: revealed,
            directionLabels: directionLabels,
            pulsingTargetSlot: (mode == .guided && canInteractWithWheel) ? displayedTarget?.slotIndex : nil,
            feedbackTargetSlot: feedback?.attempt.targetSlot,
            feedbackWrongSlot: wrongSlot,
            suppressCompactLabels: practicedProfile.isSpatialMemoryActive && !prefs.presenterModeEnabled,
            slotSource: practicedProfile.slotSource,
            isAnimationPaused: !isLiveRefreshAllowed
        )
    }

    /// Start a run in `mode`, taking a fresh snapshot of the active profile's
    /// real wheel. Within the run the snapshot stays stable.
    func start(mode: PracticeMode, announce shouldAnnounce: Bool = true) {
        start(mode: mode, announce: shouldAnnounce, precomputedSnapshot: nil)
    }

    private func start(
        mode: PracticeMode,
        announce shouldAnnounce: Bool,
        precomputedSnapshot: (profileName: String, tint: IdentityColor?, snapshot: WheelSlotSnapshot)?
    ) {
        onRunStarted?()
        pendingAnnouncementOnResume = nil
        cancelFeedback()
        cancelRunningStateRefresh()
        iconWarmupTask?.cancel()
        iconWarmupTask = nil
        iconWarmupGeneration &+= 1
        isWarmingUpColors = false
        pendingIconOrColorWarmup = false
        if isLiveRefreshAllowed {
            pendingProfileSync = false
            pendingProfileOrSessionRefresh = false
            pendingRunningStateRefresh = false
            pendingArtworkProfileID = nil
        }
        self.mode = mode
        let (name, tint, wheel) = precomputedSnapshot ?? resolveCurrentWheelSnapshot()
        lastWheelSnapshot = wheel
        attemptedNameWarmupBundleIDs.removeAll()
        let appliedProfile = practicedProfile
        lastAppliedProfile = appliedProfile
        if appliedProfile.slotSource != .runningDockApps {
            runningDockScanTask?.cancel()
            runningDockScanTask = nil
            runningDockScanGeneration &+= 1
            isAwaitingInitialDockScan = false
        }
        profileName = name
        let precomputedRunning = OnboardingFlow.seededRunningBundleIDs(
            slotSource: appliedProfile.slotSource,
            cachedRunningDockBundleIDs: cachedRunningDockBundleIDs,
            cachedRunningBundleIDs: cachedRunningBundleIDs
        )
        let (targets, slotVisuals, haloSlots) = Self.buildVisuals(
            from: wheel,
            synchronousIcons: false,
            precomputedRunningBundleIDs: precomputedRunning
        )
        visuals = slotVisuals
        directionLabels = Dictionary(
            uniqueKeysWithValues: slotVisuals.map { ($0.target.slotIndex, $0.directionLabel) }
        )
        session = PracticeSession(mode: mode, slots: targets, seed: Self.randomSeed())
        didSubmitCurrentRun = false
        lastRunDelta = nil
        statsRecord = statsStore.record(for: mode)

        // Populate the isolated real `HaloState` to mirror live Halo.
        let safeSlots = OnboardingGeometry.safeSlotCount(wheel.displaySlotCount)
        wheelState.slotCount = safeSlots
        wheelState.layoutEnvelopeSlotCount = safeSlots
        let targetProfileID = appliedProfile.id
        loadArtwork(for: targetProfileID)
        wheelState.profileTint = tint
        wheelState.slots = haloSlots
        wheelState.scrollAnchor = nil
        wheelState.phase = .idle
        wheelState.dismissProgress = 0
        animateWheelSummon()

        resetRoundState()
        let awaitingInitialDockScan = precomputedSnapshot == nil && isPendingInitialDockScan
        if shouldAnnounce && !awaitingInitialDockScan {
            announceCurrentTarget()
        }

        if snapshotProvider == nil,
           precomputedSnapshot == nil,
           appliedProfile.slotSource == .runningDockApps {
            scheduleRunningDockScan(announceIfChanged: shouldAnnounce)
        } else {
            isAwaitingInitialDockScan = precomputedSnapshot == nil ? isPendingInitialDockScan : false
        }
        refreshRunningStatesForCurrentSlots()
        scheduleIconAndColorWarmupIfNeeded(for: appliedProfile)
    }

    private func scheduleIconAndColorWarmupIfNeeded(for appliedProfile: BindingProfile) {
        iconWarmupTask?.cancel()
        iconWarmupTask = nil
        iconWarmupGeneration &+= 1
        isWarmingUpColors = false

        let targetProfileID = appliedProfile.id
        var seenCold = Set<String>()
        var hasCachedColdIcon = false
        let coldBundleIDs = visuals.compactMap { visual -> String? in
            guard visual.icon == nil,
                  let bundleID = visual.target.bundleID,
                  !bundleID.isEmpty
            else { return nil }
            if AppIconResolver.cachedIcon(for: bundleID) != nil {
                hasCachedColdIcon = true
                return nil
            }
            guard seenCold.insert(bundleID).inserted else { return nil }
            return bundleID
        }
        let colorPlan: PracticeColorWarmupPlan
        if snapshotProvider == nil {
            let delegate = NSApp?.delegate as? AppDelegate
            let targets = visuals.map(\.target)
            let overrideBundleIDs = Set(appliedProfile.identityOverrides.keys)
            var cachedChromaticBundleIDs = Set<String>()
            var cachedMonochromeBundleIDs = Set<String>()
            if let delegate {
                for target in targets {
                    guard let bundleID = target.bundleID, !bundleID.isEmpty else { continue }
                    if delegate.hasCachedChromaticIdentityColor(for: bundleID) {
                        cachedChromaticBundleIDs.insert(bundleID)
                    } else if delegate.hasCachedIdentityColor(for: bundleID) {
                        cachedMonochromeBundleIDs.insert(bundleID)
                    }
                }
            }
            colorPlan = PracticeSession.planColorWarmup(
                targets: targets,
                overrideBundleIDs: overrideBundleIDs,
                cachedChromaticBundleIDs: cachedChromaticBundleIDs,
                cachedMonochromeBundleIDs: cachedMonochromeBundleIDs
            )
        } else {
            colorPlan = PracticeColorWarmupPlan(hasNewlyCachedColors: false, missingBundleIDs: [])
        }
        let missingColorBundleIDs = colorPlan.missingBundleIDs
        let missingNameBundleIDs: [String]
        let hasNewlyCachedNames: Bool
        if snapshotProvider == nil {
            let delegate = NSApp?.delegate as? AppDelegate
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
            if let delegate {
                hasNewlyCachedNames = wheelState.slots.contains { slot in
                    guard let app = slot.app else { return false }
                    return WheelSlotNameWarmupPolicy.normalizedDisplayName(
                        app.name,
                        for: app.bundleID
                    ) == nil
                        && delegate.hasCachedName(for: app.bundleID)
                }
            } else {
                hasNewlyCachedNames = false
            }
        } else {
            missingNameBundleIDs = []
            hasNewlyCachedNames = false
        }

        guard isLiveRefreshAllowed else {
            pendingIconOrColorWarmup = hasCachedColdIcon
                || !coldBundleIDs.isEmpty
                || colorPlan.hasNewlyCachedColors
                || !missingColorBundleIDs.isEmpty
                || !missingNameBundleIDs.isEmpty
                || hasNewlyCachedNames
            return
        }
        pendingIconOrColorWarmup = false

        var hydratedNames: [String: String] = [:]
        if hasNewlyCachedNames, let delegate = NSApp?.delegate as? AppDelegate {
            let currentBundleIDs = wheelState.slots.compactMap { $0.app?.bundleID }
            let refreshed = delegate.wheelSnapshot(
                profile: appliedProfile,
                runningDockBundleIDs: appliedProfile.slotSource == .runningDockApps ? currentBundleIDs : nil,
                cachedColorsOnly: true
            )
            for slot in refreshed.slots {
                guard let app = slot.app,
                      let normalizedName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                          app.name,
                          for: app.bundleID
                      )
                else { continue }
                hydratedNames[app.bundleID] = normalizedName
            }
        }

        if hasCachedColdIcon || colorPlan.hasNewlyCachedColors || !hydratedNames.isEmpty {
            applyWarmedIconsAndColors(
                extracted: [:],
                resolvedNames: hydratedNames,
                refreshCachedColors: colorPlan.hasNewlyCachedColors,
                profileID: targetProfileID
            )
        }
        if mode == .colorMemory, visuals.map(\.target) != session.slots {
            hydrateColorMemorySessionIfPossible(
                resolvedColorCount: visuals.filter { $0.target.hasChromaticColor }.count
            )
        }
        guard !coldBundleIDs.isEmpty || !missingColorBundleIDs.isEmpty || !missingNameBundleIDs.isEmpty else {
            return
        }

        let warmupGeneration = iconWarmupGeneration
        let colorsToWarm = missingColorBundleIDs
        let namesToWarm = missingNameBundleIDs
        let iconsToWarm = coldBundleIDs
        isWarmingUpColors = !colorsToWarm.isEmpty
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
                  self.iconWarmupGeneration == warmupGeneration
            else { return }
            self.iconWarmupTask = nil
            self.isWarmingUpColors = false
            guard self.isLiveRefreshAllowed else {
                self.pendingIconOrColorWarmup = true
                return
            }
            self.pendingIconOrColorWarmup = false
            self.attemptedNameWarmupBundleIDs.formUnion(namesToWarm)
            self.applyWarmedIconsAndColors(
                extracted: result.colors,
                resolvedNames: result.names,
                refreshCachedColors: false,
                profileID: targetProfileID
            )
        }
    }

    private func applyWarmedIconsAndColors(
        extracted: [String: IdentityColor?],
        resolvedNames: [String: String] = [:],
        refreshCachedColors: Bool = false,
        profileID targetProfileID: UUID
    ) {
        let delegate = NSApp?.delegate as? AppDelegate
        var resolvedBySlot: [Int: (color: IdentityColor, hasCandidate: Bool)] = [:]
        if !extracted.isEmpty {
            delegate?.seedIdentityColorCache(extracted)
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
                        fallbackNameCache[bundleID],
                        for: bundleID
                    ) == nil else { continue }
                    fallbackNameCache[bundleID] = name
                }
            }
        }
        if !extracted.isEmpty || refreshCachedColors {
            let extractedByLowerKey: [String: IdentityColor] = {
                var byKey: [String: (trimmed: String, raw: String, color: IdentityColor)] = [:]
                for (rawKey, optionalColor) in extracted {
                    guard let color = optionalColor else { continue }
                    let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let lower = trimmed.lowercased()
                    if let existing = byKey[lower] {
                        let candidateClean = rawKey == trimmed
                        let existingClean = existing.raw == existing.trimmed
                        let isBetter: Bool
                        if candidateClean != existingClean {
                            isBetter = candidateClean
                        } else if trimmed != existing.trimmed {
                            isBetter = trimmed < existing.trimmed
                        } else {
                            isBetter = rawKey < existing.raw
                        }
                        if isBetter {
                            byKey[lower] = (trimmed, rawKey, color)
                        }
                    } else {
                        byKey[lower] = (trimmed, rawKey, color)
                    }
                }
                return byKey.mapValues(\.color)
            }()
            func extractedColor(for trimmedBundleID: String) -> IdentityColor? {
                if let exact = extracted[trimmedBundleID] {
                    return exact
                }
                return extractedByLowerKey[trimmedBundleID.lowercased()]
            }

            if let delegate,
               let profile = prefs.profiles.first(where: { $0.id == targetProfileID }) {
                let currentBundleIDs = wheelState.slots.compactMap { $0.app?.bundleID }
                let refreshed = delegate.wheelSnapshot(
                    profile: profile,
                    runningDockBundleIDs: profile.slotSource == .runningDockApps ? currentBundleIDs : nil,
                    cachedColorsOnly: true
                )
                let byIndex = Dictionary(
                    refreshed.slots.map { ($0.index, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                for slot in wheelState.slots {
                    guard let rawBundleID = slot.app?.bundleID else { continue }
                    let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !bundleID.isEmpty else { continue }
                    if let fresh = byIndex[slot.id],
                       let freshBundleID = fresh.app?.bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                       !freshBundleID.isEmpty,
                       freshBundleID.caseInsensitiveCompare(bundleID) == .orderedSame {
                        resolvedBySlot[slot.id] = (fresh.identityColor, fresh.hasCandidateColor)
                    } else if let color = extractedColor(for: bundleID) {
                        resolvedBySlot[slot.id] = (color.sanitized(), true)
                    }
                }
            } else {
                for slot in wheelState.slots {
                    guard let rawBundleID = slot.app?.bundleID else { continue }
                    let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !bundleID.isEmpty,
                          let color = extractedColor(for: bundleID)
                    else { continue }
                    resolvedBySlot[slot.id] = (color.sanitized(), true)
                }
            }
        }

        let nameUpdates: [Int: String]
        if !resolvedNames.isEmpty {
            let currentNameSlots = wheelState.slots.map {
                WheelSlotNameWarmupPolicy.SlotNameState(
                    slotID: $0.id,
                    bundleID: $0.app?.bundleID,
                    appName: $0.app?.name
                )
            }
            nameUpdates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
                currentSlots: currentNameSlots,
                resolvedNames: resolvedNames
            )
        } else {
            nameUpdates = [:]
        }

        if !resolvedBySlot.isEmpty || !nameUpdates.isEmpty {
            var nextWheelSlots = wheelState.slots
            var didUpdateWheel = false
            for index in nextWheelSlots.indices {
                let slotID = nextWheelSlots[index].id
                if let resolved = resolvedBySlot[slotID],
                   nextWheelSlots[index].identityColor != resolved.color {
                    nextWheelSlots[index].identityColor = resolved.color
                    didUpdateWheel = true
                }
                if let updatedName = nameUpdates[slotID],
                   let app = nextWheelSlots[index].app,
                   app.name != updatedName {
                    nextWheelSlots[index].app = AppRef(bundleID: app.bundleID, name: updatedName)
                    didUpdateWheel = true
                }
            }
            if didUpdateWheel {
                wheelState.slots = nextWheelSlots
            }
        }

        var didUpdateVisuals = false
        let refreshedVisuals = visuals.map { visual -> PracticeSlotVisual in
            var nextTarget = visual.target
            var nextIcon = visual.icon
            var changed = false
            if nextIcon == nil,
               let bundleID = nextTarget.bundleID,
               let icon = AppIconResolver.cachedIcon(for: bundleID) {
                nextIcon = icon
                changed = true
            }
            if nextTarget.isApp, let resolved = resolvedBySlot[nextTarget.slotIndex] {
                let nextColor: IdentityColor? = resolved.hasCandidate ? resolved.color : nil
                if nextTarget.color != nextColor {
                    nextTarget.color = nextColor
                    changed = true
                }
            }
            if nextTarget.isApp,
               let updatedName = nameUpdates[nextTarget.slotIndex],
               nextTarget.appName != updatedName {
                nextTarget.appName = updatedName
                changed = true
            }
            guard changed else { return visual }
            didUpdateVisuals = true
            return PracticeSlotVisual(
                target: nextTarget,
                icon: nextIcon,
                directionLabel: visual.directionLabel
            )
        }
        if didUpdateVisuals {
            visuals = refreshedVisuals
        }

        if !resolvedNames.isEmpty {
            let updatedSession = session.updatingDisplayNames(resolvedNames)
            if updatedSession != session {
                session = updatedSession
            }
        }

        hydrateColorMemorySessionIfPossible(resolvedColorCount: resolvedBySlot.count)
    }

    private func hydrateColorMemorySessionIfPossible(resolvedColorCount: Int) {
        guard mode == .colorMemory else { return }
        if PracticeSession.shouldHydrateColorMemorySession(
            resolvedColorCount: resolvedColorCount,
            isMidRound: isMidRound,
            attemptCount: session.attempts.count,
            showsSummary: showsSummary,
            hasFeedback: feedback != nil,
            isConfirmingReset: isConfirmingReset
        ) {
            let hydratedTargets = visuals.map(\.target)
            if hydratedTargets != session.slots {
                let wasUnavailable = session.unavailableReason != nil
                session = session.hydratingSlots(hydratedTargets, seed: Self.randomSeed())
                if wasUnavailable && session.unavailableReason == nil {
                    didSubmitCurrentRun = false
                    lastRunDelta = nil
                    resetRoundState()
                    onRunStarted?()
                    announceCurrentTarget()
                }
            }
        } else if isConfirmingReset,
                  PracticeSession.shouldHydrateColorMemorySession(
                      resolvedColorCount: resolvedColorCount,
                      isMidRound: isMidRound,
                      attemptCount: session.attempts.count,
                      showsSummary: showsSummary,
                      hasFeedback: feedback != nil,
                      isConfirmingReset: false
                  ),
                  visuals.map(\.target) != session.slots {
            pendingIconOrColorWarmup = true
        }
    }

    /// Practice a specific profile's wheel without changing Halo's global
    /// `prefs.activeProfileID`.
    func selectProfile(_ id: UUID) {
        guard prefs.profiles.contains(where: { $0.id == id }) else { return }
        guard practicedProfileID != id else { return }
        practicedProfileID = id
        start(mode: mode)
    }

    /// Step to the previous (`-1`) or next (`+1`) profile for Practice only,
    /// without mutating `prefs.activeProfileID`.
    func cycleProfile(by delta: Int) {
        let profiles = prefs.profiles
        guard profiles.count > 1 else { return }
        let currentID = practicedProfile.id
        let currentIndex = profiles.firstIndex(where: { $0.id == currentID }) ?? 0
        let count = profiles.count
        let nextIndex = ((currentIndex + delta) % count + count) % count
        let nextID = profiles[nextIndex].id
        guard nextID != practicedProfileID else { return }
        practicedProfileID = nextID
        start(mode: mode)
    }

    /// Same mode, fresh snapshot of the latest wheel config + fresh shuffle.
    func playAgain() {
        start(mode: mode)
    }

    /// Sync live profile renames or pin/slot edits while the Practice window
    /// stays open; falls back to `prefs.activeProfileID` if the practiced
    /// profile was deleted.
    func syncPracticedProfileUpdate(_ updated: BindingProfile?) {
        guard isLiveRefreshAllowed else {
            pendingProfileSync = true
            return
        }
        guard let updated else {
            if isConfirmingReset {
                pendingProfileSync = true
            } else {
                selectProfile(prefs.activeProfileID)
            }
            return
        }
        if profileName != updated.name {
            profileName = updated.name
        }
        let structureChanged = lastAppliedProfile.map {
            WheelStructureSignature($0) != WheelStructureSignature(updated)
        } ?? true
        guard structureChanged else {
            lastAppliedProfile = updated
            return
        }
        if PracticeSession.canRefreshIdleSession(
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: feedback != nil,
            isConfirmingReset: isConfirmingReset
        ) {
            start(mode: mode)
        } else if isConfirmingReset,
                  PracticeSession.canRefreshIdleSession(
                      isMidRound: isMidRound,
                      showsSummary: showsSummary,
                      hasFeedback: feedback != nil,
                      isConfirmingReset: false
                  ) {
            pendingProfileOrSessionRefresh = true
        }
    }

    /// Refresh snapshot when reopening the Practice window unless a run is
    /// already mid-progress, showing feedback, displaying the completed summary,
    /// or presenting the reset-confirmation dialog.
    func refreshIfNotMidRound(announce shouldAnnounce: Bool = true) {
        guard isLiveRefreshAllowed else {
            pendingProfileOrSessionRefresh = true
            return
        }
        guard PracticeSession.canRefreshIdleSession(
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: feedback != nil,
            isConfirmingReset: isConfirmingReset
        ) else {
            if isConfirmingReset,
               PracticeSession.canRefreshIdleSession(
                   isMidRound: isMidRound,
                   showsSummary: showsSummary,
                   hasFeedback: feedback != nil,
                   isConfirmingReset: false
               ) {
                pendingProfileOrSessionRefresh = true
            }
            return
        }
        start(mode: mode, announce: shouldAnnounce)
    }

    /// Auto-refresh a `.runningDockApps` practice wheel when open Dock apps
    /// change, without interrupting an active run, feedback animation, or
    /// summary, and skipping the restart if the wheel slots did not change.
    /// For `.usageAndPins` profiles, refreshes running-dot indicators in place
    /// off `@MainActor` without interrupting the active round or summary.
    func refreshForRunningDockChange() {
        let action = StudioSlotRunStatePolicy.runningNotificationAction(for: practicedProfile.slotSource)
        guard isLiveRefreshAllowed else {
            switch action {
            case .refreshSlotsAndDock:
                pendingProfileOrSessionRefresh = true
            case .refreshRunningStatesOnly:
                pendingRunningStateRefresh = true
            }
            return
        }
        switch action {
        case .refreshSlotsAndDock:
            guard PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: practicedProfile.slotSource,
                isMidRound: isMidRound,
                showsSummary: showsSummary,
                hasFeedback: feedback != nil,
                isPaused: !isLiveRefreshAllowed,
                isConfirmingReset: isConfirmingReset
            ) else {
                if isConfirmingReset,
                   PracticeSession.shouldAutoRefreshRunningDock(
                       slotSource: practicedProfile.slotSource,
                       isMidRound: isMidRound,
                       showsSummary: showsSummary,
                       hasFeedback: feedback != nil,
                       isPaused: !isLiveRefreshAllowed,
                       isConfirmingReset: false
                   ) {
                    pendingProfileOrSessionRefresh = true
                }
                return
            }

            if snapshotProvider != nil {
                let resolved = resolveCurrentWheelSnapshot()
                guard PracticeSession.shouldApplyRunningDockRefresh(
                    slotSource: practicedProfile.slotSource,
                    previousBundleIDs: session.slots.map(\.bundleID),
                    updatedBundleIDs: resolved.snapshot.slots.map { $0.app?.bundleID },
                    isMidRound: isMidRound,
                    showsSummary: showsSummary,
                    hasFeedback: feedback != nil,
                    isPaused: !isLiveRefreshAllowed,
                    isConfirmingReset: isConfirmingReset
                ) else { return }
                start(mode: mode, announce: session.isUnavailable, precomputedSnapshot: resolved)
                return
            }

            scheduleRunningDockScan(announceIfChanged: false)
        case .refreshRunningStatesOnly:
            refreshRunningStatesForCurrentSlots()
        }
    }

    private func cancelRunningStateRefresh() {
        runningStateRefreshTask?.cancel()
        runningStateRefreshTask = nil
        runningStateRefreshGeneration &+= 1
    }

    func refreshRunningStatesForCurrentSlots() {
        cancelRunningStateRefresh()
        guard isLiveRefreshAllowed else {
            pendingRunningStateRefresh = true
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
        let targetProfileID = practicedProfileID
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
                  self.practicedProfileID == targetProfileID
            else { return }
            self.runningStateRefreshTask = nil
            guard self.isLiveRefreshAllowed else {
                self.pendingRunningStateRefresh = true
                return
            }
            self.cachedRunningBundleIDs.subtract(bundleIDs)
            self.cachedRunningBundleIDs.formUnion(liveInBatch)
            if let nextSlots = Self.applyRunningBundleIDs(self.cachedRunningBundleIDs, to: self.wheelState.slots) {
                self.wheelState.slots = nextSlots
            }
        }
    }

    private static func policyRunState(_ state: HaloSlot.RunState) -> StudioSlotRunStatePolicy.RunState {
        switch state {
        case .empty: return .empty
        case .running: return .running
        case .launchable: return .launchable
        case .launching: return .launching
        case .failed: return .failed
        }
    }

    private static func haloRunState(_ state: StudioSlotRunStatePolicy.RunState) -> HaloSlot.RunState {
        switch state {
        case .empty: return .empty
        case .running: return .running
        case .launchable: return .launchable
        case .launching: return .launching
        case .failed: return .failed
        }
    }

    static func applyRunningBundleIDs(_ runningIDs: Set<String>, to slots: [HaloSlot]) -> [HaloSlot]? {
        let entries = slots.map {
            StudioSlotRunStatePolicy.SlotEntry(
                bundleID: $0.app?.bundleID,
                runState: policyRunState($0.runState)
            )
        }
        guard let updated = StudioSlotRunStatePolicy.applyRunningBundleIDs(runningIDs, to: entries) else {
            return nil
        }
        return zip(slots, updated).map { slot, entry in
            var copy = slot
            copy.runState = haloRunState(entry.runState)
            return copy
        }
    }

    /// Update the practiced wheel's Studio artwork in place when the user
    /// applies a theme for the currently practiced profile in Halo Studio,
    /// without interrupting an active round, feedback animation, or summary.
    func syncAppliedStudioArtwork(for profileID: UUID) {
        guard PracticeArtworkSyncPolicy.shouldApplyStudioArtworkUpdate(
            updatedProfileID: profileID,
            practicedProfileID: practicedProfileID
        ) else { return }
        guard isLiveRefreshAllowed else {
            pendingArtworkProfileID = profileID
            return
        }
        loadArtwork(for: profileID)
    }

    private func loadArtwork(for targetProfileID: UUID) {
        artworkTask?.cancel()
        artworkTask = nil
        artworkLoadGeneration &+= 1
        guard isLiveRefreshAllowed else {
            pendingArtworkProfileID = targetProfileID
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
            wheelState.artwork = .init()
            loadedArtworkProfileID = nil
        }
        let generation = artworkLoadGeneration
        let storage = studioStorage
        artworkTask = Task { [weak self] in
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
                  self.practicedProfileID == targetProfileID
            else { return }
            self.artworkTask = nil
            guard self.isLiveRefreshAllowed else {
                self.pendingArtworkProfileID = targetProfileID
                return
            }
            self.loadedArtworkProfileID = didLoad ? targetProfileID : nil
            if !self.wheelState.artwork.visuallyEquals(nextArtwork) {
                self.wheelState.artwork = nextArtwork
            }
        }
    }

    /// Auto-refresh a `.usageAndPins` practice wheel when 7-day usage history
    /// is cleared, without interrupting an active run, feedback animation, or
    /// summary.
    func refreshForUsageHistoryReset() {
        guard isLiveRefreshAllowed else {
            if practicedProfile.slotSource == .usageAndPins {
                pendingProfileOrSessionRefresh = true
            }
            return
        }
        guard PracticeSession.shouldAutoRefreshUsageReset(
            slotSource: practicedProfile.slotSource,
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: feedback != nil,
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        ) else {
            if isConfirmingReset,
               PracticeSession.shouldAutoRefreshUsageReset(
                   slotSource: practicedProfile.slotSource,
                   isMidRound: isMidRound,
                   showsSummary: showsSummary,
                   hasFeedback: feedback != nil,
                   isPaused: !isLiveRefreshAllowed,
                   isConfirmingReset: false
               ) {
                pendingProfileOrSessionRefresh = true
            }
            return
        }
        start(mode: mode, announce: false)
    }

    private func scheduleRunningDockScan(announceIfChanged: Bool) {
        guard snapshotProvider == nil, practicedProfile.slotSource == .runningDockApps else {
            isAwaitingInitialDockScan = false
            return
        }
        guard isLiveRefreshAllowed else {
            isAwaitingInitialDockScan = isPendingInitialDockScan
            pendingProfileOrSessionRefresh = true
            return
        }
        runningDockScanTask?.cancel()
        runningDockScanGeneration &+= 1
        let generation = runningDockScanGeneration
        isAwaitingInitialDockScan = isPendingInitialDockScan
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
            guard self.isLiveRefreshAllowed else {
                self.isAwaitingInitialDockScan = self.isPendingInitialDockScan
                self.pendingProfileOrSessionRefresh = true
                return
            }
            let wasInitialNil = self.cachedRunningDockBundleIDs == nil
            self.cachedRunningDockBundleIDs = scanned
            self.isAwaitingInitialDockScan = false
            guard self.practicedProfile.slotSource == .runningDockApps else { return }
            let freshSnapshot = self.resolveCurrentWheelSnapshot(runningDockBundleIDs: scanned)
            let previousBundleIDs = self.session.slots.map(\.bundleID)
            let updatedBundleIDs = freshSnapshot.snapshot.slots.map { $0.app?.bundleID }
            let wasUnavailable = self.session.isUnavailable
            if PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: self.practicedProfile.slotSource,
                previousBundleIDs: previousBundleIDs,
                updatedBundleIDs: updatedBundleIDs,
                isMidRound: self.isMidRound,
                showsSummary: self.showsSummary,
                hasFeedback: self.feedback != nil,
                isPaused: !self.isLiveRefreshAllowed,
                isConfirmingReset: self.isConfirmingReset
            ) {
                self.start(
                    mode: self.mode,
                    announce: announceIfChanged || wasUnavailable || wasInitialNil,
                    precomputedSnapshot: freshSnapshot
                )
            } else if wasInitialNil,
                      PracticeSession.shouldAutoRefreshRunningDock(
                          slotSource: self.practicedProfile.slotSource,
                          isMidRound: self.isMidRound,
                          showsSummary: self.showsSummary,
                          hasFeedback: self.feedback != nil,
                          isPaused: !self.isLiveRefreshAllowed,
                          isConfirmingReset: self.isConfirmingReset
                      ) {
                if !wasUnavailable {
                    self.roundClock.start(
                        at: ProcessInfo.processInfo.systemUptime,
                        isPaused: self.isRoundClockPaused
                    )
                }
                if announceIfChanged || !wasUnavailable {
                    self.announceCurrentTarget(priority: .medium)
                }
            } else if self.isConfirmingReset {
                if PracticeSession.shouldApplyRunningDockRefresh(
                    slotSource: self.practicedProfile.slotSource,
                    previousBundleIDs: previousBundleIDs,
                    updatedBundleIDs: updatedBundleIDs,
                    isMidRound: self.isMidRound,
                    showsSummary: self.showsSummary,
                    hasFeedback: self.feedback != nil,
                    isPaused: !self.isLiveRefreshAllowed,
                    isConfirmingReset: false
                ) {
                    self.pendingProfileOrSessionRefresh = true
                } else if wasInitialNil,
                          PracticeSession.shouldAutoRefreshRunningDock(
                              slotSource: self.practicedProfile.slotSource,
                              isMidRound: self.isMidRound,
                              showsSummary: self.showsSummary,
                              hasFeedback: self.feedback != nil,
                              isPaused: !self.isLiveRefreshAllowed,
                              isConfirmingReset: false
                          ) {
                    if !wasUnavailable {
                        self.roundClock.start(
                            at: ProcessInfo.processInfo.systemUptime,
                            isPaused: self.isRoundClockPaused
                        )
                    }
                    if announceIfChanged || !wasUnavailable {
                        self.announceCurrentTarget(priority: .medium)
                    }
                }
            }
        }
    }

    func openAppsSettings() {
        guard canHandleWindowCommand else { return }
        (NSApp?.delegate as? AppDelegate)?.openSettings(focusing: .apps)
    }

    func stop() {
        cancelFeedback()
        roundClock.reset()
        pendingAnnouncementOnResume = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkLoadGeneration &+= 1
        iconWarmupTask?.cancel()
        iconWarmupTask = nil
        iconWarmupGeneration &+= 1
        isWarmingUpColors = false
        lastWheelSnapshot = nil
        attemptedNameWarmupBundleIDs.removeAll()
        runningDockScanTask?.cancel()
        runningDockScanTask = nil
        runningDockScanGeneration &+= 1
        isAwaitingInitialDockScan = false
        cancelRunningStateRefresh()
        isMiniaturized = false
        isSystemSuspended = false
        isConfirmingReset = false
        pendingProfileSync = false
        pendingProfileOrSessionRefresh = false
        pendingRunningStateRefresh = false
        pendingIconOrColorWarmup = false
        pendingArtworkProfileID = nil
    }

    /// Clear the personal bests for the active mode only.
    func resetCurrentModeRecord() {
        statsStore.reset(mode: mode)
        statsRecord = nil
        lastRunDelta = nil
        setConfirmingReset(false)
    }

    /// Clear personal bests for every practice mode.
    func resetAllRecords() {
        statsStore.reset()
        statsRecord = nil
        lastRunDelta = nil
        setConfirmingReset(false)
    }

    /// Triggered by `RadialView`'s click or drag-and-release gesture.
    func commitHoveredWheelSlot() {
        guard let slot = wheelState.currentHoverSlot else { return }
        choose(slot: slot)
    }

    func choose(slot: Int) {
        guard canInteractWithWheel, (0..<slotCount).contains(slot) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = roundClock.elapsedMs(at: now)
        let attempt = session.submit(slotIndex: slot, elapsedMs: elapsed)
        guard attempt.targetSlot >= 0 else { return }
        roundClock.reset()
        pendingAnnouncementOnResume = nil
        lastReactionMs = attempt.reactionTimeMs
        recordCompletionIfNeeded()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if attempt.isCorrect {
            SoundEffectPlayer.shared.play(.commit)
            wheelState.phase = .committing(slot)
            if !reduceMotion, let color = wheelState.slots.first(where: { $0.id == slot })?.identityColor {
                rippleCounter &+= 1
                rippleBurst = PracticeRippleBurst(id: rippleCounter, color: color)
            }
            announce(String(
                format: NSLocalizedString("Hit · %d ms", comment: "Practice hit feedback"),
                attempt.reactionTimeMs
            ))
        } else {
            wheelState.phase = .idle
            if !reduceMotion {
                withAnimation(.linear(duration: 0.42)) { missCount += 1 }
            }
            announce(NSLocalizedString(
                "Missed. The glowing slot was the target.",
                comment: "Practice miss feedback"
            ))
        }
        if reduceMotion {
            feedback = PracticeFeedback(attempt: attempt)
        } else {
            withAnimation(.easeOut(duration: 0.18)) { feedback = PracticeFeedback(attempt: attempt) }
        }

        let delay: UInt64 = attempt.isCorrect ? 380_000_000 : 850_000_000
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.feedback = nil
                self.rippleBurst = nil
                self.wheelState.phase = .idle
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.feedback = nil
                    self.rippleBurst = nil
                    self.wheelState.phase = .idle
                }
            }
            if self.session.isCompleted {
                self.roundClock.reset()
                self.announcePracticeComplete(priority: .medium)
            } else {
                self.roundClock.start(
                    at: ProcessInfo.processInfo.systemUptime,
                    isPaused: self.isRoundClockPaused
                )
                self.announceCurrentTarget(priority: .medium)
            }
        }
    }

    func advanceSelection(by delta: Int) {
        guard slotCount > 0, canInteractWithWheel else { return }
        wheelState.advanceSelection(by: delta)
    }

    /// Returns true when the key was consumed.
    func handleKey(keyCode: Int, isRepeat: Bool = false) -> Bool {
        let suppressRepeat = isRepeat
            && !(UInt16(exactly: keyCode).map(PracticeSession.allowsKeyRepeat(forKeyCode:)) ?? false)
        if showsSummary {
            guard PracticeSession.allowsSummaryAction(
                showsSummary: showsSummary,
                isPaused: !isLiveRefreshAllowed,
                isConfirmingReset: isConfirmingReset
            ) else {
                return false
            }
            if keyCode == 36 || keyCode == 76 {
                if !suppressRepeat { playAgain() }
                return true
            }
            return false
        }
        if session.isUnavailable {
            return false
        }
        switch keyCode {
        case 123, 126: // ← ↑, same direction mapping as the live wheel
            if !suppressRepeat, canInteractWithWheel { advanceSelection(by: -1) }
            return true
        case 124, 125: // → ↓
            if !suppressRepeat, canInteractWithWheel { advanceSelection(by: 1) }
            return true
        case 36, 76, 49: // Return, keypad Enter, Space
            if suppressRepeat || !canInteractWithWheel { return true }
            if let slot = wheelState.currentHoverSlot { choose(slot: slot) }
            return true
        default:
            if prefs.numberKeyCommit, let slot = Self.digitSlot(forKeyCode: keyCode) {
                if suppressRepeat || !canInteractWithWheel { return true }
                if slot < slotCount {
                    wheelState.updateHover(slot: slot)
                    choose(slot: slot)
                }
                return true
            }
            return false
        }
    }

    private func animateWheelSummon() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            wheelState.summonProgress = 1
            return
        }
        wheelState.summonProgress = 0.55
        withAnimation(.easeOut(duration: 0.22)) {
            wheelState.summonProgress = 1
        }
    }

    /// Fold the finished run into the stats store exactly once. Called right
    /// after the final attempt lands (the session is already `.completed`
    /// there); the summary page simply reads `lastRunDelta`.
    private func recordCompletionIfNeeded() {
        guard session.isCompleted, !didSubmitCurrentRun, let summary else { return }
        didSubmitCurrentRun = true
        let delta = statsStore.submit(summary)
        lastRunDelta = delta
        statsRecord = delta.record
    }

    private func resetRoundState() {
        lastReactionMs = nil
        missCount = 0
        rippleBurst = nil
        roundClock.start(
            at: ProcessInfo.processInfo.systemUptime,
            isPaused: isRoundClockPaused
        )
    }

    private func cancelFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        feedback = nil
    }

    func announceCurrentTarget(priority: NSAccessibilityPriorityLevel = .high) {
        if isPendingInitialDockScan {
            return
        }
        guard !session.isCompleted, !session.isUnavailable, let target = session.currentTarget else {
            return
        }
        guard PracticeSession.shouldAnnounce(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        ) else {
            pendingAnnouncementOnResume = .target(priority: priority)
            return
        }
        pendingAnnouncementOnResume = nil
        let message: String
        switch mode {
        case .guided:
            let direction = directionLabels[target.slotIndex] ?? "\(target.slotIndex + 1)"
            message = String(
                format: NSLocalizedString("Point to %@", comment: "Guided practice prompt"),
                direction
            )
        case .speedDrill, .colorMemory:
            message = String(
                format: NSLocalizedString("Hit %@", comment: "Practice target prompt"),
                target.appName
            )
        }
        announce(message, priority: priority)
    }

    private func announcePracticeComplete(priority: NSAccessibilityPriorityLevel = .medium) {
        guard showsSummary else { return }
        guard PracticeSession.shouldAnnounce(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        ) else {
            pendingAnnouncementOnResume = .complete
            return
        }
        pendingAnnouncementOnResume = nil
        announce(
            NSLocalizedString(
                "Practice complete",
                comment: "Practice completion VoiceOver announcement"
            ),
            priority: priority
        )
    }

    private func announce(_ message: String, priority: NSAccessibilityPriorityLevel = .high) {
        guard PracticeSession.shouldAnnounce(
            isPaused: !isLiveRefreshAllowed,
            isConfirmingReset: isConfirmingReset
        ),
              canAnnounce(),
              !message.isEmpty,
              let app = NSApp
        else { return }
        announcementCount &+= 1
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: priority.rawValue,
            ]
        )
    }

    // MARK: Helpers

    /// Same keyCode table as `InputMonitorCoordinator.handleKeyDown`:
    /// 1–9, 0, -, = map to slots 0…11.
    static func digitSlot(forKeyCode keyCode: Int) -> Int? {
        KeyboardLayoutResolver.digitSlotIndex(forKeyCode: keyCode)
    }

    private static func randomSeed() -> UInt64 {
        UInt64.random(in: .min ... .max)
    }

    private func resolveCurrentWheelSnapshot(
        runningDockBundleIDs: [String]? = nil
    ) -> (profileName: String, tint: IdentityColor?, snapshot: WheelSlotSnapshot) {
        if let snapshotProvider {
            return snapshotProvider()
        }
        let targetProfile = practicedProfile
        if practicedProfileID != targetProfile.id {
            practicedProfileID = targetProfile.id
        }
        let effectiveRunningBundleIDs = targetProfile.slotSource == .runningDockApps
            ? (runningDockBundleIDs ?? cachedRunningDockBundleIDs ?? [])
            : []
        if let delegate = NSApp?.delegate as? AppDelegate {
            return (
                targetProfile.name,
                targetProfile.tint,
                delegate.wheelSnapshot(
                    profile: targetProfile,
                    runningDockBundleIDs: targetProfile.slotSource == .runningDockApps ? effectiveRunningBundleIDs : nil,
                    cachedColorsOnly: true
                )
            )
        }
        // Fallback for previews/standalone hosts: uses the exact same
        // `WheelSlotResolver` and read-only `UsageStore` records without
        // blocking `@MainActor` on synchronous icon decoding, colour
        // extraction, or `NSWorkspace.shared.runningApplications` scanning.
        let records = UsageStore().allRecords()
        let cachedNames = fallbackNameCache
        let snapshot = WheelSlotResolver.resolve(
            slotCount: targetProfile.slotCount,
            frequencyProfile: targetProfile.frequencyProfile,
            pinnedBundleIDs: targetProfile.pinnedBundleIDs,
            usageRecords: records,
            identityOverride: { bundleID in
                ProfileCardModel.resolvedIdentityOverride(
                    for: bundleID,
                    in: targetProfile.identityOverrides
                )
            },
            appRef: { bundleID in
                let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolved = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    cachedNames[key],
                    for: key
                ) ?? bundleID
                return AppRef(bundleID: bundleID, name: resolved)
            },
            extractColor: { _ in nil },
            slotSource: targetProfile.slotSource,
            runningBundleIDs: effectiveRunningBundleIDs,
            spatialMemoryMode: targetProfile.isSpatialMemoryActive
        )
        return (targetProfile.name, targetProfile.tint, snapshot)
    }

    /// Converts a resolved live-wheel snapshot into `PracticeTarget`s,
    /// `PracticeSlotVisual`s, and live `HaloSlot`s (including real running dots)
    /// without mutating preferences or usage records. Also used by the
    /// onboarding's interactive wheel step.
    static func buildVisuals(
        from snapshot: WheelSlotSnapshot,
        synchronousIcons: Bool = true,
        precomputedRunningBundleIDs: Set<String>? = nil
    ) -> (targets: [PracticeTarget], visuals: [PracticeSlotVisual], haloSlots: [HaloSlot]) {
        let n = snapshot.displaySlotCount
        let emptySlotTitle = NSLocalizedString("Empty slot", comment: "Practice hub label for an empty wheel slot")
        let targets = snapshot.practiceTargets { _ in emptySlotTitle }
        let isRunning: (String) -> Bool
        if let precomputedRunningBundleIDs {
            let runningKeys = StudioSlotRunStatePolicy.normalizedRunningKeys(precomputedRunningBundleIDs)
            isRunning = { StudioSlotRunStatePolicy.isRunning($0, inNormalizedKeys: runningKeys) }
        } else {
            var runningCache: [String: Bool] = [:]
            isRunning = { bundleID in
                if let cached = runningCache[bundleID] { return cached }
                let active = NSRunningApplication.haloLiveInstance(forBundleID: bundleID) != nil
                runningCache[bundleID] = active
                return active
            }
        }
        let isMultiRing = n > 12

        let visuals = targets.map { target in
            let direction: String
            if isMultiRing {
                direction = "\(target.slotIndex + 1)"
            } else {
                direction = PracticeSession.compassLabel(slot: target.slotIndex, slotCount: n)
                    ?? "\(target.slotIndex + 1)"
            }
            let icon = target.bundleID.flatMap {
                synchronousIcons ? AppIconResolver.icon(for: $0) : AppIconResolver.cachedIcon(for: $0)
            }
            return PracticeSlotVisual(
                target: target,
                icon: icon,
                directionLabel: direction
            )
        }

        let haloSlots = snapshot.slots.map { slot -> HaloSlot in
            if let app = slot.app {
                let runState: HaloSlot.RunState = isRunning(app.bundleID) ? .running : .launchable
                return HaloSlot(
                    id: slot.index,
                    app: app,
                    identityColor: slot.identityColor,
                    runState: runState,
                    isPinned: slot.isPinned
                )
            }
            return HaloSlot.emptySlot(id: slot.index, fallback: slot.identityColor)
        }

        return (targets, visuals, haloSlots)
    }
}

// MARK: - Root view

private struct PracticeArenaView: View {
    @ObservedObject var model: PracticeArenaModel
    @ObservedObject var prefs: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { outer in
            let isCompact = outer.size.height < 720
            let needsVerticalScroll = outer.size.height < PracticeWindowController.verticalScrollThreshold
            let outerPadding: CGFloat = isCompact ? 16 : 22
            let stackSpacing: CGFloat = isCompact ? 10 : 14

            if needsVerticalScroll {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: stackSpacing) {
                        modePicker
                        if model.showsSummary, let summary = model.summary {
                            PracticeSummaryView(summary: summary, model: model)
                                .padding(.vertical, 4)
                        } else if let reason = model.unavailableReason {
                            if !model.isDeferringUnavailableBanner {
                                PracticeUnavailableBanner(reason: reason, model: model)
                            }
                            PracticeWheelStage(model: model, prefs: prefs, interactive: false)
                                .opacity(model.isDeferringUnavailableBanner ? 1 : 0.68)
                                .frame(maxWidth: .infinity)
                                .frame(height: 260)
                            footer
                        } else {
                            hud
                            PracticeTargetCard(model: model)
                            PracticeWheelStage(model: model, prefs: prefs, interactive: true)
                                .frame(maxWidth: .infinity)
                                .frame(height: 260)
                            footer
                        }
                    }
                    .padding(outerPadding)
                    .frame(width: outer.size.width)
                }
            } else {
                VStack(spacing: stackSpacing) {
                    modePicker
                    if model.showsSummary, let summary = model.summary {
                        GeometryReader { proxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                PracticeSummaryView(summary: summary, model: model)
                                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                                    .padding(.vertical, 4)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let reason = model.unavailableReason {
                        if !model.isDeferringUnavailableBanner {
                            PracticeUnavailableBanner(reason: reason, model: model)
                        }
                        PracticeWheelStage(model: model, prefs: prefs, interactive: false)
                            .opacity(model.isDeferringUnavailableBanner ? 1 : 0.68)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        footer
                    } else {
                        hud
                        PracticeTargetCard(model: model)
                        PracticeWheelStage(model: model, prefs: prefs, interactive: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        footer
                    }
                }
                .padding(outerPadding)
                .frame(width: outer.size.width, height: outer.size.height)
            }
        }
        .frame(minWidth: 480, idealWidth: 640, maxWidth: .infinity)
        .frame(minHeight: 360, idealHeight: 780, maxHeight: .infinity)
        .compatOnChange(of: prefs.profiles.first(where: { $0.id == model.practicedProfileID })) { updated in
            model.syncPracticedProfileUpdate(updated)
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            model.refreshForRunningDockChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.usageHistoryDidResetNotification)) { _ in
            model.refreshForUsageHistoryReset()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.studioArtworkDidChangeNotification)) { note in
            guard let profileID = note.userInfo?[AppDelegate.studioArtworkProfileIDUserInfoKey] as? UUID else {
                return
            }
            model.syncAppliedStudioArtwork(for: profileID)
        }
    }

    private var modePicker: some View {
        let canSwitchModeOrProfile = model.canHandleWindowCommand
        return VStack(spacing: 6) {
            Picker("Mode", selection: Binding(
                get: { model.mode },
                set: { newMode in
                    guard model.canHandleWindowCommand else { return }
                    model.start(mode: newMode)
                }
            )) {
                ForEach(PracticeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(!canSwitchModeOrProfile)
            .help(Text(verbatim: "\(NSLocalizedString("Guided", comment: "Practice mode Guided")) (⌘1) · \(NSLocalizedString("Speed Drill", comment: "Practice mode Speed Drill")) (⌘2) · \(NSLocalizedString("Color Memory", comment: "Practice mode Color Memory")) (⌘3)"))
            Text(model.mode.blurb)
                .font(HaloFont.pageSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !model.profileName.isEmpty {
                let summaryText = String(
                    format: NSLocalizedString("%@ · %d slots", comment: "Practice header wheel snapshot summary"),
                    model.profileName,
                    model.slotCount
                )
                if prefs.profiles.count > 1 {
                    Menu {
                        ForEach(prefs.profiles) { profile in
                            Button {
                                guard model.canHandleWindowCommand else { return }
                                model.selectProfile(profile.id)
                            } label: {
                                if profile.id == model.practicedProfile.id {
                                    Label {
                                        Text(verbatim: profile.name)
                                    } icon: {
                                        Image(systemName: "checkmark")
                                    }
                                } else {
                                    Text(verbatim: profile.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: summaryText)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(HaloFont.caption)
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(!canSwitchModeOrProfile)
                    .help(Text("Switch practiced profile (⌘[ / ⌘])"))
                    .accessibilityLabel(Text("Practiced profile"))
                    .accessibilityValue(Text(verbatim: summaryText))
                } else {
                    let isIncreasedContrast = colorSchemeContrast == .increased
                    let sparklineStyle = PracticeChromeStyle.sparkline(
                        highContrast: isIncreasedContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let subtitleInk: HierarchicalShapeStyle = isIncreasedContrast
                        ? .primary
                        : (sparklineStyle.usesSecondaryMetadataInk ? .secondary : .tertiary)
                    Text(verbatim: summaryText)
                        .font(HaloFont.caption)
                        .foregroundStyle(subtitleInk)
                }
            }
            if model.hasStatsRecord {
                PracticeBestStrip(model: model)
            }
        }
    }

    private var hud: some View {
        HStack(spacing: 16) {
            ProgressView(value: model.session.progress)
                .progressViewStyle(.linear)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.session.progress)
            hudChip(
                systemImage: "number",
                text: String(format: NSLocalizedString("Round %d/%d", comment: "Practice HUD progress"),
                             model.displayedRound,
                             model.session.targets.count)
            )
            hudChip(
                systemImage: "flame",
                text: String(format: NSLocalizedString("Streak %d", comment: "Practice HUD streak"),
                             model.session.currentStreak)
            )
            hudChip(
                systemImage: "timer",
                text: model.lastReactionMs.map {
                    String(format: NSLocalizedString("%d ms", comment: "Reaction time in milliseconds"), $0)
                } ?? "— ms"
            )
        }
    }

    private func hudChip(systemImage: String, text: String) -> some View {
        Label {
            Text(verbatim: text).monospacedDigit()
        } icon: {
            Image(systemName: systemImage)
        }
        .font(HaloFont.captionMedium)
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("Hover and click, drag from center, scroll, or use ← → / 1–9 0 - =. Esc closes.")
            if model.unavailableReason == nil {
                if !model.hasAnyApps {
                    Text("Empty slots fill automatically as you switch apps, or pin apps in Apps & Profiles.")
                } else if model.mode == .guided && model.hasEmptySlots {
                    Text("Guided mode practises directions across your live wheel; empty slots fill as you use more apps.")
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Hosts the real `RadialView` inside an atmospheric desktop-like stage so
/// Halo's Liquid Glass refraction, feathered rim, specular arc, outer halo
/// glow, and commit ripple read identically to summoning Halo on the desktop.
private struct PracticeWheelStage: View {
    @ObservedObject var model: PracticeArenaModel
    @ObservedObject var prefs: AppPreferences
    let interactive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { proxy in
            // Strictly fit the container's shorter side (including multi-ring
            // 13–36 slot wheels whose unscaled `totalDiameter` exceeds the
            // Practice stage height) with margin for miss-shake travel.
            let fitDiameter = OnboardingGeometry.fittedWheelDiameter(
                containerSize: proxy.size,
                inset: 8
            )
            ZStack {
                HaloWheelStageSurface(
                    tint: model.wheelState.profileTint?.swiftUIColor,
                    cornerRadius: SettingsRadius.secondaryCard
                )

                if PracticeChromeStyle.allowsCommitRipple(
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency
                ), let burst = model.rippleBurst {
                    PracticeCommitRipple(color: burst.color.swiftUIColor, maxDiameter: fitDiameter * 0.92)
                        .id(burst.id)
                        .allowsHitTesting(false)
                }

                RadialView(
                    state: model.wheelState,
                    practice: model.practiceOverlay(fitDiameter: fitDiameter, interactive: interactive)
                )
                .frame(width: fitDiameter, height: fitDiameter)
                .modifier(ShakeEffect(shakes: reduceMotion ? 0 : CGFloat(model.missCount)))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
        }
    }
}

/// Lightweight identity-color commit ripple played inside the Practice stage
/// on a hit, echoing Halo's real fullscreen vignette ripple without leaving
/// the Practice window.
private struct PracticeCommitRipple: View {
    let color: Color
    let maxDiameter: CGFloat
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    var body: some View {
        if reduceTransparency {
            EmptyView()
        } else {
            let diameter = reduceMotion
                ? maxDiameter * 0.78
                : (expanded ? maxDiameter : maxDiameter * 0.36)
            Circle()
                .stroke(color.opacity(expanded ? 0 : 0.65), lineWidth: reduceMotion ? 6 : (expanded ? 2 : 16))
                .blur(radius: reduceMotion ? 4 : (expanded ? 12 : 4))
                .frame(width: diameter, height: diameter)
                .onAppear {
                    let duration = reduceMotion ? 0.12 : 0.36
                    withAnimation(.easeOut(duration: duration)) {
                        expanded = true
                    }
                }
        }
    }
}

private struct PracticeUnavailableBanner: View {
    let reason: PracticeUnavailableReason
    @ObservedObject var model: PracticeArenaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(HaloFont.sectionTitle)
                    Text(verbatim: message)
                        .font(HaloFont.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    unavailableActionButtons
                    Spacer(minLength: 0)
                    refreshButton
                }
                .compatGlassEffectContainer(spacing: 8)

                FlowLayout(spacing: 8, lineSpacing: 6) {
                    unavailableActionButtons
                    refreshButton
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .padding(14)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
    }

    @ViewBuilder
    private var unavailableActionButtons: some View {
        let canPerformUnavailableAction = model.canPerformUnavailableAction

        Button("Try Guided Mode") {
            guard model.canPerformUnavailableAction else { return }
            model.start(mode: .guided)
        }
        .compatGlassProminentButtonStyle()
        .controlSize(.small)
        .disabled(!canPerformUnavailableAction)

        if model.mode == .colorMemory && model.canPlaySpeedDrill {
            Button("Try Speed Drill") {
                guard model.canPerformUnavailableAction else { return }
                model.start(mode: .speedDrill)
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .disabled(!canPerformUnavailableAction)
        }

        Button("Open Apps & Profiles…") {
            guard model.canPerformUnavailableAction else { return }
            model.openAppsSettings()
        }
        .compatGlassButtonStyle()
        .controlSize(.small)
        .disabled(!canPerformUnavailableAction)
    }

    private var refreshButton: some View {
        Button("Refresh") {
            guard model.canPerformUnavailableAction else { return }
            model.playAgain()
        }
        .compatGlassButtonStyle()
        .controlSize(.small)
        .disabled(!model.canPerformUnavailableAction)
        .help(Text(verbatim: "\(NSLocalizedString("Refresh", comment: "")) (⌘R)"))
    }

    private var title: LocalizedStringKey {
        switch reason {
        case .noSlots:
            return "No wheel slots available"
        case .insufficientApps:
            return "Not enough apps on this wheel"
        case .insufficientColoredApps:
            return "Not enough coloured apps on this wheel"
        }
    }

    private var message: String {
        switch reason {
        case .noSlots:
            return NSLocalizedString(
                "Configure your wheel in Apps & Profiles, then refresh to start practising.",
                comment: "Practice unavailable message when wheel has no slots"
            )
        case .insufficientApps(let required, let available):
            return String(
                format: NSLocalizedString(
                    "Speed Drill needs at least %d apps on your current wheel (currently %d). Empty slots are never used as app targets — pin apps, switch between a few apps, or practise directions in Guided mode.",
                    comment: "Practice unavailable message for Speed Drill"
                ),
                required, available
            )
        case .insufficientColoredApps(let required, let available):
            return String(
                format: NSLocalizedString(
                    "Color Memory needs at least %d apps with identity colours on your current wheel (currently %d). Pin more apps, set custom identity colours, or try another mode.",
                    comment: "Practice unavailable message for Color Memory"
                ),
                required, available
            )
        }
    }
}

private extension PracticeMode {
    var title: LocalizedStringKey {
        switch self {
        case .guided: return "Guided"
        case .speedDrill: return "Speed Drill"
        case .colorMemory: return "Color Memory"
        }
    }

    var englishTitle: String {
        switch self {
        case .guided: return "Guided"
        case .speedDrill: return "Speed Drill"
        case .colorMemory: return "Color Memory"
        }
    }

    var blurb: LocalizedStringKey {
        switch self {
        case .guided: return "Point at the four main directions, one at a time."
        case .speedDrill: return "Random apps from your current wheel. Hit each one as fast as you can."
        case .colorMemory: return "Icons and names hidden. Find the app by colour and direction."
        }
    }
}

// MARK: - Target card

private struct PracticeTargetCard: View {
    @ObservedObject var model: PracticeArenaModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var badgeStyle: PracticeBadgeChromeStyle {
        PracticeChromeStyle.badge(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let style = badgeStyle
        HStack(spacing: 14) {
            badge
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: headline)
                    .font(HaloFont.sheetTitle)
                    .lineLimit(1)
                Text(verbatim: subline)
                    .font(HaloFont.caption)
                    .foregroundStyle(feedbackColor ?? .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
        .overlay {
            if let feedbackColor {
                RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous)
                    .strokeBorder(
                        feedbackColor.opacity(style.feedbackBorderOpacity),
                        lineWidth: style.feedbackBorderWidth
                    )
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var target: PracticeTarget? { model.displayedTarget }

    private var visual: PracticeSlotVisual? {
        guard let target, model.visuals.indices.contains(target.slotIndex) else { return nil }
        return model.visuals[target.slotIndex]
    }

    @ViewBuilder
    private var badge: some View {
        let style = badgeStyle
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isStandardTranslucent = !style.usesOpaqueBase && !isIncreasedContrast
        switch model.mode {
        case .guided:
            ZStack {
                if style.usesOpaqueBase {
                    Circle()
                        .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                }
                Circle()
                    .fill(Color.accentColor.opacity(isStandardTranslucent ? 0.16 : style.tintFillOpacity))
                if style.usesOpaqueBase || isIncreasedContrast {
                    Circle()
                        .strokeBorder(
                            Color.accentColor.opacity(style.borderOpacity),
                            lineWidth: style.borderWidth
                        )
                }
                Image(systemName: "location.north.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .rotationEffect(.degrees(targetAngle))
            }
        case .speedDrill:
            if let icon = visual?.icon {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                ZStack {
                    if style.usesOpaqueBase {
                        Circle()
                            .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                    }
                    Circle()
                        .fill(Color.primary.opacity(style.neutralFillOpacity))
                    if style.usesOpaqueBase || isIncreasedContrast {
                        Circle()
                            .strokeBorder(
                                Color.primary.opacity(style.borderOpacity),
                                lineWidth: style.borderWidth
                            )
                    }
                    Text(verbatim: visual?.directionLabel ?? "")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
            }
        case .colorMemory:
            ZStack {
                if style.usesOpaqueBase && target?.color == nil {
                    Circle()
                        .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                }
                Circle()
                    .fill(
                        target?.color?.swiftUIColor
                            ?? Color.primary.opacity(isStandardTranslucent ? 0.15 : style.neutralFillOpacity)
                    )
            }
            .overlay(
                Circle()
                    .strokeBorder(
                        Color.primary.opacity(style.swatchStrokeOpacity),
                        lineWidth: style.swatchStrokeWidth
                    )
            )
            .shadow(
                color: (target?.color?.swiftUIColor ?? .clear).opacity(style.usesOpaqueBase ? 0.35 : 0.6),
                radius: style.usesOpaqueBase ? 4 : 8
            )
        }
    }

    private var targetAngle: Double {
        guard let target, model.slotCount > 0 else { return 0 }
        let layout = RadialGeometry.liveRingLayout(slotCount: model.wheelState.slotCount)
        if let ring = layout.ring(forSlot: target.slotIndex), ring.count > 0 {
            let local = target.slotIndex - ring.startIndex
            return Double(local) * 360 / Double(ring.count)
        }
        return Double(target.slotIndex) * 360 / Double(model.slotCount)
    }

    private var headline: String {
        guard let target else { return "" }
        switch model.mode {
        case .guided:
            let direction = visual?.directionLabel ?? "\(target.slotIndex + 1)"
            return String(format: NSLocalizedString("Point to %@", comment: "Guided practice prompt"), direction)
        case .speedDrill, .colorMemory:
            return String(format: NSLocalizedString("Hit %@", comment: "Practice target prompt"), target.appName)
        }
    }

    private var subline: String {
        if let feedback = model.feedback {
            return feedback.attempt.isCorrect
                ? String(format: NSLocalizedString("Hit · %d ms", comment: "Practice hit feedback"),
                         feedback.attempt.reactionTimeMs)
                : NSLocalizedString("Missed. The glowing slot was the target.", comment: "Practice miss feedback")
        }
        switch model.mode {
        case .guided:
            return target?.bundleID != nil ? (target?.appName ?? "") : NSLocalizedString("Follow the pulsing slot.", comment: "")
        case .speedDrill:
            return NSLocalizedString("Find it on the wheel.", comment: "")
        case .colorMemory:
            return NSLocalizedString("Match the colour to its direction.", comment: "")
        }
    }

    private var feedbackColor: Color? {
        guard let feedback = model.feedback else { return nil }
        return feedback.attempt.isCorrect ? PracticePalette.hit : PracticePalette.miss
    }
}

private enum PracticePalette {
    /// WCAG-AA adaptive green for hit feedback across Light, Dark, and
    /// Increased Contrast appearances.
    static let hit = adaptive(
        light: NSColor(srgbRed: 0.05, green: 0.45, blue: 0.20, alpha: 1.0),
        dark: NSColor(srgbRed: 0.22, green: 0.82, blue: 0.46, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.03, green: 0.36, blue: 0.15, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 0.34, green: 0.90, blue: 0.55, alpha: 1.0)
    )
    /// WCAG-AA adaptive crimson/coral for miss feedback across Light, Dark,
    /// and Increased Contrast appearances.
    static let miss = adaptive(
        light: NSColor(srgbRed: 0.73, green: 0.13, blue: 0.13, alpha: 1.0),
        dark: NSColor(srgbRed: 1.0, green: 0.50, blue: 0.45, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.60, green: 0.07, blue: 0.07, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 1.0, green: 0.62, blue: 0.58, alpha: 1.0)
    )
    /// WCAG-AA adaptive amber/gold for personal-best accents across Light,
    /// Dark, and Increased Contrast appearances.
    static let record = adaptive(
        light: NSColor(srgbRed: 0.56, green: 0.34, blue: 0.00, alpha: 1.0),
        dark: NSColor(srgbRed: 0.98, green: 0.78, blue: 0.26, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.45, green: 0.25, blue: 0.00, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 1.00, green: 0.86, blue: 0.38, alpha: 1.0)
    )
    /// WCAG-AA adaptive green for speed-improvement pills across Light, Dark,
    /// and Increased Contrast appearances.
    static let speedGain = adaptive(
        light: NSColor(srgbRed: 0.05, green: 0.45, blue: 0.20, alpha: 1.0),
        dark: NSColor(srgbRed: 0.22, green: 0.82, blue: 0.46, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.03, green: 0.36, blue: 0.15, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 0.34, green: 0.90, blue: 0.55, alpha: 1.0)
    )

    private static func adaptive(
        light: NSColor,
        dark: NSColor,
        highContrastLight: NSColor,
        highContrastDark: NSColor
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastVibrantDark,
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastVibrantLight,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .vibrantDark,
                .aqua,
                .vibrantLight,
            ])
            switch match {
            case .accessibilityHighContrastVibrantDark,
                 .accessibilityHighContrastDarkAqua:
                return highContrastDark
            case .accessibilityHighContrastVibrantLight,
                 .accessibilityHighContrastAqua:
                return highContrastLight
            case .darkAqua, .vibrantDark:
                return dark
            default:
                return light
            }
        })
    }
}

// MARK: - Personal best strip

/// Compact info strip under the mode header: best median, best accuracy and
/// completed-run count for the active mode, plus a lightweight reset menu.
private struct PracticeBestStrip: View {
    private enum ResetScope: Equatable {
        case currentMode(PracticeMode)
        case all
    }

    @ObservedObject var model: PracticeArenaModel
    @State private var pendingReset: ResetScope?

    private var dialogTitle: Text {
        switch pendingReset {
        case .all:
            Text("Reset all practice records?")
        case .currentMode, nil:
            Text("Reset this mode's record?")
        }
    }

    var body: some View {
        if let record = model.statsRecord {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    personalBestLabel
                    Spacer(minLength: 4)
                    metric("Best median", value: practiceMsText(record.bestMedianReactionMs))
                    metric("Best accuracy", value: practicePercentText(record.bestAccuracy))
                    metric("Completed runs", value: "\(record.completedRuns)")
                    recordOptionsMenu
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        personalBestLabel
                        Spacer(minLength: 4)
                        recordOptionsMenu
                    }
                    FlowLayout(spacing: 12, lineSpacing: 4) {
                        metric("Best median", value: practiceMsText(record.bestMedianReactionMs))
                        metric("Best accuracy", value: practicePercentText(record.bestAccuracy))
                        metric("Completed runs", value: "\(record.completedRuns)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
            .compatOnChange(of: pendingReset) { next in
                model.setConfirmingReset(next != nil)
            }
            .compatOnChange(of: model.mode) { _ in
                pendingReset = nil
                model.setConfirmingReset(false)
            }
            .compatOnChange(of: model.practicedProfileID) { _ in
                pendingReset = nil
                model.setConfirmingReset(false)
            }
            .onDisappear {
                pendingReset = nil
                model.setConfirmingReset(false)
            }
            .confirmationDialog(
                dialogTitle,
                isPresented: Binding(
                    get: { pendingReset != nil },
                    set: { if !$0 { pendingReset = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingReset
            ) { scope in
                Button("Reset", role: .destructive) {
                    pendingReset = nil
                    switch scope {
                    case .currentMode(let mode):
                        guard mode == model.mode else {
                            model.setConfirmingReset(false)
                            return
                        }
                        model.resetCurrentModeRecord()
                    case .all:
                        model.resetAllRecords()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { scope in
                switch scope {
                case .currentMode:
                    Text("This clears the personal bests for this mode on this Mac.")
                case .all:
                    Text("This clears the personal bests for every practice mode on this Mac.")
                }
            }
        }
    }

    private var personalBestLabel: some View {
        Label {
            Text("Personal best")
                .font(HaloFont.captionMedium)
        } icon: {
            Image(systemName: "trophy.fill")
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(PracticePalette.record)
        .fixedSize()
    }

    private var recordOptionsMenu: some View {
        Menu {
            Button("Reset Current Mode Record", role: .destructive) {
                guard model.canOpenRecordResetMenu, pendingReset == nil else { return }
                pendingReset = .currentMode(model.mode)
            }
            .disabled(!model.canOpenRecordResetMenu || pendingReset != nil)
            Button("Reset All Practice Records", role: .destructive) {
                guard model.canOpenRecordResetMenu, pendingReset == nil else { return }
                pendingReset = .all
            }
            .disabled(!model.canOpenRecordResetMenu || pendingReset != nil)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!model.canOpenRecordResetMenu)
        .accessibilityLabel(Text("Record options"))
    }

    private func metric(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(HaloFont.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(HaloFont.captionMedium)
                .monospacedDigit()
        }
        .fixedSize()
    }
}

/// Restrained gold capsule shown on the summary page when the run set at
/// least one new personal best. Freezes in place under Reduce Motion.
private struct PracticeNewBestBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var appeared = false

    var body: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let style = PracticeChromeStyle.badge(
            isDark: colorScheme == .dark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let isStandardTranslucent = !style.usesOpaqueBase && !isIncreasedContrast
        HStack(spacing: 6) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text("New Personal Best")
                .font(HaloFont.microSemibold)
        }
        .foregroundStyle(PracticePalette.record)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background {
            ZStack {
                if style.usesOpaqueBase {
                    Capsule()
                        .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                }
                Capsule()
                    .fill(PracticePalette.record.opacity(isStandardTranslucent ? 0.13 : style.tintFillOpacity))
            }
        }
        .overlay(
            Capsule()
                .strokeBorder(
                    PracticePalette.record.opacity(isStandardTranslucent ? 0.34 : style.borderOpacity),
                    lineWidth: style.borderWidth
                )
        )
        .scaleEffect(appeared ? 1 : 0.94)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
                    appeared = true
                }
            }
        }
        .compatOnChange(of: reduceMotion) { reduced in
            if reduced {
                appeared = true
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Small inline "New" tag used beside a record row the run just broke.
private struct PracticeNewTag: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let style = PracticeChromeStyle.badge(
            isDark: colorScheme == .dark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let isStandardTranslucent = !style.usesOpaqueBase && !isIncreasedContrast
        Text("New record")
            .font(HaloFont.microSemibold)
            .foregroundStyle(PracticePalette.record)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                ZStack {
                    if style.usesOpaqueBase {
                        Capsule()
                            .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                    }
                    Capsule()
                        .fill(PracticePalette.record.opacity(style.tintFillOpacity))
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        PracticePalette.record.opacity(isStandardTranslucent ? 0.30 : style.borderOpacity),
                        lineWidth: style.borderWidth
                    )
            )
    }
}

/// Summary-page comparison of the finished run against the stored personal
/// bests for its mode.
private struct PracticeRecordComparison: View {
    let delta: PracticeRecordDelta
    let showSparkline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "trophy")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Personal best")
                    .font(HaloFont.microSemibold)
                Spacer(minLength: 0)
                Text(verbatim: String(
                    format: NSLocalizedString(
                        delta.record.completedRuns == 1 ? "%d run" : "%d runs",
                        comment: "Practice record completed run count"
                    ),
                    delta.record.completedRuns
                ))
                .font(HaloFont.micro)
                .monospacedDigit()
            }
            .foregroundStyle(.secondary)

            row(
                "Best median",
                value: practiceMsText(delta.record.bestMedianReactionMs),
                isNew: delta.isNewBestSpeed,
                previousMedian: delta.isNewBestSpeed ? delta.previousBestMedianMs : nil
            )
            row(
                "Best accuracy",
                value: practicePercentText(delta.record.bestAccuracy),
                isNew: delta.isNewBestAccuracy,
                previousMedian: nil
            )
            row(
                "Fastest",
                value: practiceMsText(delta.record.bestSingleReactionMs),
                isNew: false,
                previousMedian: nil
            )
            row(
                "Longest streak",
                value: "\(delta.record.bestStreak)",
                isNew: delta.isNewBestStreak,
                previousMedian: nil
            )

            if showSparkline, delta.record.recentMedianMs.count >= 2 {
                Divider()
                    .padding(.top, 2)
                PracticeReactionSparkline(
                    samples: delta.record.recentMedianMs,
                    trendDeltaMs: delta.record.recentTrendDeltaMs
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 420)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
    }

    private func row(
        _ title: LocalizedStringKey,
        value: String,
        isNew: Bool,
        previousMedian: Int?
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(HaloFont.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let previousMedian, previousMedian > 0 {
                Text(verbatim: practiceMsText(previousMedian))
                    .font(HaloFont.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Text(verbatim: value)
                .font(HaloFont.captionMedium)
                .monospacedDigit()
            if isNew {
                PracticeNewTag()
            }
        }
    }
}

private struct PracticeSparklineLineShape: Shape {
    let samples: [Int]

    func path(in rect: CGRect) -> Path {
        let points = PracticeSparklineGeometry.points(for: samples, in: rect)
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }
}

private struct PracticeSparklineAreaShape: Shape {
    let samples: [Int]

    func path(in rect: CGRect) -> Path {
        let points = PracticeSparklineGeometry.points(for: samples, in: rect)
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: first.x, y: rect.maxY))
        path.addLine(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Compact latency sparkline plotting the last 2–12 median reaction times
/// (lower ms near bottom, higher ms near top). Highlights green when the
/// latest run is faster than the oldest run in the window.
private struct PracticeReactionSparkline: View {
    let samples: [Int]
    let trendDeltaMs: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var drawProgress: CGFloat = 0

    private var isImproving: Bool { (trendDeltaMs ?? 0) < 0 }
    private var accentColor: Color { isImproving ? PracticePalette.speedGain : Color.accentColor }
    private var minMs: Int { samples.min() ?? 0 }
    private var maxMs: Int { samples.max() ?? 0 }
    private var firstMs: Int { samples.first ?? 0 }
    private var latestMs: Int { samples.last ?? 0 }

    private var headerCaption: String {
        String(
            format: NSLocalizedString(
                "Recent %d runs",
                comment: "Practice reaction trend sparkline header"
            ),
            samples.count
        )
    }

    private var progressionCaption: String {
        String(
            format: NSLocalizedString(
                "%d → %d ms",
                comment: "Practice reaction sparkline oldest to latest milliseconds"
            ),
            firstMs,
            latestMs
        )
    }

    private var rangeCaption: String {
        if minMs == maxMs {
            return practiceMsText(minMs)
        }
        return String(
            format: NSLocalizedString(
                "%d–%d ms",
                comment: "Practice reaction sparkline min-max millisecond range"
            ),
            minMs,
            maxMs
        )
    }

    private var accessibilitySummary: String {
        if let delta = trendDeltaMs, delta < 0 {
            return String(
                format: NSLocalizedString(
                    "Reaction time trend across %1$d recent runs, latest %2$d ms, %3$d ms faster than first",
                    comment: "Accessibility label for improving practice reaction sparkline"
                ),
                samples.count,
                latestMs,
                abs(delta)
            )
        }
        if let delta = trendDeltaMs, delta > 0 {
            return String(
                format: NSLocalizedString(
                    "Reaction time trend across %1$d recent runs, latest %2$d ms, %3$d ms slower than first",
                    comment: "Accessibility label for slowing practice reaction sparkline"
                ),
                samples.count,
                latestMs,
                delta
            )
        }
        return String(
            format: NSLocalizedString(
                "Reaction time trend across %1$d recent runs, latest %2$d ms, unchanged from first",
                comment: "Accessibility label for flat practice reaction sparkline"
            ),
            samples.count,
            latestMs
        )
    }

    var body: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let chromeStyle = PracticeChromeStyle.sparkline(
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let metadataInk: HierarchicalShapeStyle = isIncreasedContrast
            ? .primary
            : (chromeStyle.usesSecondaryMetadataInk ? .secondary : .tertiary)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(verbatim: headerCaption)
                    .font(HaloFont.micro)
                    .foregroundStyle(.secondary)
                Text(verbatim: "·")
                    .font(HaloFont.micro)
                    .foregroundStyle(metadataInk)
                Text(verbatim: progressionCaption)
                    .font(HaloFont.microSemibold)
                    .foregroundStyle(isImproving ? PracticePalette.speedGain : .secondary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                Text(verbatim: rangeCaption)
                    .font(HaloFont.micro)
                    .foregroundStyle(metadataInk)
                    .monospacedDigit()
            }

            GeometryReader { proxy in
                let rect = CGRect(origin: .zero, size: proxy.size)
                let points = PracticeSparklineGeometry.points(for: samples, in: rect)

                ZStack {
                    Path { path in
                        let topY = PracticeSparklineGeometry.insetY
                        let bottomY = max(topY, rect.height - PracticeSparklineGeometry.insetY)
                        path.move(to: CGPoint(x: 0, y: topY))
                        path.addLine(to: CGPoint(x: rect.width, y: topY))
                        path.move(to: CGPoint(x: 0, y: bottomY))
                        path.addLine(to: CGPoint(x: rect.width, y: bottomY))
                    }
                    .stroke(
                        Color.primary.opacity(chromeStyle.gridlineOpacity),
                        style: StrokeStyle(lineWidth: chromeStyle.gridlineWidth, dash: [2, 3])
                    )

                    if chromeStyle.areaTopOpacity > 0 {
                        PracticeSparklineAreaShape(samples: samples)
                            .fill(
                                LinearGradient(
                                    colors: [accentColor.opacity(chromeStyle.areaTopOpacity), accentColor.opacity(0.01)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .opacity(Double(drawProgress))
                    }

                    PracticeSparklineLineShape(samples: samples)
                        .trim(from: 0, to: drawProgress)
                        .stroke(
                            LinearGradient(
                                colors: [accentColor.opacity(chromeStyle.lineStartOpacity), accentColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: chromeStyle.lineWidth, lineCap: .round, lineJoin: .round)
                        )

                    if let latest = points.last {
                        if !reduceTransparency {
                            Circle()
                                .fill(accentColor.opacity(0.24))
                                .frame(width: 11, height: 11)
                                .position(latest)
                                .opacity(Double(drawProgress))
                        }

                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 1.0 : 0.85),
                                        lineWidth: isIncreasedContrast ? 1.5 : 1
                                    )
                            )
                            .position(latest)
                            .opacity(Double(drawProgress))
                    }
                }
            }
            .frame(height: 36)
        }
        .onAppear {
            if reduceMotion {
                drawProgress = 1
            } else {
                drawProgress = 0
                withAnimation(.easeOut(duration: 0.45)) {
                    drawProgress = 1
                }
            }
        }
        .compatOnChange(of: reduceMotion) { reduced in
            if reduced {
                drawProgress = 1
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }
}

/// Horizontal shake; each increment of `shakes` plays one wobble.
private struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat

    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(shakes * .pi * 4), y: 0))
    }
}

/// Compact green capsule shown on the Median reaction tile when a run shaved
/// milliseconds off the previous personal-best median reaction time.
private struct PracticeSpeedDeltaBadge: View {
    let improvementMs: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let style = PracticeChromeStyle.badge(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
        HStack(spacing: 3) {
            Image(systemName: "arrow.down.right")
                .font(.system(size: 9, weight: .bold))
                .accessibilityHidden(true)
            Text(verbatim: String(
                format: NSLocalizedString(
                    "%d ms faster",
                    comment: "Practice summary speed improvement over previous best median"
                ),
                improvementMs
            ))
            .font(HaloFont.microSemibold)
            .monospacedDigit()
        }
        .foregroundStyle(PracticePalette.speedGain)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background {
            ZStack {
                if style.usesOpaqueBase {
                    Capsule()
                        .fill(Color(.sRGB, white: style.opaqueBaseWhite, opacity: style.opaqueBaseOpacity))
                }
                Capsule()
                    .fill(PracticePalette.speedGain.opacity(style.tintFillOpacity))
            }
        }
        .overlay(
            Capsule()
                .strokeBorder(
                    PracticePalette.speedGain.opacity(style.borderOpacity),
                    lineWidth: style.borderWidth
                )
        )
        .accessibilityElement(children: .combine)
    }
}

/// Subtle 1-line coaching strip pointing to the weakest direction from a
/// finished Speed Drill or Color Memory run.
private struct PracticeWeakestDirectionStrip: View {
    let insight: PracticeDirectionInsight

    private var coachingText: String {
        if insight.missCount > 0 {
            let format = NSLocalizedString(
                insight.missCount == 1
                    ? "Focus next: %@ · %@ (%d miss · %d ms)"
                    : "Focus next: %@ · %@ (%d misses · %d ms)",
                comment: "Practice weakest direction coaching hint with misses"
            )
            return String(
                format: format,
                insight.directionLabel,
                insight.appName,
                insight.missCount,
                insight.averageReactionMs
            )
        }
        return String(
            format: NSLocalizedString(
                "Focus next: %@ · %@ (%d ms)",
                comment: "Practice weakest direction coaching hint without misses"
            ),
            insight.directionLabel,
            insight.appName,
            insight.averageReactionMs
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "scope")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(insight.missCount > 0 ? PracticePalette.miss : .secondary)
                .accessibilityHidden(true)
            Text(verbatim: coachingText)
                .font(HaloFont.captionMedium)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 420)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
        .help(coachingText)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Summary

private struct PracticeSummaryView: View {
    let summary: PracticeSummary
    @ObservedObject var model: PracticeArenaModel
    @State private var justCopied = false
    @State private var copyResetTask: Task<Void, Never>?

    private var isCompetitiveDrill: Bool {
        summary.mode == .speedDrill || summary.mode == .colorMemory
    }

    private var speedImprovementMs: Int? {
        guard let delta = model.lastRunDelta,
              delta.isNewBestSpeed,
              let prev = delta.previousBestMedianMs,
              summary.medianReactionMs > 0,
              prev > summary.medianReactionMs
        else { return nil }
        return prev - summary.medianReactionMs
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 42))
                .foregroundStyle(PracticePalette.hit)
                .accessibilityHidden(true)
            Text("Practice complete")
                .font(HaloFont.pageTitle)
            Text(summary.mode.title)
                .font(HaloFont.pageSubtitle)
                .foregroundStyle(.secondary)

            if let delta = model.lastRunDelta, delta.hasAnyNewRecord {
                PracticeNewBestBadge()
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                stat("Accuracy", value: practicePercentText(summary.accuracy),
                     detail: "\(summary.correctCount)/\(summary.totalRounds)")
                stat("Median reaction", value: practiceMsText(summary.medianReactionMs)) {
                    if let saved = speedImprovementMs {
                        PracticeSpeedDeltaBadge(improvementMs: saved)
                    } else {
                        Text(verbatim: " ")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                stat("Fastest", value: practiceMsText(summary.bestReactionMs), detail: nil)
                stat("Longest streak", value: "\(summary.longestStreak)", detail: nil)
            }
            .frame(maxWidth: 420)

            if let delta = model.lastRunDelta {
                PracticeRecordComparison(delta: delta, showSparkline: isCompetitiveDrill)
            }

            if isCompetitiveDrill, let weakest = model.session.weakestDirection {
                PracticeWeakestDirectionStrip(insight: weakest)
            }

            let canPerformSummaryAction = model.canPerformSummaryAction
            let canPerformSummaryShortcuts = PracticeSession.summaryShortcutsEnabled(
                showsSummary: model.showsSummary,
                isPaused: !model.isLiveRefreshAllowed,
                isConfirmingReset: model.isConfirmingReset
            )

            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        guard model.canPerformSummaryAction else { return }
                        model.playAgain()
                    } label: {
                        Label("Play Again", systemImage: "arrow.counterclockwise")
                            .frame(minWidth: 120)
                    }
                    .compatGlassProminentButtonStyle()
                    .controlSize(.large)
                    .disabled(!canPerformSummaryAction)
                    .keyboardShortcut(canPerformSummaryShortcuts ? KeyboardShortcut("r", modifiers: .command) : nil)
                    .help(Text(verbatim: "\(NSLocalizedString("Play Again", comment: "Practice summary replay button")) (⌘R)"))

                    if isCompetitiveDrill {
                        Button {
                            guard model.canPerformSummaryAction else { return }
                            copySummaryResult()
                        } label: {
                            Label(
                                justCopied ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy result"),
                                systemImage: justCopied ? "checkmark" : "doc.on.doc"
                            )
                        }
                        .compatGlassButtonStyle()
                        .controlSize(.large)
                        .disabled(!canPerformSummaryAction)
                        .keyboardShortcut(canPerformSummaryShortcuts ? KeyboardShortcut("c", modifiers: .command) : nil)
                        .help(Text(verbatim: "\(NSLocalizedString("Copy result", comment: "Practice summary copy result button")) (⌘C)"))
                    }
                }
                .compatGlassEffectContainer(spacing: 8)

                Menu {
                    ForEach(PracticeMode.allCases.filter { $0 != summary.mode }, id: \.self) { mode in
                        Button {
                            guard model.canPerformSummaryAction else { return }
                            model.start(mode: mode)
                        } label: { Text(mode.title) }
                    }
                } label: {
                    Text("Switch Mode")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.large)
                .disabled(!canPerformSummaryAction)
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func copySummaryResult() {
        guard model.canPerformSummaryAction else { return }
        let payload = model.session.shareableSummaryText(modeLabel: summary.mode.englishTitle)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        justCopied = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            justCopied = false
        }
    }

    private func stat(_ title: LocalizedStringKey, value: String, detail: String?) -> some View {
        stat(title, value: value) {
            // Keep every tile the same height whether or not it has a detail.
            Text(verbatim: detail ?? " ")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }

    private func stat<Footer: View>(
        _ title: LocalizedStringKey,
        value: String,
        @ViewBuilder footer: () -> Footer
    ) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
            footer()
                .frame(minHeight: 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
    }
}

// MARK: - Record formatting

private func practiceMsText(_ ms: Int?) -> String {
    guard let ms, ms > 0 else { return "—" }
    return String(format: NSLocalizedString("%d ms", comment: "Reaction time in milliseconds"), ms)
}

private func practicePercentText(_ accuracy: Double) -> String {
    "\(Int((accuracy * 100).rounded()))%"
}
