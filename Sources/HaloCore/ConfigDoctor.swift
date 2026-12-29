import Foundation

/// High-level issue categories reported by `ConfigDoctor`.
public enum ConfigDoctorCategory: String, CaseIterable, Hashable, Sendable {
    case missingPinnedApps
    case duplicatePins
    case staleOverflowPins
    case missingTriggers
    case conflictingTriggers
    case missingActionTargets
    case missingWhitelistApps
    case brokenActionPayloads
}

/// Individual configuration issue discovered by `ConfigDoctor.diagnose`.
public enum ConfigDoctorFinding: Equatable, Hashable, Sendable, Identifiable {
    case missingPinnedApp(profileID: UUID, profileName: String, slotIndex: Int, bundleID: String)
    case duplicatePin(profileID: UUID, profileName: String, slotIndices: [Int], bundleID: String)
    case staleOverflowPin(profileID: UUID, profileName: String, bundleID: String)
    case missingTrigger(profileID: UUID, profileName: String, bundleID: String)
    case conflictingAppTrigger(profileID: UUID, profileName: String, ownerProfileName: String, bundleID: String)
    case conflictingDisplayTrigger(profileID: UUID, profileName: String, ownerProfileName: String, trigger: ProfileDisplayTrigger)
    case missingActionTarget(bundleID: String)
    case missingWhitelistApp(bundleID: String)
    case brokenActionPayload(bundleID: String, actionID: UUID, actionLabel: String, kind: HaloActionKind)

    public var id: String {
        switch self {
        case .missingPinnedApp(let profileID, _, let slotIndex, let bundleID):
            return "missingPin:\(profileID.uuidString):\(slotIndex):\(bundleID)"
        case .duplicatePin(let profileID, _, let slotIndices, let bundleID):
            let indices = slotIndices.map(String.init).joined(separator: ",")
            return "duplicatePin:\(profileID.uuidString):\(indices):\(bundleID)"
        case .staleOverflowPin(let profileID, _, let bundleID):
            return "staleOverflow:\(profileID.uuidString):\(bundleID)"
        case .missingTrigger(let profileID, _, let bundleID):
            return "missingTrigger:\(profileID.uuidString):\(bundleID)"
        case .conflictingAppTrigger(let profileID, _, _, let bundleID):
            return "conflictingAppTrigger:\(profileID.uuidString):\(bundleID)"
        case .conflictingDisplayTrigger(let profileID, _, _, let trigger):
            return "conflictingDisplayTrigger:\(profileID.uuidString):\(trigger.rawValue)"
        case .missingActionTarget(let bundleID):
            return "missingAction:\(bundleID)"
        case .missingWhitelistApp(let bundleID):
            return "missingWhitelist:\(bundleID)"
        case .brokenActionPayload(let bundleID, let actionID, _, _):
            return "brokenAction:\(bundleID):\(actionID.uuidString)"
        }
    }

    public var category: ConfigDoctorCategory {
        switch self {
        case .missingPinnedApp:    return .missingPinnedApps
        case .duplicatePin:        return .duplicatePins
        case .staleOverflowPin:    return .staleOverflowPins
        case .missingTrigger:      return .missingTriggers
        case .conflictingAppTrigger, .conflictingDisplayTrigger:
            return .conflictingTriggers
        case .missingActionTarget: return .missingActionTargets
        case .missingWhitelistApp: return .missingWhitelistApps
        case .brokenActionPayload: return .brokenActionPayloads
        }
    }

    public var bundleID: String {
        switch self {
        case .missingPinnedApp(_, _, _, let bundleID): return bundleID
        case .duplicatePin(_, _, _, let bundleID):     return bundleID
        case .staleOverflowPin(_, _, let bundleID):    return bundleID
        case .missingTrigger(_, _, let bundleID):            return bundleID
        case .conflictingAppTrigger(_, _, _, let bundleID):  return bundleID
        case .conflictingDisplayTrigger:                     return ""
        case .missingActionTarget(let bundleID):             return bundleID
        case .missingWhitelistApp(let bundleID):       return bundleID
        case .brokenActionPayload(let bundleID, _, _, _): return bundleID
        }
    }
}

