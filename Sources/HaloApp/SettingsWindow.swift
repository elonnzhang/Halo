import AppKit
import SwiftUI
import HaloCore
import HaloUI

// MARK: - NSWindow controller

@MainActor
final class SettingsWindowLifecycle: ObservableObject {
    @Published private(set) var isOpen = false
    @Published private(set) var isMiniaturized = false
    @Published private(set) var isSystemSuspended = false
    @Published private(set) var closeRevision: UInt64 = 0

    func markOpened() {
        if isMiniaturized {
            isMiniaturized = false
        }
        if isSystemSuspended {
            isSystemSuspended = false
        }
        guard !isOpen else { return }
        isOpen = true
    }

    func markMiniaturized() {
        guard isOpen, !isMiniaturized else { return }
        isMiniaturized = true
    }

    func markDeminiaturized() {
        guard isMiniaturized else { return }
        isMiniaturized = false
    }

    func markSystemSuspended() {
        guard isOpen, !isSystemSuspended else { return }
        isSystemSuspended = true
    }

    func markSystemResumed() {
        guard isSystemSuspended else { return }
        isSystemSuspended = false
    }

    func markClosed() {
        if isMiniaturized {
            isMiniaturized = false
        }
        if isSystemSuspended {
            isSystemSuspended = false
        }
        guard isOpen else { return }
        isOpen = false
        closeRevision &+= 1
    }
}

/// Hosts `SettingsRootView` inside a `NSHostingController` and manages the
/// activation-policy dance: bumps Halo to `.regular` so the Settings window
/// promotes to the foreground, then reverts to `.accessory` (menu-bar only)
/// when the window closes.
@MainActor
final class SettingsWindowController {
    private static let preferredContentSize = NSSize(width: 960, height: 760)
    private static let minContentSize = NSSize(width: 900, height: 640)

    private let window: NSWindow
    private let prefs: AppPreferences
    private let lifecycle = SettingsWindowLifecycle()
    private var systemSuspendState = SystemSuspendState()
    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var closeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var becomeKeyObserver: NSObjectProtocol?
    nonisolated(unsafe) private var miniaturizeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var deminiaturizeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceSystemObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var distributedSystemObservers: [NSObjectProtocol] = []

    private struct SystemObserverTeardownHandles: @unchecked Sendable {
        let workspace: [NSObjectProtocol]
        let distributed: [NSObjectProtocol]
    }

    init(prefs: AppPreferences) {
        self.prefs = prefs
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.preferredContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingController(rootView: SettingsRootView(prefs: prefs, lifecycle: lifecycle) { [weak w] section in
            w?.title = "\(section.localizedTitle) — Halo"
        })
        w.title = "\(SettingsSection.controls.localizedTitle) — Halo"
        // Keep the native window controls and logical title, while letting
        // the sidebar and detail extend under the transparent title bar.
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isMovableByWindowBackground = true
        // The window owns the minimum. The hosting controller otherwise
        // adds the transparent title bar height to the split's minimum.
        host.sizingOptions = []
        w.contentViewController = host
        w.isReleasedWhenClosed = false
        w.contentMinSize = Self.minContentSize
        w.setContentSize(Self.preferredContentSize)
        w.isRestorable = false
        self.window = w
        SettingsToastCenter.shared.setHostVisible(false)
    }

