import AppKit
@preconcurrency import ApplicationServices
import HaloCore

/// Read / write the `AXFullScreen` attribute on a target app's focused window
/// (falling back to its main window when the app is in the background).
/// Requires Accessibility trust; callers must check `AXPermissionGate.isTrusted`
/// first and start the authorization flow themselves when needed (we don't want
/// this util to side-effect prompts during a render snapshot).
///
/// `AXFullScreen` is a private constant (`kAXFullScreenAttribute` doesn't
/// exist in the public headers) but has been stable since macOS 10.7 and
/// is the same API Magnet / Rectangle / Raycast use.
///
/// AX calls are synchronous IPC into the target app. Every element gets a
/// `messagingTimeoutSeconds` messaging timeout (instead of macOS's 6s
/// default), and UI code should use `isFullscreenAsync` / `toggleAsync`,
/// which run the IPC on a dedicated GCD queue so a hung app can never
/// freeze the main thread. `nonisolated(unsafe)` on the CFString constant
/// tells the Swift 6 strict-concurrency checker that the immutable
/// constant is safe to share across actors.
public enum FullScreenToggler {
    /// Per-element AX messaging timeout.
    public static let messagingTimeoutSeconds: Float = 0.15

    /// Hard wall-clock deadline for `isFullscreenAsync` across up to three AX
    /// hops (`kAXFocusedWindowAttribute`, optional `kAXMainWindowAttribute`
    /// fallback, and `AXFullScreen`), keeping a hung app tightly bounded so
    /// Action Arc never stalls.
    internal static let asyncReadTimeoutSeconds: TimeInterval = Double(messagingTimeoutSeconds) * 3

    nonisolated(unsafe) private static let fullScreenAttr = "AXFullScreen" as CFString
    /// Concurrent so a read never queues behind a slow toggle (or vice versa).
    private static let queue = DispatchQueue(
        label: "com.halo.launcher.ax.fullscreen", qos: .userInitiated, attributes: .concurrent
    )

    /// Best-effort read. Returns false on any failure (invalid PID, AX not
    /// granted, app has no focused/main window, attribute missing). Synchronous
    /// AX IPC; call from a background queue (see `isFullscreenAsync`).
    public static func isFullscreen(forPID pid: pid_t) -> Bool {
        guard pid > 0, AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = targetWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(win, fullScreenAttr, &value)
        guard err == .success else { return false }
        return (value as? Bool) ?? false
    }

    /// Toggle the fullscreen state of the target app's focused (or main)
    /// window. Returns true on success. Failure modes: invalid PID, no AX
    /// trust, no focused/main window, attribute unreadable or write rejected
    /// (e.g. fullscreen-locked app). Synchronous AX IPC; call from a background
    /// queue (see `toggleAsync`).
    @discardableResult
    public static func toggle(forPID pid: pid_t) -> Bool {
        guard pid > 0, AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = targetWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var current: AnyObject?
        guard AXUIElementCopyAttributeValue(win, fullScreenAttr, &current) == .success,
              let isFs = current as? Bool else { return false }
        let err = AXUIElementSetAttributeValue(win, fullScreenAttr, (!isFs) as CFBoolean)
        return err == .success
    }

    /// Reads `isFullscreen(forPID:)` off the calling thread and returns
    /// `false` if it has not finished within three AX hop budgets
    /// (`3 × messagingTimeoutSeconds`, matching `kAXFocusedWindowAttribute` +
    /// `kAXMainWindowAttribute` fallback + `AXFullScreen`), or if the enclosing
    /// task is cancelled. A late read is discarded.
    public static func isFullscreenAsync(forPID pid: pid_t) async -> Bool {
        guard !Task.isCancelled, pid > 0, AXPermissionGate.isTrusted else { return false }
        return await runWithTimeout(timeout: asyncReadTimeoutSeconds) {
            isFullscreen(forPID: pid)
        }
    }

    /// Runs `work` on the dedicated AX queue, racing it against `timeout`
    /// and cooperative task cancellation. Returns `false` immediately on
    /// cancellation, timeout, or non-positive/non-finite `timeout`.
    internal static func runWithTimeout(
        timeout: TimeInterval,
        work: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard !Task.isCancelled, timeout > 0, timeout.isFinite else { return false }
        let gate = ContinuationTimeoutGate<Bool>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard gate.install(continuation) else { return }
                // Deadline lives on a global queue so it fires even if the AX
                // queue is busy with stuck IPC.
                let timeoutItem = DispatchWorkItem {
                    gate.resume(returning: false)
                }
                guard gate.setTimeoutItem(timeoutItem) else { return }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + timeout,
                    execute: timeoutItem
                )
                queue.async {
                    guard !gate.isResolved else { return }
                    gate.resume(returning: work())
                }
            }
        } onCancel: {
            gate.resume(returning: false)
        }
    }

    /// Fire-and-forget `toggle(forPID:)` on the AX queue so the caller
    /// (usually `@MainActor`) never blocks on the target app.
    public static func toggleAsync(forPID pid: pid_t) {
        queue.async {
            let ok = toggle(forPID: pid)
            if !ok {
                HaloLog.switcher.info("fullscreen toggle failed pid=\(pid)")
            }
        }
    }

    /// Resolves the target window for fullscreen reads/toggles, preferring
    /// `focused()` and falling back to `main()` only when `focused()` returns
    /// `nil` (short-circuiting `main()` when `focused()` succeeds).
    internal static func resolveTargetWindow<Window>(
        focused: () -> Window?,
        main: () -> Window?
    ) -> Window? {
        if let window = focused() {
            return window
        }
        return main()
    }

    /// Queries `kAXFocusedWindowAttribute` first and falls back to
    /// `kAXMainWindowAttribute` when missing/error (background apps frequently
    /// return `kAXErrorNoValue` for focused window while Halo is active, yet
    /// still expose `kAXMainWindowAttribute`).
    private static func targetWindow(of app: AXUIElement) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(app, messagingTimeoutSeconds)
        return resolveTargetWindow(
            focused: { windowAttribute(kAXFocusedWindowAttribute as CFString, of: app) },
            main: { windowAttribute(kAXMainWindowAttribute as CFString, of: app) }
        )
    }

    private static func windowAttribute(_ attribute: CFString, of app: AXUIElement) -> AXUIElement? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(app, attribute, &value)
        guard err == .success, let value = value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // Safe after verifying the CoreFoundation type ID matches AXUIElement.
        return (value as! AXUIElement)
    }
}
