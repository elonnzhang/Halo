import Foundation
import HaloCore

/// Pure, UI-free policy for normalizing, sorting, and probing app metadata
/// (bundle IDs and localized display names) in Settings editors without
/// poisoning caches with raw bundle ID placeholders or triggering hash-order
/// `.task(id:)` churn.
public enum SettingsAppMetadataPolicy {
    /// Trims whitespace/newlines, drops empty strings, deduplicates, and
    /// returns a deterministic sorted array of bundle IDs.
    public static func normalizedMetadataBundleIDs(
        _ rawIDs: some Sequence<String>
    ) -> [String] {
        var unique: Set<String> = []
        for rawID in rawIDs {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                unique.insert(trimmed)
            }
        }
        return unique.sorted()
    }

    /// Returns a trimmed localized display name for `bundleID`, or `nil` when
    /// `bundleID` or `candidate` is blank, or when `candidate` merely echoes
    /// `bundleID` (exact or case-variant).
    public static func normalizedEditorDisplayName(
        candidate: String?,
        forBundleID bundleID: String
    ) -> String? {
        let trimmedKey = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = WheelSlotNameWarmupPolicy.normalizedDisplayName(
            candidate,
            for: trimmedKey
        ),
        name.caseInsensitiveCompare(trimmedKey) != .orderedSame
        else {
            return nil
        }
        return name
    }

    /// Resolves a valid localized display name for `bundleID` in `map`:
    /// exact trimmed key first, then deterministic case-insensitive fallback
    /// (rejecting blank values and raw-bundleID placeholders).
    private static func lookupDisplayName(
        for bundleID: String,
        in map: [String: String]
    ) -> String? {
        WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: bundleID,
            nameCache: map,
            runningNames: [:],
            usageNames: [:]
        )
    }

    /// Returns the deterministic sorted list of active bundle IDs that still
    /// need an off-main localized display name probe.
    ///
    /// Excludes any ID that already has a valid normalized name in
    /// `snapshotNames` or `cachedNames`, or that has already been probed and
    /// recorded in `probedMissingIDs` (all checked case-insensitively).
    /// Legacy blank or raw-bundleID placeholders in `cachedNames` do not
    /// satisfy the cache check, so they remain eligible for re-probing and
    /// upgrade.
    public static func pendingNameProbeBundleIDs(
        activeIDs: some Sequence<String>,
        snapshotNames: [String: String] = [:],
        cachedNames: [String: String],
        probedMissingIDs: Set<String>
    ) -> [String] {
        let normalizedActive = normalizedMetadataBundleIDs(activeIDs)
        let normalizedMissingKeys = Set(
            normalizedMetadataBundleIDs(probedMissingIDs).map { $0.lowercased() }
        )
        return normalizedActive.filter { id in
            if lookupDisplayName(for: id, in: snapshotNames) != nil {
                return false
            }
            if lookupDisplayName(for: id, in: cachedNames) != nil {
                return false
            }
            return !normalizedMissingKeys.contains(id.lowercased())
        }
    }

    /// Applies newly resolved display names and completed probe IDs into
    /// `cachedNames` and `probedMissingIDs`, pruning inactive keys and
    /// stripping stale blank/placeholder entries from `cachedNames`.
    ///
    /// Resolves each active key individually (preferring fresh `resolvedNames`
    /// over `cachedNames`, checking exact trimmed key first then deterministic
    /// case-insensitive fallback) so coexisting case-variant active keys never
    /// erase each other or falsely enter `probedMissingIDs`.
    ///
    /// Probed IDs that still lack a valid display name are recorded in
    /// `probedMissingIDs` instead of poisoning `cachedNames` with the raw
    /// bundle ID.
    public static func applyResolvedNames(
        _ resolvedNames: [String: String],
        probedIDs: some Sequence<String>,
        activeSet: Set<String>,
        into cachedNames: inout [String: String],
        probedMissingIDs: inout Set<String>
    ) {
        let normalizedActiveList = normalizedMetadataBundleIDs(activeSet)
        let existingMissingKeys = Set(
            normalizedMetadataBundleIDs(probedMissingIDs).map { $0.lowercased() }
        )
        let probedKeys = Set(
            normalizedMetadataBundleIDs(probedIDs).map { $0.lowercased() }
        )

        var nextCached: [String: String] = [:]
        nextCached.reserveCapacity(normalizedActiveList.count)
        var nextProbedMissing: Set<String> = []

        for activeKey in normalizedActiveList {
            if let fresh = lookupDisplayName(for: activeKey, in: resolvedNames) {
                nextCached[activeKey] = fresh
            } else if let preserved = lookupDisplayName(for: activeKey, in: cachedNames) {
                nextCached[activeKey] = preserved
            } else {
                let lowerKey = activeKey.lowercased()
                if existingMissingKeys.contains(lowerKey) || probedKeys.contains(lowerKey) {
                    nextProbedMissing.insert(activeKey)
                }
            }
        }

        cachedNames = nextCached
        probedMissingIDs = nextProbedMissing
    }

    /// Deduplicates and sorts action-bound bundle IDs by localized
    /// case-insensitive display name (falling back to the bundle ID when the
    /// cache has no valid display name), with a deterministic `bundleID`
    /// tie-breaker.
    public static func sortedActionBundleIDs(
        _ rawIDs: some Sequence<String>,
        cachedNames: [String: String]
    ) -> [String] {
        let uniqueIDs = normalizedMetadataBundleIDs(rawIDs)
        return uniqueIDs.sorted { lhsID, rhsID in
            let lhsLabel = lookupDisplayName(for: lhsID, in: cachedNames) ?? lhsID
            let rhsLabel = lookupDisplayName(for: rhsID, in: cachedNames) ?? rhsID
            let comparison = lhsLabel.localizedCaseInsensitiveCompare(rhsLabel)
            if comparison != .orderedSame {
                return comparison == .orderedAscending
            }
            return lhsID < rhsID
        }
    }

    /// Resolves a user-facing display label for `bundleID` by preferring a
    /// validated entry in `cachedNames`, then a validated `fallback`, and
    /// finally the trimmed `bundleID` itself.
    public static func displayNameOrFallback(
        forBundleID bundleID: String,
        cachedNames: [String: String],
        fallback: String? = nil
    ) -> String {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = lookupDisplayName(for: key, in: cachedNames) {
            return cached
        }
        if let validFallback = normalizedEditorDisplayName(
            candidate: fallback,
            forBundleID: key
        ) {
            return validFallback
        }
        return key
    }

    /// Returns whether a single-app chip (such as `TriggerAppChip`) should run
    /// an off-main Launch Services probe for `targetBundleID`.
    public static func shouldProbeSingleAppChip(
        targetBundleID: String,
        resolvedBundleID: String?,
        resolvedName: String?,
        hasCachedIcon: Bool,
        isProbedMissing: Bool
    ) -> Bool {
        let target = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        let resolved = resolvedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolved,
              !resolved.isEmpty,
              resolved.caseInsensitiveCompare(target) == .orderedSame
        else {
            return true
        }
        if isProbedMissing {
            return false
        }
        return normalizedEditorDisplayName(
            candidate: resolvedName,
            forBundleID: target
        ) == nil || !hasCachedIcon
    }
}
