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

    /// Normalize a `names` dictionary to lowercased trimmed non-empty bundleID
    /// keys and trimmed non-empty display names (omitting raw bundleID
    /// placeholders matching `key` case-insensitively), giving canonical
    /// (`rawKey == trimmed`) keys precedence over whitespace-padded duplicates.
    private static func normalizedNames(_ names: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        var hasCanonicalKey: Set<String> = []
        for rawKey in names.keys.sorted() {
            guard let key = normalizedBundleID(rawKey),
                  let value = WheelSlotNameWarmupPolicy.normalizedDisplayName(names[rawKey], for: key)
            else { continue }
            let bidKey = key.lowercased()
            if rawKey == key {
                if !hasCanonicalKey.contains(bidKey) {
                    result[bidKey] = value
                    hasCanonicalKey.insert(bidKey)
                }
            } else if !hasCanonicalKey.contains(bidKey), result[bidKey] == nil {
                result[bidKey] = value
            }
        }
        return result
    }

    private static func bestTimestampDisplayName(
        for bundleIDKey: String,
        in timestamps: [AppRef: [Date]]
    ) -> String? {
        let targetKey = bundleIDKey.lowercased()
        var bestName: String?
        var bestDate: Date?
        for (app, stamps) in timestamps {
            guard let normalizedID = normalizedBundleID(app.bundleID),
                  normalizedID.lowercased() == targetKey,
                  let candidateName = WheelSlotNameWarmupPolicy.normalizedDisplayName(app.name, for: normalizedID)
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

        // Merge by lowercased normalized bundleID so an app that was renamed,
        // had padded IDs, or changed bundleID casing over the 7-day window
        // still produces a single consolidated UsageRecord with its canonical
        // bundleID (newest finite timestamp wins; equal ties break via `<`),
        // latest non-empty display name, summed count, and newest timestamp.
        struct MergedEntry {
            var bundleID: String
            var name: String?
            var nameLastUsed: Date?
            var activations: Int
            var lastUsed: Date
        }

        var merged: [String: MergedEntry] = [:]
        for (app, stamps) in timestamps {
            guard let bundleID = normalizedBundleID(app.bundleID) else { continue }
            let recent = filterRecentFinite(stamps, now: safeNow)
            guard let latest = recent.max() else { continue }
            let bidKey = bundleID.lowercased()
            let incomingName = WheelSlotNameWarmupPolicy.normalizedDisplayName(app.name, for: bundleID)
            if let existing = merged[bidKey] {
                let resolvedBundleID: String
                let resolvedLastUsed: Date
                if latest > existing.lastUsed {
                    resolvedBundleID = bundleID
                    resolvedLastUsed = latest
                } else if latest < existing.lastUsed {
                    resolvedBundleID = existing.bundleID
                    resolvedLastUsed = existing.lastUsed
                } else {
                    resolvedBundleID = min(bundleID, existing.bundleID)
                    resolvedLastUsed = existing.lastUsed
                }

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
                merged[bidKey] = MergedEntry(
                    bundleID: resolvedBundleID,
                    name: resolvedName,
                    nameLastUsed: resolvedNameLastUsed,
                    activations: saturatingAdd(existing.activations, recent.count),
                    lastUsed: resolvedLastUsed
                )
            } else {
                merged[bidKey] = MergedEntry(
                    bundleID: bundleID,
                    name: incomingName,
                    nameLastUsed: incomingName != nil ? latest : nil,
                    activations: recent.count,
                    lastUsed: latest
                )
            }
        }

        return merged.values
            .sorted { $0.bundleID < $1.bundleID }
            .map { entry in
                let bidKey = entry.bundleID.lowercased()
                let canonicalName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    names[entry.bundleID],
                    for: entry.bundleID
                ) ?? canonicalNames[bidKey]
                let resolvedName = canonicalName ?? entry.name ?? entry.bundleID
                return UsageRecord(
                    app: AppRef(bundleID: entry.bundleID, name: resolvedName),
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
        let bidKey = bid.lowercased()
        queue.sync {
            var blob = loadBlob()
            let now = currentDate()
            let incomingName = WheelSlotNameWarmupPolicy.normalizedDisplayName(app.name, for: bid)
            let priorName = WheelSlotNameWarmupPolicy.normalizedDisplayName(blob.names[bid], for: bid)
                ?? Self.normalizedNames(blob.names)[bidKey]
                ?? Self.bestTimestampDisplayName(for: bidKey, in: blob.timestamps)
            if let incomingName {
                for staleKey in blob.names.keys where Self.normalizedBundleID(staleKey)?.lowercased() == bidKey {
                    blob.names.removeValue(forKey: staleKey)
                }
                blob.names[bid] = incomingName
            }
            // Prune stale timestamps before appending. Without this the
            // JSON blob grew unbounded — `allRecords()` filtered at read
            // time but never wrote the filtered view back, so the on-disk
            // representation kept every activation forever.
            blob = pruned(blob, now: now)
            let existingName = WheelSlotNameWarmupPolicy.normalizedDisplayName(blob.names[bid], for: bid)
                ?? Self.normalizedNames(blob.names)[bidKey]
                ?? Self.bestTimestampDisplayName(for: bidKey, in: blob.timestamps)

            var existingStamps: [Date] = []
            var existingBundleID: String?
            var existingLatest: Date?
            for (existingApp, stamps) in blob.timestamps where Self.normalizedBundleID(existingApp.bundleID)?.lowercased() == bidKey {
                existingStamps.append(contentsOf: stamps)
                if let candidateLatest = stamps.filter(Self.isFiniteDate).max(),
                   let candidateBID = Self.normalizedBundleID(existingApp.bundleID) {
                    if let currentLatest = existingLatest, let currentBID = existingBundleID {
                        if candidateLatest > currentLatest || (candidateLatest == currentLatest && candidateBID < currentBID) {
                            existingLatest = candidateLatest
                            existingBundleID = candidateBID
                        }
                    } else {
                        existingLatest = candidateLatest
                        existingBundleID = candidateBID
                    }
                }
                blob.timestamps.removeValue(forKey: existingApp)
            }

            let winningBID: String
            if let existingLatest, let existingBundleID {
                if now > existingLatest {
                    winningBID = bid
                } else if now < existingLatest {
                    winningBID = existingBundleID
                } else {
                    winningBID = min(bid, existingBundleID)
                }
            } else {
                winningBID = bid
            }

            let resolvedName = incomingName ?? existingName ?? priorName ?? winningBID
            let canonicalApp = AppRef(bundleID: winningBID, name: resolvedName)
            existingStamps.append(now)
            if existingStamps.count > 1, existingStamps[existingStamps.count - 2] > now {
                existingStamps.sort()
            }
            blob.timestamps[canonicalApp] = existingStamps

            for staleKey in blob.names.keys where Self.normalizedBundleID(staleKey)?.lowercased() == bidKey {
                blob.names.removeValue(forKey: staleKey)
            }
            if let validName = WheelSlotNameWarmupPolicy.normalizedDisplayName(resolvedName, for: winningBID) {
                blob.names[winningBID] = validName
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
        // expired or far-future entries never influence display-name fallback
        // or canonical bundleID casing.
        var recentEntries: [(key: String, bundleID: String, app: AppRef, stamps: [Date], latest: Date)] = []
        var recentTimestamps: [AppRef: [Date]] = [:]
        for (app, stamps) in blob.timestamps {
            guard let bid = Self.normalizedBundleID(app.bundleID) else { continue }
            let recent = Self.filterRecentFinite(stamps, now: safeNow)
            guard let latest = recent.max() else { continue }
            let bidKey = bid.lowercased()
            recentEntries.append((key: bidKey, bundleID: bid, app: app, stamps: recent, latest: latest))
            recentTimestamps[app, default: []].append(contentsOf: recent)
        }

        // Consolidate all recent timestamps for each lowercased bundleID key
        // under a single canonical bundleID (newest finite timestamp wins;
        // equal ties break via `<`) and canonical AppRef matching `mergeRecords`.
        struct Bucket {
            var canonicalBundleID: String
            var latestTimestamp: Date
            var stamps: [Date]
            var fallbackAppName: String?
        }

        var bucketsByKey: [String: Bucket] = [:]
        for entry in recentEntries {
            let normalizedName = WheelSlotNameWarmupPolicy.normalizedDisplayName(entry.app.name, for: entry.bundleID)
            if var bucket = bucketsByKey[entry.key] {
                if entry.latest > bucket.latestTimestamp {
                    bucket.canonicalBundleID = entry.bundleID
                    bucket.latestTimestamp = entry.latest
                } else if entry.latest == bucket.latestTimestamp, entry.bundleID < bucket.canonicalBundleID {
                    bucket.canonicalBundleID = entry.bundleID
                }
                bucket.stamps.append(contentsOf: entry.stamps)
                if bucket.fallbackAppName == nil, let normalizedName {
                    bucket.fallbackAppName = normalizedName
                }
                bucketsByKey[entry.key] = bucket
            } else {
                bucketsByKey[entry.key] = Bucket(
                    canonicalBundleID: entry.bundleID,
                    latestTimestamp: entry.latest,
                    stamps: entry.stamps,
                    fallbackAppName: normalizedName
                )
            }
        }

        var prunedTimestamps: [AppRef: [Date]] = [:]
        var prunedNames: [String: String] = [:]

        for (bidKey, bucket) in bucketsByKey {
            let canonicalBID = bucket.canonicalBundleID
            let canonicalName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                blob.names[canonicalBID],
                for: canonicalBID
            ) ?? canonicalNames[bidKey]
            let resolvedName = canonicalName
                ?? Self.bestTimestampDisplayName(for: bidKey, in: recentTimestamps)
                ?? bucket.fallbackAppName
                ?? canonicalBID
            let canonicalApp = AppRef(bundleID: canonicalBID, name: resolvedName)
            prunedTimestamps[canonicalApp] = bucket.stamps.sorted()

            if let canonicalName {
                prunedNames[canonicalBID] = canonicalName
            } else if let validName = WheelSlotNameWarmupPolicy.normalizedDisplayName(resolvedName, for: canonicalBID) {
                prunedNames[canonicalBID] = validName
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

        private struct LossyDate: Decodable {
            let value: Date?

            init(from decoder: Decoder) throws {
                if let container = try? decoder.singleValueContainer(),
                   let decoded = try? container.decode(Date.self),
                   decoded.timeIntervalSinceReferenceDate.isFinite {
                    self.value = decoded
                } else {
                    self.value = nil
                }
            }
        }

        private struct LossyString: Decodable {
            let value: String?

            init(from decoder: Decoder) throws {
                if let container = try? decoder.singleValueContainer(),
                   let decoded = try? container.decode(String.self) {
                    self.value = decoded
                } else {
                    self.value = nil
                }
            }
        }

        private struct Entry: Codable {
            let app: AppRef
            let stamps: [Date]

            private enum CodingKeys: String, CodingKey { case app, stamps }

            init(app: AppRef, stamps: [Date]) {
                self.app = app
                self.stamps = stamps
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.app = try c.decode(AppRef.self, forKey: .app)
                let rawStamps = try c.decode([LossyDate?].self, forKey: .stamps)
                self.stamps = rawStamps.compactMap { $0?.value }
            }
        }

        private struct LossyEntry: Decodable {
            let value: Entry?

            init(from decoder: Decoder) throws {
                self.value = try? Entry(from: decoder)
            }
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let rawEntries = (try? c.decode([LossyEntry?].self, forKey: .entries)) ?? []
            let entries = rawEntries.compactMap { $0?.value }
            self.timestamps = Dictionary(
                entries.map { ($0.app, $0.stamps) },
                uniquingKeysWith: +
            )
            let rawNames = (try? c.decode([String: LossyString?].self, forKey: .names)) ?? [:]
            self.names = rawNames.compactMapValues { $0?.value }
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
