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

    /// Dedicated concurrent queue for blocking AX IPC so hung target apps
    /// never starve GCD's shared global queues or timeout deadline scheduling.
    private static let axQueue = DispatchQueue(
        label: "com.halo.launcher.ax.windows",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private let appRuntime = NSWorkspaceRuntime()

    public init() {}

    public func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary] {
        guard limit > 0, AXPermissionGate.isTrusted else { return [] }
        let timeout = Self.listTimeout
        return await Self.withHardTimeout(timeout, fallback: []) { isCancelled in
            Self.readWindows(
                bundleID: bundleID,
                limit: limit,
                timeout: timeout,
                isCancelled: isCancelled
            )
        }
    }

    public func raiseWindow(id: Int, bundleID: String) async -> Bool {
        await raiseWindow(id: id, title: nil, bundleID: bundleID)
    }

    public func raiseWindow(id: Int, title: String?, bundleID: String) async -> Bool {
        guard id >= 0, AXPermissionGate.isTrusted else { return false }
        let timeout = Self.raiseTimeout
        let preRaiseTimeout = max(0.05, timeout * 0.35)
        return await Self.performRaiseWindow(
            timeout: timeout,
            preRaiseTimeout: preRaiseTimeout,
            resolve: { isCancelled in
                Self.resolveWindow(
                    windowIndex: id,
                    expectedTitle: title,
                    bundleID: bundleID,
                    timeout: timeout,
                    isCancelled: isCancelled
                )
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
        resolve: @escaping @Sendable (_ isCancelled: @escaping @Sendable () -> Bool) -> Handle?,
        preRaise: @escaping @Sendable (Handle) -> Bool,
        activateApp: () async -> Bool,
        postRaise: @escaping @Sendable (Handle) -> Bool
    ) async -> Bool {
        // Resolve the target AXUIElement once and reuse the exact handle
        // across `activateApp`. Re-indexing `kAXWindowsAttribute[id]` after
        // the first raise would pick a different window because macOS reorders
        // the window list by Z-order as soon as a window is raised.
        let handle = await withHardTimeout(timeout, fallback: Optional<Handle>.none) { isCancelled in
            resolve(isCancelled)
        }
        guard !Task.isCancelled, let handle else { return false }
        // Attempt a best-effort pre-activation unminimize + raise with a
        // separate bounded deadline. Even if `preRaise` fails or times out
        // (e.g. App Nap / hidden Chromium/Electron windows), preserve `handle`
        // so activation and post-activation raise still recover the window.
        let bestEffortTimeout = preRaiseTimeout ?? max(0.05, timeout * 0.35)
        _ = await withHardTimeout(bestEffortTimeout, fallback: false) {
            preRaise(handle)
        }
        guard !Task.isCancelled else { return false }
        let activated = await activateApp()
        guard activated else { return false }
        guard !Task.isCancelled else { return false }
        // Activation can bring the app's previous key window forward or finish
        // unhiding the app; unminimize and raise the exact same window handle
        // once more and let that determine final success.
        return await withHardTimeout(timeout, fallback: false) {
            postRaise(handle)
        }
    }

    internal static func performRaiseWindow<Handle: Sendable>(
        timeout: TimeInterval,
        preRaiseTimeout: TimeInterval? = nil,
        resolve: @escaping @Sendable () -> Handle?,
        preRaise: @escaping @Sendable (Handle) -> Bool,
        activateApp: () async -> Bool,
        postRaise: @escaping @Sendable (Handle) -> Bool
    ) async -> Bool {
        await performRaiseWindow(
            timeout: timeout,
            preRaiseTimeout: preRaiseTimeout,
            resolve: { _ in resolve() },
            preRaise: preRaise,
            activateApp: activateApp,
            postRaise: postRaise
        )
    }

    /// Standard top-level window subrole predicate shared by window listing
    /// and window raise resolution so sheets/floating panels are rejected.
    internal static func isStandardWindowSubrole(_ subrole: String) -> Bool {
        subrole.isEmpty || subrole == (kAXStandardWindowSubrole as String)
    }

    /// Pure lazy matching helper for resolving a target window index while
    /// guarding against non-standard subroles, list reordering/closures, and
    /// mid-scan cancellation. Shared directly by `resolveWindow` and unit tests
    /// so fast-path single-probe behavior stays locked in one place.
    internal static func resolveMatchingWindowIndex(
        count: Int,
        preferredIndex: Int,
        expectedTitle: String?,
        isCancelled: () -> Bool = { false },
        isStandard: (Int) -> Bool,
        titleAt: (Int) -> String
    ) -> Int? {
        guard count > 0, !isCancelled() else { return nil }
        let normalizedExpected: String? = {
            guard let trimmed = expectedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }()

        func matches(_ index: Int) -> Bool {
            guard !isCancelled(), isStandard(index), !isCancelled() else { return false }
            guard let normalizedExpected else { return true }
            let title = titleAt(index).trimmingCharacters(in: .whitespacesAndNewlines)
            return !isCancelled() && title == normalizedExpected
        }

        if (0..<count).contains(preferredIndex), matches(preferredIndex) {
            return preferredIndex
        }

        guard normalizedExpected != nil, !isCancelled() else { return nil }
        if preferredIndex < 0 {
            for idx in 0..<count {
                if isCancelled() { return nil }
                if matches(idx) {
                    return idx
                }
            }
            return nil
        }
        if preferredIndex >= count {
            for idx in stride(from: count - 1, through: 0, by: -1) {
                if isCancelled() { return nil }
                if matches(idx) {
                    return idx
                }
            }
            return nil
        }

        let maxDistance = max(preferredIndex, count - 1 - preferredIndex)
        if maxDistance >= 1 {
            for distance in 1...maxDistance {
                if distance <= preferredIndex {
                    if isCancelled() { return nil }
                    let lower = preferredIndex - distance
                    if matches(lower) {
                        return lower
                    }
                }
                if distance < count - preferredIndex {
                    if isCancelled() { return nil }
                    let upper = preferredIndex + distance
                    if matches(upper) {
                        return upper
                    }
                }
            }
        }
        return nil
    }

    /// Convenience overload for pure array-backed unit tests.
    internal static func resolveMatchingWindowIndex(
        preferredIndex: Int,
        expectedTitle: String?,
        candidates: [(title: String, isStandard: Bool)]
    ) -> Int? {
        resolveMatchingWindowIndex(
            count: candidates.count,
            preferredIndex: preferredIndex,
            expectedTitle: expectedTitle,
            isStandard: { candidates[$0].isStandard },
            titleAt: { candidates[$0].title }
        )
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

    /// Pure window-collection loop that stops immediately once `limit`
    /// summaries are gathered or `isCancelled()` flips true. Extracted for
    /// deterministic unit testing without live AX IPC.
    internal static func collectWindowSummaries(
        count: Int,
        limit: Int,
        isCancelled: () -> Bool,
        readWindow: (Int) -> AppWindowSummary?
    ) -> [AppWindowSummary] {
        guard count > 0, limit > 0, !isCancelled() else { return [] }
        var summaries: [AppWindowSummary] = []
        summaries.reserveCapacity(min(count, limit))
        for index in 0..<count {
            if summaries.count >= limit || isCancelled() { break }
            if let summary = readWindow(index) {
                summaries.append(summary)
            }
        }
        return summaries
    }

    // MARK: - AX reads and writes (synchronous, off the main thread)

    private static func readWindows(
        bundleID: String,
        limit: Int,
        timeout: TimeInterval,
        isCancelled: () -> Bool
    ) -> [AppWindowSummary] {
        guard !isCancelled(),
              let app = applicationElement(bundleID: bundleID, timeout: timeout),
              !isCancelled(),
              let windows = windowElements(of: app)
        else { return [] }
        return collectWindowSummaries(
            count: windows.count,
            limit: limit,
            isCancelled: isCancelled
        ) { index in
            let window = windows[index]
            AXUIElementSetMessagingTimeout(window, Float(timeout))
            let title = stringAttribute(window, kAXTitleAttribute)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty, !isCancelled() else { return nil }
            let subrole = stringAttribute(window, kAXSubroleAttribute) ?? ""
            guard Self.isStandardWindowSubrole(subrole), !isCancelled() else { return nil }
            return AppWindowSummary(
                id: index,
                title: title,
                isMinimized: boolAttribute(window, kAXMinimizedAttribute) ?? false
            )
        }
    }

    private static func resolveWindow(
        windowIndex: Int,
        expectedTitle: String?,
        bundleID: String,
        timeout: TimeInterval,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> AXWindowHandle? {
        guard !isCancelled(), !Task.isCancelled,
              let app = applicationElement(bundleID: bundleID, timeout: timeout),
              !isCancelled(), !Task.isCancelled,
              let windows = windowElements(of: app)
        else { return nil }

        let cancelled: () -> Bool = { isCancelled() || Task.isCancelled }
        guard let matchedIndex = resolveMatchingWindowIndex(
            count: windows.count,
            preferredIndex: windowIndex,
            expectedTitle: expectedTitle,
            isCancelled: cancelled,
            isStandard: { idx in
                let window = windows[idx]
                AXUIElementSetMessagingTimeout(window, Float(timeout))
                let subrole = stringAttribute(window, kAXSubroleAttribute) ?? ""
                return Self.isStandardWindowSubrole(subrole)
            },
            titleAt: { idx in
                let window = windows[idx]
                AXUIElementSetMessagingTimeout(window, Float(timeout))
                return stringAttribute(window, kAXTitleAttribute) ?? ""
            }
        ) else {
            return nil
        }
        return AXWindowHandle(element: windows[matchedIndex])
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
        guard let pid = NSWorkspaceArcRuntime.primaryArcTarget(forBundleID: bundleID)?.processIdentifier,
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

    /// Runs synchronous AX IPC on `axQueue` (keeping both Swift's cooperative
    /// thread pool and GCD's global timeout scheduling unblocked) and returns
    /// `fallback` if it has not finished within `seconds`, if `seconds` is
    /// non-positive or non-finite, or if the enclosing task is cancelled.
    /// Passes an `isCancelled` predicate to `work` that flips to `true` as
    /// soon as the deadline expires or the enclosing task cancels.
    static func withHardTimeout<Value: Sendable>(
        _ seconds: TimeInterval,
        fallback: Value,
        work: @escaping @Sendable (_ isCancelled: @escaping @Sendable () -> Bool) -> Value
    ) async -> Value {
        guard !Task.isCancelled, seconds > 0, seconds.isFinite else { return fallback }
        let gate = ContinuationTimeoutGate<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value, Never>) in
                guard gate.install(continuation) else { return }
                let timeoutQueue = DispatchQueue.global(qos: .userInitiated)
                let timeoutItem = DispatchWorkItem {
                    gate.resume(returning: fallback)
                }
                guard gate.setTimeoutItem(timeoutItem) else { return }
                timeoutQueue.asyncAfter(deadline: .now() + seconds, execute: timeoutItem)
                Self.axQueue.async {
                    guard !gate.isResolved else { return }
                    let result = work { gate.isResolved }
                    gate.resume(returning: result)
                }
            }
        } onCancel: {
            gate.resume(returning: fallback)
        }
    }

    static func withHardTimeout<Value: Sendable>(
        _ seconds: TimeInterval,
        fallback: Value,
        work: @escaping @Sendable () -> Value
    ) async -> Value {
        await withHardTimeout(seconds, fallback: fallback) { _ in work() }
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