/// Aggregated result of an offline configuration audit.
public struct ConfigDoctorReport: Equatable, Sendable {
    public let findings: [ConfigDoctorFinding]

    public init(findings: [ConfigDoctorFinding]) {
        self.findings = findings
    }

    public var isHealthy: Bool { findings.isEmpty }
    public var issueCount: Int { findings.count }

    public func findings(in category: ConfigDoctorCategory) -> [ConfigDoctorFinding] {
        findings.filter { $0.category == category }
    }

    public var nonEmptyCategories: [ConfigDoctorCategory] {
        ConfigDoctorCategory.allCases.filter { category in
            findings.contains { $0.category == category }
        }
    }
}

/// Counts of entries cleaned up by `ConfigDoctor.applyCleanup`.
public struct ConfigDoctorCleanupResult: Equatable, Sendable {
    public let clearedMissingPins: Int
    public let deduplicatedPins: Int
    public let removedOverflowPins: Int
    public let removedActionTargets: Int
    public let removedWhitelistEntries: Int
    public let removedBrokenActions: Int
    public let removedTriggers: Int
    public let resolvedTriggerConflicts: Int

    public init(
        clearedMissingPins: Int,
        deduplicatedPins: Int,
        removedOverflowPins: Int,
        removedActionTargets: Int,
        removedWhitelistEntries: Int,
        removedBrokenActions: Int = 0,
        removedTriggers: Int = 0,
        resolvedTriggerConflicts: Int = 0
    ) {
        self.clearedMissingPins = clearedMissingPins
        self.deduplicatedPins = deduplicatedPins
        self.removedOverflowPins = removedOverflowPins
        self.removedActionTargets = removedActionTargets
        self.removedWhitelistEntries = removedWhitelistEntries
        self.removedBrokenActions = removedBrokenActions
        self.removedTriggers = removedTriggers
        self.resolvedTriggerConflicts = resolvedTriggerConflicts
    }

    public var totalFixed: Int {
        clearedMissingPins
            + deduplicatedPins
            + removedOverflowPins
            + removedActionTargets
            + removedWhitelistEntries
            + removedBrokenActions
            + removedTriggers
            + resolvedTriggerConflicts
    }
}

