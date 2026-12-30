import Foundation

public enum FrequencyProfile: String, Sendable, Codable, CaseIterable {
    case mfuOnly
    case balanced
    case mruOnly
}

public struct HaloEngine: Sendable {
    public let profile: FrequencyProfile
    public let pinned: [AppRef]

    public init(profile: FrequencyProfile = .balanced, pinned: [AppRef] = []) {
        self.profile = profile
        self.pinned = pinned
    }

    private static func normalizedBundleID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedDisplayName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func top(n: Int, from records: [UsageRecord]) -> [AppRef] {
        precondition((4...12).contains(n), "N must be in 4...12")

        var result: [AppRef] = []
        // Dedupe by normalized bundleID, not by AppRef. Two activations of the
        // same app under different localized names (system language change, app
        // rename, or transient `localizedName` from the OS) or whitespace-padded
        // bundle IDs used to surface duplicate slots in Halo.
        var seenIDs: Set<String> = []

        // 1. Pinned occupy first slots, in pin order, skipping blanks and deduping case-insensitively by normalized bundleID.
        for app in pinned {
            guard let id = Self.normalizedBundleID(app.bundleID) else { continue }
            let key = id.lowercased()
            guard !seenIDs.contains(key) else { continue }
            if result.count == n { break }
            result.append(AppRef(bundleID: id, name: Self.normalizedDisplayName(app.name) ?? id))
            seenIDs.insert(key)
        }
        if result.count == n { return result }

        // Roll duplicate-bundle-id records up into a single canonical
        // entry: activations sum, lastUsed takes the most recent, and
        // equal-timestamp ties break deterministically by app name.
        // Exclude zero- and negative-activation records before merging so
        // never-activated stubs neither steal MRU/backfill slots nor raise
        // an active app's `lastUsed` / overwrite its display name.
        let activeRecords = Self.canonicalise(records.filter { $0.activations > 0 })

        // 2. Split remaining slots per profile.
        let remaining = n - result.count
        let (mfuQuota, mruQuota) = quotas(for: remaining)

        let mfuSorted = activeRecords
            .sorted { lhs, rhs in
                if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                switch Self.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return lhs.app.bundleID < rhs.app.bundleID
                }
            }
            .map(\.app)

