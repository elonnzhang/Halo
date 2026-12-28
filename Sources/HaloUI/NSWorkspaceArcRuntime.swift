import AppKit
import HaloCore

/// macOS-backed `ArcRuntime`. Bundles three sources: `NSRunningApplication`
/// for quit/hide, `FullScreenToggler` (AX) for fullscreen, and the existing
/// `ActionExecutor` for the user's per-app custom chip.
public struct NSWorkspaceArcRuntime: ArcRuntime {
    private let actionExecutor: ActionExecutor

    public init(actionExecutor: ActionExecutor = .live()) {
        self.actionExecutor = actionExecutor
    }

    internal struct ArcProcessCandidate: Equatable, Sendable {
        let processIdentifier: pid_t
        let isTerminated: Bool
        let activationPolicy: NSApplication.ActivationPolicy
    }

    /// Selects Action Arc target processes for `bundleID`:
    /// - Rejects blank targets and Halo's own bundle ID (case-insensitively).
    /// - Excludes terminated processes, invalid PIDs (`<= 0`), and `.prohibited`
    ///   background daemons/helpers.
    /// - Prefers all live `.regular` instances (preserving order), falling back
    ///   to all live `.accessory` instances when no `.regular` instance exists.
    internal static func selectTargets(
        bundleID: String,
        selfBundleID: String?,
        candidates: [ArcProcessCandidate]
    ) -> [ArcProcessCandidate] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selfID.isEmpty,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return []
        }
        let live = candidates.filter {
            !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy != .prohibited
        }
        let regular = live.filter { $0.activationPolicy == .regular }
        if !regular.isEmpty {
            return regular
        }
        return live.filter { $0.activationPolicy == .accessory }
    }

    public func quit(bundleID: String) -> Bool {
        let targets = targetRunningApps(for: bundleID)
        guard !targets.isEmpty else { return false }
        return targets.map { $0.terminate() }.contains(true)
    }

    public func hide(bundleID: String) -> Bool {
        let targets = targetRunningApps(for: bundleID)
        guard !targets.isEmpty else { return false }
        return targets.map { $0.hide() }.contains(true)
    }

    /// Dispatches the AX toggle off the calling thread and reports success
    /// optimistically: `true` once dispatched, `false` when AX is untrusted
    /// or the app isn't running. Never blocks the main thread on AX IPC.
    public func toggleFullscreen(bundleID: String) -> Bool {
        guard AXPermissionGate.isTrusted,
              let app = targetRunningApps(for: bundleID).first
        else { return false }
        FullScreenToggler.toggleAsync(forPID: app.processIdentifier)
        return true
    }

    public func executeCustom(_ action: HaloAction, forBundleID bundleID: String) -> ActionOutcome {
        actionExecutor.execute(action, forBundleID: bundleID)
    }

    private func targetRunningApps(for bundleID: String) -> [NSRunningApplication] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: trimmed)
        guard !running.isEmpty else { return [] }
        let candidates = running.map {
            ArcProcessCandidate(
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        let selected = Self.selectTargets(
            bundleID: trimmed,
            selfBundleID: Bundle.main.bundleIdentifier,
            candidates: candidates
        )
        guard !selected.isEmpty else { return [] }
        var appsByPID: [pid_t: NSRunningApplication] = [:]
        appsByPID.reserveCapacity(running.count)
        for (app, candidate) in zip(running, candidates)
            where !candidate.isTerminated
                && candidate.processIdentifier > 0
                && candidate.activationPolicy != .prohibited {
            if appsByPID[candidate.processIdentifier] == nil {
                appsByPID[candidate.processIdentifier] = app
            }
        }
        return selected.compactMap { appsByPID[$0.processIdentifier] }
    }
}

extension NSRunningApplication {
    /// Picks the live `.regular` process with a valid BSD PID for `bundleID`
    /// when available, falling back to any non-terminated process with a valid
    /// PID so background helper processes or exiting instances never hijack
    /// Action Arc fullscreen queries, toggles, or window lists.
    public static func haloLiveInstance(forBundleID bundleID: String) -> NSRunningApplication? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return running.first(where: { !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy == .regular })
            ?? running.first(where: { !$0.isTerminated && $0.processIdentifier > 0 })
    }
}

extension ArcExecutor {
    /// Factory for the production macOS runtime.
    public static func live() -> ArcExecutor {
        ArcExecutor(runtime: NSWorkspaceArcRuntime())
    }
}
