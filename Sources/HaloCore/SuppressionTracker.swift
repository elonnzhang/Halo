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

    public var mostRecent: SuppressionEvent? { events.last }

    public func count(forBundleID bundleID: String) -> Int {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return countsByBundleID[trimmed] ?? 0
    }

    public mutating func record(
        bundleID: String,
        trigger: SuppressionTrigger,
        at date: Date = Date()
    ) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        events.append(SuppressionEvent(bundleID: trimmed, trigger: trigger, timestamp: date))
        if events.count > maxEvents {
            events.removeFirst(events.count - maxEvents)
        }
        countsByBundleID[trimmed, default: 0] += 1
        totalCount += 1
    }

    /// Drop every trace of one app, e.g. after the user resumes Halo in it.
    public mutating func clear(bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        events.removeAll { $0.bundleID == trimmed }
        if let removed = countsByBundleID.removeValue(forKey: trimmed) {
            totalCount -= removed
        }
    }

    /// Keep only suppression traces for bundle IDs still in `allowedBundleIDs`.
    public mutating func prune(keeping allowedBundleIDs: Set<String>) {
        events.removeAll { !allowedBundleIDs.contains($0.bundleID) }
        var removedTotal = 0
        for (bundleID, count) in countsByBundleID where !allowedBundleIDs.contains(bundleID) {
            countsByBundleID.removeValue(forKey: bundleID)
            removedTotal += count
        }
        totalCount -= removedTotal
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
        guard !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        tracker.record(bundleID: bundleID, trigger: trigger, at: date)
    }

    public func clear(bundleID: String) {
        guard tracker.count(forBundleID: bundleID) > 0 else { return }
        tracker.clear(bundleID: bundleID)
    }

    public func prune(keeping allowedBundleIDs: Set<String>) {
        guard tracker.countsByBundleID.keys.contains(where: { !allowedBundleIDs.contains($0) })
            || tracker.events.contains(where: { !allowedBundleIDs.contains($0.bundleID) })
        else { return }
        tracker.prune(keeping: allowedBundleIDs)
    }

    public func clearAll() {
        guard tracker.totalCount > 0 || !tracker.events.isEmpty else { return }
        tracker.clearAll()
    }
}
