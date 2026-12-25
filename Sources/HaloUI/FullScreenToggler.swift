import AppKit
@preconcurrency import ApplicationServices
import HaloCore

/// Read / write the `AXFullScreen` attribute on a target app's focused
/// window. Requires Accessibility trust; callers must check
/// `AXPermissionGate.isTrusted` first and start the authorization flow
/// themselves when needed (we don't want this util to side-effect prompts
/// during a render snapshot).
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
    /// Per-element AX messaging timeout, and the hard deadline for
    /// `isFullscreenAsync`.
    public static let messagingTimeoutSeconds: Float = 0.15

    nonisolated(unsafe) private static let fullScreenAttr = "AXFullScreen" as CFString
    /// Concurrent so a read never queues behind a slow toggle (or vice versa).
    private static let queue = DispatchQueue(
        label: "com.halo.launcher.ax.fullscreen", qos: .userInitiated, attributes: .concurrent
    )

    /// Best-effort read. Returns false on any failure (invalid PID, AX not
    /// granted, app has no focused window, attribute missing). Synchronous
    /// AX IPC; call from a background queue (see `isFullscreenAsync`).
    public static func isFullscreen(forPID pid: pid_t) -> Bool {
        guard pid > 0, AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = focusedWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(win, fullScreenAttr, &value)
        guard err == .success else { return false }
        return (value as? Bool) ?? false
    }

    /// Toggle the fullscreen state of the target app's focused window.
    /// Returns true on success. Failure modes: invalid PID, no AX trust, no
    /// focused window, attribute unreadable or write rejected (e.g.
    /// fullscreen-locked app). Synchronous AX IPC; call from a background
    /// queue (see `toggleAsync`).
    @discardableResult
    public static func toggle(forPID pid: pid_t) -> Bool {
        guard pid > 0, AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = focusedWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var current: AnyObject?
        guard AXUIElementCopyAttributeValue(win, fullScreenAttr, &current) == .success,
              let isFs = current as? Bool else { return false }
        let err = AXUIElementSetAttributeValue(win, fullScreenAttr, (!isFs) as CFBoolean)
        return err == .success
    }

    /// Reads `isFullscreen(forPID:)` off the calling thread and returns
    /// `false` if it has not finished within two AX hop budgets
    /// (`2 × messagingTimeoutSeconds`, matching `focusedWindow` + `AXFullScreen`),
    /// or if the enclosing task is cancelled. A late read is discarded.
    public static func isFullscreenAsync(forPID pid: pid_t) async -> Bool {
        guard !Task.isCancelled, pid > 0, AXPermissionGate.isTrusted else { return false }
        let timeout = Double(messagingTimeoutSeconds) * 2
        return await runWithTimeout(timeout: timeout) {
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
        let gate = FullScreenResumeOnce<Bool>()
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

    private static func focusedWindow(of app: AXUIElement) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(app, messagingTimeoutSeconds)
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(
            app, kAXFocusedWindowAttribute as CFString, &value
        )
        guard err == .success, let value = value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // Safe after verifying the CoreFoundation type ID matches AXUIElement.
        return (value as! AXUIElement)
    }
}

/// Resumes a continuation exactly once; whichever of the AX read, the
/// deadline, or task cancellation finishes first wins. Mirrors `ResumeOnce`
/// in `WindowSwitcherRuntime.swift`.
private final class FullScreenResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var pendingValue: Value?
    private var timeoutItem: DispatchWorkItem?
    private var hasResumed = false

    var isResolved: Bool {
        lock.lock()
        let resolved = hasResumed || pendingValue != nil
        lock.unlock()
        return resolved
    }

    func install(_ continuation: CheckedContinuation<Value, Never>) -> Bool {
        lock.lock()
        if let value = pendingValue {
            pendingValue = nil
            hasResumed = true
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
            continuation.resume(returning: value)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func setTimeoutItem(_ item: DispatchWorkItem) -> Bool {
        lock.lock()
        if hasResumed || pendingValue != nil {
            lock.unlock()
            item.cancel()
            return false
        }
        timeoutItem = item
        lock.unlock()
        return true
    }

    func resume(returning value: Value) {
        lock.lock()
        if hasResumed {
            lock.unlock()
            return
        }
        if let pending = continuation {
            continuation = nil
            hasResumed = true
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
            pending.resume(returning: value)
            return
        }
        if pendingValue == nil {
            pendingValue = value
        }
        let item = timeoutItem
        timeoutItem = nil
        lock.unlock()
        item?.cancel()
    }
}
