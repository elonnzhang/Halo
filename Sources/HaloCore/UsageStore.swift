import Foundation

/// Records app activations and answers "who was active in the last 7 days".
///
/// Storage: a single JSON blob under `UsageStore.storageKey`. Each app accumulates
/// activation timestamps; counts older than 7 days are dropped at read time.
public final class UsageStore: @unchecked Sendable {
    public static let storageKey = "halo.usage.v1"
    public static let windowSeconds: TimeInterval = 7 * 86_400
    /// Upper bound on future clock skew (5 minutes). Timestamps farther ahead
    /// than this — e.g. from a mis-set clock before NTP sync — are filtered
    /// and pruned so they cannot permanently pin an app as MRU #1.
    public static let maxFutureSkewSeconds: TimeInterval = 300

    private let defaults: UserDefaults
    private let clock: () -> Date
    private let queue = DispatchQueue(label: "halo.usage-store", qos: .utility)
    /// All storage access is serialized by `queue`; memoizing the decoded
    /// blob avoids repeating UserDefaults reads and JSON decoding when slot
    /// refreshes arrive in quick succession.
    private var cachedBlob: Blob?
    /// Encoding the blob costs about 1 ms, too much for the activation path,
    /// so writes run on `saveQueue`. `pendingBlob` is confined to it and
    /// holds the newest snapshot not yet written, so a burst of saves
    /// coalesces into one write and an older snapshot never lands last.
    private let saveQueue = DispatchQueue(label: "halo.usage-store.save", qos: .utility)
    private var pendingBlob: Blob?

