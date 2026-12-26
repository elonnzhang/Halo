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

    public func top(n: Int, from records: [UsageRecord]) -> [AppRef] {
        precondition((4...12).contains(n), "N must be in 4...12")

        var result: [AppRef] = []
        // Dedupe by bundleID, not by AppRef. Two activations of the same
        // app under different localized names (system language change, app
        // rename, or transient `localizedName` from the OS) used to hash
        // as different `AppRef` values and slipped through the previous
        // `Set<AppRef>` filter, surfacing duplicate slots in Halo.
        var seenIDs: Set<String> = []

        // 1. Pinned occupy first slots, in pin order, deduped by bundleID.
        for app in pinned where !seenIDs.contains(app.bundleID) {
            if result.count == n { break }
            result.append(app)
            seenIDs.insert(app.bundleID)
        }
        if result.count == n { return result }

        // Roll duplicate-bundle-id records up into a single canonical
        // entry: activations sum, lastUsed takes the most recent, and
        // equal-timestamp ties break deterministically by app name.
        let canonicalRecords = Self.canonicalise(records)

        // 2. Split remaining slots per profile.
        let remaining = n - result.count
        let (mfuQuota, mruQuota) = quotas(for: remaining)

        let mfuSorted = canonicalRecords
            .sorted { lhs, rhs in
                if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                switch Self.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return lhs.app.bundleID < rhs.app.bundleID
                }
            }
            .map(\.app)

        let mruSorted = canonicalRecords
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
            if seenIDs.insert(app.bundleID).inserted {
                result.append(app)
                mfuPicked += 1
            }
        }

        var mruPicked = 0
        for app in mruSorted where mruPicked < mruQuota {
            if seenIDs.insert(app.bundleID).inserted {
                result.append(app)
                mruPicked += 1
            }
        }

        // 3. Backfill with any leftover MFU order if quotas leave gaps (small N edge cases).
        for app in mfuSorted where result.count < n {
            if seenIDs.insert(app.bundleID).inserted {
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

    /// Collapse `UsageRecord`s that share a bundleID into one. Activations
    /// are clamped to non-negative counts and summed with saturation at
    /// `Int.max`; `lastUsed` keeps the most recent finite timestamp; the
    /// canonical `AppRef` is chosen deterministically (matching
    /// `UsageStore.allRecords()`): strictly newer finite `lastUsed` wins, and
    /// equal-timestamp (or both non-finite) ties break by lexicographically
    /// greater `app.name`. Returned records are sorted by `bundleID`.
    public static func canonicalise(_ records: [UsageRecord]) -> [UsageRecord] {
        var byID: [String: UsageRecord] = [:]
        for record in records {
            let id = record.app.bundleID
            let activations = max(0, record.activations)
            if let existing = byID[id] {
                let (sum, overflow) = existing.activations.addingReportingOverflow(activations)
                let mergedActivations = overflow ? Int.max : sum
                let preferredApp: AppRef
                let mergedLastUsed: Date
                switch compareDatesDescending(record.lastUsed, existing.lastUsed) {
                case .orderedAscending:
                    preferredApp = record.app
                    mergedLastUsed = record.lastUsed
                case .orderedDescending:
                    preferredApp = existing.app
                    mergedLastUsed = existing.lastUsed
                case .orderedSame:
                    if record.app.name > existing.app.name {
                        preferredApp = record.app
                        mergedLastUsed = record.lastUsed
                    } else {
                        preferredApp = existing.app
                        mergedLastUsed = existing.lastUsed
                    }
                }
                byID[id] = UsageRecord(
                    app: preferredApp,
                    activations: mergedActivations,
                    lastUsed: mergedLastUsed
                )
            } else {
                byID[id] = UsageRecord(
                    app: record.app,
                    activations: activations,
                    lastUsed: record.lastUsed
                )
            }
        }
        return byID.keys.sorted().compactMap { byID[$0] }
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