/// Pure, offline configuration auditor and safe cleanup engine.
/// Inspects profiles, per-app actions, and whitelist entries against
/// injectable `isAppInstalled` / `doesPathExist` predicates so it remains
/// completely UI-free and deterministically testable.
public enum ConfigDoctor {
    public static func diagnose(
        profiles: [BindingProfile],
        actions: [String: [HaloAction]],
        whitelist: [String],
        isAppInstalled: (String) -> Bool,
        doesPathExist: (String) -> Bool = { _ in true },
        isCancelled: () -> Bool = { false }
    ) -> ConfigDoctorReport {
        if isCancelled() { return ConfigDoctorReport(findings: []) }

        var findings: [ConfigDoctorFinding] = []
        var ownedAppTriggers: [String: String] = [:]
        var ownedDisplayTriggers: [ProfileDisplayTrigger: String] = [:]

        for profile in profiles {
            if isCancelled() { return ConfigDoctorReport(findings: []) }

            // 1. Missing pinned apps + duplicate pin tracking
            var slotsByBundleID: [String: [Int]] = [:]
            var pinOrder: [String] = []
            var activePinnedSet: Set<String> = []

            for (slotIndex, maybeBundleID) in profile.pinnedBundleIDs.enumerated() {
                if isCancelled() { return ConfigDoctorReport(findings: []) }
                guard let bundleID = normalizedBundleID(maybeBundleID) else { continue }
                activePinnedSet.insert(bundleID)

                if !isAppInstalled(bundleID) {
                    findings.append(.missingPinnedApp(
                        profileID: profile.id,
                        profileName: profile.name,
                        slotIndex: slotIndex,
                        bundleID: bundleID
                    ))
                } else {
                    if slotsByBundleID[bundleID] == nil {
                        pinOrder.append(bundleID)
                    }
                    slotsByBundleID[bundleID, default: []].append(slotIndex)
                }
            }

            // 2. Duplicate pins within the same profile (preserving first-seen order)
            for bundleID in pinOrder {
                if isCancelled() { return ConfigDoctorReport(findings: []) }
                guard let indices = slotsByBundleID[bundleID], indices.count > 1 else { continue }
                findings.append(.duplicatePin(
                    profileID: profile.id,
                    profileName: profile.name,
                    slotIndices: indices,
                    bundleID: bundleID
                ))
            }

            // 3. Stale overflow pins (uninstalled OR already pinned in the active wheel)
            var reportedStaleOverflow: Set<String> = []
            for rawBundleID in profile.overflowPinnedBundleIDs {
                if isCancelled() { return ConfigDoctorReport(findings: []) }
                guard let bundleID = normalizedBundleID(rawBundleID) else { continue }
                let isStale = !isAppInstalled(bundleID) || activePinnedSet.contains(bundleID)
                if isStale, reportedStaleOverflow.insert(bundleID).inserted {
                    findings.append(.staleOverflowPin(
                        profileID: profile.id,
                        profileName: profile.name,
                        bundleID: bundleID
                    ))
                }
            }

            // 4. Missing & conflicting auto-switch trigger apps (preserving order, deduped per profile)
            var reportedMissingTriggers: Set<String> = []
            var seenInstalledTriggers: Set<String> = []
            for rawBundleID in profile.triggerBundleIDs {
                if isCancelled() { return ConfigDoctorReport(findings: []) }
                guard let bundleID = normalizedBundleID(rawBundleID) else { continue }
                if !isAppInstalled(bundleID) {
                    if reportedMissingTriggers.insert(bundleID).inserted {
                        findings.append(.missingTrigger(
                            profileID: profile.id,
                            profileName: profile.name,
                            bundleID: bundleID
                        ))
                    }
                } else if seenInstalledTriggers.insert(bundleID).inserted {
                    if let ownerProfileName = ownedAppTriggers[bundleID] {
                        findings.append(.conflictingAppTrigger(
                            profileID: profile.id,
                            profileName: profile.name,
                            ownerProfileName: ownerProfileName,
                            bundleID: bundleID
                        ))
                    } else {
                        ownedAppTriggers[bundleID] = profile.name
                    }
                }
            }

            // 4b. Conflicting display auto-switch triggers (first profile wins)
            if isCancelled() { return ConfigDoctorReport(findings: []) }
            if profile.displayTrigger != .any {
                if let ownerProfileName = ownedDisplayTriggers[profile.displayTrigger] {
                    findings.append(.conflictingDisplayTrigger(
                        profileID: profile.id,
                        profileName: profile.name,
                        ownerProfileName: ownerProfileName,
                        trigger: profile.displayTrigger
                    ))
                } else {
                    ownedDisplayTriggers[profile.displayTrigger] = profile.name
                }
            }
        }

        // 5. Orphaned Action Arc bindings, or broken folder/link payloads on
        //    installed apps (deterministic alphabetical order)
        var reportedMissingActions: Set<String> = []
        var reportedBrokenActionIDs: [String: Set<UUID>] = [:]
        for rawBundleID in actions.keys.sorted() {
            if isCancelled() { return ConfigDoctorReport(findings: []) }
            guard let list = actions[rawBundleID], !list.isEmpty,
                  let bundleID = normalizedBundleID(rawBundleID)
            else { continue }
            guard isAppInstalled(bundleID) else {
                if reportedMissingActions.insert(bundleID).inserted {
                    findings.append(.missingActionTarget(bundleID: bundleID))
                }
                continue
            }
            for action in list {
                if isCancelled() { return ConfigDoctorReport(findings: []) }
                guard isBrokenPayload(action, doesPathExist: doesPathExist) else { continue }
                if reportedBrokenActionIDs[bundleID, default: []].insert(action.id).inserted {
                    findings.append(.brokenActionPayload(
                        bundleID: bundleID,
                        actionID: action.id,
                        actionLabel: action.label,
                        kind: action.kind
                    ))
                }
            }
        }

        // 6. Missing whitelist apps (preserving list order, deduped)
        var reportedWhitelist: Set<String> = []
        for rawBundleID in whitelist {
            if isCancelled() { return ConfigDoctorReport(findings: []) }
            guard let bundleID = normalizedBundleID(rawBundleID) else { continue }
            if !isAppInstalled(bundleID), reportedWhitelist.insert(bundleID).inserted {
                findings.append(.missingWhitelistApp(bundleID: bundleID))
            }
        }

        if isCancelled() { return ConfigDoctorReport(findings: []) }
        return ConfigDoctorReport(findings: findings)
    }