    public init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.clock = clock
    }

    private static func isFiniteDate(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite
    }

    private static func normalizedBundleID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedDisplayName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Normalize a `names` dictionary to trimmed non-empty bundleID keys and
    /// trimmed non-empty display names (omitting raw bundleID placeholders
    /// where `value == key`), giving canonical (`rawKey == trimmed`) keys
    /// precedence over whitespace-padded duplicates.
    private static func normalizedNames(_ names: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        var hasCanonicalKey: Set<String> = []
        for rawKey in names.keys.sorted() {
            guard let key = normalizedBundleID(rawKey),
                  let value = names[rawKey].flatMap(normalizedDisplayName),
                  value != key
            else { continue }
            if rawKey == key {
                result[key] = value
                hasCanonicalKey.insert(key)
            } else if !hasCanonicalKey.contains(key), result[key] == nil {
                result[key] = value
            }
        }
        return result
    }

    private static func bestTimestampDisplayName(
        for bundleID: String,
        in timestamps: [AppRef: [Date]]
    ) -> String? {
        var bestName: String?
        var bestDate: Date?
        for (app, stamps) in timestamps {
            guard normalizedBundleID(app.bundleID) == bundleID,
                  let candidateName = normalizedDisplayName(app.name),
                  candidateName != bundleID
            else { continue }
            let candidateDate = stamps.filter(isFiniteDate).max()
            if let currentName = bestName {
                switch (candidateDate, bestDate) {
                case let (.some(lhs), .some(rhs)):
                    if lhs > rhs {
                        bestName = candidateName
                        bestDate = lhs
                    } else if lhs == rhs, candidateName > currentName {
                        bestName = candidateName
                    }
                case (.some(let lhs), .none):
                    bestName = candidateName
                    bestDate = lhs
                case (.none, .some):
                    break
                case (.none, .none):
                    if candidateName > currentName {
                        bestName = candidateName
                    }
                }
            } else {
                bestName = candidateName
                bestDate = candidateDate
            }
        }
        return bestName
    }

    internal static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : sum
    }

    internal static func filterRecentFinite(_ stamps: [Date], now: Date) -> [Date] {
        let safeNow = isFiniteDate(now) ? now : Date()
        let cutoff = safeNow.addingTimeInterval(-Self.windowSeconds)
        let maxAllowed = safeNow.addingTimeInterval(Self.maxFutureSkewSeconds)
        return stamps.filter { isFiniteDate($0) && $0 >= cutoff && $0 <= maxAllowed }
    }

    internal static func mergeRecords(
        timestamps: [AppRef: [Date]],
        names: [String: String],
        now: Date
    ) -> [UsageRecord] {
        let safeNow = isFiniteDate(now) ? now : Date()
        let canonicalNames = normalizedNames(names)

        // Merge by normalized bundleID so an app that was renamed or had
        // padded IDs over the 7-day window still produces a single
        // consolidated UsageRecord with its latest non-empty display name,
        // summed count, and newest timestamp.
        var merged: [String: (name: String?, nameLastUsed: Date?, activations: Int, lastUsed: Date)] = [:]
        for (app, stamps) in timestamps {
            guard let bundleID = normalizedBundleID(app.bundleID) else { continue }
            let recent = filterRecentFinite(stamps, now: safeNow)
            guard !recent.isEmpty else { continue }
            let latest = recent.max() ?? safeNow
            let incomingName = normalizedDisplayName(app.name)
                .flatMap { $0 != bundleID ? $0 : nil }
            if let existing = merged[bundleID] {
                var resolvedName = existing.name
                var resolvedNameLastUsed = existing.nameLastUsed
                if let incomingName {
                    if let currentName = existing.name, let currentNameDate = existing.nameLastUsed {
                        if latest > currentNameDate {
                            resolvedName = incomingName
                            resolvedNameLastUsed = latest
                        } else if latest == currentNameDate, incomingName > currentName {
                            resolvedName = incomingName
                        }
                    } else {
                        resolvedName = incomingName
                        resolvedNameLastUsed = latest
                    }
                }
                merged[bundleID] = (
                    name: resolvedName,
                    nameLastUsed: resolvedNameLastUsed,
                    activations: saturatingAdd(existing.activations, recent.count),
                    lastUsed: max(existing.lastUsed, latest)
                )
            } else {
                merged[bundleID] = (
                    name: incomingName,
                    nameLastUsed: incomingName != nil ? latest : nil,
                    activations: recent.count,
                    lastUsed: latest
                )
            }
        }

        return merged.keys.sorted().compactMap { bundleID in
            guard let entry = merged[bundleID] else { return nil }
            let resolvedName = canonicalNames[bundleID] ?? entry.name ?? bundleID
            return UsageRecord(
                app: AppRef(bundleID: bundleID, name: resolvedName),
                activations: entry.activations,
                lastUsed: entry.lastUsed
            )
        }
    }

    private func currentDate() -> Date {
        let rawNow = clock()
        return Self.isFiniteDate(rawNow) ? rawNow : Date()
    }

    public func recordActivation(of app: AppRef) {
        guard let bid = Self.normalizedBundleID(app.bundleID) else { return }
        queue.sync {
            var blob = loadBlob()
            let now = currentDate()
            let incomingName = Self.normalizedDisplayName(app.name)
                .flatMap { $0 != bid ? $0 : nil }
            let priorName = Self.normalizedNames(blob.names)[bid]
                ?? Self.bestTimestampDisplayName(for: bid, in: blob.timestamps)
            if let incomingName {
                blob.names[bid] = incomingName
            }
            // Prune stale timestamps before appending. Without this the
            // JSON blob grew unbounded — `allRecords()` filtered at read
            // time but never wrote the filtered view back, so the on-disk
            // representation kept every activation forever.
            blob = pruned(blob, now: now)
            let existingName = Self.normalizedNames(blob.names)[bid]
                ?? Self.bestTimestampDisplayName(for: bid, in: blob.timestamps)
            let resolvedName = incomingName ?? existingName ?? priorName ?? bid
            let canonicalApp = AppRef(bundleID: bid, name: resolvedName)
            var stamps = blob.timestamps[canonicalApp] ?? []
            stamps.append(now)
            if stamps.count > 1, stamps[stamps.count - 2] > now {
                stamps.sort()
            }
            blob.timestamps[canonicalApp] = stamps
            if resolvedName != bid {
                blob.names[bid] = resolvedName
            } else {
                blob.names.removeValue(forKey: bid)
            }
            saveBlob(blob)
        }
    }

    public func allRecords() -> [UsageRecord] {
        queue.sync {
            let blob = loadBlob()
            let now = currentDate()
            return Self.mergeRecords(timestamps: blob.timestamps, names: blob.names, now: now)
        }
    }

    /// Force-prune storage. Useful on app launch to reclaim disk after
    /// a long idle period without waiting for the next activation.
    public func compact() {
        queue.sync {
            let current = loadBlob()
            let now = currentDate()
            let cleaned = pruned(current, now: now)
            guard cleaned != current else { return }
            saveBlob(cleaned)
        }
    }

    private func pruned(_ blob: Blob, now: Date) -> Blob {
        let safeNow = Self.isFiniteDate(now) ? now : Date()
        let canonicalNames = Self.normalizedNames(blob.names)

        // Filter timestamps strictly within the retention window first so
        // expired or far-future entries never influence display-name fallback.
        var recentEntries: [(bundleID: String, app: AppRef, stamps: [Date])] = []
        var recentTimestamps: [AppRef: [Date]] = [:]
        for (app, stamps) in blob.timestamps {
            guard let bid = Self.normalizedBundleID(app.bundleID) else { continue }
            let recent = Self.filterRecentFinite(stamps, now: safeNow)
            guard !recent.isEmpty else { continue }
            recentEntries.append((bundleID: bid, app: app, stamps: recent))
            recentTimestamps[app, default: []].append(contentsOf: recent)
        }

        // Consolidate all recent timestamps for each normalized bundleID under
        // a single canonical AppRef matching `mergeRecords` name priority.
        var stampsByBundleID: [String: [Date]] = [:]
        var fallbackAppNameByBundleID: [String: String] = [:]
        for entry in recentEntries {
            stampsByBundleID[entry.bundleID, default: []].append(contentsOf: entry.stamps)
            if fallbackAppNameByBundleID[entry.bundleID] == nil,
               let normalizedName = Self.normalizedDisplayName(entry.app.name) {
                fallbackAppNameByBundleID[entry.bundleID] = normalizedName
            }
        }

        var prunedTimestamps: [AppRef: [Date]] = [:]
        var prunedNames: [String: String] = [:]

        for (bid, stamps) in stampsByBundleID {
            let resolvedName = canonicalNames[bid]
                ?? Self.bestTimestampDisplayName(for: bid, in: recentTimestamps)
                ?? fallbackAppNameByBundleID[bid]
                ?? bid
            let canonicalApp = AppRef(bundleID: bid, name: resolvedName)
            prunedTimestamps[canonicalApp] = stamps.sorted()

            if let canonical = canonicalNames[bid] {
                prunedNames[bid] = canonical
            } else if resolvedName != bid,
                      let validName = Self.normalizedDisplayName(resolvedName) {
                prunedNames[bid] = validName
            }
        }

        var out = Blob()
        out.timestamps = prunedTimestamps
        out.names = prunedNames
        return out
    }

    public func reset() {
        queue.sync {
            // An empty cache, not nil: nil would reload from defaults before
            // the queued removal lands.
            cachedBlob = Blob()
            saveQueue.async { [self] in
                pendingBlob = nil
                defaults.removeObject(forKey: Self.storageKey)
            }
        }
    }

    /// Blocks until every earlier change is written to defaults.
    public func flush() {
        queue.sync {}
        saveQueue.sync { writePending() }
    }

    // MARK: - Storage

    private struct Blob: Codable, Equatable {
        var timestamps: [AppRef: [Date]] = [:]
        var names: [String: String] = [:]

        // AppRef as a JSON dictionary key needs a string projection.
        private enum CodingKeys: String, CodingKey { case entries, names }

        private struct Entry: Codable {
            let app: AppRef
            let stamps: [Date]
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let entries = (try? c.decode([Entry].self, forKey: .entries)) ?? []
            self.timestamps = Dictionary(
                entries.map { ($0.app, $0.stamps.filter { $0.timeIntervalSinceReferenceDate.isFinite }) },
                uniquingKeysWith: +
            )
            self.names = (try? c.decode([String: String].self, forKey: .names)) ?? [:]
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            let entries = timestamps
                .sorted { lhs, rhs in
                    if lhs.key.bundleID != rhs.key.bundleID {
                        return lhs.key.bundleID < rhs.key.bundleID
                    }
                    return lhs.key.name < rhs.key.name
                }
                .map {
                    Entry(
                        app: $0.key,
                        stamps: $0.value
                            .filter { $0.timeIntervalSinceReferenceDate.isFinite }
                            .sorted()
                    )
                }
            try c.encode(entries, forKey: .entries)
            try c.encode(names, forKey: .names)
        }
    }

    private func loadBlob() -> Blob {
        if let cachedBlob { return cachedBlob }
        guard let data = defaults.data(forKey: Self.storageKey),
              let blob = try? JSONDecoder().decode(Blob.self, from: data)
        else {
            let empty = Blob()
            cachedBlob = empty
            return empty
        }
        cachedBlob = blob
        return blob
    }

    private func saveBlob(_ blob: Blob) {
        cachedBlob = blob
        saveQueue.async { [self] in
            pendingBlob = blob
            saveQueue.async { [self] in writePending() }
        }
    }

    private func writePending() {
        guard let blob = pendingBlob else { return }
        pendingBlob = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(blob) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