        let mruSorted = activeRecords
            .sorted { lhs, rhs in
                switch Self.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame:
                    if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                    return lhs.app.bundleID < rhs.app.bundleID
                }
            }
            .map(\.app)

        var mfuPicked = 0
        for app in mfuSorted where mfuPicked < mfuQuota {
            if seenIDs.insert(app.bundleID.lowercased()).inserted {
                result.append(app)
                mfuPicked += 1
            }
        }

        var mruPicked = 0
        for app in mruSorted where mruPicked < mruQuota {
            if seenIDs.insert(app.bundleID.lowercased()).inserted {
                result.append(app)
                mruPicked += 1
            }
        }

        // 3. Backfill with any leftover MFU order if quotas leave gaps (small N edge cases).
        for app in mfuSorted where result.count < n {
            if seenIDs.insert(app.bundleID.lowercased()).inserted {
                result.append(app)
            }
        }

        return result
    }

    /// Orders dates most-recent-first, placing finite timestamps ahead of
    /// non-finite values (`NaN`, `±infinity`) and treating all non-finite values
    /// as equivalent so `.sorted` always receives a strict weak ordering.
    internal static func compareDatesDescending(_ lhs: Date, _ rhs: Date) -> ComparisonResult {
        let lhsInterval = lhs.timeIntervalSinceReferenceDate
        let rhsInterval = rhs.timeIntervalSinceReferenceDate
        let lhsFinite = lhsInterval.isFinite
        let rhsFinite = rhsInterval.isFinite
        if lhsFinite != rhsFinite {
            return lhsFinite ? .orderedAscending : .orderedDescending
        }
        if !lhsFinite {
            return .orderedSame
        }
        if lhsInterval > rhsInterval { return .orderedAscending }
        if lhsInterval < rhsInterval { return .orderedDescending }
        return .orderedSame
    }

    /// Collapse `UsageRecord`s that share a normalized bundleID (case-insensitively)
    /// into one, skipping records with blank/whitespace-only bundleIDs. Activations
    /// are clamped to non-negative counts and summed with saturation at
    /// `Int.max`; `lastUsed` keeps the most recent finite timestamp; the
    /// canonical `bundleID` comes from the strictly newest finite `lastUsed`
    /// (breaking equal-timestamp or both-non-finite ties by lexicographically
    /// smaller trimmed `bundleID`); and the canonical `AppRef` prefers non-empty
    /// trimmed display names — treating raw-bundleID placeholder names
    /// (matching `id` case-insensitively) as absent so they never overwrite a
    /// real display name (strictly newer finite `lastUsed` wins, and
    /// equal-timestamp or both non-finite ties break by lexicographically
    /// greater trimmed name, falling back to canonical `bundleID` only when no
    /// non-placeholder display name exists). Returned records are sorted by
    /// canonical `bundleID`.
    public static func canonicalise(_ records: [UsageRecord]) -> [UsageRecord] {
        struct MergedEntry {
            var bundleID: String
            var name: String?
            var nameLastUsed: Date?
            var activations: Int
            var lastUsed: Date
        }

        var byID: [String: MergedEntry] = [:]
        for record in records {
            guard let id = normalizedBundleID(record.app.bundleID) else { continue }
            let key = id.lowercased()
            let activations = max(0, record.activations)
            let incomingName = WheelSlotNameWarmupPolicy.normalizedDisplayName(record.app.name, for: id)
            if let existing = byID[key] {
                let (sum, overflow) = existing.activations.addingReportingOverflow(activations)
                let mergedActivations = overflow ? Int.max : sum
                let mergedBundleID: String
                let mergedLastUsed: Date
                switch compareDatesDescending(record.lastUsed, existing.lastUsed) {
                case .orderedAscending:
                    mergedBundleID = id
                    mergedLastUsed = record.lastUsed
                case .orderedDescending:
                    mergedBundleID = existing.bundleID
                    mergedLastUsed = existing.lastUsed
                case .orderedSame:
                    mergedBundleID = min(id, existing.bundleID)
                    mergedLastUsed = existing.lastUsed
                }
                var resolvedName = existing.name
                var resolvedNameDate = existing.nameLastUsed
                if let incomingName {
                    if let existingName = existing.name, let existingNameDate = existing.nameLastUsed {
                        switch compareDatesDescending(record.lastUsed, existingNameDate) {
                        case .orderedAscending:
                            resolvedName = incomingName
                            resolvedNameDate = record.lastUsed
                        case .orderedDescending:
                            break
                        case .orderedSame:
                            if incomingName > existingName {
                                resolvedName = incomingName
                                resolvedNameDate = record.lastUsed
                            }
                        }
                    } else {
                        resolvedName = incomingName
                        resolvedNameDate = record.lastUsed
                    }
                }
                byID[key] = MergedEntry(
                    bundleID: mergedBundleID,
                    name: resolvedName,
                    nameLastUsed: resolvedNameDate,
                    activations: mergedActivations,
                    lastUsed: mergedLastUsed
                )
            } else {
                byID[key] = MergedEntry(
                    bundleID: id,
                    name: incomingName,
                    nameLastUsed: incomingName != nil ? record.lastUsed : nil,
                    activations: activations,
                    lastUsed: record.lastUsed
                )
            }
        }
        return byID.values
            .sorted { $0.bundleID < $1.bundleID }
            .map { entry in
                UsageRecord(
                    app: AppRef(bundleID: entry.bundleID, name: entry.name ?? entry.bundleID),
                    activations: entry.activations,
                    lastUsed: entry.lastUsed
                )
            }
    }

    private func quotas(for remaining: Int) -> (mfu: Int, mru: Int) {
        switch profile {
        case .mfuOnly:
            return (remaining, 0)
        case .mruOnly:
            return (0, remaining)
        case .balanced:
            let mfu = Int((Double(remaining) * 0.6).rounded(.up))
            let mru = remaining - mfu
            return (mfu, mru)
        }
    }
}
