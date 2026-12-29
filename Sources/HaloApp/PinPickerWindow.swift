import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Observable host-pause state for `PinPickerWindowController`, bridged into
/// `PinPickerView` → `AppListPicker` so background catalog scans, icon
/// prefetches, and skeleton pulse animations pause during sleep/lock or
/// miniaturization and resume cleanly on foreground recovery.
@MainActor
final class PinPickerWindowLifecycle: ObservableObject {
    @Published private(set) var isSystemSuspended = false
    @Published private(set) var isMiniaturized = false

    var isHostPaused: Bool {
        isSystemSuspended || isMiniaturized
    }

    func setSystemSuspended(_ suspended: Bool) {
        guard isSystemSuspended != suspended else { return }
        isSystemSuspended = suspended
    }

    func setMiniaturized(_ miniaturized: Bool) {
        guard isMiniaturized != miniaturized else { return }
        isMiniaturized = miniaturized
    }

    func reset() {
        if isSystemSuspended {
            isSystemSuspended = false
        }
        if isMiniaturized {
            isMiniaturized = false
        }
    }
}

/// Tiny modal-ish picker that appears when the user commits onto an empty slot.
/// Hosted in its own NSWindow so it doesn't depend on the Settings tab being open.
@MainActor
final class PinPickerWindowController: NSObject, NSWindowDelegate {
    private static let preferredContentSize = CGSize(width: 560, height: 640)
    private static let minContentSize = CGSize(width: 420, height: 420)

    private let lifecycle = PinPickerWindowLifecycle()
    private var systemSuspendState = SystemSuspendState()
    nonisolated(unsafe) private var window: NSWindow?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceSystemObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var distributedSystemObservers: [NSObjectProtocol] = []
    private var activeSession: (profileID: UUID, slot: Int)?
    private var completion: ((String?) -> Void)?
    private var sessionToken: UInt64 = 0

    private static func formattedTitle(slot: Int, profileName: String?) -> String {
        let baseTitle = String.localizedStringWithFormat(
            NSLocalizedString("Pin to slot %d", comment: "Pin picker window title"),
            slot + 1
        )
        if let profileName = profileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !profileName.isEmpty {
            return "\(baseTitle) · \(profileName)"
        }
        return baseTitle
    }

    private struct TeardownHandles: @unchecked Sendable {
        let window: NSWindow?
        let screenObserver: NSObjectProtocol?
        let workspaceSystemObservers: [NSObjectProtocol]
        let distributedSystemObservers: [NSObjectProtocol]
    }

    deinit {
        let handles = TeardownHandles(
            window: window,
            screenObserver: screenObserver,
            workspaceSystemObservers: workspaceSystemObservers,
            distributedSystemObservers: distributedSystemObservers
        )
        guard handles.window != nil
            || handles.screenObserver != nil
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
            guard let window = handles.window else { return }
            window.delegate = nil
            window.orderOut(nil)
            window.close()
            if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: window) {
                if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                    NSColorPanel.shared.orderOut(nil)
                }
                NSApp?.setActivationPolicy(.accessory)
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

    func show(
        forSlot slot: Int,
        profileID: UUID,
        profileName: String? = nil,
        completion: @escaping (String?) -> Void
    ) {
        sessionToken &+= 1
        let token = sessionToken
        activeSession = nil
        if let priorWindow = window {
            removeScreenObserver()
            removeSystemLifecycleObservers()
            _ = systemSuspendState.clearAll()
            lifecycle.reset()
            priorWindow.delegate = nil
            window = nil
            let priorCompletion = self.completion
            self.completion = nil
            priorWindow.close()
            priorCompletion?(nil)
            guard token == sessionToken else {
                completion(nil)
                return
            }
        } else if let priorCompletion = self.completion {
            self.completion = nil
            priorCompletion(nil)
            guard token == sessionToken else {
                completion(nil)
                return
            }
        }

        _ = systemSuspendState.clearAll()
        lifecycle.reset()
        self.completion = completion
        self.activeSession = (profileID: profileID, slot: slot)
        let host = NSHostingController(rootView: PinPickerView(lifecycle: lifecycle) { [weak self] picked in
            self?.finish(with: picked, token: token)
        })
        host.sizingOptions = []
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable]
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.preferredContentSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        w.title = Self.formattedTitle(slot: slot, profileName: profileName)
        w.contentViewController = host
        w.setContentSize(Self.preferredContentSize)
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.delegate = self

