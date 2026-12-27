import Foundation

/// Best-ever results for one Practice Arena mode.
///
/// Speed metrics are lower-is-better and stay `nil` until a run posts a
/// positive value, so an all-miss run never masquerades as a 0 ms record.
/// `bestAccuracy` is clamped to `0...1`; `bestStreak` counts consecutive
/// correct hits. HaloCore stays Foundation-only; the App layer formats copy.
public struct PracticeModeRecord: Codable, Equatable, Sendable {
    public static let maxRecentRuns = 12

    public var completedRuns: Int
    public var bestMedianReactionMs: Int?
    public var bestSingleReactionMs: Int?
    public var bestAccuracy: Double
    public var bestStreak: Int
    public var lastPlayedAt: Date?
    public var recentMedianMs: [Int]

    private enum CodingKeys: String, CodingKey {
        case completedRuns
        case bestMedianReactionMs
        case bestSingleReactionMs
        case bestAccuracy
        case bestStreak
        case lastPlayedAt
        case recentMedianMs
    }

    public init(
        completedRuns: Int = 0,
        bestMedianReactionMs: Int? = nil,
        bestSingleReactionMs: Int? = nil,
        bestAccuracy: Double = 0,
        bestStreak: Int = 0,
        lastPlayedAt: Date? = nil,
        recentMedianMs: [Int] = []
    ) {
        self.completedRuns = max(0, completedRuns)
        self.bestMedianReactionMs = bestMedianReactionMs.flatMap { $0 > 0 ? $0 : nil }
        self.bestSingleReactionMs = bestSingleReactionMs.flatMap { $0 > 0 ? $0 : nil }
        self.bestAccuracy = bestAccuracy.isFinite ? min(1, max(0, bestAccuracy)) : 0
        self.bestStreak = max(0, bestStreak)
        self.lastPlayedAt = lastPlayedAt.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil }
        self.recentMedianMs = Array(recentMedianMs.filter { $0 > 0 }.suffix(Self.maxRecentRuns))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        completedRuns = max(0, try container.decode(Int.self, forKey: .completedRuns))
        let rawBestMedian = try container.decodeIfPresent(Int.self, forKey: .bestMedianReactionMs)
        bestMedianReactionMs = rawBestMedian.flatMap { $0 > 0 ? $0 : nil }
        let rawBestSingle = try container.decodeIfPresent(Int.self, forKey: .bestSingleReactionMs)
        bestSingleReactionMs = rawBestSingle.flatMap { $0 > 0 ? $0 : nil }
        let rawBestAccuracy = try container.decode(Double.self, forKey: .bestAccuracy)
        bestAccuracy = rawBestAccuracy.isFinite ? min(1, max(0, rawBestAccuracy)) : 0
        bestStreak = max(0, try container.decode(Int.self, forKey: .bestStreak))
        let rawLastPlayed = try container.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        lastPlayedAt = rawLastPlayed.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil }
        let rawRecent = try container.decodeIfPresent([Int].self, forKey: .recentMedianMs) ?? []
        recentMedianMs = Array(rawRecent.filter { $0 > 0 }.suffix(Self.maxRecentRuns))
    }

    /// Change in median reaction time from the oldest to the newest run in
    /// `recentMedianMs`. Negative values mean the player is getting faster;
    /// `nil` until at least two valid runs are recorded.
    public var recentTrendDeltaMs: Int? {
        guard recentMedianMs.count >= 2,
              let first = recentMedianMs.first,
              let last = recentMedianMs.last else {
            return nil
        }
        let (diff, overflow) = last.subtractingReportingOverflow(first)
        if overflow {
            return last >= first ? Int.max : Int.min
        }
        return diff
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
/// JSON blob keyed by `PracticeMode.rawValue`. Corrupted per-mode entries are
/// skipped individually without wiping healthy modes; completely undecodable
/// data is treated as "no records yet" and is replaced by the next `submit`.
public final class PracticeStatsStore: @unchecked Sendable {
    public static let storageKey = "halo.practice.stats.v1"

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "halo.practice-stats-store")

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Stored best for `mode`, or `nil` when that mode has never been played.
    public func record(for mode: PracticeMode) -> PracticeModeRecord? {
        queue.sync {
            loadRecords()[mode.rawValue]
        }
    }

    /// Fold one completed run into the mode's record. Every call counts as a
    /// completed run; callers must invoke it once per finished session.
    @discardableResult
    public func submit(_ summary: PracticeSummary, at date: Date = Date()) -> PracticeRecordDelta {
        let sanitizedDate = date.timeIntervalSinceReferenceDate.isFinite ? date : Date()
        return queue.sync {
            var records = loadRecords()
            let previous = records[summary.mode.rawValue]
            var record = previous ?? PracticeModeRecord()
            let previousBestMedianMs = previous?.bestMedianReactionMs

            let isNewBestSpeed: Bool
            if summary.medianReactionMs > 0 {
                record.recentMedianMs.append(summary.medianReactionMs)
                if record.recentMedianMs.count > PracticeModeRecord.maxRecentRuns {
                    record.recentMedianMs.removeFirst(
                        record.recentMedianMs.count - PracticeModeRecord.maxRecentRuns
                    )
                }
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

            let clampedAccuracy = summary.accuracy.isFinite ? min(1, max(0, summary.accuracy)) : 0
            let isNewBestAccuracy = clampedAccuracy > record.bestAccuracy
            if isNewBestAccuracy {
                record.bestAccuracy = clampedAccuracy
            }

            let streak = max(0, summary.longestStreak)
            let isNewBestStreak = streak > record.bestStreak
            if isNewBestStreak {
                record.bestStreak = streak
            }

            if record.completedRuns < Int.max {
                record.completedRuns += 1
            }
            record.lastPlayedAt = sanitizedDate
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
    }

    /// Clears every mode when `mode` is `nil`, otherwise only that mode.
    public func reset(mode: PracticeMode? = nil) {
        queue.sync {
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
    }

    // MARK: - Storage

    /// Lossy wrapper so one corrupt mode entry drops only that mode instead
    /// of wiping healthy sibling modes.
    private struct LossyPracticeModeRecord: Decodable {
        let value: PracticeModeRecord?

        init(from decoder: Decoder) throws {
            self.value = try? PracticeModeRecord(from: decoder)
        }
    }

    private func loadRecords() -> [String: PracticeModeRecord] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [:] }
        guard let decoded = try? JSONDecoder().decode([String: LossyPracticeModeRecord?].self, from: data) else {
            return [:]
        }
        return decoded.compactMapValues { $0?.value }
    }

    private func save(_ records: [String: PracticeModeRecord]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
