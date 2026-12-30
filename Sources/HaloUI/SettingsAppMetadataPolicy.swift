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

    /// Returns the deterministic sorted list of active bundle IDs that still
    /// need an off-main localized display name probe.
    ///
    /// Excludes any ID that already has a valid normalized name in
    /// `snapshotNames` or `cachedNames`, or that has already been probed and
    /// recorded in `probedMissingIDs`. Legacy blank or raw-bundleID
    /// placeholders in `cachedNames` do not satisfy the cache check, so they
    /// remain eligible for re-probing and upgrade.
    public static func pendingNameProbeBundleIDs(
        activeIDs: some Sequence<String>,
        snapshotNames: [String: String] = [:],
        cachedNames: [String: String],
        probedMissingIDs: Set<String>
    ) -> [String] {
        let normalizedActive = normalizedMetadataBundleIDs(activeIDs)
        let normalizedMissing = Set(normalizedMetadataBundleIDs(probedMissingIDs))
        return normalizedActive.filter { id in
            if normalizedEditorDisplayName(candidate: snapshotNames[id], forBundleID: id) != nil {
                return false
            }
            if normalizedEditorDisplayName(candidate: cachedNames[id], forBundleID: id) != nil {
                return false
            }
            return !normalizedMissing.contains(id)
        }
    }

    /// Applies newly resolved display names and completed probe IDs into
    /// `cachedNames` and `probedMissingIDs`, pruning inactive keys and
    /// stripping stale blank/placeholder entries from `cachedNames`.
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
        let normalizedActive = Set(normalizedMetadataBundleIDs(activeSet))

        var sanitizedExisting: [String: String] = [:]
        sanitizedExisting.reserveCapacity(cachedNames.count)
        for (rawKey, rawName) in cachedNames.sorted(by: { $0.key < $1.key }) {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedActive.contains(key),
                  let validName = normalizedEditorDisplayName(
                      candidate: rawName,
                      forBundleID: key
                  )
            else { continue }
            sanitizedExisting[key] = validName
        }

        var nextCached: [String: String] = [:]
        nextCached.reserveCapacity(max(sanitizedExisting.count, resolvedNames.count))
        for (rawKey, rawName) in resolvedNames.sorted(by: { $0.key < $1.key }) {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedActive.contains(key),
                  let validName = normalizedEditorDisplayName(
                      candidate: rawName,
                      forBundleID: key
                  )
            else { continue }
            nextCached[key] = validName
        }

        // Preserve existing valid cached names for active keys not overwritten
        // by fresh `resolvedNames`.
        WheelSlotNameWarmupPolicy.mergeNormalizedNames(sanitizedExisting, into: &nextCached)

        var nextProbedMissing = Set(normalizedMetadataBundleIDs(probedMissingIDs))
            .intersection(normalizedActive)
        nextProbedMissing.subtract(nextCached.keys)

        for probedID in normalizedMetadataBundleIDs(probedIDs) where normalizedActive.contains(probedID) {
            if normalizedEditorDisplayName(
                candidate: nextCached[probedID],
                forBundleID: probedID
            ) == nil {
                nextProbedMissing.insert(probedID)
            } else {
                nextProbedMissing.remove(probedID)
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
            let lhsLabel = normalizedEditorDisplayName(
                candidate: cachedNames[lhsID],
                forBundleID: lhsID
            ) ?? lhsID
            let rhsLabel = normalizedEditorDisplayName(
                candidate: cachedNames[rhsID],
                forBundleID: rhsID
            ) ?? rhsID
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
        if let cached = normalizedEditorDisplayName(
            candidate: cachedNames[key],
            forBundleID: key
        ) {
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
        if resolvedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) != target {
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
