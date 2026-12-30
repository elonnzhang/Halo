import Foundation
import Combine

/// Which summon path the exclusion list swallowed.
public enum SuppressionTrigger: String, Sendable, Equatable {
    case hotkey
    case doubleTap
}

/// One summon attempt that was dropped because the frontmost app is on
/// the Excluded Apps list (`AppPreferences.whitelistedBundleIDs`).
public struct SuppressionEvent: Equatable, Sendable {
    public let bundleID: String
    public let trigger: SuppressionTrigger
    public let timestamp: Date

    public init(bundleID: String, trigger: SuppressionTrigger, timestamp: Date) {
        self.bundleID = bundleID
        self.trigger = trigger
        self.timestamp = timestamp
    }
}

/// Session-scoped record of suppressed summons, used to answer
/// "Why didn't Halo appear?" in Settings → Excluded Apps.
///
/// Pure value type: a ring buffer of the latest `maxEvents` events plus
/// per-app totals that survive trimming. Never persisted and never leaves
/// the device.
public struct SuppressionTracker: Equatable, Sendable {
    public let maxEvents: Int
    public private(set) var events: [SuppressionEvent] = []
    public private(set) var countsByBundleID: [String: Int] = [:]
    public private(set) var totalCount: Int = 0

    public init(maxEvents: Int = 30) {
        self.maxEvents = max(1, maxEvents)
    }

    internal init(
        maxEvents: Int = 30,
        events: [SuppressionEvent] = [],
        countsByBundleID: [String: Int] = [:],
        totalCount: Int = 0
    ) {
        self.maxEvents = max(1, maxEvents)
        self.events = events
        self.countsByBundleID = countsByBundleID
        self.totalCount = max(0, totalCount)
    }

    internal static func normalizedBundleID(_ bundleID: String) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    internal static func normalizedLowercasedBundleID(_ bundleID: String) -> String? {
        normalizedBundleID(bundleID)?.lowercased()
    }

    internal static func normalizedBundleIDs(_ bundleIDs: Set<String>) -> Set<String> {
        Set(bundleIDs.compactMap(normalizedLowercasedBundleID))
    }

    private static func saturatingSum<S: Sequence>(_ values: S) -> Int where S.Element == Int {
        values.reduce(0) { acc, value in
            let clamped = max(0, value)
            let (sum, overflow) = acc.addingReportingOverflow(clamped)
            return overflow ? Int.max : sum
        }
    }

    public var mostRecent: SuppressionEvent? { events.last }

    public func count(forBundleID bundleID: String) -> Int {
        guard let target = Self.normalizedLowercasedBundleID(bundleID) else { return 0 }
        let matchingCounts = countsByBundleID.compactMap { key, value -> Int? in
            Self.normalizedLowercasedBundleID(key) == target ? value : nil
        }
        return Self.saturatingSum(matchingCounts)
    }

