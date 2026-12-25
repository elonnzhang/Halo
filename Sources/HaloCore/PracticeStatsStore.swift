import Foundation

/// Best-ever results for one Practice Arena mode.
///
/// Speed metrics are lower-is-better and stay `nil` until a run posts a
/// positive value, so an all-miss run never masquerades as a 0 ms record.
/// `bestAccuracy` is clamped to `0...1`; `bestStreak` counts consecutive
/// correct hits. HaloCore stays Foundation-only; the App layer formats copy.
public struct PracticeModeRecord: Codable, Equatable, Sendable {
    public var completedRuns: Int
    public var bestMedianReactionMs: Int?
    public var bestSingleReactionMs: Int?
    public var bestAccuracy: Double
    public var bestStreak: Int
    public var lastPlayedAt: Date?

    public init(
        completedRuns: Int = 0,
        bestMedianReactionMs: Int? = nil,
        bestSingleReactionMs: Int? = nil,
        bestAccuracy: Double = 0,
        bestStreak: Int = 0,
        lastPlayedAt: Date? = nil
    ) {
        self.completedRuns = completedRuns
        self.bestMedianReactionMs = bestMedianReactionMs
        self.bestSingleReactionMs = bestSingleReactionMs
        self.bestAccuracy = bestAccuracy
        self.bestStreak = bestStreak
        self.lastPlayedAt = lastPlayedAt
    }
}

/// What one completed run changed: which category records it broke plus the
/// updated record. `previousBestMedianMs` carries the pre-run speed best so
/// the summary can show the improvement.
public struct PracticeRecordDelta: Equatable, Sendable {
    public let isNewBestSpeed: Bool
    public let isNewBestAccuracy: Bool
    public let isNewBestStreak: Bool
    public let previousBestMedianMs: Int?
    public let record: PracticeModeRecord

    public init(
        isNewBestSpeed: Bool,
        isNewBestAccuracy: Bool,
        isNewBestStreak: Bool,
        previousBestMedianMs: Int?,
        record: PracticeModeRecord
    ) {
        self.isNewBestSpeed = isNewBestSpeed
        self.isNewBestAccuracy = isNewBestAccuracy
        self.isNewBestStreak = isNewBestStreak
        self.previousBestMedianMs = previousBestMedianMs
        self.record = record
    }

    public var hasAnyNewRecord: Bool {
        isNewBestSpeed || isNewBestAccuracy || isNewBestStreak
    }
}

/// Persists per-mode practice personal bests in `UserDefaults` as a single
/// JSON blob keyed by `PracticeMode.rawValue`. Undecodable data is treated as
/// "no records yet" and is replaced by the next `submit`.
public final class PracticeStatsStore {
    public static let storageKey = "halo.practice.stats.v1"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Stored best for `mode`, or `nil` when that mode has never been played.
    public func record(for mode: PracticeMode) -> PracticeModeRecord? {
        loadRecords()[mode.rawValue]
    }

    /// Fold one completed run into the mode's record. Every call counts as a
    /// completed run; callers must invoke it once per finished session.
    @discardableResult
    public func submit(_ summary: PracticeSummary, at date: Date = Date()) -> PracticeRecordDelta {
        var records = loadRecords()
        let previous = records[summary.mode.rawValue]
        var record = previous ?? PracticeModeRecord()
        let previousBestMedianMs = previous?.bestMedianReactionMs

        let isNewBestSpeed: Bool
        if summary.medianReactionMs > 0 {
            if let existing = record.bestMedianReactionMs {
                isNewBestSpeed = summary.medianReactionMs < existing
                if isNewBestSpeed {
                    record.bestMedianReactionMs = summary.medianReactionMs
                }
            } else {
                isNewBestSpeed = true
                record.bestMedianReactionMs = summary.medianReactionMs
            }
        } else {
            isNewBestSpeed = false
        }

        if summary.bestReactionMs > 0 {
            record.bestSingleReactionMs = min(
                record.bestSingleReactionMs ?? summary.bestReactionMs,
                summary.bestReactionMs
            )
        }

        let clampedAccuracy = min(1, max(0, summary.accuracy))
        let isNewBestAccuracy = clampedAccuracy > record.bestAccuracy
        if isNewBestAccuracy {
            record.bestAccuracy = clampedAccuracy
        }

        let streak = max(0, summary.longestStreak)
        let isNewBestStreak = streak > record.bestStreak
        if isNewBestStreak {
            record.bestStreak = streak
        }

        record.completedRuns += 1
        record.lastPlayedAt = date
        records[summary.mode.rawValue] = record
        save(records)

        return PracticeRecordDelta(
            isNewBestSpeed: isNewBestSpeed,
            isNewBestAccuracy: isNewBestAccuracy,
            isNewBestStreak: isNewBestStreak,
            previousBestMedianMs: previousBestMedianMs,
            record: record
        )
    }

    /// Clears every mode when `mode` is `nil`, otherwise only that mode.
    public func reset(mode: PracticeMode? = nil) {
        guard let mode else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        var records = loadRecords()
        guard records.removeValue(forKey: mode.rawValue) != nil else { return }
        if records.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else {
            save(records)
        }
    }

    // MARK: - Storage

    private func loadRecords() -> [String: PracticeModeRecord] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [:] }
        guard let decoded = try? JSONDecoder().decode([String: PracticeModeRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func save(_ records: [String: PracticeModeRecord]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
