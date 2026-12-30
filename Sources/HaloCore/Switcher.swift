import Foundation

/// Pure-Swift protocol describing the platform's "switch to a bundle"
/// operations. Lives in HaloCore so unit tests can substitute a fake
/// runtime without dragging AppKit in. The concrete macOS implementation
/// (`NSWorkspaceRuntime`) lives in HaloUI alongside the rest of the
/// AppKit-coupled surface.
public protocol AppRuntime: Sendable {
    func isRunning(bundleID: String) -> Bool
    func activate(bundleID: String) -> Bool
    func launch(bundleID: String) -> Bool

    /// Async variants used by `Switcher.switchToAsync(bundleID:)`. The
    /// default implementations forward to the synchronous methods so
    /// existing test fakes don't have to change — but real runtimes
    /// override these so the caller can know whether `openApplication`
    /// actually succeeded instead of returning optimistic `true`
    /// synchronously.
    func activateAsync(bundleID: String) async -> Bool
    func launchAsync(bundleID: String) async -> Bool
}

public extension AppRuntime {
    func activateAsync(bundleID: String) async -> Bool {
        activate(bundleID: bundleID)
    }
    func launchAsync(bundleID: String) async -> Bool {
        launch(bundleID: bundleID)
    }
}

public enum SwitchOutcome: Equatable, Sendable {
    case activated
    case launched
    case failed
}

/// Result summary for batch-launching a profile's pinned apps via
/// `Switcher.launchScene(bundleIDs:)`.
public struct SceneLaunchSummary: Equatable, Sendable {
    public let launched: [String]
    public let alreadyRunning: [String]
    public let failed: [String]

    public var shouldRestorePreviousFront: Bool { launched.isEmpty }

    public init(
        launched: [String] = [],
        alreadyRunning: [String] = [],
        failed: [String] = []
    ) {
        self.launched = launched
        self.alreadyRunning = alreadyRunning
        self.failed = failed
    }
}

public struct Switcher: Sendable {
    private let runtime: AppRuntime

    public init(runtime: AppRuntime) {
        self.runtime = runtime
    }

    /// Synchronous variant — kept for tests and for callers that don't
    /// care whether `openApplication` succeeds. Returns optimistic
    /// `.activated` / `.launched` for the async-completing AppKit path;
    /// callers needing real outcomes should use `switchToAsync`.
    @discardableResult
    public func switchTo(bundleID: String) -> SwitchOutcome {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            HaloLog.switcher.info("switchTo → FAILED (empty bundleID)")
            return .failed
        }
        let running = runtime.isRunning(bundleID: trimmed)
        if running {
            let ok = runtime.activate(bundleID: trimmed)
            HaloLog.switcher.info("activate \(trimmed) → \(ok ? "ok" : "FAILED")")
            return ok ? .activated : .failed
        }
        let ok = runtime.launch(bundleID: trimmed)
        HaloLog.switcher.info("launch \(trimmed) → \(ok ? "ok" : "FAILED")")
        return ok ? .launched : .failed
    }

    /// Awaits the real launch / activate outcome from `NSWorkspace`.
    /// Required so `AppDelegate.commitSelection` can show shake-and-fail
    /// when the bundle URL is corrupt / quarantined / un-launchable
    /// instead of optimistically rippling + dismissing.
    @discardableResult
    public func switchToAsync(bundleID: String) async -> SwitchOutcome {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            HaloLog.switcher.info("switchToAsync → FAILED (empty bundleID)")
            return .failed
        }
        let running = runtime.isRunning(bundleID: trimmed)
        if running {
            let ok = await runtime.activateAsync(bundleID: trimmed)
            HaloLog.switcher.info("activate \(trimmed) → \(ok ? "ok" : "FAILED")")
            return ok ? .activated : .failed
        }
        let ok = await runtime.launchAsync(bundleID: trimmed)
        HaloLog.switcher.info("launch \(trimmed) → \(ok ? "ok" : "FAILED")")
        return ok ? .launched : .failed
    }

    /// Launch every non-running app in `bundleIDs` (deduplicated
    /// case-insensitively in order, preserving first-seen trimmed casing and
    /// ignoring empty/whitespace strings). Apps already running are recorded
    /// in `alreadyRunning` without disturbing them. Purely local and AX-free.
    public func launchScene(bundleIDs: [String]) async -> SceneLaunchSummary {
        var seen: Set<String> = []
        var launched: [String] = []
        var alreadyRunning: [String] = []
        var failed: [String] = []

        for raw in bundleIDs {
            if Task.isCancelled { break }
            let bundleID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty, seen.insert(bundleID.lowercased()).inserted else { continue }

            if runtime.isRunning(bundleID: bundleID) {
                alreadyRunning.append(bundleID)
            } else {
                let ok = await runtime.launchAsync(bundleID: bundleID)
                if ok {
                    launched.append(bundleID)
                } else if Task.isCancelled {
                    break
                } else {
                    failed.append(bundleID)
                }
                if Task.isCancelled { break }
            }
        }

        if Task.isCancelled {
            HaloLog.switcher.info(
                "launchScene cancelled (launched=\(launched.count), alreadyRunning=\(alreadyRunning.count), failed=\(failed.count))"
            )
        } else {
            HaloLog.switcher.info(
                "launchScene → launched: \(launched.count), alreadyRunning: \(alreadyRunning.count), failed: \(failed.count)"
            )
        }
        return SceneLaunchSummary(
            launched: launched,
            alreadyRunning: alreadyRunning,
            failed: failed
        )
    }
}