    deinit {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
        if let becomeKeyObserver {
            NotificationCenter.default.removeObserver(becomeKeyObserver)
        }
        if let miniaturizeObserver {
            NotificationCenter.default.removeObserver(miniaturizeObserver)
        }
        if let deminiaturizeObserver {
            NotificationCenter.default.removeObserver(deminiaturizeObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        let handles = SystemObserverTeardownHandles(
            workspace: workspaceSystemObservers,
            distributed: distributedSystemObservers
        )
        if !handles.workspace.isEmpty || !handles.distributed.isEmpty {
            let cleanup: @MainActor () -> Void = {
                let workspaceCenter = NSWorkspace.shared.notificationCenter
                for observer in handles.workspace {
                    workspaceCenter.removeObserver(observer)
                }
                let distributedCenter = DistributedNotificationCenter.default()
                for observer in handles.distributed {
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
        if let keyMonitor {
            if Thread.isMainThread {
                NSEvent.removeMonitor(keyMonitor)
            } else {
                let box = UncheckedEventMonitorBox(monitor: keyMonitor)
                DispatchQueue.main.async {
                    NSEvent.removeMonitor(box.monitor)
                }
            }
        }
    }

    func show() {
        let wasOpen = window.isVisible || window.isMiniaturized
        NSApp.setActivationPolicy(.regular)
        if !wasOpen {
            positionOnCurrentScreen()
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        if wasOpen {
            clampToScreenIfNeeded()
        }
        _ = systemSuspendState.clearAll()
        lifecycle.markOpened()
        SettingsToastCenter.shared.setHostSystemSuspended(false)
        SettingsToastCenter.shared.setHostVisible(true)
        if SettingsFocusCoordinator.shared.pendingShowShortcuts {
            SettingsFocusCoordinator.shared.tick &+= 1
        }
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        installKeyMonitor()
        installScreenObserver()
        installCloseObserver()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let window = self.window
        let hasBlockingChildWindow = (window.childWindows ?? []).contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.canBecomeKey
        }
        guard SettingsWindowShortcutPolicy.shouldHandleWindowShortcut(
            isTargetWindow: event.window === window,
            isKeyWindow: window.isKeyWindow,
            isWindowOpen: lifecycle.isOpen,
            isMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended,
            hasAttachedSheet: window.attachedSheet != nil || !window.sheets.isEmpty,
            hasBlockingChildWindow: hasBlockingChildWindow,
            hasModalWindow: NSApp?.modalWindow != nil,
            isCapturingHotkey: window.firstResponder is KeyCaptureView,
            isEditingText: window.firstResponder is NSText
        ) else {
            return event
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command,
           let index = KeyboardLayoutResolver.settingsTabIndex(
               characters: event.characters,
               charactersIgnoringModifiers: event.charactersIgnoringModifiers,
               keyCode: event.keyCode,
               maxCount: SettingsSection.allCases.count
           ),
           let section = SettingsSection.allCases[safe: index] {
            if event.isARepeat { return nil }
            SettingsFocusCoordinator.shared.requestFocus(section)
            return nil
        }
        if Self.isShortcutsSheetCommand(event, modifiers: mods) {
            if event.isARepeat { return nil }
            SettingsFocusCoordinator.shared.requestShowShortcuts()
            return nil
        }
        return event
    }

    internal static func isShortcutsSheetCommand(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        KeyboardLayoutResolver.isShortcutsSheetCommand(
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: Int(event.keyCode),
            isPlainCommand: modifiers == .command,
            isCommandShift: modifiers == [.command, .shift]
        )
    }

    /// Focus the Actions tab and pre-select `bundleID`. Used by AppDelegate
    /// when the user commits an empty action slot.
    func focusActionsTab(bundleID: String) {
        SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: bundleID)
    }

    private func positionOnCurrentScreen() {
        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        guard let visible = screen?.visibleFrame else { return }
        let chrome = SecondaryWindowPlacement.chromeSize(for: window.styleMask)
        let fitted = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: Self.preferredContentSize,
            minContentSize: Self.minContentSize,
            chromeSize: chrome,
            in: visible,
            margin: 16
        )
        window.contentMinSize = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: Self.minContentSize,
            clampedFrameSize: fitted.size,
            chromeSize: chrome
        )
        window.setFrame(fitted, display: true)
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

    private func installCloseObserver() {
        if closeObserver == nil {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    self?.removeKeyMonitor()
                    self?.removeScreenObserver()
                    self?.removeCloseObserver()
                    _ = self?.systemSuspendState.clearAll()
                    self?.lifecycle.markClosed()
                    SettingsToastCenter.shared.setHostSystemSuspended(false)
                    SettingsToastCenter.shared.setHostVisible(false)
                    window?.contentView?.layoutSubtreeIfNeeded()
                    if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: window) {
                        if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                            NSColorPanel.shared.orderOut(nil)
                        }
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
            }
        }
        if becomeKeyObserver == nil {
            becomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.clearSystemSuspendIfNeeded()
                }
            }
        }
        if miniaturizeObserver == nil {
            miniaturizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lifecycle.markMiniaturized()
                    SettingsToastCenter.shared.setHostMiniaturized(self.lifecycle.isMiniaturized)
                    StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
                }
            }
        }
        if deminiaturizeObserver == nil {
            deminiaturizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didDeminiaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lifecycle.markDeminiaturized()
                    self.clearSystemSuspendIfNeeded()
                    SettingsToastCenter.shared.setHostMiniaturized(self.lifecycle.isMiniaturized)
                    self.clampToScreenIfNeeded()
                }
            }
        }
        installSystemLifecycleObservers()
    }

    private func handleSystemSuspend(reason: SystemSuspendState) {
        guard lifecycle.isOpen else { return }
        guard systemSuspendState.suspend(reason) else { return }
        lifecycle.markSystemSuspended()
        SettingsToastCenter.shared.setHostSystemSuspended(systemSuspendState.isSuspended)
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard systemSuspendState.resume(reason) else { return }
        lifecycle.markSystemResumed()
        SettingsToastCenter.shared.setHostSystemSuspended(systemSuspendState.isSuspended)
    }

    private func clearSystemSuspendIfNeeded() {
        let didResume = systemSuspendState.clearAll()
        if didResume || lifecycle.isSystemSuspended {
            lifecycle.markSystemResumed()
            SettingsToastCenter.shared.setHostSystemSuspended(false)
        }
    }

    private func installSystemLifecycleObservers() {
        if workspaceSystemObservers.isEmpty {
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
        }
        if distributedSystemObservers.isEmpty {
            let distributedCenter = DistributedNotificationCenter.default()
            let lockedToken = distributedCenter.addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemSuspend(reason: .screenLocked)
                }
            }
            distributedSystemObservers.append(lockedToken)

            let unlockedToken = distributedCenter.addObserver(
                forName: NSNotification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemResume(reason: .screenLocked)
                }
            }
            distributedSystemObservers.append(unlockedToken)
        }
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

    private func removeCloseObserver() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        if let becomeKeyObserver {
            NotificationCenter.default.removeObserver(becomeKeyObserver)
            self.becomeKeyObserver = nil
        }
        if let miniaturizeObserver {
            NotificationCenter.default.removeObserver(miniaturizeObserver)
            self.miniaturizeObserver = nil
        }
        if let deminiaturizeObserver {
            NotificationCenter.default.removeObserver(deminiaturizeObserver)
            self.deminiaturizeObserver = nil
        }
        removeSystemLifecycleObservers()
    }

    private func clampToScreenIfNeeded() {
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            window,
            defaultMinContentSize: Self.minContentSize
        )
    }
}

// MARK: - SwiftUI root

struct SettingsRootView: View {
    @ObservedObject var prefs: AppPreferences
    @ObservedObject private var lifecycle: SettingsWindowLifecycle
    @ObservedObject private var focus = SettingsFocusCoordinator.shared
    @ObservedObject private var toastCenter = SettingsToastCenter.shared
    @State private var selection: SettingsSection = .controls
    let onSectionChange: (SettingsSection) -> Void
    @State private var pendingActionsBundleID: String?
    @State private var showingShortcuts = false
    @State private var lastHandledCloseRevision: UInt64

