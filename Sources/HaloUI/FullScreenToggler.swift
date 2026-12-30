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

    /// Returns `true` only for positive external PIDs, rejecting non-positive
    /// PIDs and Halo's own process identifier so AX fullscreen queries/toggles
    /// can never target Halo itself.
    internal static func isAllowedTargetPID(
        _ pid: pid_t,
        selfPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        pid > 0 && !(selfPID > 0 && pid == selfPID)
    }

    /// Best-effort read. Returns false on any failure (invalid or self PID, AX
    /// not granted, app has no focused/main window, attribute missing). When
    /// the focused window does not expose `AXFullScreen` (for example a sheet,
    /// Find bar, Inspector, or Quick Look panel), falls back to the app's
    /// distinct `kAXMainWindowAttribute`. Synchronous AX IPC; call from a
    /// background queue (see `isFullscreenAsync`).
    public static func isFullscreen(forPID pid: pid_t) -> Bool {
        guard Self.isAllowedTargetPID(pid), AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeoutSeconds)
        return resolveWithFallback(
            focused: { windowAttribute(kAXFocusedWindowAttribute as CFString, of: app) },
            main: { windowAttribute(kAXMainWindowAttribute as CFString, of: app) },
            isSameWindow: { CFEqual($0, $1) },
            attempt: { readFullscreen(of: $0) }
        ) ?? false
    }

    /// Toggle the fullscreen state of the target app's focused window, falling
    /// back to a distinct main window when the focused window does not support
    /// `AXFullScreen` (e.g. a sheet, Find bar, Inspector, or Quick Look panel)
    /// or rejects the write. Returns true on success. Failure modes: invalid
    /// PID, no AX trust, no focused/main window, attribute unreadable or write
    /// rejected (e.g. fullscreen-locked app). Synchronous AX IPC; call from a
    /// background queue (see `toggleAsync`).
    @discardableResult
    public static func toggle(forPID pid: pid_t) -> Bool {
        guard Self.isAllowedTargetPID(pid), AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeoutSeconds)
        return resolveWithFallback(
            focused: { windowAttribute(kAXFocusedWindowAttribute as CFString, of: app) },
            main: { windowAttribute(kAXMainWindowAttribute as CFString, of: app) },
            isSameWindow: { CFEqual($0, $1) },
            attempt: { toggleFullscreen(of: $0) }
        ) ?? false
    }

    /// Reads `isFullscreen(forPID:)` off the calling thread and returns
    /// `false` if it has not finished within three AX hop budgets
    /// (`3 × messagingTimeoutSeconds`, matching `kAXFocusedWindowAttribute` +
    /// `kAXMainWindowAttribute` fallback + `AXFullScreen`), or if the enclosing
    /// task is cancelled. A late read is discarded.
    public static func isFullscreenAsync(forPID pid: pid_t) async -> Bool {
        guard !Task.isCancelled, Self.isAllowedTargetPID(pid), AXPermissionGate.isTrusted else { return false }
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
        guard Self.isAllowedTargetPID(pid) else { return }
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

    /// Runs `attempt` on the focused window first and falls back to the main
    /// window when `focused()` is `nil` or `attempt(focusedWindow)` returns
    /// `nil` (for example when a sheet, Find bar, Inspector, or Quick Look
    /// panel is focused and does not expose `AXFullScreen`).
    ///
    /// Fast-path short-circuits `main()` whenever `attempt(focusedWindow)`
    /// produces a result, and skips retrying `mainWindow` when `isSameWindow`
    /// reports it is the same window as `focusedWindow`.
    internal static func resolveWithFallback<Window, Result>(
        focused: () -> Window?,
        main: () -> Window?,
        isSameWindow: (Window, Window) -> Bool,
        attempt: (Window) -> Result?
    ) -> Result? {
        let focusedWindow = focused()
        if let focusedWindow, let result = attempt(focusedWindow) {
            return result
        }
        guard let mainWindow = main() else { return nil }
        if let focusedWindow, isSameWindow(focusedWindow, mainWindow) {
            return nil
        }
        return attempt(mainWindow)
    }

    private static func readFullscreen(of window: AXUIElement) -> Bool? {
        AXUIElementSetMessagingTimeout(window, messagingTimeoutSeconds)
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(window, fullScreenAttr, &value)
        guard err == .success, let isFs = value as? Bool else { return nil }
        return isFs
    }

    private static func toggleFullscreen(of window: AXUIElement) -> Bool? {
        guard let isFs = readFullscreen(of: window) else { return nil }
        let err = AXUIElementSetAttributeValue(window, fullScreenAttr, (!isFs) as CFBoolean)
        return err == .success ? true : nil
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
