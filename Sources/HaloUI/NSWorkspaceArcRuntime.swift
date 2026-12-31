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

    internal struct LiveRunningCandidate: Equatable, Sendable {
        let bundleIdentifier: String?
        let processIdentifier: pid_t
        let isTerminated: Bool
        let activationPolicy: NSApplication.ActivationPolicy
    }

    /// Extracts trimmed non-empty bundle identifiers for live, non-prohibited
    /// processes (`!isTerminated`, `processIdentifier > 0`, and
    /// `activationPolicy != .prohibited`), matching `haloLiveInstance(forBundleID:)`
    /// semantics in a single pass.
    internal static func liveRunningBundleIDs(
        from candidates: [LiveRunningCandidate]
    ) -> Set<String> {
        var ids: Set<String> = []
        ids.reserveCapacity(candidates.count)
        for candidate in candidates {
            guard !candidate.isTerminated,
                  candidate.processIdentifier > 0,
                  candidate.activationPolicy != .prohibited,
                  let raw = candidate.bundleIdentifier
            else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            ids.insert(trimmed)
        }
        return ids
    }

    /// Extracts trimmed, lowercased non-empty bundle identifier keys for live,
    /// non-prohibited processes (`!isTerminated`, `processIdentifier > 0`, and
    /// `activationPolicy != .prohibited`) for O(1) case-insensitive run-state checks.
    internal static func liveRunningBundleIDKeys(
        from candidates: [LiveRunningCandidate]
    ) -> Set<String> {
        var keys: Set<String> = []
        keys.reserveCapacity(candidates.count)
        for candidate in candidates {
            guard !candidate.isTerminated,
                  candidate.processIdentifier > 0,
                  candidate.activationPolicy != .prohibited,
                  let raw = candidate.bundleIdentifier
            else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            keys.insert(trimmed.lowercased())
        }
        return keys
    }

    /// Returns whether `bundleID` (trimmed, case-insensitively) is present in
    /// `normalizedKeys` (assumed lowercased). Returns `false` for blank IDs.
    public static func containsBundleID(
        _ bundleID: String,
        inNormalizedKeys normalizedKeys: Set<String>
    ) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return normalizedKeys.contains(trimmed.lowercased())
    }

    /// Removes all entries in `bundleIDs` whose trimmed value matches
    /// `bundleID`'s trimmed value case-insensitively. Safe no-op when
    /// `bundleID` is blank.
    public static func removingBundleID(
        _ bundleID: String,
        from bundleIDs: Set<String>
    ) -> Set<String> {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return bundleIDs }
        return bundleIDs.filter { entry in
            let entryTrimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entryTrimmed.isEmpty else { return true }
            return entryTrimmed.caseInsensitiveCompare(trimmed) != .orderedSame
        }
    }

    /// Pure candidate-matching helper mirroring `matchingRunningApplications(forTrimmedBundleID:)`:
    /// trims `bundleID`, returns `[]` when blank, prefers exact-case matches when at least one
    /// live non-prohibited exact-case candidate exists, and otherwise falls back to case-insensitive
    /// matching across `candidates`, skipping `nil` or blank candidate bundle IDs.
    internal static func matchingRunningCandidates(
        forBundleID bundleID: String,
        in candidates: [LiveRunningCandidate]
    ) -> [LiveRunningCandidate] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let exact = candidates.filter { $0.bundleIdentifier == trimmed }
        if exact.contains(where: {
            !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy != .prohibited
        }) {
            return exact
        }
        return candidates.filter { candidate in
            guard let raw = candidate.bundleIdentifier else { return false }
            let candidateID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return !candidateID.isEmpty
                && candidateID.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    /// Composes `matchingRunningCandidates(forBundleID:in:)` with `selectTargets(...)`
    /// so bundle-ID case-folding, self-exclusion, termination/PID filtering, and
    /// `.regular > .accessory > .prohibited` priority are deterministically testable.
    internal static func selectTargets(
        forBundleID bundleID: String,
        in candidates: [LiveRunningCandidate],
        selfBundleID: String?,
        selfPID: pid_t? = nil
    ) -> [LiveRunningCandidate] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let matched = matchingRunningCandidates(forBundleID: trimmed, in: candidates)
        guard !matched.isEmpty else { return [] }
        let processCandidates = matched.map {
            ArcProcessCandidate(
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        let selected = selectTargets(
            bundleID: trimmed,
            selfBundleID: selfBundleID,
            selfPID: selfPID,
            candidates: processCandidates
        )
        guard !selected.isEmpty else { return [] }
        var remaining = matched
        var result: [LiveRunningCandidate] = []
        result.reserveCapacity(selected.count)
        for target in selected {
            if let index = remaining.firstIndex(where: {
                $0.processIdentifier == target.processIdentifier
                    && $0.isTerminated == target.isTerminated
                    && $0.activationPolicy == target.activationPolicy
            }) {
                result.append(remaining.remove(at: index))
            }
        }
        return result
    }

    /// Composes `matchingRunningCandidates(forBundleID:in:)` with
    /// `selectLiveRunningTarget(bundleID:candidates:)` for deterministic testing
    /// of case-insensitive live-instance lookup.
    internal static func selectLiveRunningTarget(
        forBundleID bundleID: String,
        in candidates: [LiveRunningCandidate]
    ) -> LiveRunningCandidate? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let matched = matchingRunningCandidates(forBundleID: trimmed, in: candidates)
        guard !matched.isEmpty else { return nil }
        let processCandidates = matched.map {
            ArcProcessCandidate(
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        guard let selected = selectLiveRunningTarget(
            bundleID: trimmed,
            candidates: processCandidates
        ) else {
            return nil
        }
        return matched.first(where: {
            $0.processIdentifier == selected.processIdentifier
                && $0.isTerminated == selected.isTerminated
                && $0.activationPolicy == selected.activationPolicy
        })
    }

    /// Resolves running `NSRunningApplication` instances matching `trimmed`
    /// (assumed trimmed). Tries AppKit's exact-case fast path first and falls
    /// back to a case-insensitive scan of `NSWorkspace.shared.runningApplications`
    /// when no live non-prohibited exact-case match exists.
    public static func matchingRunningApplications(
        forTrimmedBundleID trimmed: String
    ) -> [NSRunningApplication] {
        guard !trimmed.isEmpty else { return [] }
        let exact = NSRunningApplication.runningApplications(withBundleIdentifier: trimmed)
        if exact.contains(where: {
            !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy != .prohibited
        }) {
            return exact
        }
        return NSWorkspace.shared.runningApplications.filter { app in
            guard let raw = app.bundleIdentifier else { return false }
            let candidateID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return !candidateID.isEmpty
                && candidateID.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    /// Selects Action Arc target processes for `bundleID`:
    /// - Rejects blank targets and Halo's own bundle ID (case-insensitively).
    /// - Excludes Halo's own process (`selfPID > 0 && candidate.processIdentifier == selfPID`),
    ///   terminated processes, invalid PIDs (`<= 0`), and `.prohibited`
    ///   background daemons/helpers.
    /// - Prefers all live `.regular` instances (preserving order), falling back
    ///   to all live `.accessory` instances when no `.regular` instance exists.
    internal static func selectTargets(
        bundleID: String,
        selfBundleID: String?,
        selfPID: pid_t? = nil,
        candidates: [ArcProcessCandidate]
    ) -> [ArcProcessCandidate] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selfID.isEmpty,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return []
        }
        let live = candidates.filter { candidate in
            if let selfPID, selfPID > 0, candidate.processIdentifier == selfPID {
                return false
            }
            return !candidate.isTerminated
                && candidate.processIdentifier > 0
                && candidate.activationPolicy != .prohibited
        }
        let regular = live.filter { $0.activationPolicy == .regular }
        if !regular.isEmpty {
            return regular
        }
        return live.filter { $0.activationPolicy == .accessory }
    }

    /// Selects the primary live running instance for `bundleID`:
    /// - Trims `bundleID` and returns `nil` when blank.
    /// - Excludes terminated processes, invalid PIDs (`<= 0`), and `.prohibited`
    ///   background daemons/helpers.
    /// - Prefers the first live `.regular` instance, falling back to the first
    ///   live `.accessory` instance (never `.prohibited`).
    /// Does not exclude Halo's own bundle ID because `haloLiveInstance` is a
    /// general process lookup.
    internal static func selectLiveRunningTarget(
        bundleID: String,
        candidates: [ArcProcessCandidate]
    ) -> ArcProcessCandidate? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let live = candidates.filter {
            !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy != .prohibited
        }
        return live.first(where: { $0.activationPolicy == .regular })
            ?? live.first(where: { $0.activationPolicy == .accessory })
    }

    /// Picks the primary live Action Arc target application for `bundleID`:
    /// trims `bundleID`, excludes Halo's own process (`selfPID`) and bundle ID
    /// (case-insensitively), excludes terminated / non-positive PID / `.prohibited`
    /// daemons, and prefers `.regular` before `.accessory`.
    public static func primaryArcTarget(
        forBundleID bundleID: String,
        selfBundleID: String? = Bundle.main.bundleIdentifier,
        selfPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> NSRunningApplication? {
        runningTargetApps(for: bundleID, selfBundleID: selfBundleID, selfPID: selfPID).first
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
        Self.runningTargetApps(
            for: bundleID,
            selfBundleID: Bundle.main.bundleIdentifier,
            selfPID: ProcessInfo.processInfo.processIdentifier
        )
    }

    private static func runningTargetApps(
        for bundleID: String,
        selfBundleID: String?,
        selfPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> [NSRunningApplication] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selfID.isEmpty,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return []
        }
        let running = matchingRunningApplications(forTrimmedBundleID: trimmed)
        guard !running.isEmpty else { return [] }
        let candidates = running.map {
            ArcProcessCandidate(
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        let selected = selectTargets(
            bundleID: trimmed,
            selfBundleID: selfBundleID,
            selfPID: selfPID,
            candidates: candidates
        )
        guard !selected.isEmpty else { return [] }
        var appsByPID: [pid_t: NSRunningApplication] = [:]
        appsByPID.reserveCapacity(running.count)
        for (app, candidate) in zip(running, candidates)
            where !(selfPID.map { $0 > 0 && candidate.processIdentifier == $0 } ?? false)
                && !candidate.isTerminated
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
    /// when available, falling back to a live `.accessory` process with a
    /// valid PID so `.prohibited` background helpers/daemons or exiting
    /// instances never hijack process lookups.
    public static func haloLiveInstance(forBundleID bundleID: String) -> NSRunningApplication? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let running = NSWorkspaceArcRuntime.matchingRunningApplications(forTrimmedBundleID: trimmed)
        guard !running.isEmpty else { return nil }
        let candidates = running.map {
            NSWorkspaceArcRuntime.ArcProcessCandidate(
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        guard let selected = NSWorkspaceArcRuntime.selectLiveRunningTarget(
            bundleID: trimmed,
            candidates: candidates
        ) else {
            return nil
        }
        return zip(running, candidates).first(where: {
            !$0.1.isTerminated
                && $0.1.processIdentifier == selected.processIdentifier
                && $0.1.activationPolicy == selected.activationPolicy
        })?.0
    }

    /// Single-pass snapshot of live bundle identifiers matching
    /// `haloLiveInstance(forBundleID:)` semantics: excludes terminated
    /// processes, invalid PIDs (`<= 0`), `.prohibited` background
    /// helpers/daemons, and nil or blank bundle identifiers.
    public static func haloLiveRunningBundleIDs(
        from apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> Set<String> {
        let candidates = apps.map {
            NSWorkspaceArcRuntime.LiveRunningCandidate(
                bundleIdentifier: $0.bundleIdentifier,
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        return NSWorkspaceArcRuntime.liveRunningBundleIDs(from: candidates)
    }

    /// Single-pass snapshot of trimmed, lowercased live bundle identifier keys
    /// matching `haloLiveInstance(forBundleID:)` semantics for O(1)
    /// case-insensitive run-state membership checks.
    public static func haloLiveRunningBundleIDKeys(
        from apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> Set<String> {
        let candidates = apps.map {
            NSWorkspaceArcRuntime.LiveRunningCandidate(
                bundleIdentifier: $0.bundleIdentifier,
                processIdentifier: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                activationPolicy: $0.activationPolicy
            )
        }
        return NSWorkspaceArcRuntime.liveRunningBundleIDKeys(from: candidates)
    }
}

extension ArcExecutor {
    /// Factory for the production macOS runtime.
    public static func live() -> ArcExecutor {
        ArcExecutor(runtime: NSWorkspaceArcRuntime())
    }
}
