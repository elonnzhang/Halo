import Darwin
import Foundation

// MARK: - Ranking Insights

/// Explains why an app occupies a given wheel slot (or why the slot is empty).
public enum SlotSource: String, Sendable, Equatable, Hashable, Codable {
    case pinned
    case mfu
    case mru
    case openApp
    case empty
}

/// Per-slot breakdown produced by `UsageInsights.analyze`.
public struct SlotExplanation: Identifiable, Sendable, Equatable, Hashable {
    public let slotIndex: Int
    public let bundleID: String?
    public let appName: String?
    public let source: SlotSource
    public let activations7d: Int
    public let lastUsed: Date?
    /// Activation count normalized against the highest-activation tracked app
    /// in the 7-day window (`0.0...1.0`). Useful for proportional bar charts.
    public let normalizedScore: Double
    /// Share of all 7-day activations across tracked apps (`0.0...1.0`).
    public let activationShare: Double

    public var id: Int { slotIndex }

    public init(
        slotIndex: Int,
        bundleID: String?,
        appName: String?,
        source: SlotSource,
        activations7d: Int,
        lastUsed: Date?,
        normalizedScore: Double,
        activationShare: Double
    ) {
        self.slotIndex = slotIndex
        self.bundleID = bundleID
        self.appName = appName
        self.source = source
        self.activations7d = activations7d
        self.lastUsed = lastUsed
        self.normalizedScore = normalizedScore
        self.activationShare = activationShare
    }
}

/// Summary for an unslotted runner-up app in the 7-day window.
public struct AppUsageSummary: Identifiable, Sendable, Equatable, Hashable {
    public let bundleID: String
    public let appName: String
    public let activations7d: Int
    public let lastUsed: Date
    public let normalizedScore: Double
    public let activationShare: Double

    public var id: String { bundleID }

    public init(
        bundleID: String,
        appName: String,
        activations7d: Int,
        lastUsed: Date,
        normalizedScore: Double,
        activationShare: Double
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.activations7d = activations7d
        self.lastUsed = lastUsed
        self.normalizedScore = normalizedScore
        self.activationShare = activationShare
    }
}

/// Complete 7-day ranking explanation for a wheel configuration.
public struct UsageInsightsReport: Sendable, Equatable {
    public let slotCount: Int
    public let frequencyProfile: FrequencyProfile
    public let generatedAt: Date
    public let slots: [SlotExplanation]
    public let runnerUps: [AppUsageSummary]
    public let totalActivations7d: Int
    public let trackedAppCount: Int
    public let mfuQuota: Int
    public let mruQuota: Int

    /// True when the wheel has at least one slot and every visible slot is
    /// explicitly pinned (so no auto-filled MFU/MRU slots are active).
    public var allSlotsPinned: Bool {
        !slots.isEmpty && slots.allSatisfy { $0.source == .pinned }
    }

    /// Effective `(mfu, mru)` auto-slot quota after accounting for pinned slots.
    /// Preserves full-wheel `(mfuQuota, mruQuota)` when no slots are pinned,
    /// returns `(0, 0)` when all slots are pinned or auto-ranking is inactive
    /// (Open Dock Apps / Spatial Memory Mode), and sums to `slotCount - pinnedCount`
    /// when partially pinned — matching actual filled MFU/MRU slots and allocating
    /// any remaining empty auto-slot capacity MFU-first up to `mfuQuota`.
    public var effectiveAutoQuotas: (mfu: Int, mru: Int) {
        guard !allSlotsPinned, mfuQuota + mruQuota > 0 else { return (0, 0) }
        let pinnedCount = slots.filter { $0.source == .pinned }.count
        guard pinnedCount > 0 else { return (mfuQuota, mruQuota) }
        let autoCapacity = max(0, slotCount - pinnedCount)
        guard autoCapacity > 0 else { return (0, 0) }
        switch frequencyProfile {
        case .mfuOnly:
            return (autoCapacity, 0)
        case .mruOnly:
            return (0, autoCapacity)
        case .balanced:
            let actualMFU = slots.filter { $0.source == .mfu }.count
            let actualMRU = slots.filter { $0.source == .mru }.count
            let filled = actualMFU + actualMRU
            if filled >= autoCapacity {
                let mfu = min(actualMFU, autoCapacity)
                return (mfu, autoCapacity - mfu)
            }
            let remainingEmpty = autoCapacity - filled
            let extraMFU = min(remainingEmpty, max(0, mfuQuota - actualMFU))
            let extraMRU = remainingEmpty - extraMFU
            return (actualMFU + extraMFU, actualMRU + extraMRU)
        }
    }

