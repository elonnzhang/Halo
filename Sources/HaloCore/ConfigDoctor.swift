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
        doesPathExist: (String) -> Bool = { _ in true }
    ) -> ConfigDoctorReport {
        var findings: [ConfigDoctorFinding] = []
        var ownedAppTriggers: [String: String] = [:]
        var ownedDisplayTriggers: [ProfileDisplayTrigger: String] = [:]

        for profile in profiles {
            // 1. Missing pinned apps + duplicate pin tracking
            var slotsByBundleID: [String: [Int]] = [:]
            var pinOrder: [String] = []
            var activePinnedSet: Set<String> = []

            for (slotIndex, maybeBundleID) in profile.pinnedBundleIDs.enumerated() {
                guard let bundleID = maybeBundleID else { continue }
                activePinnedSet.insert(bundleID)
                if slotsByBundleID[bundleID] == nil {
                    pinOrder.append(bundleID)
                }
                slotsByBundleID[bundleID, default: []].append(slotIndex)

                if !isAppInstalled(bundleID) {
                    findings.append(.missingPinnedApp(
                        profileID: profile.id,
                        profileName: profile.name,
                        slotIndex: slotIndex,
                        bundleID: bundleID
                    ))
                }
            }

            // 2. Duplicate pins within the same profile (preserving first-seen order)
            for bundleID in pinOrder {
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
            for bundleID in profile.overflowPinnedBundleIDs {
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
            for bundleID in profile.triggerBundleIDs {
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
        for bundleID in actions.keys.sorted() {
            guard let list = actions[bundleID], !list.isEmpty else { continue }
            guard isAppInstalled(bundleID) else {
                findings.append(.missingActionTarget(bundleID: bundleID))
                continue
            }
            for action in list where isBrokenPayload(action, doesPathExist: doesPathExist) {
                findings.append(.brokenActionPayload(
                    bundleID: bundleID,
                    actionID: action.id,
                    actionLabel: action.label,
                    kind: action.kind
                ))
            }
        }

        // 6. Missing whitelist apps (preserving list order, deduped)
        var reportedWhitelist: Set<String> = []
        for bundleID in whitelist {
            if !isAppInstalled(bundleID), reportedWhitelist.insert(bundleID).inserted {
                findings.append(.missingWhitelistApp(bundleID: bundleID))
            }
        }

        return ConfigDoctorReport(findings: findings)
    }

    /// `.openFolder` paths are resolved the same way `ActionExecutor` does
    /// (trimmed, `~` expanded); `.openURL` payloads must parse via
    /// `ActionExecutor.linkURL`. Other kinds are never flagged here.
    private static func isBrokenPayload(
        _ action: HaloAction,
        doesPathExist: (String) -> Bool
    ) -> Bool {
        switch action.kind {
        case .openFolder:
            let trimmed = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = (trimmed as NSString).expandingTildeInPath
            return path.isEmpty || !doesPathExist(path)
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
        doesPathExist: (String) -> Bool = { _ in true }
    ) -> ConfigDoctorReport {
        diagnose(
            profiles: prefs.profiles,
            actions: prefs.allActionBindings,
            whitelist: prefs.whitelistedBundleIDs,
            isAppInstalled: isAppInstalled,
            doesPathExist: doesPathExist
        )
    }

    /// Safely remove broken/stale entries reported in `report` from `prefs`,
    /// scoped to `categories` (defaults to all categories). Valid pins,
    /// overflow entries, actions, whitelist apps, and identity overrides are
    /// left untouched. Safe to call repeatedly (idempotent).
    @MainActor
    @discardableResult
    public static func applyCleanup(
        report: ConfigDoctorReport,
        categories: Set<ConfigDoctorCategory> = Set(ConfigDoctorCategory.allCases),
        to prefs: AppPreferences
    ) -> ConfigDoctorCleanupResult {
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
                              let idx = profiles.firstIndex(where: { $0.id == profileID }),
                              profiles[idx].pinnedBundleIDs.indices.contains(slotIndex),
                              profiles[idx].pinnedBundleIDs[slotIndex] == bundleID
                        else { continue }
                        profiles[idx].pinnedBundleIDs[slotIndex] = nil
                        clearedMissingPins += 1
                        changed = true
                    }
                }

                if wantsDuplicates {
                    for finding in report.findings {
                        guard case .duplicatePin(let profileID, _, let slotIndices, let bundleID) = finding,
                              let idx = profiles.firstIndex(where: { $0.id == profileID })
                        else { continue }
                        for duplicateSlot in slotIndices.dropFirst() {
                            guard profiles[idx].pinnedBundleIDs.indices.contains(duplicateSlot),
                                  profiles[idx].pinnedBundleIDs[duplicateSlot] == bundleID
                            else { continue }
                            profiles[idx].pinnedBundleIDs[duplicateSlot] = nil
                            deduplicatedPins += 1
                            changed = true
                        }
                    }
                }

                if wantsStaleOverflow {
                    var staleByProfile: [UUID: Set<String>] = [:]
                    for finding in report.findings {
                        guard case .staleOverflowPin(let profileID, _, let bundleID) = finding else { continue }
                        staleByProfile[profileID, default: []].insert(bundleID)
                    }

                    for (profileID, staleBundleIDs) in staleByProfile {
                        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { continue }
                        let before = profiles[idx].overflowPinnedBundleIDs
                        let after = before.filter { !staleBundleIDs.contains($0) }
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
                        guard case .missingTrigger(let profileID, _, let bundleID) = finding else { continue }
                        missingByProfile[profileID, default: []].insert(bundleID)
                    }

                    for (profileID, missingBundleIDs) in missingByProfile {
                        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { continue }
                        let before = profiles[idx].triggerBundleIDs
                        let after = before.filter { !missingBundleIDs.contains($0) }
                        if after.count != before.count {
                            profiles[idx].triggerBundleIDs = after
                            removedTriggers += (before.count - after.count)
                            changed = true
                        }
                    }
                }

                if wantsConflictingTriggers {
                    var conflictingAppsByProfile: [UUID: Set<String>] = [:]
                    var conflictingDisplayByProfile: [UUID: ProfileDisplayTrigger] = [:]

                    for finding in report.findings {
                        switch finding {
                        case .conflictingAppTrigger(let profileID, _, _, let bundleID):
                            conflictingAppsByProfile[profileID, default: []].insert(bundleID)
                        case .conflictingDisplayTrigger(let profileID, _, _, let trigger):
                            conflictingDisplayByProfile[profileID] = trigger
                        default:
                            continue
                        }
                    }

                    for (profileID, conflictingBundleIDs) in conflictingAppsByProfile {
                        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { continue }
                        let before = profiles[idx].triggerBundleIDs
                        let after = before.filter { !conflictingBundleIDs.contains($0) }
                        if after.count != before.count {
                            profiles[idx].triggerBundleIDs = after
                            resolvedTriggerConflicts += (before.count - after.count)
                            changed = true
                        }
                    }

                    for (profileID, trigger) in conflictingDisplayByProfile {
                        guard trigger != .any,
                              let idx = profiles.firstIndex(where: { $0.id == profileID }),
                              profiles[idx].displayTrigger == trigger
                        else { continue }
                        profiles[idx].displayTrigger = .any
                        resolvedTriggerConflicts += 1
                        changed = true
                    }
                }

                return changed
            }
        }

        if categories.contains(.missingActionTargets) {
            for finding in report.findings {
                guard case .missingActionTarget(let bundleID) = finding else { continue }
                if !prefs.actions(forBundleID: bundleID).isEmpty {
                    prefs.setActions([], forBundleID: bundleID)
                    removedActionTargets += 1
                }
            }
        }

        if categories.contains(.brokenActionPayloads) {
            var brokenByBundleID: [String: [UUID: HaloActionKind]] = [:]
            for finding in report.findings {
                guard case .brokenActionPayload(let bundleID, let actionID, _, let kind) = finding else { continue }
                brokenByBundleID[bundleID, default: [:]][actionID] = kind
            }
            for bundleID in brokenByBundleID.keys.sorted() {
                guard let broken = brokenByBundleID[bundleID] else { continue }
                let before = prefs.actions(forBundleID: bundleID)
                let after = before.filter { broken[$0.id] != $0.kind }
                if after.count != before.count {
                    prefs.setActions(after, forBundleID: bundleID)
                    removedBrokenActions += before.count - after.count
                }
            }
        }

        if categories.contains(.missingWhitelistApps) {
            let missingSet = Set(report.findings.compactMap { finding -> String? in
                if case .missingWhitelistApp(let bundleID) = finding { return bundleID }
                return nil
            })
            if !missingSet.isEmpty {
                let before = prefs.whitelistedBundleIDs
                let after = before.filter { !missingSet.contains($0) }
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