    private static func normalizedBundleID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `.openFolder` paths are resolved the same way `ActionExecutor` does
    /// (`ActionExecutor.folderURL(from:)`); `.openURL` payloads must parse via
    /// `ActionExecutor.linkURL`. Other kinds are never flagged here.
    private static func isBrokenPayload(
        _ action: HaloAction,
        doesPathExist: (String) -> Bool
    ) -> Bool {
        switch action.kind {
        case .openFolder:
            guard let url = ActionExecutor.folderURL(from: action.payload) else { return true }
            return !doesPathExist(url.path)
        case .openURL:
            return ActionExecutor.linkURL(from: action.payload) == nil
        case .keyboardShortcut, .runShortcut, .appleScript:
            return false
        }
    }

    /// Convenience wrapper that inspects `AppPreferences` directly.
    @MainActor
    public static func diagnose(
        preferences prefs: AppPreferences,
        isAppInstalled: (String) -> Bool,
        doesPathExist: (String) -> Bool = { _ in true },
        isCancelled: () -> Bool = { false }
    ) -> ConfigDoctorReport {
        diagnose(
            profiles: prefs.profiles,
            actions: prefs.allActionBindings,
            whitelist: prefs.whitelistedBundleIDs,
            isAppInstalled: isAppInstalled,
            doesPathExist: doesPathExist,
            isCancelled: isCancelled
        )
    }

    private static let installDependentCategories: Set<ConfigDoctorCategory> = [
        .missingPinnedApps,
        .staleOverflowPins,
        .missingTriggers,
        .missingActionTargets,
        .missingWhitelistApps,
    ]