    public init(
        slotCount: Int,
        frequencyProfile: FrequencyProfile,
        generatedAt: Date,
        slots: [SlotExplanation],
        runnerUps: [AppUsageSummary],
        totalActivations7d: Int,
        trackedAppCount: Int,
        mfuQuota: Int,
        mruQuota: Int
    ) {
        self.slotCount = slotCount
        self.frequencyProfile = frequencyProfile
        self.generatedAt = generatedAt
        self.slots = slots
        self.runnerUps = runnerUps
        self.totalActivations7d = totalActivations7d
        self.trackedAppCount = trackedAppCount
        self.mfuQuota = mfuQuota
        self.mruQuota = mruQuota
    }
}

/// Pure, UI-free analyzer mirroring `HaloEngine`'s Top-N ranking rules so the
/// Settings UI can explain why each slot holds a given app and who is next in
/// line from the 7-day usage window.
public enum UsageInsights {
    /// System processes filtered out by `AppDelegate` before ranking so
    /// insights views can apply the exact same exclusion list.
    public static let systemBundleBlocklist: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.WindowManager",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.notificationcenterui",
        "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent",
        "com.apple.Spotlight",
        "com.apple.PowerChime",
    ]

    private static func bundleIDKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func analyze(
        slotCount: Int,
        frequencyProfile: FrequencyProfile,
        pinnedBundleIDs: [String?],
        records: [UsageRecord],
        now: Date = Date(),
        slotSource: ProfileSlotSource = .usageAndPins,
        runningBundleIDs: [String] = [],
        spatialMemoryMode: Bool = false,
        blocklist: Set<String> = UsageInsights.systemBundleBlocklist,
        displayName: (String) -> String? = { _ in nil }
    ) -> UsageInsightsReport {
        let clampedCount = max(4, min(12, slotCount))
        let safeNow = now.timeIntervalSinceReferenceDate.isFinite ? now : Date()
        let cutoff = safeNow.addingTimeInterval(-UsageStore.windowSeconds)
        let maxAllowed = safeNow.addingTimeInterval(UsageStore.maxFutureSkewSeconds)
        let blocklistKeys = Set(blocklist.compactMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })

        // Keep only active records with finite timestamps inside the rolling 7-day
        // window (bounded by `UsageStore.maxFutureSkewSeconds`), exclude
        // blank/blocklisted bundleIDs, and collapse duplicates via
        // `HaloEngine.canonicalise`.
        let windowRecords: [UsageRecord] = records.compactMap { record in
            guard record.activations > 0,
                  record.lastUsed.timeIntervalSinceReferenceDate.isFinite,
                  record.lastUsed >= cutoff,
                  record.lastUsed <= maxAllowed
            else { return nil }
            let trimmedID = record.app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty, !blocklistKeys.contains(trimmedID.lowercased()) else { return nil }
            if trimmedID == record.app.bundleID {
                return record
            }
            return UsageRecord(
                app: AppRef(bundleID: trimmedID, name: record.app.name),
                activations: record.activations,
                lastUsed: record.lastUsed
            )
        }
        let canonicalRecords = HaloEngine.canonicalise(windowRecords)
        let recordByID = Dictionary(uniqueKeysWithValues: canonicalRecords.map { ($0.app.bundleID, $0) })
        var recordByLowercasedID: [String: UsageRecord] = [:]
        recordByLowercasedID.reserveCapacity(canonicalRecords.count)
        for record in canonicalRecords {
            let key = record.app.bundleID.lowercased()
            if let existing = recordByLowercasedID[key] {
                let preferIncoming: Bool
                if record.activations != existing.activations {
                    preferIncoming = record.activations > existing.activations
                } else {
                    switch HaloEngine.compareDatesDescending(record.lastUsed, existing.lastUsed) {
                    case .orderedAscending: preferIncoming = true
                    case .orderedDescending: preferIncoming = false
                    case .orderedSame: preferIncoming = record.app.bundleID < existing.app.bundleID
                    }
                }
                if preferIncoming {
                    recordByLowercasedID[key] = record
                }
            } else {
                recordByLowercasedID[key] = record
            }
        }

        func lookupRecord(for bundleID: String) -> UsageRecord? {
            recordByID[bundleID] ?? recordByLowercasedID[bundleIDKey(bundleID)]
        }

        let totalActivations7d = canonicalRecords.reduce(0) { acc, record in
            let (sum, overflow) = acc.addingReportingOverflow(record.activations)
            return overflow ? Int.max : sum
        }
        let trackedAppCount = canonicalRecords.count
        let maxActivations = canonicalRecords.map(\.activations).max() ?? 0

        func score(for activations: Int) -> Double {
            guard maxActivations > 0, activations > 0 else { return 0 }
            return max(0, min(1, Double(activations) / Double(maxActivations)))
        }

        func share(for activations: Int) -> Double {
            guard totalActivations7d > 0, activations > 0 else { return 0 }
            return max(0, min(1, Double(activations) / Double(totalActivations7d)))
        }

        func resolvedAppName(
            for bundleID: String,
            record: UsageRecord?,
            fallbackToBundleID: Bool
        ) -> String? {
            if let recordName = WheelSlotNameWarmupPolicy.normalizedDisplayName(record?.app.name, for: bundleID) {
                return recordName
            }
            if let resolved = WheelSlotNameWarmupPolicy.normalizedDisplayName(displayName(bundleID), for: bundleID) {
                return resolved
            }
            return fallbackToBundleID ? bundleID : nil
        }

        let mfuSorted = canonicalRecords.sorted { lhs, rhs in
            if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
            switch HaloEngine.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhs.app.bundleID < rhs.app.bundleID
            }
        }

        let mruSorted = canonicalRecords.sorted { lhs, rhs in
            switch HaloEngine.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame:
                if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                return lhs.app.bundleID < rhs.app.bundleID
            }
        }

        // 1. Place explicit pins at their configured slot positions, deduped case-insensitively by trimmed bundleID.
        var pinnedAtSlot: [Int: String] = [:]
        var pinnedKeys: Set<String> = []
        for index in 0..<clampedCount {
            if index < pinnedBundleIDs.count,
               let rawID = pinnedBundleIDs[index] {
                let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, pinnedKeys.insert(trimmed.lowercased()).inserted {
                    pinnedAtSlot[index] = trimmed
                }
            }
        }
        let hasPins = !pinnedKeys.isEmpty

        // Open Dock Apps mode mirrors `WheelSlotResolver.resolve(slotSource: .runningDockApps)`:
        // explicit pins stay locked in `0..<clampedCount`, unpinned indices fill from
        // currently open Dock apps, and overflow open apps append up to `maxDynamicSlotCount`.
        if slotSource == .runningDockApps {
            var seenRunningKeys: Set<String> = []
            var filteredRunning: [String] = []
            for rawID in runningBundleIDs {
                let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = id.lowercased()
                guard !id.isEmpty, !blocklistKeys.contains(key), !pinnedKeys.contains(key) else { continue }
                if seenRunningKeys.insert(key).inserted {
                    filteredRunning.append(id)
                }
            }

            func makeExplanation(slotIndex: Int, bundleID: String?, source: SlotSource) -> SlotExplanation {
                guard let bundleID else {
                    return SlotExplanation(
                        slotIndex: slotIndex,
                        bundleID: nil,
                        appName: nil,
                        source: .empty,
                        activations7d: 0,
                        lastUsed: nil,
                        normalizedScore: 0,
                        activationShare: 0
                    )
                }
                let rec = lookupRecord(for: bundleID)
                let count = rec?.activations ?? 0
                return SlotExplanation(
                    slotIndex: slotIndex,
                    bundleID: bundleID,
                    appName: resolvedAppName(for: bundleID, record: rec, fallbackToBundleID: true),
                    source: source,
                    activations7d: count,
                    lastUsed: rec?.lastUsed,
                    normalizedScore: score(for: count),
                    activationShare: share(for: count)
                )
            }

            let openSlots: [SlotExplanation]
            if hasPins {
                var runningIter = filteredRunning.makeIterator()
                var dynamicSlots: [SlotExplanation] = (0..<clampedCount).map { index in
                    if let pinnedID = pinnedAtSlot[index] {
                        return makeExplanation(slotIndex: index, bundleID: pinnedID, source: .pinned)
                    }
                    if let nextID = runningIter.next() {
                        return makeExplanation(slotIndex: index, bundleID: nextID, source: .openApp)
                    }
                    return makeExplanation(slotIndex: index, bundleID: nil, source: .empty)
                }
                while dynamicSlots.count < WheelSlotResolver.maxDynamicSlotCount, let extraID = runningIter.next() {
                    dynamicSlots.append(makeExplanation(slotIndex: dynamicSlots.count, bundleID: extraID, source: .openApp))
                }
                openSlots = dynamicSlots
            } else if !filteredRunning.isEmpty {
                openSlots = filteredRunning.prefix(WheelSlotResolver.maxDynamicSlotCount).enumerated().map { index, bundleID in
                    makeExplanation(slotIndex: index, bundleID: bundleID, source: .openApp)
                }
            } else {
                openSlots = [makeExplanation(slotIndex: 0, bundleID: nil, source: .empty)]
            }

            var seenRunnerUpKeys = Set(openSlots.compactMap { $0.bundleID.map(bundleIDKey) })
            let runnerUps: [AppUsageSummary] = mfuSorted.compactMap { record in
                guard seenRunnerUpKeys.insert(bundleIDKey(record.app.bundleID)).inserted else { return nil }
                return AppUsageSummary(
                    bundleID: record.app.bundleID,
                    appName: resolvedAppName(
                        for: record.app.bundleID,
                        record: record,
                        fallbackToBundleID: true
                    ) ?? record.app.bundleID,
                    activations7d: record.activations,
                    lastUsed: record.lastUsed,
                    normalizedScore: score(for: record.activations),
                    activationShare: share(for: record.activations)
                )
            }
            return UsageInsightsReport(
                slotCount: openSlots.count,
                frequencyProfile: frequencyProfile,
                generatedAt: safeNow,
                slots: openSlots,
                runnerUps: runnerUps,
                totalActivations7d: totalActivations7d,
                trackedAppCount: trackedAppCount,
                mfuQuota: 0,
                mruQuota: 0
            )
        }

        // Spatial Memory Mode keeps every slot fixed to explicit pins —
        // unpinned slots stay empty and all unpinned 7-day apps remain in runnerUps.
        if spatialMemoryMode {
            let spatialSlots: [SlotExplanation] = (0..<clampedCount).map { index in
                if let pinnedID = pinnedAtSlot[index] {
                    let rec = lookupRecord(for: pinnedID)
                    let count = rec?.activations ?? 0
                    return SlotExplanation(
                        slotIndex: index,
                        bundleID: pinnedID,
                        appName: resolvedAppName(for: pinnedID, record: rec, fallbackToBundleID: false),
                        source: .pinned,
                        activations7d: count,
                        lastUsed: rec?.lastUsed,
                        normalizedScore: score(for: count),
                        activationShare: share(for: count)
                    )
                }
                return SlotExplanation(
                    slotIndex: index,
                    bundleID: nil,
                    appName: nil,
                    source: .empty,
                    activations7d: 0,
                    lastUsed: nil,
                    normalizedScore: 0,
                    activationShare: 0
                )
            }
            let runnerUpOrder = frequencyProfile == .mruOnly ? mruSorted : mfuSorted
            var seenRunnerUpKeys = pinnedKeys
            let runnerUps: [AppUsageSummary] = runnerUpOrder.compactMap { record in
                guard seenRunnerUpKeys.insert(bundleIDKey(record.app.bundleID)).inserted else { return nil }
                return AppUsageSummary(
                    bundleID: record.app.bundleID,
                    appName: resolvedAppName(
                        for: record.app.bundleID,
                        record: record,
                        fallbackToBundleID: true
                    ) ?? record.app.bundleID,
                    activations7d: record.activations,
                    lastUsed: record.lastUsed,
                    normalizedScore: score(for: record.activations),
                    activationShare: share(for: record.activations)
                )
            }
            return UsageInsightsReport(
                slotCount: clampedCount,
                frequencyProfile: frequencyProfile,
                generatedAt: safeNow,
                slots: spatialSlots,
                runnerUps: runnerUps,
                totalActivations7d: totalActivations7d,
                trackedAppCount: trackedAppCount,
                mfuQuota: 0,
                mruQuota: 0
            )
        }

        // 2. Mirror `AppDelegate.refreshSlotsBody()` + `HaloEngine(profile:, pinned: []).top(n: clampedCount)`:
        // compute the full configured top-N with MFU/MRU quotas first, then filter out
        // pinned bundle IDs to fill unpinned slots in order.
        let (mfuQuota, mruQuota) = quotas(for: clampedCount, profile: frequencyProfile)

        var topSeenKeys: Set<String> = []
        var freqTopN: [(record: UsageRecord, source: SlotSource)] = []
        freqTopN.reserveCapacity(clampedCount)

        var mfuPicked = 0
        for record in mfuSorted where mfuPicked < mfuQuota {
            if topSeenKeys.insert(bundleIDKey(record.app.bundleID)).inserted {
                freqTopN.append((record, .mfu))
                mfuPicked += 1
            }
        }

        var mruPicked = 0
        for record in mruSorted where mruPicked < mruQuota {
            if topSeenKeys.insert(bundleIDKey(record.app.bundleID)).inserted {
                freqTopN.append((record, .mru))
                mruPicked += 1
            }
        }

        // Backfill any leftover slots from MFU order (matches `HaloEngine`).
        for record in mfuSorted where freqTopN.count < clampedCount {
            if topSeenKeys.insert(bundleIDKey(record.app.bundleID)).inserted {
                freqTopN.append((record, .mfu))
            }
        }

        let freqApps = freqTopN.filter { !pinnedKeys.contains(bundleIDKey($0.record.app.bundleID)) }

        // 3. Decide visible slot count and slot placements identically to `AppDelegate.refreshSlotsBody()`:
        // with pins, keep full `clampedCount`; without pins, show dynamic `apps + 1` (clamped to 1...clampedCount).
        let displayN = hasPins ? clampedCount : max(1, min(freqApps.count + 1, clampedCount))
        var freqIter = freqApps.makeIterator()
        var autoAtSlot: [Int: (record: UsageRecord, source: SlotSource)] = [:]
        var slottedKeys: Set<String> = pinnedKeys
        for index in 0..<displayN {
            if pinnedAtSlot[index] == nil, let next = freqIter.next() {
                autoAtSlot[index] = next
                slottedKeys.insert(bundleIDKey(next.record.app.bundleID))
            }
        }

        // 4. Assemble slot explanations in visual slot order.
        let slots: [SlotExplanation] = (0..<displayN).map { index in
            if let pinnedID = pinnedAtSlot[index] {
                let rec = lookupRecord(for: pinnedID)
                let count = rec?.activations ?? 0
                return SlotExplanation(
                    slotIndex: index,
                    bundleID: pinnedID,
                    appName: resolvedAppName(for: pinnedID, record: rec, fallbackToBundleID: false),
                    source: .pinned,
                    activations7d: count,
                    lastUsed: rec?.lastUsed,
                    normalizedScore: score(for: count),
                    activationShare: share(for: count)
                )
            }
            if let assigned = autoAtSlot[index] {
                let rec = assigned.record
                return SlotExplanation(
                    slotIndex: index,
                    bundleID: rec.app.bundleID,
                    appName: resolvedAppName(
                        for: rec.app.bundleID,
                        record: rec,
                        fallbackToBundleID: true
                    ),
                    source: assigned.source,
                    activations7d: rec.activations,
                    lastUsed: rec.lastUsed,
                    normalizedScore: score(for: rec.activations),
                    activationShare: share(for: rec.activations)
                )
            }
            return SlotExplanation(
                slotIndex: index,
                bundleID: nil,
                appName: nil,
                source: .empty,
                activations7d: 0,
                lastUsed: nil,
                normalizedScore: 0,
                activationShare: 0
            )
        }

        // 5. Runner-ups: remaining 7-day apps ordered by who is next in line.
        let runnerUpOrder = frequencyProfile == .mruOnly ? mruSorted : mfuSorted
        var seenRunnerUpKeys = slottedKeys
        let runnerUps: [AppUsageSummary] = runnerUpOrder.compactMap { record in
            guard seenRunnerUpKeys.insert(bundleIDKey(record.app.bundleID)).inserted else { return nil }
            return AppUsageSummary(
                bundleID: record.app.bundleID,
                appName: resolvedAppName(
                    for: record.app.bundleID,
                    record: record,
                    fallbackToBundleID: true
                ) ?? record.app.bundleID,
                activations7d: record.activations,
                lastUsed: record.lastUsed,
                normalizedScore: score(for: record.activations),
                activationShare: share(for: record.activations)
            )
        }

        return UsageInsightsReport(
            slotCount: clampedCount,
            frequencyProfile: frequencyProfile,
            generatedAt: safeNow,
            slots: slots,
            runnerUps: runnerUps,
            totalActivations7d: totalActivations7d,
            trackedAppCount: trackedAppCount,
            mfuQuota: mfuQuota,
            mruQuota: mruQuota
        )
    }

    private static func quotas(for remaining: Int, profile: FrequencyProfile) -> (mfu: Int, mru: Int) {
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

// MARK: - Diagnostic Log Parser

/// Severity level parsed from `HaloLog` lines. Ordered so minimum-level
/// comparisons (`entry.level >= .info`) work naturally.
public enum DiagnosticLogLevel: Int, Sendable, Comparable, CaseIterable, Codable {
    case unknown = -1
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: DiagnosticLogLevel, rhs: DiagnosticLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .debug:   return "DEBUG"
        case .info:    return "INFO"
        case .warning: return "WARN"
        case .error:   return "ERROR"
        case .unknown: return "RAW"
        }
    }

    public init(rawLevelString: String) {
        switch rawLevelString.trimmingCharacters(in: .whitespaces).uppercased() {
        case "DEBUG":           self = .debug
        case "INFO":            self = .info
        case "WARN", "WARNING": self = .warning
        case "ERROR", "FAULT":  self = .error
        default:                self = .unknown
        }
    }
}

