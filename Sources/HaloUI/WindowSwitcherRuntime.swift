import AppKit
@preconcurrency import ApplicationServices
import HaloCore

/// Optional Accessibility-backed `WindowRuntime` for the Action Arc's
/// same-app window capsules.
///
/// Every entry point checks `AXPermissionGate.isTrusted` first and returns
/// `[]` / `false` when untrusted. It never prompts for permission, so the
/// Wheel, double-tap, menu bar, and NSWorkspace switching paths stay
/// AX-free.
///
/// AX calls are synchronous IPC into the target app and cannot be
/// cancelled, so a busy app (Electron, large IDEs) could stall a
/// structured task group indefinitely. Each read therefore runs on a
/// detached task, the app element gets a messaging timeout, and the caller
/// races the read against a hard deadline. A late read is discarded.
///
/// Window titles stay in the returned in-memory values and are never
/// logged.
public struct AXWindowRuntime: WindowRuntime {
    /// Hard deadline for listing windows.
    public static let listTimeout: TimeInterval = 0.150
    /// Hard deadline for each un-minimize/raise step.
    public static let raiseTimeout: TimeInterval = 0.300

    private let appRuntime = NSWorkspaceRuntime()

    public init() {}

    public func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary] {
        guard limit > 0, AXPermissionGate.isTrusted else { return [] }
        let timeout = Self.listTimeout
        return await Self.withHardTimeout(timeout, fallback: []) {
            Self.readWindows(bundleID: bundleID, limit: limit, timeout: timeout)
        }
    }

    public func raiseWindow(id: Int, bundleID: String) async -> Bool {
        guard id >= 0, AXPermissionGate.isTrusted else { return false }
        let timeout = Self.raiseTimeout
        let preRaiseTimeout = max(0.05, timeout * 0.35)
        return await Self.performRaiseWindow(
            timeout: timeout,
            preRaiseTimeout: preRaiseTimeout,
            resolve: {
                Self.resolveWindow(windowIndex: id, bundleID: bundleID, timeout: timeout)
            },
            preRaise: { handle in
                Self.raiseHandle(handle, unminimize: true, timeout: preRaiseTimeout)
            },
            activateApp: {
                await appRuntime.activateAsync(bundleID: bundleID)
            },
            postRaise: { handle in
                Self.raiseHandle(handle, unminimize: true, timeout: timeout)
            }
        )
    }

    /// Orchestrates resolve, best-effort pre-activation raise, app activation,
    /// and post-activation unminimize + raise using the same resolved window
    /// handle so macOS Z-order reordering cannot redirect the second raise.
    /// Extracted for deterministic unit testing without live AX IPC.
    internal static func performRaiseWindow<Handle: Sendable>(
        timeout: TimeInterval,
        preRaiseTimeout: TimeInterval? = nil,
        resolve: @escaping @Sendable () -> Handle?,
        preRaise: @escaping @Sendable (Handle) -> Bool,
        activateApp: () async -> Bool,
        postRaise: @escaping @Sendable (Handle) -> Bool
    ) async -> Bool {
        // Resolve the target AXUIElement once and reuse the exact handle
        // across `activateApp`. Re-indexing `kAXWindowsAttribute[id]` after
        // the first raise would pick a different window because macOS reorders
        // the window list by Z-order as soon as a window is raised.
        let handle = await withHardTimeout(timeout, fallback: Optional<Handle>.none) {
            resolve()
        }
        guard let handle else { return false }
        // Attempt a best-effort pre-activation unminimize + raise with a
        // separate bounded deadline. Even if `preRaise` fails or times out
        // (e.g. App Nap / hidden Chromium/Electron windows), preserve `handle`
        // so activation and post-activation raise still recover the window.
        let bestEffortTimeout = preRaiseTimeout ?? max(0.05, timeout * 0.35)
        _ = await withHardTimeout(bestEffortTimeout, fallback: false) {
            preRaise(handle)
        }
        let activated = await activateApp()
        guard activated else { return false }
        // Activation can bring the app's previous key window forward or finish
        // unhiding the app; unminimize and raise the exact same window handle
        // once more and let that determine final success.
        return await withHardTimeout(timeout, fallback: false) {
            postRaise(handle)
        }
    }

    /// Resolves a window handle and attempts a pre-activation raise. Even if
    /// `preRaise` fails (Chromium/Electron/AppKit often reject `AXRaise` while
    /// hidden or mid-unminimize), the resolved handle is still returned so
    /// `raiseWindow` can activate the app and retry post-activation.
    internal static func resolveAndRaiseHandle<Handle>(
        resolve: () -> Handle?,
        preRaise: (Handle) -> Bool
    ) -> Handle? {
        guard let handle = resolve() else { return nil }
        _ = preRaise(handle)
        return handle
    }

    // MARK: - AX reads and writes (synchronous, off the main thread)

    private static func readWindows(
        bundleID: String,
        limit: Int,
        timeout: TimeInterval
    ) -> [AppWindowSummary] {
        guard let app = applicationElement(bundleID: bundleID, timeout: timeout),
              let windows = windowElements(of: app)
        else { return [] }
        var summaries: [AppWindowSummary] = []
        for (index, window) in windows.enumerated() {
            if summaries.count >= limit { break }
            AXUIElementSetMessagingTimeout(window, Float(timeout))
            let title = stringAttribute(window, kAXTitleAttribute)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            let subrole = stringAttribute(window, kAXSubroleAttribute) ?? ""
            guard subrole.isEmpty || subrole == kAXStandardWindowSubrole as String else { continue }
            summaries.append(AppWindowSummary(
                id: index,
                title: title,
                isMinimized: boolAttribute(window, kAXMinimizedAttribute) ?? false
            ))
        }
        return summaries
    }

    private static func resolveWindow(
        windowIndex: Int,
        bundleID: String,
        timeout: TimeInterval
    ) -> AXWindowHandle? {
        guard let app = applicationElement(bundleID: bundleID, timeout: timeout),
              let windows = windowElements(of: app),
              windows.indices.contains(windowIndex)
        else { return nil }
        return AXWindowHandle(element: windows[windowIndex])
    }

    private static func raiseHandle(
        _ handle: AXWindowHandle,
        unminimize: Bool,
        timeout: TimeInterval
    ) -> Bool {
        let window = handle.element
        AXUIElementSetMessagingTimeout(window, Float(timeout))
        if unminimize, boolAttribute(window, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    private static func applicationElement(bundleID: String, timeout: TimeInterval) -> AXUIElement? {
        guard let pid = NSRunningApplication.haloLiveInstance(forBundleID: bundleID)?.processIdentifier,
              pid > 0 else {
            return nil
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(timeout))
        return app
    }

    private static func windowElements(of app: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success
        else { return nil }
        return value as? [AXUIElement]
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? Bool
    }

    // MARK: - Hard timeout

    /// Runs synchronous AX IPC on a GCD global queue (keeping Swift's
    /// cooperative thread pool unblocked) and returns `fallback` if it has
    /// not finished within `seconds`, if `seconds` is non-positive or
    /// non-finite, or if the enclosing task is cancelled.
    static func withHardTimeout<Value: Sendable>(
        _ seconds: TimeInterval,
        fallback: Value,
        work: @escaping @Sendable () -> Value
    ) async -> Value {
        guard !Task.isCancelled, seconds > 0, seconds.isFinite else { return fallback }
        let gate = ContinuationTimeoutGate<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value, Never>) in
                guard gate.install(continuation) else { return }
                let queue = DispatchQueue.global(qos: .userInitiated)
                let timeoutItem = DispatchWorkItem {
                    gate.resume(returning: fallback)
                }
                guard gate.setTimeoutItem(timeoutItem) else { return }
                queue.asyncAfter(deadline: .now() + seconds, execute: timeoutItem)
                queue.async {
                    guard !gate.isResolved else { return }
                    gate.resume(returning: work())
                }
            }
        } onCancel: {
            gate.resume(returning: fallback)
        }
    }
}

/// Thread-safe box around an `AXUIElement` (documented thread-safe by Apple)
/// so the same window reference can be raised again after `activateAsync`.
private struct AXWindowHandle: @unchecked Sendable {
    let element: AXUIElement
}

/// Resumes a continuation exactly once; whichever of the work, the
/// deadline, or task cancellation finishes first wins.
internal final class ContinuationTimeoutGate<Value: Sendable>: @unchecked Sendable {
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