        // Centre and fit on the screen the cursor is currently on — multi-display
        // and compact-screen users expect the picker to land cleanly on their
        // active display without clipping into the menu bar or Dock.
        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        if let visible = screen?.visibleFrame {
            let chrome = SecondaryWindowPlacement.chromeSize(for: styleMask)
            let fitted = SecondaryWindowPlacement.fittedFrame(
                preferredContentSize: Self.preferredContentSize,
                minContentSize: Self.minContentSize,
                chromeSize: chrome,
                in: visible,
                margin: 16
            )
            w.contentMinSize = SecondaryWindowPlacement.clampedContentMinSize(
                defaultMinContentSize: Self.minContentSize,
                clampedFrameSize: fitted.size,
                chromeSize: chrome
            )
            w.setFrame(fitted, display: false)
        } else {
            w.contentMinSize = Self.minContentSize
        }

        self.window = w
        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        installScreenObserver()
        installSystemLifecycleObservers()
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Reconcile an open picker against live `prefs.profiles` mutations:
    /// dismiss if its target profile was deleted, switched to
    /// `.runningDockApps`, or shrunk past `session.slot`; otherwise keep the
    /// window title aligned with profile renames and single/multi-profile count.
    func reconcile(profiles: [BindingProfile]) {
        guard let session = activeSession, let window else { return }
        switch PinPickerSessionPolicy.reconcile(
            profileID: session.profileID,
            slot: session.slot,
            profiles: profiles
        ) {
        case .dismiss:
            dismiss()
        case .keep(let profileName):
            let updatedTitle = Self.formattedTitle(slot: session.slot, profileName: profileName)
            if window.title != updatedTitle {
                window.title = updatedTitle
            }
        }
    }

    /// Cleanly close any open Pin picker window and cancel its pending
    /// completion at most once.
    func dismiss() {
        guard window != nil || completion != nil || activeSession != nil else { return }
        sessionToken &+= 1
        let pendingCompletion = completion
        completion = nil
        activeSession = nil
        close()
        pendingCompletion?(nil)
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
        guard window != nil else { return }
        guard systemSuspendState.suspend(reason) else { return }
        lifecycle.setSystemSuspended(systemSuspendState.isSuspended)
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard window != nil else { return }
        guard systemSuspendState.resume(reason) else { return }
        lifecycle.setSystemSuspended(systemSuspendState.isSuspended)
    }

    private func clearSystemSuspendIfNeeded() {
        let didResume = systemSuspendState.clearAll()
        if didResume || lifecycle.isSystemSuspended {
            lifecycle.setSystemSuspended(false)
        }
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
            defaultMinContentSize: Self.minContentSize
        )
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        lifecycle.setMiniaturized(true)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        lifecycle.setMiniaturized(false)
        clearSystemSuspendIfNeeded()
        clampToScreenIfNeeded()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        clearSystemSuspendIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow === window else { return }
        removeScreenObserver()
        removeSystemLifecycleObservers()
        _ = systemSuspendState.clearAll()
        lifecycle.reset()
        closingWindow.delegate = nil
        window = nil
        activeSession = nil
        let pendingCompletion = completion
        completion = nil
        restoreActivationPolicyIfNeeded(excluding: closingWindow)
        pendingCompletion?(nil)
    }

    private func finish(with picked: String?, token: UInt64) {
        guard token == sessionToken else { return }
        let pendingCompletion = completion
        completion = nil
        activeSession = nil
        close()
        pendingCompletion?(picked)
    }

    private func close() {
        removeScreenObserver()
        removeSystemLifecycleObservers()
        _ = systemSuspendState.clearAll()
        lifecycle.reset()
        let closingWindow = window
        closingWindow?.delegate = nil
        window = nil
        activeSession = nil
        completion = nil
        closingWindow?.close()
        if let closingWindow {
            restoreActivationPolicyIfNeeded(excluding: closingWindow)
        }
    }

    private func restoreActivationPolicyIfNeeded(excluding closingWindow: NSWindow) {
        if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: closingWindow) {
            if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                NSColorPanel.shared.orderOut(nil)
            }
            NSApp?.setActivationPolicy(.accessory)
        }
    }
}

/// Live empty-slot picker body. Thin host around the shared `AppListPicker`;
/// the window chrome + "Pin to slot N" title come from
/// `PinPickerWindowController`.
private struct PinPickerView: View {
    @ObservedObject var lifecycle: PinPickerWindowLifecycle
    let onPick: (String?) -> Void

    var body: some View {
        AppListPicker(
            isHostPaused: lifecycle.isHostPaused,
            onPick: onPick
        )
        .frame(
            minWidth: 360,
            idealWidth: 560,
            maxWidth: .infinity,
            minHeight: 320,
            idealHeight: 640,
            maxHeight: .infinity
        )
    }
}
