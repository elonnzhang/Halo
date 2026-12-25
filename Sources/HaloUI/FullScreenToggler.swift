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

    /// Best-effort read. Returns false on any failure (AX not granted,
    /// app has no focused window, attribute missing). Synchronous AX IPC;
    /// call from a background queue (see `isFullscreenAsync`).
    public static func isFullscreen(forPID pid: pid_t) -> Bool {
        guard AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = focusedWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(win, fullScreenAttr, &value)
        guard err == .success else { return false }
        return (value as? Bool) ?? false
    }

    /// Toggle the fullscreen state of the target app's focused window.
    /// Returns true on success. Failure modes: no AX trust, no focused
    /// window, attribute write rejected (e.g. fullscreen-locked app).
    /// Synchronous AX IPC; call from a background queue (see `toggleAsync`).
    @discardableResult
    public static func toggle(forPID pid: pid_t) -> Bool {
        guard AXPermissionGate.isTrusted else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let win = focusedWindow(of: app) else { return false }
        AXUIElementSetMessagingTimeout(win, messagingTimeoutSeconds)
        var current: AnyObject?
        AXUIElementCopyAttributeValue(win, fullScreenAttr, &current)
        let isFs = (current as? Bool) ?? false
        let err = AXUIElementSetAttributeValue(win, fullScreenAttr, (!isFs) as CFBoolean)
        return err == .success
    }

    /// Reads `isFullscreen(forPID:)` off the calling thread and returns
    /// `false` if it has not finished within two AX hop budgets
    /// (`2 × messagingTimeoutSeconds`, matching `focusedWindow` + `AXFullScreen`).
    /// A late read is discarded.
    public static func isFullscreenAsync(forPID pid: pid_t) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let gate = FullScreenResumeOnce(continuation)
            // Deadline lives on a global queue so it fires even if the AX
            // queue is busy with stuck IPC.
            let deadline = DispatchTime.now() + Double(messagingTimeoutSeconds) * 2
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: deadline) {
                gate.resume(returning: false)
            }
            queue.async {
                gate.resume(returning: isFullscreen(forPID: pid))
            }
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
        // CF bridge: AXUIElement is its own toll-free type. Force-cast
        // through `AnyObject` is the documented idiom — AX API returns
        // CFTypeRef so the cast unwraps to AXUIElement.
        return (value as! AXUIElement)
    }
}

/// Resumes a continuation exactly once; whichever of the AX read and the
/// deadline finishes first wins. Mirrors `ResumeOnce` in
/// `WindowSwitcherRuntime.swift`.
private final class FullScreenResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
