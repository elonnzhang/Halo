import AppKit
import QuartzCore
import SwiftUI
import HaloCore
import HaloUI

/// First-launch onboarding shown as a **full-screen overlay**: an aurora
/// scrim tinted by the user's own wheel with a multi-step glass card on
/// top (`OnboardingStep`, views in `OnboardingView.swift`).
///
/// Behaviour:
/// - Auto-shows once after install (`halo.welcome.shown` UserDefaults flag).
/// - Settings → General → "Replay welcome guide" calls `showAgain()`.
/// - Esc or "Skip intro" closes it from any step. Clicking the scrim does
///   not, so a stray click can't throw away a multi-step flow.
/// - The global hotkey and double-tap monitor are paused while it is up;
///   `OnboardingModel` runs its own detector so the summon step reacts.
@MainActor
final class WelcomeWindowController {
    static let defaultsKey = "halo.welcome.shown"

    nonisolated(unsafe) private var window: NSPanel?
    nonisolated(unsafe) private var model: OnboardingModel?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    private var dismissGeneration: UInt = 0
    private var pendingDismissGeneration: UInt?
    nonisolated(unsafe) private var dismissDeadlineTask: Task<Void, Never>?

    private var isDismissing: Bool { pendingDismissGeneration != nil }
    var isPresented: Bool { window != nil }

    private struct TeardownHandles: @unchecked Sendable {
        let window: NSPanel?
        let model: OnboardingModel?
        let screenObserver: NSObjectProtocol?
    }