    init(
        prefs: AppPreferences,
        lifecycle: SettingsWindowLifecycle = SettingsWindowLifecycle(),
        onSectionChange: @escaping (SettingsSection) -> Void
    ) {
        self.prefs = prefs
        self._lifecycle = ObservedObject(wrappedValue: lifecycle)
        self.onSectionChange = onSectionChange
        self._lastHandledCloseRevision = State(initialValue: lifecycle.closeRevision)
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                systemSplit
            } else {
                split
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onAppear {
            handleCloseRevisionIfNeeded(lifecycle.closeRevision, triggerFocusRefresh: false)
            applyPendingFocus()
            onSectionChange(selection)
        }
        .onDisappear {
            teardownTransientState()
        }
        .compatOnChange(of: lifecycle.closeRevision) { revision in
            handleCloseRevisionIfNeeded(revision)
        }
        .compatOnChange(of: lifecycle.isOpen) { isOpen in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !isOpen,
                isWindowOpen: isOpen
            ) {
                teardownTransientState()
            } else if SettingsWindowVisibilityPolicy.shouldRefreshOnOpen(
                wasWindowOpen: !isOpen,
                isWindowOpen: isOpen
            ) {
                applyPendingFocus()
            }
        }
        .compatOnChange(of: focus.tick) { _ in applyPendingFocus() }
        .compatOnChange(of: selection, perform: onSectionChange)
        .sheet(isPresented: $showingShortcuts) {
            KeyboardShortcutsSheet(prefs: prefs)
        }
    }

    private func handleCloseRevisionIfNeeded(
        _ revision: UInt64,
        triggerFocusRefresh: Bool = true
    ) {
        guard SettingsWindowVisibilityPolicy.shouldTeardownForCloseRevision(
            previousCloseRevision: lastHandledCloseRevision,
            currentCloseRevision: revision
        ) else { return }
        lastHandledCloseRevision = revision

        showingShortcuts = false
        pendingActionsBundleID = nil
        if !lifecycle.isOpen {
            teardownTransientState()
        } else if triggerFocusRefresh {
            applyPendingFocus()
        }
    }

    private func teardownTransientState() {
        showingShortcuts = false
        if !lifecycle.isOpen {
            pendingActionsBundleID = nil
            focus.pendingShowShortcuts = false
        }
        if SettingsWindowVisibilityPolicy.shouldSyncToastHostHidden(isWindowOpen: lifecycle.isOpen) {
            toastCenter.setHostVisible(false)
        }
    }

    private func applyPendingFocus() {
        handleCloseRevisionIfNeeded(lifecycle.closeRevision, triggerFocusRefresh: false)
        let pendingSection = focus.pendingSection
        let pendingShowShortcuts = focus.pendingShowShortcuts
        let decision = SettingsFocusTransitionPolicy.resolve(
            hasPendingSection: pendingSection != nil,
            hasPendingShowShortcuts: pendingShowShortcuts,
            isShowingShortcuts: showingShortcuts,
            canPresentModal: ProfileTransferUI.canPresentSettingsModal
        )

        if let section = pendingSection {
            selection = section
            focus.pendingSection = nil
        }
        if let bid = focus.pendingActionsBundleID {
            pendingActionsBundleID = bid
            focus.pendingActionsBundleID = nil
        }
        if pendingShowShortcuts {
            let settingsVisible = NSApp?.windows.first {
                $0.contentViewController is NSHostingController<SettingsRootView>
            }?.isVisible ?? false
            if pendingSection != nil || decision.shouldPresentShortcuts || settingsVisible {
                focus.pendingShowShortcuts = false
            }
        }

        if decision.shouldDismissShortcuts {
            showingShortcuts = false
        } else if decision.shouldPresentShortcuts {
            showingShortcuts = true
        }
    }

    /// macOS 26+: native `NavigationSplitView` — on macOS 27 Golden Gate this
    /// renders the unified full-height edge-to-edge sidebar automatically.
    @available(macOS 26.0, *)
    private var systemSplit: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsSidebar(selection: $selection, systemColumn: true)
                .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $selection)
                .frame(width: 200)
                .layoutPriority(1)
            Divider()
            detail
        }
    }

    private var detail: some View {
        content
            .id(lifecycle.closeRevision)
            .frame(maxWidth: SettingsLayout.pageMaxWidth, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) {
                SettingsToastOverlay(center: toastCenter)
                    .padding(.trailing, 24)
                    .padding(.bottom, 20)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch selection {
        case .controls:   ControlsSettings(
            prefs: prefs,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        case .appearance: AppearanceSettings(prefs: prefs)
        case .apps:       AppsTab(
            prefs: prefs,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        case .actions:    ActionsTab(
            prefs: prefs,
            focusBundleID: $pendingActionsBundleID,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        case .whitelist:  WhitelistTab(
            prefs: prefs,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        case .system:     SystemSettings(
            prefs: prefs,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        case .about:      AboutTab(
            prefs: prefs,
            isWindowOpen: lifecycle.isOpen,
            isWindowMiniaturized: lifecycle.isMiniaturized,
            isSystemSuspended: lifecycle.isSystemSuspended
        )
        }
    }
}

/// Cross-component pipe so `AppDelegate.openActionEditor` and window-level
/// shortcuts can request the Settings window switch tabs, pre-select an app,
/// or present the Keyboard Shortcuts reference sheet.
@MainActor
final class SettingsFocusCoordinator: ObservableObject {
    static let shared = SettingsFocusCoordinator()
    @Published var pendingSection: SettingsSection?
    @Published var pendingActionsBundleID: String?
    @Published var pendingShowShortcuts: Bool = false
    @Published var tick: Int = 0
    private init() {}

    func requestFocus(_ section: SettingsSection, bundleID: String? = nil) {
        pendingSection = section
        if section != .actions {
            pendingActionsBundleID = nil
        } else if let bundleID {
            pendingActionsBundleID = bundleID
        }
        tick &+= 1
    }

    func requestShowShortcuts() {
        pendingShowShortcuts = true
        tick &+= 1
    }
}

// MARK: - Apps tab (Golden Gate layout: Wheel Stage + Unified Grouped Card)

struct AppsTab: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false

    private var isWindowPaused: Bool {
        isWindowMiniaturized || isSystemSuspended
    }

    private struct CacheFingerprint: Equatable {
        let activeProfileID: UUID
        let slotCount: Int
        let slotSource: ProfileSlotSource
        let frequencyProfile: FrequencyProfile
        let pinnedBundleIDs: [String?]
        let overflowPinnedBundleIDs: [String]
        let spatialMemoryMode: Bool
        let identityOverrides: [String: IdentityColor]
        let runningAppsRevision: Int
        let usageHistoryRevision: Int
        let cachedRunningDockBundleIDs: [String]
        let colorCacheRevision: UInt64
    }

    private struct AsyncWarmupKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let activeProfileID: UUID
        let slotSource: ProfileSlotSource
        let runningAppsRevision: Int
        let slotBundleIDs: [String]
        let identityOverrideKeys: Set<String>
    }

    private struct OverflowWarmupKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let refreshRevision: Int
        let overflowPinnedBundleIDs: [String]
    }

    @MainActor
    private final class SnapshotCache: ObservableObject {
        private var storedSnapshot: WheelSlotSnapshot?
        private var storedFingerprint: CacheFingerprint?

        func current(
            for fingerprint: CacheFingerprint,
            compute: () -> WheelSlotSnapshot
        ) -> WheelSlotSnapshot {
            if let storedSnapshot, storedFingerprint == fingerprint {
                return storedSnapshot
            }
            let computed = compute()
            storedSnapshot = computed
            storedFingerprint = fingerprint
            return computed
        }

        func refresh(
            for fingerprint: CacheFingerprint,
            compute: () -> WheelSlotSnapshot
        ) {
            let computed = compute()
            let changed = storedSnapshot != computed
            if changed {
                objectWillChange.send()
            }
            storedSnapshot = computed
            storedFingerprint = fingerprint
        }

        func refreshIfStale(
            for fingerprint: CacheFingerprint,
            compute: () -> WheelSlotSnapshot
        ) {
            guard storedSnapshot == nil || storedFingerprint != fingerprint else { return }
            refresh(for: fingerprint, compute: compute)
        }

        func invalidate() {
            storedSnapshot = nil
            storedFingerprint = nil
        }
    }

    @State private var confirmingClearProfileID: UUID?
    @State private var runningAppsRevision = 0
    @State private var usageHistoryRevision = 0
    @State private var cachedRunningDockBundleIDs: [String] = []
    @State private var colorCacheRevision: UInt64 = 0
    @State private var fallbackExtractedColors: [String: IdentityColor?] = [:]
    @State private var fallbackResolvedNames: [String: String] = [:]
    @State private var lastScannedRunningAppsRevision: Int?
    @StateObject private var snapshotCache = SnapshotCache()
    @State private var overflowDisplayNames: [String: String] = [:]
    @State private var probedMissingOverflowBundleIDs: Set<String> = []
    @State private var missingOverflowIconBundleIDs: Set<String> = []
    @State private var overflowRefreshRevision = 0
    @State private var overflowIconCacheVersion: UInt64 = 0
    @State private var needsRefreshOnResume = false
    @State private var inFlightWarmupCount = 0
    @State private var suppressNextKeyRefreshUptime: TimeInterval?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState

    private var stageChrome: BindingWheelChromePolicy.StageChromeStyle {
        BindingWheelChromePolicy.stageChrome(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    private var cacheFingerprint: CacheFingerprint {
        CacheFingerprint(
            activeProfileID: prefs.activeProfileID,
            slotCount: prefs.slotCount,
            slotSource: prefs.slotSource,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            overflowPinnedBundleIDs: prefs.overflowPinnedBundleIDs,
            spatialMemoryMode: prefs.spatialMemoryMode,
            identityOverrides: prefs.activeProfile.identityOverrides,
            runningAppsRevision: runningAppsRevision,
            usageHistoryRevision: usageHistoryRevision,
            cachedRunningDockBundleIDs: cachedRunningDockBundleIDs,
            colorCacheRevision: colorCacheRevision
        )
    }

    private var overflowWarmupKey: OverflowWarmupKey {
        OverflowWarmupKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            refreshRevision: overflowRefreshRevision,
            overflowPinnedBundleIDs: SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
                prefs.overflowPinnedBundleIDs
            )
        )
    }

    var body: some View {
        let fingerprint = cacheFingerprint
        let snapshot = snapshotCache.current(for: fingerprint) {
            computeWheelSnapshot()
        }
        let warmupKey = AsyncWarmupKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            activeProfileID: prefs.activeProfileID,
            slotSource: prefs.slotSource,
            runningAppsRevision: runningAppsRevision,
            slotBundleIDs: snapshot.slots.compactMap { $0.app?.bundleID },
            identityOverrideKeys: Set(prefs.activeProfile.identityOverrides.keys)
        )
        let overflowKey = overflowWarmupKey
        ProfileBar(
            prefs: prefs,
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) {
            wheelStageCard(snapshot: snapshot)
                .padding(.horizontal, SettingsLayout.pageInset)

            profileSettingsCard(snapshot: snapshot)
                .padding(.horizontal, SettingsLayout.pageInset)

            if !prefs.overflowPinnedBundleIDs.isEmpty {
                hiddenPinsCard
                    .padding(.horizontal, SettingsLayout.pageInset)
            }

            Text("Each profile remembers its own slot count, tint, and ranking. Tab / ⇧Tab during summon switches profiles.")
                .font(HaloFont.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SettingsLayout.pageInset + 4)
        }
        .onAppear {
            snapshotCache.refreshIfStale(for: cacheFingerprint) {
                computeWheelSnapshot()
            }
        }
        .onDisappear {
            teardownTransientState()
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                teardownTransientState()
            } else if SettingsWindowVisibilityPolicy.shouldRefreshOnOpen(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                refreshAppsTabCaches()
            }
        }
        .compatOnChange(of: isWindowPaused) { paused in
            if paused {
                suppressNextKeyRefreshUptime = nil
                if isWindowOpen && inFlightWarmupCount > 0 {
                    needsRefreshOnResume = true
                }
            } else if isWindowOpen && needsRefreshOnResume {
                needsRefreshOnResume = false
                if controlActiveState != .key {
                    suppressNextKeyRefreshUptime = ProcessInfo.processInfo.systemUptime + 1.0
                }
                refreshAppsTabCaches()
            }
        }
        .task(id: warmupKey) {
            await warmupAppsTabAsync(for: warmupKey)
        }
        .task(id: overflowKey) {
            await loadOverflowPinMetadata(for: overflowKey)
        }
        .compatOnChange(of: cacheFingerprint) { newFingerprint in
            guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
                isWindowOpen: isWindowOpen,
                isMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            ) else {
                if isWindowOpen && isWindowPaused {
                    needsRefreshOnResume = true
                }
                return
            }
            snapshotCache.refreshIfStale(for: newFingerprint) {
                computeWheelSnapshot()
            }
        }
        .compatOnChange(of: prefs.slotSource) { newSource in
            if newSource != .runningDockApps {
                lastScannedRunningAppsRevision = nil
            }
        }
        .compatOnChange(of: prefs.profiles) { newProfiles in
            if let id = confirmingClearProfileID, !newProfiles.contains(where: { $0.id == id }) {
                confirmingClearProfileID = nil
            }
        }
        .compatOnChange(of: controlActiveState) { state in
            switch state {
            case .key:
                let deadline = suppressNextKeyRefreshUptime
                suppressNextKeyRefreshUptime = nil
                if let deadline, ProcessInfo.processInfo.systemUptime <= deadline {
                    return
                }
                if SettingsWindowVisibilityPolicy.shouldRunWarmup(
                    isWindowOpen: isWindowOpen,
                    isMiniaturized: isWindowMiniaturized,
                    isSystemSuspended: isSystemSuspended
                ) {
                    refreshAppsTabCaches()
                }
            case .inactive:
                suppressNextKeyRefreshUptime = nil
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            guard prefs.slotSource == .runningDockApps else { return }
            guard SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                isWindowOpen: isWindowOpen,
                isMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            ) else {
                if isWindowOpen && isWindowPaused {
                    needsRefreshOnResume = true
                }
                return
            }
            runningAppsRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.usageHistoryDidResetNotification)) { _ in
            guard prefs.slotSource == .usageAndPins else { return }
            guard SettingsWindowVisibilityPolicy.shouldProcessBackgroundRefresh(
                isWindowOpen: isWindowOpen,
                isMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            ) else {
                if isWindowOpen && isWindowPaused {
                    needsRefreshOnResume = true
                }
                return
            }
            usageHistoryRevision &+= 1
        }
        .alert(
            "Clear all pinned apps?",
            isPresented: Binding(
                get: { confirmingClearProfileID != nil },
                set: { if !$0 { confirmingClearProfileID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { confirmingClearProfileID = nil }
            Button("Clear", role: .destructive) {
                if let targetID = confirmingClearProfileID {
                    prefs.clearAllBindings(for: targetID)
                }
                confirmingClearProfileID = nil
            }
        } message: {
            Text("All slot pins and identity-colour overrides will be reset. This cannot be undone.")
        }
    }

    // MARK: - Wheel Stage Card

    /// Centered dark smoked preview stage so the translucent radial wheel
    /// pops crisply against both Light and Dark Settings appearances.
    private func wheelStageCard(snapshot: WheelSlotSnapshot) -> some View {
        let chrome = stageChrome
        return ZStack {
            HaloWheelStageSurface(
                tint: prefs.activeProfile.tint?.swiftUIColor,
                cornerRadius: SettingsRadius.secondaryCard
            )

            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(profileColor)
                            .frame(width: 8, height: 8)
                        Text(prefs.activeProfile.name)
                            .font(HaloFont.sectionTitle)
                            .foregroundStyle(Color.white.opacity(chrome.titleOpacity))
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(Color.white.opacity(chrome.separatorDotOpacity))
                        Text(bindingSummary(snapshot: snapshot))
                            .font(HaloFont.caption)
                            .foregroundStyle(Color.white.opacity(chrome.subtitleOpacity))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    if prefs.activeProfile.hasClearableBindings {
                        HStack(spacing: 8) {
                            if hasPinnedApps && prefs.slotSource == .usageAndPins {
                                pinRotationButtons
                                Rectangle()
                                    .fill(Color.white.opacity(chrome.dividerOpacity))
                                    .frame(width: 1, height: 11)
                                    .accessibilityHidden(true)
                            }
                            Button("Clear all") {
                                guard confirmingClearProfileID == nil,
                                      ProfileTransferUI.canPresentSettingsModal else { return }
                                confirmingClearProfileID = prefs.activeProfileID
                            }
                            .buttonStyle(.borderless)
                            .font(HaloFont.captionMedium)
                            .foregroundStyle(Color.white.opacity(chrome.actionInkOpacity))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                BindingWheelView(
                    prefs: prefs,
                    snapshot: snapshot,
                    isWindowOpen: isWindowOpen,
                    isWindowMiniaturized: isWindowMiniaturized,
                    isSystemSuspended: isSystemSuspended
                )
                    .padding(.vertical, 2)

                HStack(spacing: 16) {
                    Label("Pinned (locked)", systemImage: "pin.fill")
                        .font(HaloFont.micro)
                        .foregroundStyle(Color.white.opacity(chrome.legendOpacity))
                    if prefs.slotSource == .runningDockApps {
                        Label("Open in Dock (click to pin)", systemImage: "dock.rectangle")
                            .font(HaloFont.micro)
                            .foregroundStyle(Color.white.opacity(chrome.legendOpacity))
                    } else if !prefs.spatialMemoryMode {
                        Label("Auto-filled (click to pin)", systemImage: "sparkles")
                            .font(HaloFont.micro)
                            .foregroundStyle(Color.white.opacity(chrome.legendOpacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Unified Profile Settings Card

    /// Clean grouped card aligned directly beneath the wheel stage, matching
    /// native macOS 27 grouped form rows across the rest of Settings.
    private func profileSettingsCard(snapshot: WheelSlotSnapshot) -> some View {
        SettingsGroupedCard {
            SettingsCardRow("Slot count") {
                if prefs.slotSource == .runningDockApps {
                    dynamicSlotCountBadge(snapshot: snapshot)
                } else {
                    let options = SettingsSecondaryChromePolicy.slotCountOptions(including: prefs.slotCount)
                    Picker("Slot count", selection: Binding(
                        get: { max(4, min(12, prefs.slotCount)) },
                        set: { prefs.slotCount = $0 }
                    )) {
                        ForEach(options, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(prefs.spatialMemoryMode)
                }
            }

            SettingsRowDivider()

            SettingsCardRow("Fill source") {
                Picker("Fill source", selection: Binding(
                    get: { prefs.slotSource },
                    set: { prefs.slotSource = $0 }
                )) {
                    Text("Usage").tag(ProfileSlotSource.usageAndPins)
                    Text("Open apps").tag(ProfileSlotSource.runningDockApps)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            SettingsRowDivider()

            if prefs.slotSource == .usageAndPins {
                SettingsCardRow("Ranking") {
                    Picker("Ranking", selection: Binding(
                        get: { prefs.frequencyProfile },
                        set: { prefs.frequencyProfile = $0 }
                    )) {
                        Text("MFU").tag(FrequencyProfile.mfuOnly)
                        Text("Balanced").tag(FrequencyProfile.balanced)
                        Text("MRU").tag(FrequencyProfile.mruOnly)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(prefs.spatialMemoryMode)
                }

                SettingsRowDivider()

                SettingsCardRow(
                    "Spatial memory mode",
                    subtitle: "Keep every slot fixed to your pinned directions — never auto-fill or reshuffle unpinned slots by usage."
                ) {
                    Toggle("Spatial memory mode", isOn: $prefs.spatialMemoryMode)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsRowDivider()
            } else {
                Text("Unpinned slots mirror apps currently open in the Dock in a stable order so positions don't jump.")
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SettingsLayout.cardHorizontalPadding)
                    .padding(.vertical, 10)

                SettingsRowDivider()
            }

            SettingsCardRow("Tint") {
                tintSwatchRow
            }

            SettingsRowDivider()

            AutoSwitchRulesSection(
                prefs: prefs,
                isWindowOpen: isWindowOpen,
                isWindowMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            )
        }
    }

    /// Hidden-pin overflow, shown as its own grouped card when slot count is
    /// too low to surface every pin.
    private var hiddenPinsCard: some View {
        let _ = overflowIconCacheVersion
        let activeProfileID = prefs.activeProfileID
        return SettingsGroupedCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Hidden pins (slot count too low)")
                    .font(HaloFont.microSemibold)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                ForEach(prefs.overflowPinnedBundleIDs, id: \.self) { id in
                    let displayName = SettingsAppMetadataPolicy.displayNameOrFallback(
                        forBundleID: id,
                        cachedNames: overflowDisplayNames
                    )
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            if let icon = AppIconResolver.cachedIcon(for: id) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: "app.dashed")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18, height: 18)
                                    .accessibilityHidden(true)
                            }
                            Text(displayName)
                                .font(HaloFont.body)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(id)
                                .font(HaloFont.monoCaption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .accessibilityElement(children: .combine)

                        Button {
                            prefs.removeOverflowPinnedBundleID(id, for: activeProfileID)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(NSLocalizedString("Unpin", comment: "Overflow pin remove button tooltip"))
                        .accessibilityLabel(
                            Text(
                                verbatim: "\(NSLocalizedString("Unpin", comment: "Overflow pin remove button a11y")) \(displayName)"
                            )
                        )
                    }
                }
            }
            .padding(SettingsLayout.cardHorizontalPadding)
        }
    }

    private var hasPinnedApps: Bool {
        prefs.pinnedBundleIDs.contains { $0 != nil }
    }

    private var pinRotationButtons: some View {
        let chrome = stageChrome
        return HStack(spacing: 2) {
            Button {
                prefs.rotateActiveProfilePins(by: -1)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.white.opacity(chrome.actionInkOpacity))
            .help("Rotate pins counter-clockwise")
            .accessibilityLabel(Text("Rotate pins counter-clockwise"))

            Button {
                prefs.rotateActiveProfilePins(by: 1)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.white.opacity(chrome.actionInkOpacity))
            .help("Rotate pins clockwise")
            .accessibilityLabel(Text("Rotate pins clockwise"))
        }
    }

    private var profileColor: Color {
        prefs.activeProfile.tint?.swiftUIColor ?? Color.accentColor
    }

    // MARK: - Tint picker

    private var tintSwatchRow: some View {
        HStack(spacing: 6) {
            ForEach(Array(Self.tintSwatches.enumerated()), id: \.offset) { _, swatch in
                swatchButton(swatch.color, name: swatch.name)
            }
            Button {
                prefs.setTint(nil, for: prefs.activeProfileID)
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1)
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 18, height: 18)
                .overlay(selectionRing(isSelected: prefs.activeProfile.tint == nil))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("No tint")
            .accessibilityLabel(Text("No tint"))
            .accessibilityAddTraits(prefs.activeProfile.tint == nil ? .isSelected : [])
        }
    }

    private func swatchButton(_ color: IdentityColor, name: LocalizedStringKey) -> some View {
        let selected = matchesActiveTint(color)
        return Button {
            prefs.setTint(color, for: prefs.activeProfileID)
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 18, height: 18)
                .overlay(selectionRing(isSelected: selected))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectionRing(isSelected: Bool) -> some View {
        Circle()
            .strokeBorder(
                isSelected ? Color.accentColor : Color.clear,
                lineWidth: 2
            )
            .padding(-3)
    }

    private func matchesActiveTint(_ color: IdentityColor) -> Bool {
        guard let active = prefs.activeProfile.tint else { return false }
        return abs(active.lightness - color.lightness) < 0.01
            && abs(active.chroma - color.chroma) < 0.01
            && IdentityColor.hueDistance(active.hue, color.hue) < 1.0
    }

    private static let tintSwatches: [(name: LocalizedStringKey, color: IdentityColor)] = [
        ("Red tint", IdentityColor(lightness: 0.65, chroma: 0.18, hue: 25)),
        ("Orange tint", IdentityColor(lightness: 0.72, chroma: 0.17, hue: 55)),
        ("Amber tint", IdentityColor(lightness: 0.78, chroma: 0.16, hue: 90)),
        ("Green tint", IdentityColor(lightness: 0.72, chroma: 0.17, hue: 140)),
        ("Teal tint", IdentityColor(lightness: 0.68, chroma: 0.14, hue: 190)),
        ("Blue tint", IdentityColor(lightness: 0.62, chroma: 0.18, hue: 230)),
        ("Violet tint", IdentityColor(lightness: 0.60, chroma: 0.20, hue: 285)),
        ("Magenta tint", IdentityColor(lightness: 0.65, chroma: 0.18, hue: 325)),
    ]

    private func teardownTransientState() {
        confirmingClearProfileID = nil
        needsRefreshOnResume = false
        inFlightWarmupCount = 0
        suppressNextKeyRefreshUptime = nil
        snapshotCache.invalidate()
        lastScannedRunningAppsRevision = nil
        probedMissingOverflowBundleIDs = []
        missingOverflowIconBundleIDs = []
    }

    private func refreshAppsTabCaches() {
        needsRefreshOnResume = false
        runningAppsRevision &+= 1
        let hadMissingOverflowMetadata = !probedMissingOverflowBundleIDs.isEmpty || !missingOverflowIconBundleIDs.isEmpty
        probedMissingOverflowBundleIDs = []
        missingOverflowIconBundleIDs = []
        if hadMissingOverflowMetadata {
            overflowRefreshRevision &+= 1
        }
        snapshotCache.refresh(for: cacheFingerprint) {
            computeWheelSnapshot()
        }
    }

    private func warmupAppsTabAsync(for key: AsyncWarmupKey) async {
        guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: key.isWindowOpen,
            isMiniaturized: key.isWindowMiniaturized,
            isSystemSuspended: key.isSystemSuspended
        ) else { return }
        inFlightWarmupCount += 1
        defer { inFlightWarmupCount = max(0, inFlightWarmupCount - 1) }
        let shouldScanRunningDock = key.slotSource == .runningDockApps
            && lastScannedRunningAppsRevision != key.runningAppsRevision

        var candidateBundleIDs = key.slotBundleIDs
        var scannedDockIDs: [String]?
        if shouldScanRunningDock {
            let scanWorker = Task.detached(priority: .userInitiated) {
                AppDelegate.orderedRunningDockBundleIDs()
            }
            let scanned = await withTaskCancellationHandler {
                await scanWorker.value
            } onCancel: {
                scanWorker.cancel()
            }
            guard !Task.isCancelled else { return }
            scannedDockIDs = scanned
            candidateBundleIDs.append(contentsOf: scanned)
        }

        let delegate = NSApp.delegate as? AppDelegate
        var seenColors = Set<String>()
        var missingColorIDs: [String] = []
        var seenNames = Set<String>()
        var missingNameIDs: [String] = []
        for rawBundleID in candidateBundleIDs {
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else { continue }
            if seenColors.insert(bundleID).inserted,
               !key.identityOverrideKeys.contains(bundleID) {
                if let delegate {
                    if !delegate.hasCachedIdentityColor(for: bundleID) {
                        missingColorIDs.append(bundleID)
                    }
                } else if fallbackExtractedColors[bundleID] == nil {
                    missingColorIDs.append(bundleID)
                }
            }
            if seenNames.insert(bundleID).inserted {
                if let delegate {
                    if !delegate.hasCachedName(for: bundleID) {
                        missingNameIDs.append(bundleID)
                    }
                } else if WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    fallbackResolvedNames[bundleID],
                    for: bundleID
                ) == nil {
                    missingNameIDs.append(bundleID)
                }
            }
        }

        var extracted: [String: IdentityColor?] = [:]
        var resolvedNames: [String: String] = [:]
        if !missingColorIDs.isEmpty || !missingNameIDs.isEmpty {
            let targetColorIDs = missingColorIDs
            let targetNameIDs = missingNameIDs
            let warmupWorker = Task.detached(priority: .userInitiated) { () -> (colors: [String: IdentityColor?], names: [String: String]) in
                var colors: [String: IdentityColor?] = [:]
                if !targetColorIDs.isEmpty {
                    let extractor = DominantColorExtractor()
                    colors.reserveCapacity(targetColorIDs.count)
                    for bundleID in targetColorIDs {
                        if Task.isCancelled { return (colors, [:]) }
                        guard let cg = AppIconResolver.cachedCGIcon(for: bundleID)
                            ?? AppIconResolver.cgIcon(for: bundleID)
                        else { continue }
                        colors.updateValue(extractor.extract(from: cg), forKey: bundleID)
                    }
                }
                var names: [String: String] = [:]
                if !targetNameIDs.isEmpty {
                    names.reserveCapacity(targetNameIDs.count)
                    for bundleID in targetNameIDs {
                        if Task.isCancelled { return (colors, names) }
                        guard let url = AppIconResolver.applicationURL(for: bundleID) else { continue }
                        let localizedName = AppIconResolver.localizedAppName(for: url)
                        if let validName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                            localizedName,
                            for: bundleID
                        ) {
                            names[bundleID] = validName
                        }
                    }
                }
                return (colors, names)
            }
            let result = await withTaskCancellationHandler {
                await warmupWorker.value
            } onCancel: {
                warmupWorker.cancel()
            }
            guard !Task.isCancelled else { return }
            extracted = result.colors
            resolvedNames = result.names
        }

        if let scannedDockIDs {
            lastScannedRunningAppsRevision = key.runningAppsRevision
            if scannedDockIDs != cachedRunningDockBundleIDs {
                cachedRunningDockBundleIDs = scannedDockIDs
            }
        }

        var shouldBumpCacheRevision = false
        if !extracted.isEmpty {
            if let delegate = NSApp.delegate as? AppDelegate {
                let hasNewColor = extracted.contains { bundleID, color in
                    color != nil && !delegate.hasCachedIdentityColor(for: bundleID)
                }
                delegate.seedIdentityColorCache(extracted)
                if hasNewColor {
                    shouldBumpCacheRevision = true
                }
            } else {
                for (bundleID, color) in extracted {
                    if color != nil && fallbackExtractedColors[bundleID] == nil {
                        shouldBumpCacheRevision = true
                    }
                    fallbackExtractedColors.updateValue(color, forKey: bundleID)
                }
            }
        }
        if !resolvedNames.isEmpty {
            if let delegate = NSApp.delegate as? AppDelegate {
                let hasNewName = WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                    in: resolvedNames,
                    hasCachedName: { delegate.hasCachedName(for: $0) }
                )
                delegate.seedNameCache(resolvedNames)
                if hasNewName {
                    shouldBumpCacheRevision = true
                }
            } else if WheelSlotNameWarmupPolicy.mergeNormalizedNames(
                resolvedNames,
                into: &fallbackResolvedNames
            ) {
                shouldBumpCacheRevision = true
            }
        }
        if !shouldBumpCacheRevision,
           !missingNameIDs.isEmpty,
           let delegate = NSApp.delegate as? AppDelegate,
           missingNameIDs.contains(where: { delegate.hasCachedName(for: $0) }) {
            shouldBumpCacheRevision = true
        }
        if shouldBumpCacheRevision {
            colorCacheRevision &+= 1
        }
    }

    private func loadOverflowPinMetadata(for key: OverflowWarmupKey) async {
        guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: key.isWindowOpen,
            isMiniaturized: key.isWindowMiniaturized,
            isSystemSuspended: key.isSystemSuspended
        ) else { return }
        inFlightWarmupCount += 1
        defer { inFlightWarmupCount = max(0, inFlightWarmupCount - 1) }

        let uniqueIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
            key.overflowPinnedBundleIDs
        )
        let activeSet = Set(uniqueIDs)
        guard !uniqueIDs.isEmpty else {
            if !overflowDisplayNames.isEmpty {
                overflowDisplayNames = [:]
            }
            if !probedMissingOverflowBundleIDs.isEmpty {
                probedMissingOverflowBundleIDs = []
            }
            if !missingOverflowIconBundleIDs.isEmpty {
                missingOverflowIconBundleIDs = []
            }
            return
        }

        let pendingNameIDs = Set(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: uniqueIDs,
                cachedNames: overflowDisplayNames,
                probedMissingIDs: probedMissingOverflowBundleIDs
            )
        )
        let existingMissingIcons = missingOverflowIconBundleIDs
        let pending = uniqueIDs.compactMap { id -> (id: String, needsName: Bool, needsIcon: Bool)? in
            let needsName = pendingNameIDs.contains(id)
            let needsIcon = AppIconResolver.cachedIcon(for: id) == nil && !existingMissingIcons.contains(id)
            guard needsName || needsIcon else { return nil }
            return (id, needsName, needsIcon)
        }

        guard !pending.isEmpty else {
            var prunedNames = overflowDisplayNames
            var prunedProbedMissing = probedMissingOverflowBundleIDs
            SettingsAppMetadataPolicy.applyResolvedNames(
                [:],
                probedIDs: [],
                activeSet: activeSet,
                into: &prunedNames,
                probedMissingIDs: &prunedProbedMissing
            )
            if prunedNames != overflowDisplayNames {
                overflowDisplayNames = prunedNames
            }
            if prunedProbedMissing != probedMissingOverflowBundleIDs {
                probedMissingOverflowBundleIDs = prunedProbedMissing
            }
            let prunedMissing = missingOverflowIconBundleIDs.intersection(activeSet)
            if prunedMissing != missingOverflowIconBundleIDs {
                missingOverflowIconBundleIDs = prunedMissing
            }
            return
        }

        let worker = Task.detached(priority: .userInitiated) { () -> (names: [String: String], probedNameIDs: Set<String>, missingIDs: Set<String>, foundIDs: Set<String>, prefetchedIcon: Bool) in
            var resolvedNames: [String: String] = [:]
            var probedNameIDs: Set<String> = []
            var missingIDs: Set<String> = []
            var foundIDs: Set<String> = []
            var prefetchedIcon = false
            for item in pending {
                if Task.isCancelled { return ([:], [], [], [], false) }
                if let url = AppIconResolver.applicationURL(for: item.id) {
                    foundIDs.insert(item.id)
                    if item.needsName {
                        if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                            candidate: AppIconResolver.localizedAppName(for: url),
                            forBundleID: item.id
                        ) {
                            resolvedNames[item.id] = validName
                        }
                        probedNameIDs.insert(item.id)
                    }
                    if item.needsIcon {
                        AppIconResolver.prefetchIcon(bundleID: item.id, url: url)
                        prefetchedIcon = true
                    }
                } else {
                    missingIDs.insert(item.id)
                    if item.needsName {
                        probedNameIDs.insert(item.id)
                    }
                }
            }
            return (resolvedNames, probedNameIDs, missingIDs, foundIDs, prefetchedIcon)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard SettingsWindowVisibilityPolicy.shouldCommitOverflowMetadataWarmup(
            isTaskCancelled: Task.isCancelled,
            isMatchingKey: key == overflowWarmupKey,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) else { return }

        var updatedNames = overflowDisplayNames
        var updatedProbedMissing = probedMissingOverflowBundleIDs
        SettingsAppMetadataPolicy.applyResolvedNames(
            result.names,
            probedIDs: result.probedNameIDs,
            activeSet: activeSet,
            into: &updatedNames,
            probedMissingIDs: &updatedProbedMissing
        )
        if updatedNames != overflowDisplayNames {
            overflowDisplayNames = updatedNames
        }
        if updatedProbedMissing != probedMissingOverflowBundleIDs {
            probedMissingOverflowBundleIDs = updatedProbedMissing
        }
        var updatedMissing = missingOverflowIconBundleIDs.intersection(activeSet)
        updatedMissing.subtract(result.foundIDs)
        updatedMissing.formUnion(result.missingIDs)
        if updatedMissing != missingOverflowIconBundleIDs {
            missingOverflowIconBundleIDs = updatedMissing
        }
        if result.prefetchedIcon {
            overflowIconCacheVersion &+= 1
        }
    }

    private func computeWheelSnapshot() -> WheelSlotSnapshot {
        if let delegate = NSApp.delegate as? AppDelegate {
            return delegate.wheelSnapshot(
                runningDockBundleIDs: prefs.slotSource == .runningDockApps ? cachedRunningDockBundleIDs : nil,
                cachedColorsOnly: true
            )
        }
        let records = UsageStore().allRecords()
        let runningBundleIDs = prefs.slotSource == .runningDockApps
            ? cachedRunningDockBundleIDs
            : []
        let cachedColors = fallbackExtractedColors
        let cachedNames = fallbackResolvedNames
        return WheelSlotResolver.resolve(
            slotCount: prefs.slotCount,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            usageRecords: records,
            identityOverride: { prefs.identityOverride(for: $0) },
            appRef: { bundleID in
                let name = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    cachedNames[bundleID],
                    for: bundleID
                ) ?? bundleID
                return AppRef(bundleID: bundleID, name: name)
            },
            extractColor: { bundleID in
                cachedColors[bundleID] ?? nil
            },
            slotSource: prefs.slotSource,
            runningBundleIDs: runningBundleIDs,
            spatialMemoryMode: prefs.activeProfile.isSpatialMemoryActive
        )
    }

    private func dynamicSlotCountBadge(snapshot: WheelSlotSnapshot) -> some View {
        let appCount = snapshot.appCount
        let ringCount = RadialGeometry.ringCounts(for: snapshot.displaySlotCount).count
        let label: String
        if ringCount > 1 {
            label = String(
                format: NSLocalizedString("Auto · %d apps (%d rings)", comment: "Dynamic multi-ring slot count badge"),
                appCount,
                ringCount
            )
        } else if appCount == 1 {
            label = String(
                format: NSLocalizedString("Auto · %d app", comment: "Dynamic single-app slot count badge"),
                appCount
            )
        } else {
            label = String(
                format: NSLocalizedString("Auto · %d apps", comment: "Dynamic single-ring slot count badge"),
                appCount
            )
        }
        let chrome = stageChrome
        return HStack(spacing: 6) {
            Image(systemName: ringCount > 1 ? "circle.hexagongrid" : "circle.dashed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(profileColor)
            Text(label)
                .font(HaloFont.captionMedium)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background {
            let shape = Capsule(style: .continuous)
            ZStack {
                if chrome.dynamicBadgeUsesOpaqueBase {
                    shape.fill(Color(white: chrome.dynamicBadgeBaseWhite).opacity(chrome.dynamicBadgeBaseOpacity))
                } else {
                    shape.fill(SettingsLayout.controlFill)
                }
            }
            .overlay(
                shape.strokeBorder(
                    profileColor.opacity(chrome.dynamicBadgeBorderOpacity),
                    lineWidth: chrome.dynamicBadgeBorderWidth
                )
            )
        }
    }

    private func bindingSummary(snapshot: WheelSlotSnapshot) -> String {
        let slots = prefs.slotCount
        let pinned = snapshot.slots.filter(\.isPinned).count
        let autoCount = snapshot.slots.filter { !$0.isPinned && $0.app != nil }.count
        if prefs.slotSource == .runningDockApps {
            let ringCount = RadialGeometry.ringCounts(for: snapshot.displaySlotCount).count
            if pinned > 0 {
                if ringCount > 1 {
                    return String(
                        format: NSLocalizedString("%d pinned · %d open · %d rings", comment: "Apps tab binding summary with pins and multi-ring open Dock apps"),
                        pinned,
                        autoCount,
                        ringCount
                    )
                }
                return String(
                    format: NSLocalizedString("%d pinned · %d open · dynamic", comment: "Apps tab binding summary with pins and dynamic open Dock apps"),
                    pinned,
                    autoCount
                )
            }
            if ringCount > 1 {
                return String(
                    format: NSLocalizedString("%d open apps · %d rings", comment: "Apps tab binding summary with multi-ring open Dock apps"),
                    autoCount,
                    ringCount
                )
            }
            return String(
                format: NSLocalizedString("%d open apps · dynamic", comment: "Apps tab binding summary with dynamic open Dock apps"),
                autoCount
            )
        }
        if autoCount > 0 {
            return String(
                format: NSLocalizedString("%d pinned · %d auto · %d slots", comment: "Apps tab binding summary with auto-fill count"),
                pinned,
                autoCount,
                slots
            )
        }
        return String(
            format: NSLocalizedString("%d pinned · %d slots", comment: "Apps tab binding summary"),
            pinned,
            slots
        )
    }
}

// MARK: - App picker sheet

struct AppPickerSheet: View {
    let onPick: (String?) -> Void
    @ObservedObject private var toastCenter = SettingsToastCenter.shared

    init(onPick: @escaping (String?) -> Void) {
        self.onPick = onPick
    }

    var body: some View {
        AppListPicker(
            isHostPaused: !toastCenter.isHostVisible
                || toastCenter.isHostMiniaturized
                || toastCenter.isHostSystemSuspended,
            onPick: onPick
        )
        .frame(width: 560, height: 560)
    }
}

private struct UncheckedEventMonitorBox: @unchecked Sendable {
    let monitor: Any
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