    /// Returns normalized, deduplicated bundle IDs (preserving report order)
    /// from findings in `report` belonging to install-dependent categories
    /// included in `categories`.
    public static func candidateInstallCheckBundleIDs(
        in report: ConfigDoctorReport,
        categories: Set<ConfigDoctorCategory>
    ) -> [String] {
        let activeCategories = categories.intersection(installDependentCategories)
        guard !activeCategories.isEmpty else { return [] }

        var seen = Set<String>()
        var result: [String] = []
        for finding in report.findings {
            guard activeCategories.contains(finding.category),
                  let normalized = normalizedBundleID(finding.bundleID)
            else { continue }
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    /// Safely remove broken/stale entries reported in `report` from `prefs`,
    /// scoped to `categories` (defaults to all categories). Valid pins,
    /// overflow entries, actions, whitelist apps, and identity overrides are
    /// left untouched. When `isAppInstalled` / `doesPathExist` are supplied,
    /// install- and path-dependent findings are re-verified against live state
    /// before removal. Safe to call repeatedly (idempotent).
    @MainActor
    @discardableResult
    public static func applyCleanup(
        report: ConfigDoctorReport,
        categories: Set<ConfigDoctorCategory> = Set(ConfigDoctorCategory.allCases),
        to prefs: AppPreferences,
        isAppInstalled: ((String) -> Bool)? = nil,
        doesPathExist: ((String) -> Bool)? = nil
    ) -> ConfigDoctorCleanupResult {
        let installCheck = isAppInstalled ?? { _ in false }
        var clearedMissingPins = 0
        var deduplicatedPins = 0
        var removedOverflowPins = 0
        var removedActionTargets = 0
        var removedWhitelistEntries = 0
        var removedBrokenActions = 0
        var removedTriggers = 0
        var resolvedTriggerConflicts = 0

        let wantsMissingPins = categories.contains(.missingPinnedApps)
        let wantsDuplicates = categories.contains(.duplicatePins)
        let wantsStaleOverflow = categories.contains(.staleOverflowPins)
        let wantsMissingTriggers = categories.contains(.missingTriggers)
        let wantsConflictingTriggers = categories.contains(.conflictingTriggers)

        if wantsMissingPins || wantsDuplicates || wantsStaleOverflow || wantsMissingTriggers || wantsConflictingTriggers {
            prefs.mutateProfiles { profiles in
                var changed = false

                if wantsMissingPins {
                    for finding in report.findings {
                        guard case .missingPinnedApp(let profileID, _, let slotIndex, let bundleID) = finding,
                              let normalizedTarget = normalizedBundleID(bundleID),
                              !installCheck(normalizedTarget),
                              let idx = profiles.firstIndex(where: { $0.id == profileID }),
                              profiles[idx].pinnedBundleIDs.indices.contains(slotIndex),
                              normalizedBundleID(profiles[idx].pinnedBundleIDs[slotIndex]) == normalizedTarget
                        else { continue }
                        profiles[idx].pinnedBundleIDs[slotIndex] = nil
                        clearedMissingPins += 1
                        changed = true
                    }
                }

                if wantsDuplicates {
                    for finding in report.findings {
                        guard case .duplicatePin(let profileID, _, _, let bundleID) = finding,
                              let normalizedTarget = normalizedBundleID(bundleID),
                              let idx = profiles.firstIndex(where: { $0.id == profileID })
                        else { continue }
                        let liveMatchingSlots = profiles[idx].pinnedBundleIDs.enumerated().compactMap { slotIndex, entry -> Int? in
                            normalizedBundleID(entry) == normalizedTarget ? slotIndex : nil
                        }
                        guard liveMatchingSlots.count >= 2, let keptSlot = liveMatchingSlots.first else { continue }
                        if let current = profiles[idx].pinnedBundleIDs[keptSlot],
                           current != normalizedTarget {
                            profiles[idx].pinnedBundleIDs[keptSlot] = normalizedTarget
                            changed = true
                        }
                        for duplicateSlot in liveMatchingSlots.dropFirst() {
                            profiles[idx].pinnedBundleIDs[duplicateSlot] = nil
                            deduplicatedPins += 1
                            changed = true
                        }
                    }
                }

                if wantsStaleOverflow {
                    var staleByProfile: [UUID: Set<String>] = [:]
                    for finding in report.findings {
                        guard case .staleOverflowPin(let profileID, _, let bundleID) = finding,
                              let normalized = normalizedBundleID(bundleID)
                        else { continue }
                        staleByProfile[profileID, default: []].insert(normalized)
                    }

                    for (profileID, staleBundleIDs) in staleByProfile {
                        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { continue }
                        let liveVisiblePinned = Set(profiles[idx].pinnedBundleIDs.compactMap(normalizedBundleID))
                        let before = profiles[idx].overflowPinnedBundleIDs
                        let after = before.filter { entry in
                            guard let normalized = normalizedBundleID(entry) else { return true }
                            guard staleBundleIDs.contains(normalized) else { return true }
                            let stillStale = liveVisiblePinned.contains(normalized) || !installCheck(normalized)
                            return !stillStale
                        }
                        if after.count != before.count {
                            profiles[idx].overflowPinnedBundleIDs = after
                            removedOverflowPins += (before.count - after.count)
                            changed = true
                        }
                    }
                }

                if wantsMissingTriggers {
                    var missingByProfile: [UUID: Set<String>] = [:]
                    for finding in report.findings {
                        guard case .missingTrigger(let profileID, _, let bundleID) = finding,
                              let normalized = normalizedBundleID(bundleID),
                              !installCheck(normalized)
                        else { continue }
                        missingByProfile[profileID, default: []].insert(normalized)
                    }

                    for (profileID, missingBundleIDs) in missingByProfile {
                        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { continue }
                        let before = profiles[idx].triggerBundleIDs
                        var removed = 0
                        var trimmedAny = false
                        var after: [String] = []
                        after.reserveCapacity(before.count)
                        for entry in before {
                            guard let normalized = normalizedBundleID(entry) else {
                                after.append(entry)
                                continue
                            }
                            if missingBundleIDs.contains(normalized) {
                                removed += 1
                            } else {
                                if normalized != entry { trimmedAny = true }
                                after.append(normalized)
                            }
                        }
                        if removed > 0 || trimmedAny {
                            profiles[idx].triggerBundleIDs = after
                            removedTriggers += removed
                            changed = true
                        }
                    }
                }

                if wantsConflictingTriggers {
                    var conflictingAppsByProfile: [UUID: Set<String>] = [:]
                    var conflictingDisplayByProfile: [UUID: Set<ProfileDisplayTrigger>] = [:]

                    for finding in report.findings {
                        switch finding {
                        case .conflictingAppTrigger(let profileID, _, _, let bundleID):
                            if let normalized = normalizedBundleID(bundleID) {
                                conflictingAppsByProfile[profileID, default: []].insert(normalized)
                            }
                        case .conflictingDisplayTrigger(let profileID, _, _, let trigger):
                            if trigger != .any {
                                conflictingDisplayByProfile[profileID, default: []].insert(trigger)
                            }
                        default:
                            continue
                        }
                    }

                    for idx in profiles.indices {
                        let profileID = profiles[idx].id

                        if let conflictingBundleIDs = conflictingAppsByProfile[profileID] {
                            let earlierAppTriggers = Set(
                                profiles[0..<idx].flatMap { $0.triggerBundleIDs.compactMap(normalizedBundleID) }
                            )
                            let liveConflicting = conflictingBundleIDs.intersection(earlierAppTriggers)
                            if !liveConflicting.isEmpty {
                                let before = profiles[idx].triggerBundleIDs
                                var removed = 0
                                var after: [String] = []
                                after.reserveCapacity(before.count)
                                for entry in before {
                                    guard let normalized = normalizedBundleID(entry) else {
                                        after.append(entry)
                                        continue
                                    }
                                    if liveConflicting.contains(normalized) {
                                        removed += 1
                                    } else {
                                        after.append(normalized)
                                    }
                                }
                                if removed > 0 {
                                    profiles[idx].triggerBundleIDs = after
                                    resolvedTriggerConflicts += removed
                                    changed = true
                                }
                            }
                        }

                        if let conflictingTriggers = conflictingDisplayByProfile[profileID] {
                            let liveDisplayTrigger = profiles[idx].displayTrigger
                            if liveDisplayTrigger != .any,
                               conflictingTriggers.contains(liveDisplayTrigger),
                               profiles[0..<idx].contains(where: { $0.displayTrigger == liveDisplayTrigger }) {
                                profiles[idx].displayTrigger = .any
                                resolvedTriggerConflicts += 1
                                changed = true
                            }
                        }
                    }
                }

                return changed
            }
        }

        var actionUpdates: [String: [HaloAction]] = [:]

        if categories.contains(.missingActionTargets) {
            for finding in report.findings {
                guard case .missingActionTarget(let bundleID) = finding,
                      let normalized = normalizedBundleID(bundleID),
                      !installCheck(normalized),
                      actionUpdates[normalized] == nil
                else { continue }
                if !prefs.actions(forBundleID: normalized).isEmpty {
                    actionUpdates[normalized] = []
                    removedActionTargets += 1
                }
            }
        }

        if categories.contains(.brokenActionPayloads) {
            let pathExists = doesPathExist ?? { _ in false }
            var brokenByBundleID: [String: [UUID: HaloActionKind]] = [:]
            for finding in report.findings {
                guard case .brokenActionPayload(let bundleID, let actionID, _, let kind) = finding,
                      let normalized = normalizedBundleID(bundleID)
                else { continue }
                brokenByBundleID[normalized, default: [:]][actionID] = kind
            }
            for bundleID in brokenByBundleID.keys.sorted() {
                guard actionUpdates[bundleID] == nil,
                      let broken = brokenByBundleID[bundleID]
                else { continue }
                let before = prefs.actions(forBundleID: bundleID)
                let after = before.filter { action in
                    guard broken[action.id] == action.kind else { return true }
                    return !isBrokenPayload(action, doesPathExist: pathExists)
                }
                if after.count != before.count {
                    actionUpdates[bundleID] = after
                    removedBrokenActions += before.count - after.count
                }
            }
        }

        if !actionUpdates.isEmpty {
            prefs.setActionsBatch(actionUpdates)
        }

        if categories.contains(.missingWhitelistApps) {
            let missingSet = Set(report.findings.compactMap { finding -> String? in
                guard case .missingWhitelistApp(let bundleID) = finding,
                      let normalized = normalizedBundleID(bundleID),
                      !installCheck(normalized)
                else { return nil }
                return normalized
            })
            if !missingSet.isEmpty {
                let before = prefs.whitelistedBundleIDs
                let after = before.filter { entry in
                    guard let normalized = normalizedBundleID(entry) else { return true }
                    return !missingSet.contains(normalized)
                }
                if after.count != before.count {
                    prefs.whitelistedBundleIDs = after
                    removedWhitelistEntries = before.count - after.count
                }
            }
        }

        let result = ConfigDoctorCleanupResult(
            clearedMissingPins: clearedMissingPins,
            deduplicatedPins: deduplicatedPins,
            removedOverflowPins: removedOverflowPins,
            removedActionTargets: removedActionTargets,
            removedWhitelistEntries: removedWhitelistEntries,
            removedBrokenActions: removedBrokenActions,
            removedTriggers: removedTriggers,
            resolvedTriggerConflicts: resolvedTriggerConflicts
        )

        if result.totalFixed > 0 {
            HaloLog.settings.info(
                "Config Doctor cleaned up \(result.totalFixed) issue(s) " +
                "(missingPins: \(clearedMissingPins), duplicates: \(deduplicatedPins), " +
                "overflow: \(removedOverflowPins), triggers: \(removedTriggers), " +
                "triggerConflicts: \(resolvedTriggerConflicts), " +
                "actions: \(removedActionTargets), whitelist: \(removedWhitelistEntries), " +
                "brokenActions: \(removedBrokenActions))"
            )
        }

        return result
    }
}

/// Pure interaction policy for `ConfigDoctorSheet` dismissal and rescanning.
public enum ConfigDoctorSheetInteractionPolicy {
    public static func canDismissSheet(
        isApplyingCleanup: Bool,
        hasPendingCleanup: Bool
    ) -> Bool {
        !isApplyingCleanup && !hasPendingCleanup
    }

    public static func canRescan(
        canRunDoctorScan: Bool,
        isScanning: Bool,
        isApplyingCleanup: Bool,
        hasPendingCleanup: Bool
    ) -> Bool {
        canRunDoctorScan && !isScanning && !isApplyingCleanup && !hasPendingCleanup
    }
}