    deinit {
        dismissDeadlineTask?.cancel()
        let handles = TeardownHandles(
            window: window,
            model: model,
            screenObserver: screenObserver
        )
        guard handles.window != nil || handles.model != nil || handles.screenObserver != nil else { return }
        let cleanup: @MainActor () -> Void = {
            if let observer = handles.screenObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            handles.model?.stop()
            if let window = handles.window {
                window.orderOut(nil)
                if let app = NSApp,
                   !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: window, in: app.windows) {
                    if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                        NSColorPanel.shared.orderOut(nil)
                    }
                    app.setActivationPolicy(.accessory)
                }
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

    static var hasBeenShown: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    static func markShown() {
        UserDefaults.standard.set(true, forKey: defaultsKey)
    }

    func showIfNeeded() {
        guard !Self.hasBeenShown else { return }
        present()
        Self.markShown()
    }

    func showAgain() {
        present(restartIfOpen: true)
    }

    private func present(restartIfOpen: Bool = false) {
        cancelDismissDeadline()
        dismissGeneration &+= 1
        let wasDismissing = pendingDismissGeneration != nil
        pendingDismissGeneration = nil

        // Mount on the display the cursor is currently on.
        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        let targetFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if wasDismissing || (restartIfOpen && window != nil) {
            // Replayed mid-fade or explicitly restarted while open: cancel any
            // active AccessibilityGuide, tear down the old panel and model
            // synchronously, and fall through to build a fresh Step 1 session.
            (NSApp?.delegate as? AppDelegate)?.cancelAccessibilityRequest()
            removeScreenObserver()
            model?.onRestoreLevel = nil
            model?.stop()
            if let existing = window {
                existing.orderOut(nil)
                existing.alphaValue = 1
                existing.ignoresMouseEvents = false
            }
            window = nil
            model = nil
        }

        if let existing = window {
            existing.ignoresMouseEvents = false
            installScreenObserver()
            NSApp.setActivationPolicy(.regular)
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            if existing.frame != targetFrame {
                existing.setFrame(targetFrame, display: true)
            }
            // The permission step may have dropped it to `.normal` for
            // System Settings; a replay must come back on top and dismiss any
            // active PermissionFlow panel so it isn't trapped behind `.modalPanel`.
            if existing.level != .modalPanel {
                (NSApp?.delegate as? AppDelegate)?.cancelAccessibilityRequest()
            }
            existing.level = .modalPanel
            existing.makeKeyAndOrderFront(nil)
            activateApp()
            return
        }

        let frame = targetFrame

        let panel = WelcomeOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.isRestorable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Inherit appearance from NSApp.appearance so the welcome card
        // flips with the user's theme. Pre-fix this was pinned to .darkAqua.

        let model = OnboardingModel(prefs: AppPreferences.shared)
        model.hostWindow = panel
        // Practice opens before the overlay dismisses (OnboardingModel.
        // openPractice) so `.regular` activation never bounces mid-handoff.
        model.onFinish = { [weak self] in self?.dismiss() }
        model.onLowerForExternalFlow = { [weak panel] in
            // System Settings and the PermissionFlow drag panel must sit
            // above the overlay while the user grants Accessibility.
            panel?.level = .normal
            panel?.orderBack(nil)
        }
        model.onRestoreLevel = { [weak self, weak panel] in
            // Skip raising the panel or stealing focus when Esc / Skip / Finish
            // already initiated dismissal from the permission step so the fading
            // fullscreen overlay never flashes back over System Settings.
            guard let self,
                  let panel,
                  OnboardingFlow.shouldRestoreOverlayLevel(isDismissing: self.isDismissing),
                  panel.level != .modalPanel
            else { return }
            panel.level = .modalPanel
            panel.makeKeyAndOrderFront(nil)
            self.activateApp()
        }

        let host = NSHostingView(rootView: OnboardingRootView(model: model))
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        NSApp.setActivationPolicy(.regular)
        panel.makeKeyAndOrderFront(nil)
        activateApp()
        self.window = panel
        self.model = model
        installScreenObserver()
        model.start()
    }

    func dismiss(animated: Bool = true, restoreAccessoryPolicy: Bool = true) {
        guard let closing = window else { return }
        if !animated {
            dismissGeneration &+= 1
            let generation = dismissGeneration
            pendingDismissGeneration = generation
            cancelDismissDeadline()
            model?.onRestoreLevel = nil
            model?.stop()
            finishDismiss(generation: generation, restoreAccessoryPolicy: restoreAccessoryPolicy)
            return
        }
        guard !isDismissing else { return }
        dismissGeneration &+= 1
        let generation = dismissGeneration
        pendingDismissGeneration = generation
        // Pass clicks straight through while the full-screen `.modalPanel`
        // fades out so a dropped fade or mid-fade click never blocks the desktop.
        closing.ignoresMouseEvents = true
        // Give hotkeys back right away; the fade is cosmetic. The model
        // itself is released in `finishDismiss(generation:)` so a mid-fade replay
        // can restart it.
        model?.stop()
        let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 0.14
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            closing.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.finishDismiss(generation: generation, restoreAccessoryPolicy: restoreAccessoryPolicy)
            }
        })
        cancelDismissDeadline()
        dismissDeadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.06) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishDismiss(generation: generation, restoreAccessoryPolicy: restoreAccessoryPolicy)
        }
    }

    private func finishDismiss(generation: UInt, restoreAccessoryPolicy: Bool = true) {
        guard pendingDismissGeneration == generation, dismissGeneration == generation else { return }
        cancelDismissDeadline()
        removeScreenObserver()
        let closing = window
        closing?.orderOut(nil)
        closing?.alphaValue = 1
        closing?.ignoresMouseEvents = false
        window = nil
        model = nil
        pendingDismissGeneration = nil
        if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: closing) {
            if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
                NSColorPanel.shared.orderOut(nil)
            }
            if restoreAccessoryPolicy {
                NSApp.setActivationPolicy(.accessory)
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
                self?.refitWindowToCurrentScreen()
            }
        }
    }

    private func removeScreenObserver() {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
    }

    private func refitWindowToCurrentScreen() {
        guard let panel = window, !isDismissing else { return }
        let fallbackScreen = NSScreen.main ?? NSScreen.screens.first
        let currentScreen: NSScreen?
        if let owning = panel.screen, NSScreen.screens.contains(where: { $0 === owning }) {
            currentScreen = owning
        } else {
            let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            currentScreen = SecondaryWindowPlacement.screen(containing: center, fallback: fallbackScreen)
                ?? fallbackScreen
        }
        guard let targetFrame = currentScreen?.frame else { return }
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func cancelDismissDeadline() {
        dismissDeadlineTask?.cancel()
        dismissDeadlineTask = nil
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// A plain borderless NSPanel sometimes refuses to become key on older
/// macOS; force the override so our local `keyDown` monitor fires.
private final class WelcomeOverlayPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        self.hidesOnDeactivate = false
        self.canHide = false
        self.identifier = SecondaryWindowPlacement.secondaryWindowIdentifier
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