/// One parsed entry from `halo.log`.
public struct DiagnosticLogEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: Int
    public let timestamp: Date?
    public let timestampText: String?
    public let level: DiagnosticLogLevel
    public let category: String
    public let message: String
    public let rawLine: String

    public init(
        id: Int,
        timestamp: Date?,
        timestampText: String? = nil,
        level: DiagnosticLogLevel,
        category: String,
        message: String,
        rawLine: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.timestampText = timestampText
        self.level = level
        self.category = category
        self.message = message
        self.rawLine = rawLine
    }
}

/// Pure parser and tail reader for `HaloLog`'s file format:
/// `<ISO8601> [<LEVEL>] [<category>] <message>`
public enum DiagnosticLogParser {
    /// Standard categories emitted by `HaloLog`.
    public static let knownCategories: [String] = [
        "lifecycle",
        "hotkey",
        "summon",
        "switcher",
        "identity",
        "usage",
        "settings",
        "onboarding",
        "perf",
    ]

    /// Parse a single log line. Returns `nil` for blank lines; returns an
    /// `.unknown` entry when the line does not match `HaloLog`'s header format.
    public static func parseLine(_ line: String, id: Int = 0) -> DiagnosticLogEntry? {
        let trimmedNewlines = line.trimmingCharacters(in: .newlines)
        guard !trimmedNewlines.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        let fractional = makeFractionalISOFormatter()
        let fallback = makeBasicISOFormatter()
        if let structured = parseStructuredLine(
            trimmedNewlines,
            id: id,
            fractionalFormatter: fractional,
            fallbackFormatter: fallback
        ) {
            return structured
        }
        return DiagnosticLogEntry(
            id: id,
            timestamp: nil,
            timestampText: nil,
            level: .unknown,
            category: "",
            message: trimmedNewlines,
            rawLine: trimmedNewlines
        )
    }

