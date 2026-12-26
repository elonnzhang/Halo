import Foundation

/// Records app activations and answers "who was active in the last 7 days".
///
/// Storage: a single JSON blob under `UsageStore.storageKey`. Each app accumulates
/// activation timestamps; counts older than 7 days are dropped at read time.
public final class UsageStore: @unchecked Sendable {
    public static let storageKey = "halo.usage.v1"
    public static let windowSeconds: TimeInterval = 7 * 86_400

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

    internal static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : sum
    }

    internal static func filterRecentFinite(_ stamps: [Date], now: Date) -> [Date] {
        let safeNow = isFiniteDate(now) ? now : Date()
        let cutoff = safeNow.addingTimeInterval(-Self.windowSeconds)
        return stamps.filter { isFiniteDate($0) && $0 >= cutoff }
    }

    internal static func mergeRecords(
        timestamps: [AppRef: [Date]],
        names: [String: String],
        now: Date
    ) -> [UsageRecord] {
        let safeNow = isFiniteDate(now) ? now : Date()

        // Merge by bundleID so an app that was renamed over the 7-day
        // window still produces a single consolidated UsageRecord with its
        // latest display name, summed count, and newest timestamp.
        var merged: [String: (name: String, activations: Int, lastUsed: Date)] = [:]
        for (app, stamps) in timestamps {
            let recent = filterRecentFinite(stamps, now: safeNow)
            guard !recent.isEmpty else { continue }
            let latest = recent.max() ?? safeNow
            if let existing = merged[app.bundleID] {
                let resolvedName: String
                if let canonical = names[app.bundleID] {
                    resolvedName = canonical
                } else if latest != existing.lastUsed {
                    resolvedName = latest > existing.lastUsed ? app.name : existing.name
                } else {
                    resolvedName = max(existing.name, app.name)
                }
                merged[app.bundleID] = (
                    name: resolvedName,
                    activations: saturatingAdd(existing.activations, recent.count),
                    lastUsed: max(existing.lastUsed, latest)
                )
            } else {
                merged[app.bundleID] = (
                    name: names[app.bundleID] ?? app.name,
                    activations: recent.count,
                    lastUsed: latest
                )
            }
        }

        return merged.keys.sorted().compactMap { bundleID in
            guard let entry = merged[bundleID] else { return nil }
            return UsageRecord(
                app: AppRef(bundleID: bundleID, name: entry.name),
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
        queue.sync {
            var blob = loadBlob()
            let now = currentDate()
            // Prune stale timestamps before appending. Without this the
            // JSON blob grew unbounded — `allRecords()` filtered at read
            // time but never wrote the filtered view back, so the on-disk
            // representation kept every activation forever.
            blob = pruned(blob, now: now)
            blob.timestamps[app, default: []].append(now)
            blob.names[app.bundleID] = app.name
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
        var out = blob
        var prunedNames: [String: String] = [:]
        out.timestamps = out.timestamps.compactMapValues { stamps -> [Date]? in
            let recent = Self.filterRecentFinite(stamps, now: safeNow)
            return recent.isEmpty ? nil : recent
        }
        for (app, _) in out.timestamps {
            if let name = blob.names[app.bundleID] { prunedNames[app.bundleID] = name }
        }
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
