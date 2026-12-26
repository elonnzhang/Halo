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

    private var window: NSPanel?
    private var model: OnboardingModel?
    private var dismissGeneration: UInt = 0
    private var pendingDismissGeneration: UInt?
    nonisolated(unsafe) private var dismissDeadlineTask: Task<Void, Never>?

    private var isDismissing: Bool { pendingDismissGeneration != nil }

    deinit {
        dismissDeadlineTask?.cancel()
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
        present()
    }

    private func present() {
        cancelDismissDeadline()
        dismissGeneration &+= 1
        let wasDismissing = pendingDismissGeneration != nil
        pendingDismissGeneration = nil

        // Mount on the display the cursor is currently on.
        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        let targetFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if let existing = window {
            existing.ignoresMouseEvents = false
            if wasDismissing {
                // Replayed mid-fade: the model was stopped in `dismiss()`,
                // so re-arm its monitors (start/stop are idempotent).
                model?.start()
                let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 0.08
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    existing.animator().alphaValue = 1
                }
            }
            NSApp.setActivationPolicy(.regular)
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            if existing.frame != targetFrame {
                existing.setFrame(targetFrame, display: true)
            }
            // The permission step may have dropped it to `.normal` for
            // System Settings; a replay must come back on top.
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
            guard let self, let panel, panel.level != .modalPanel else { return }
            panel.level = .modalPanel
            // Skip bringing the panel forward / stealing focus when Esc or
            // Skip already initiated dismissal from the permission step.
            guard !self.isDismissing else { return }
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
        model.start()
    }

    private func dismiss() {
        guard !isDismissing, let closing = window else { return }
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
                self?.finishDismiss(generation: generation)
            }
        })
        cancelDismissDeadline()
        dismissDeadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.06) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishDismiss(generation: generation)
        }
    }

    private func finishDismiss(generation: UInt) {
        guard pendingDismissGeneration == generation, dismissGeneration == generation else { return }
        cancelDismissDeadline()
        let closing = window
        closing?.orderOut(nil)
        closing?.alphaValue = 1
        closing?.ignoresMouseEvents = false
        window = nil
        model = nil
        pendingDismissGeneration = nil
        if !SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: closing) {
            NSApp.setActivationPolicy(.accessory)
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
        self.identifier = SecondaryWindowPlacement.secondaryWindowIdentifier
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