    /// Parse multi-line `halo.log` contents into structured entries.
    /// Non-header lines following a structured entry are folded onto that entry
    /// as continuation lines (preserving multi-line errors / stack traces);
    /// non-header lines with no preceding structured entry are kept as `.unknown`
    /// entries so nothing is silently dropped.
    public static func parse(_ text: String, tailLimit: Int? = nil) -> [DiagnosticLogEntry] {
        if let tailLimit, tailLimit <= 0 { return [] }

        let fractional = makeFractionalISOFormatter()
        let fallback = makeBasicISOFormatter()

        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

        var entries: [DiagnosticLogEntry] = []
        entries.reserveCapacity(min(rawLines.count, tailLimit ?? rawLines.count))

        for sub in rawLines {
            let line = String(sub)
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }

            if let structured = parseStructuredLine(
                line,
                id: entries.count,
                fractionalFormatter: fractional,
                fallbackFormatter: fallback
            ) {
                entries.append(structured)
            } else if let last = entries.last, last.timestamp != nil {
                // Continuation of the preceding structured entry.
                let mergedMessage = last.message.isEmpty ? line : "\(last.message)\n\(line)"
                entries[entries.count - 1] = DiagnosticLogEntry(
                    id: last.id,
                    timestamp: last.timestamp,
                    timestampText: last.timestampText,
                    level: last.level,
                    category: last.category,
                    message: mergedMessage,
                    rawLine: "\(last.rawLine)\n\(line)"
                )
            } else {
                entries.append(
                    DiagnosticLogEntry(
                        id: entries.count,
                        timestamp: nil,
                        timestampText: nil,
                        level: .unknown,
                        category: "",
                        message: line,
                        rawLine: line
                    )
                )
            }
        }