    public mutating func record(
        bundleID: String,
        trigger: SuppressionTrigger,
        at date: Date = Date()
    ) {
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return }
        let target = trimmed.lowercased()
        let bucketKey: String
        if countsByBundleID[trimmed] != nil {
            bucketKey = trimmed
        } else if let existingKey = countsByBundleID.keys.sorted().first(where: {
            Self.normalizedLowercasedBundleID($0) == target
        }) {
            bucketKey = existingKey
        } else {
            bucketKey = trimmed
        }
        events.append(SuppressionEvent(bundleID: trimmed, trigger: trigger, timestamp: date))
        if events.count > maxEvents {
            events.removeFirst(events.count - maxEvents)
        }
        let currentBundleCount = max(0, countsByBundleID[bucketKey] ?? 0)
        countsByBundleID[bucketKey] = currentBundleCount < Int.max ? currentBundleCount + 1 : Int.max
        let currentTotal = max(0, totalCount)
        totalCount = currentTotal < Int.max ? currentTotal + 1 : Int.max
    }

    /// Drop every trace of one app, e.g. after the user resumes Halo in it.
    public mutating func clear(bundleID: String) {
        guard let target = Self.normalizedLowercasedBundleID(bundleID) else { return }
        events.removeAll { Self.normalizedLowercasedBundleID($0.bundleID) == target }
        var removedAny = false
        for key in Array(countsByBundleID.keys) where Self.normalizedLowercasedBundleID(key) == target {
            countsByBundleID.removeValue(forKey: key)
            removedAny = true
        }
        if removedAny {
            totalCount = Self.saturatingSum(countsByBundleID.values)
        }
    }

    /// Keep only suppression traces for bundle IDs still in `allowedBundleIDs`.
    public mutating func prune(keeping allowedBundleIDs: Set<String>) {
        let normalizedAllowed = Self.normalizedBundleIDs(allowedBundleIDs)
        events.removeAll { event in
            guard let key = Self.normalizedLowercasedBundleID(event.bundleID) else { return true }
            return !normalizedAllowed.contains(key)
        }
        var removedAny = false
        for bundleID in Array(countsByBundleID.keys) {
            let keep = Self.normalizedLowercasedBundleID(bundleID).map { normalizedAllowed.contains($0) } ?? false
            if !keep {
                countsByBundleID.removeValue(forKey: bundleID)
                removedAny = true
            }
        }
        if removedAny {
            totalCount = Self.saturatingSum(countsByBundleID.values)
        }
    }

    public mutating func clearAll() {
        events.removeAll()
        countsByBundleID.removeAll()
        totalCount = 0
    }
}

/// Main-actor wrapper that publishes a `SuppressionTracker` to SwiftUI.
///
/// Global state: one in-memory instance per app session, written by the
/// hotkey / double-tap suppression gates in `AppDelegate` and read by the
/// Excluded Apps Settings tab. Nothing is written to disk.
@MainActor
public final class SuppressionMonitor: ObservableObject {
    public static let shared = SuppressionMonitor()

    @Published public private(set) var tracker: SuppressionTracker

    public init(maxEvents: Int = 30) {
        tracker = SuppressionTracker(maxEvents: maxEvents)
    }

    public func record(
        bundleID: String,
        trigger: SuppressionTrigger,
        at date: Date = Date()
    ) {
        // Skip the @Published write (and a Settings redraw) for no-op input.
        guard SuppressionTracker.normalizedBundleID(bundleID) != nil else { return }
        tracker.record(bundleID: bundleID, trigger: trigger, at: date)
    }

    public func clear(bundleID: String) {
        guard let target = SuppressionTracker.normalizedLowercasedBundleID(bundleID) else { return }
        let hasMatchingCount = tracker.countsByBundleID.keys.contains {
            SuppressionTracker.normalizedLowercasedBundleID($0) == target
        }
        let hasMatchingEvent = tracker.events.contains {
            SuppressionTracker.normalizedLowercasedBundleID($0.bundleID) == target
        }
        guard hasMatchingCount || hasMatchingEvent else { return }
        tracker.clear(bundleID: bundleID)
    }

    public func prune(keeping allowedBundleIDs: Set<String>) {
        let normalizedAllowed = SuppressionTracker.normalizedBundleIDs(allowedBundleIDs)
        let hasUnkeptCount = tracker.countsByBundleID.keys.contains { key in
            guard let normalized = SuppressionTracker.normalizedLowercasedBundleID(key) else { return true }
            return !normalizedAllowed.contains(normalized)
        }
        let hasUnkeptEvent = tracker.events.contains { event in
            guard let normalized = SuppressionTracker.normalizedLowercasedBundleID(event.bundleID) else { return true }
            return !normalizedAllowed.contains(normalized)
        }
        guard hasUnkeptCount || hasUnkeptEvent else { return }
        tracker.prune(keeping: normalizedAllowed)
    }

    public func clearAll() {
        guard tracker.totalCount > 0 || !tracker.events.isEmpty else { return }
        tracker.clearAll()
    }
}