        if let tailLimit, entries.count > tailLimit {
            return Array(entries.suffix(tailLimit))
        }
        return entries
    }

    /// Returns `true` only when `url` resolves (without following a symlinked
    /// parent directory or leaf symlink) to an existing regular log file.
    public static func regularLogFileExists(at url: URL = HaloLog.logFileURL) -> Bool {
        let fd = DiagnosticLog.openRegularLogFileNoFollow(at: url)
        guard fd >= 0 else { return false }
        _ = Darwin.close(fd)
        return true
    }

    /// Read and parse the most recent `limit` entries from `url` (defaults to
    /// `HaloLog.logFileURL`). Flushes `HaloLog`'s background write queue first
    /// when reading the live log file. Opens atomically without following
    /// parent or leaf symlinks or blocking on FIFOs, failing closed (`[]`) for
    /// non-regular files.
    public static func readTail(
        from url: URL = HaloLog.logFileURL,
        limit: Int = 500,
        flush: Bool = true
    ) -> [DiagnosticLogEntry] {
        readTail(
            from: url,
            limit: limit,
            flush: flush,
            initialWindowBytes: 256 * 1024,
            maxWindowBytes: 5 * 1024 * 1024
        )
    }

    internal static func readTail(
        from url: URL,
        limit: Int,
        flush: Bool = true,
        initialWindowBytes: UInt64,
        maxWindowBytes: UInt64
    ) -> [DiagnosticLogEntry] {
        guard limit > 0, initialWindowBytes > 0, maxWindowBytes >= initialWindowBytes else { return [] }
        if flush && url.standardizedFileURL == HaloLog.logFileURL.standardizedFileURL {
            HaloLog.flush()
        }

        let fd = DiagnosticLog.openRegularLogFileNoFollow(at: url)
        guard fd >= 0 else { return [] }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0
        else { return [] }

        let fileSize = UInt64(st.st_size)

        // Expand the tail read window backward in chunks until we have enough
        // complete structured entries (stripping any orphaned leading
        // continuation lines before the first structured header when reading
        // from `offset > 0`) or reach the start of the file (capped at
        // `maxWindowBytes`).
        var windowBytes = min(fileSize, initialWindowBytes)

        var lastParsed: [DiagnosticLogEntry] = []
        while true {
            let offset = fileSize > windowBytes ? (fileSize - windowBytes) : 0
            var startsAtLineBoundary = true
            if offset > 0 {
                // Inspect the byte immediately preceding `offset` so an exact
                // newline boundary does not drop a complete leading structured
                // entry (or misclassify a single trailing entry without `\n`).
                // Reading 1 byte at `offset - 1` leaves `fd` positioned at
                // `offset` for the bounded chunk read below.
                guard Darwin.lseek(fd, off_t(offset - 1), SEEK_SET) >= 0 else { return [] }
                var prevByte: UInt8 = 0
                while true {
                    let (count, readErr): (ssize_t, Int32) = withUnsafeMutableBytes(of: &prevByte) { raw in
                        guard let base = raw.baseAddress else { return (-1, EINVAL) }
                        let n = Darwin.read(fd, base, 1)
                        return (n, n < 0 ? errno : 0)
                    }
                    if count == 1 {
                        startsAtLineBoundary = (prevByte == 0x0A)
                        break
                    } else if count == 0 {
                        return []
                    } else if readErr == EINTR {
                        continue
                    } else {
                        return []
                    }
                }
            } else {
                guard Darwin.lseek(fd, 0, SEEK_SET) >= 0 else { return [] }
            }

            let readCap = Int(min(min(windowBytes, maxWindowBytes), UInt64(Int.max)))
            guard let data = readBoundedBytes(from: fd, maxBytes: readCap) else { return [] }

            let slice: Data.SubSequence
            let alignedToLineBoundary: Bool
            if offset > 0 && !startsAtLineBoundary {
                if let nl = data.firstIndex(of: 0x0A) {
                    slice = data[data.index(after: nl)...]
                    alignedToLineBoundary = true
                } else {
                    var start = data.startIndex
                    while start < data.endIndex, (data[start] & 0xC0) == 0x80 {
                        data.formIndex(after: &start)
                    }
                    slice = data[start...]
                    alignedToLineBoundary = false
                }
            } else {
                slice = data[...]
                alignedToLineBoundary = true
            }
            let chunk = String(decoding: slice, as: UTF8.self)
            let parsed = parse(chunk)
            if offset == 0 {
                lastParsed = parsed
                break
            }
            if alignedToLineBoundary, let firstStructured = parsed.firstIndex(where: { $0.timestamp != nil }) {
                let clean = firstStructured == 0 ? parsed : Array(parsed[firstStructured...])
                lastParsed = clean
                if clean.count >= limit || windowBytes >= maxWindowBytes {
                    break
                }
            } else {
                lastParsed = parsed
                if windowBytes >= maxWindowBytes {
                    break
                }
            }
            let doubled = windowBytes <= maxWindowBytes / 2 ? windowBytes * 2 : maxWindowBytes
            windowBytes = min(fileSize, doubled)
        }

        if lastParsed.count > limit {
            return Array(lastParsed.suffix(limit))
        }
        return lastParsed
    }

    private static func readBoundedBytes(from fd: Int32, maxBytes: Int) -> Data? {
        guard maxBytes >= 0 else { return nil }
        if maxBytes == 0 { return Data() }
        var data = Data()
        data.reserveCapacity(min(maxBytes, 512 * 1024))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < maxBytes {
            let want = min(buffer.count, maxBytes - data.count)
            let (count, readErr): (ssize_t, Int32) = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (-1, EINVAL) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
                continue
            } else {
                return nil
            }
        }
        return data
    }

    /// Filter parsed entries by optional category, minimum severity level, and
    /// case-insensitive search substring.
    public static func filter(
        _ entries: [DiagnosticLogEntry],
        category: String? = nil,
        minimumLevel: DiagnosticLogLevel? = nil,
        searchText: String = ""
    ) -> [DiagnosticLogEntry] {
        let normalizedCategory = category?.trimmingCharacters(in: .whitespaces)
        let activeCategory = (normalizedCategory?.isEmpty == false) ? normalizedCategory : nil
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return entries.filter { entry in
            if let activeCategory {
                guard entry.category.caseInsensitiveCompare(activeCategory) == .orderedSame else {
                    return false
                }
            }
            if let minimumLevel {
                guard entry.level >= minimumLevel else { return false }
            }
            if !query.isEmpty {
                let matchesMessage = entry.message.localizedCaseInsensitiveContains(query)
                let matchesCategory = entry.category.localizedCaseInsensitiveContains(query)
                let matchesLevel = entry.level.label.localizedCaseInsensitiveContains(query)
                let matchesRaw = entry.rawLine.localizedCaseInsensitiveContains(query)
                guard matchesMessage || matchesCategory || matchesLevel || matchesRaw else {
                    return false
                }
            }
            return true
        }
    }

    /// Returns `knownCategories` followed by any additional non-empty
    /// categories observed in `entries`, deduplicated in stable order.
    public static func categories(in entries: [DiagnosticLogEntry]) -> [String] {
        var result = knownCategories
        var seen = Set(knownCategories.map { $0.lowercased() })
        for entry in entries where !entry.category.isEmpty {
            let key = entry.category.lowercased()
            if seen.insert(key).inserted {
                result.append(entry.category)
            }
        }
        return result
    }

    // MARK: - Private parsing helpers

    private static func makeFractionalISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    private static func makeBasicISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    /// Parses `<ISO8601> [<LEVEL>] [<category>] <message>` strictly; returns
    /// `nil` if the line doesn't match that header structure.
    private static func parseStructuredLine(
        _ line: String,
        id: Int,
        fractionalFormatter: ISO8601DateFormatter,
        fallbackFormatter: ISO8601DateFormatter
    ) -> DiagnosticLogEntry? {
        // 1. Timestamp token up to first space.
        guard let firstSpace = line.firstIndex(of: " ") else { return nil }
        let timestampToken = String(line[..<firstSpace])
        guard let date = fractionalFormatter.date(from: timestampToken)
                ?? fallbackFormatter.date(from: timestampToken) else {
            return nil
        }

        // 2. `[<LEVEL>]`
        let afterTimestamp = line.index(after: firstSpace)
        guard afterTimestamp < line.endIndex, line[afterTimestamp] == "[" else { return nil }
        let levelStart = line.index(after: afterTimestamp)
        guard let levelClose = line[levelStart...].firstIndex(of: "]") else { return nil }
        let rawLevel = String(line[levelStart..<levelClose])
        let level = DiagnosticLogLevel(rawLevelString: rawLevel)

        // 3. ` [<category>]`
        let afterLevelClose = line.index(after: levelClose)
        guard afterLevelClose < line.endIndex, line[afterLevelClose] == " " else { return nil }
        let catOpen = line.index(after: afterLevelClose)
        guard catOpen < line.endIndex, line[catOpen] == "[" else { return nil }
        let catStart = line.index(after: catOpen)
        guard let catClose = line[catStart...].firstIndex(of: "]") else { return nil }
        let category = String(line[catStart..<catClose]).trimmingCharacters(in: .whitespaces)

        // 4. Optional ` <message>`
        let afterCatClose = line.index(after: catClose)
        let message: String
        if afterCatClose == line.endIndex {
            message = ""
        } else if line[afterCatClose] == " " {
            message = String(line[line.index(after: afterCatClose)...])
        } else {
            return nil
        }

        return DiagnosticLogEntry(
            id: id,
            timestamp: date,
            timestampText: timestampToken,
            level: level,
            category: category,
            message: message,
            rawLine: line
        )
    }
}
