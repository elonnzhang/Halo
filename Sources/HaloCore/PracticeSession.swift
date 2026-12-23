import Foundation

/// Practice Arena training modes. Pure value describing how a session picks
/// its targets and how many rounds it runs; the App layer maps each case to
/// a localized title.
public enum PracticeMode: String, CaseIterable, Sendable {
    /// Walk the four cardinal directions in order (12 → 3 → 6 → 9 o'clock,
    /// or the nearest slots for the current slot count).
    case guided
    /// Random pinned slots, never the same slot twice in a row.
    case speedDrill
    /// *Hue* tribute: the wheel hides icons and labels, the user hits the
    /// target by identity colour + direction alone.
    case colorMemory

    public var roundCount: Int {
        switch self {
        case .guided: return 4
        case .speedDrill, .colorMemory: return 8
        }
    }
}

/// One wheel slot as the session sees it. The App layer resolves the name,
/// bundle ID and identity colour; HaloCore never touches AppKit here.
public struct PracticeTarget: Equatable, Sendable {
    public var slotIndex: Int
    public var appName: String
    public var bundleID: String?
    public var color: IdentityColor?

    public init(slotIndex: Int, appName: String, bundleID: String? = nil, color: IdentityColor? = nil) {
        self.slotIndex = slotIndex
        self.appName = appName
        self.bundleID = bundleID
        self.color = color
    }
}

public struct PracticeAttempt: Equatable, Sendable {
    public var targetSlot: Int
    public var chosenSlot: Int
    public var isCorrect: Bool
    public var reactionTimeMs: Int

    public init(targetSlot: Int, chosenSlot: Int, isCorrect: Bool, reactionTimeMs: Int) {
        self.targetSlot = targetSlot
        self.chosenSlot = chosenSlot
        self.isCorrect = isCorrect
        self.reactionTimeMs = reactionTimeMs
    }
}

public struct PracticeSummary: Equatable, Sendable {
    public var mode: PracticeMode
    public var totalRounds: Int
    public var correctCount: Int
    /// 0...1
    public var accuracy: Double
    /// Median reaction time of correct hits; 0 when there were none.
    public var medianReactionMs: Int
    /// Fastest correct hit; 0 when there were none.
    public var bestReactionMs: Int
    public var longestStreak: Int

    public init(
        mode: PracticeMode,
        totalRounds: Int,
        correctCount: Int,
        accuracy: Double,
        medianReactionMs: Int,
        bestReactionMs: Int,
        longestStreak: Int
    ) {
        self.mode = mode
        self.totalRounds = totalRounds
        self.correctCount = correctCount
        self.accuracy = accuracy
        self.medianReactionMs = medianReactionMs
        self.bestReactionMs = bestReactionMs
        self.longestStreak = longestStreak
    }
}

/// Small deterministic PRNG (SplitMix64) so tests can pin target sequences
/// with a seed. Not for anything security-related.
public struct PracticeRandom: RandomNumberGenerator, Equatable, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// State machine for one Practice Arena run. Value type: the UI holds it in
/// `@Published` state and mutates through `submit` / `restart`.
///
/// Each round takes exactly one submission; a miss still advances so a run
/// always ends after `mode.roundCount` attempts.
public struct PracticeSession: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case inProgress(round: Int)
        case completed(PracticeSummary)
    }

    public let mode: PracticeMode
    /// One entry per wheel slot, indexed by `slotIndex`.
    public let slots: [PracticeTarget]
    public private(set) var seed: UInt64
    public private(set) var targets: [PracticeTarget] = []
    public private(set) var attempts: [PracticeAttempt] = []
    public private(set) var currentStreak = 0
    public private(set) var longestStreak = 0
    public private(set) var state: State = .inProgress(round: 0)

    /// `slots` must describe every wheel slot in order; entries whose
    /// `slotIndex` doesn't match their position are re-indexed.
    public init(mode: PracticeMode, slots: [PracticeTarget], seed: UInt64) {
        self.mode = mode
        self.slots = slots.enumerated().map { offset, slot in
            var s = slot
            s.slotIndex = offset
            return s
        }
        self.seed = seed
        reset()
    }

    public var slotCount: Int { slots.count }

    public var currentRound: Int? {
        if case .inProgress(let round) = state { return round }
        return nil
    }

    public var currentTarget: PracticeTarget? {
        guard let round = currentRound, targets.indices.contains(round) else { return nil }
        return targets[round]
    }

    public var isCompleted: Bool {
        if case .completed = state { return true }
        return false
    }

    /// 0...1 share of rounds answered.
    public var progress: Double {
        guard !targets.isEmpty else { return 1 }
        return Double(attempts.count) / Double(targets.count)
    }

    public var correctCount: Int { attempts.filter(\.isCorrect).count }

    /// Record the user's choice for the current round. Advances to the next
    /// round, or to `.completed` after the last one. Calls after completion
    /// (or on a session with no slots) are ignored: the returned attempt has
    /// `targetSlot == -1` and nothing is recorded.
    @discardableResult
    public mutating func submit(slotIndex: Int, elapsedMs: Int) -> PracticeAttempt {
        let reaction = max(0, elapsedMs)
        guard let round = currentRound, let target = currentTarget else {
            return PracticeAttempt(targetSlot: -1, chosenSlot: slotIndex, isCorrect: false, reactionTimeMs: reaction)
        }
        let correct = slotIndex == target.slotIndex
        let attempt = PracticeAttempt(
            targetSlot: target.slotIndex,
            chosenSlot: slotIndex,
            isCorrect: correct,
            reactionTimeMs: reaction
        )
        attempts.append(attempt)
        if correct {
            currentStreak += 1
            longestStreak = max(longestStreak, currentStreak)
        } else {
            currentStreak = 0
        }
        let next = round + 1
        state = next < targets.count ? .inProgress(round: next) : .completed(makeSummary())
        return attempt
    }

    /// Start over. With no argument the original seed is reused, so the
    /// target sequence is identical and repeated calls are idempotent.
    public mutating func restart(seed newSeed: UInt64? = nil) {
        if let newSeed { seed = newSeed }
        reset()
    }

    // MARK: - Statistics

    /// Median of `values`; mean of the two middle values (rounded down) for
    /// an even count; 0 for an empty list.
    public static func median(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    private func makeSummary() -> PracticeSummary {
        let hits = attempts.filter(\.isCorrect).map(\.reactionTimeMs)
        let total = attempts.count
        return PracticeSummary(
            mode: mode,
            totalRounds: total,
            correctCount: hits.count,
            accuracy: total > 0 ? Double(hits.count) / Double(total) : 0,
            medianReactionMs: Self.median(hits),
            bestReactionMs: hits.min() ?? 0,
            longestStreak: longestStreak
        )
    }

    // MARK: - Target generation

    private mutating func reset() {
        var rng = PracticeRandom(seed: seed)
        targets = Self.makeTargets(mode: mode, slots: slots, using: &rng)
        attempts = []
        currentStreak = 0
        longestStreak = 0
        state = targets.isEmpty ? .completed(makeSummary()) : .inProgress(round: 0)
    }

    static func makeTargets(
        mode: PracticeMode,
        slots: [PracticeTarget],
        using rng: inout PracticeRandom
    ) -> [PracticeTarget] {
        let n = slots.count
        guard n > 0 else { return [] }
        switch mode {
        case .guided:
            return guidedSlotIndices(slotCount: n).map { slots[$0] }
        case .speedDrill:
            return randomSequence(pool: speedDrillPool(slots), all: slots,
                                  count: mode.roundCount, using: &rng)
        case .colorMemory:
            let colored = slots.filter { $0.color != nil }
            let pool = colored.count >= 2 ? colored : speedDrillPool(slots)
            return randomSequence(pool: pool, all: slots,
                                  count: mode.roundCount, using: &rng)
        }
    }

    /// Slots nearest 12, 3, 6 and 9 o'clock, in that order. Distinct for any
    /// slot count >= 4; smaller wheels cycle through what they have.
    public static func guidedSlotIndices(slotCount n: Int) -> [Int] {
        guard n > 0 else { return [] }
        return (0..<PracticeMode.guided.roundCount).map { k in
            n >= 4 ? k * n / 4 : k % n
        }
    }

    /// Pinned slots when at least two are pinned, otherwise every slot.
    private static func speedDrillPool(_ slots: [PracticeTarget]) -> [PracticeTarget] {
        let pinned = slots.filter { $0.bundleID != nil }
        return pinned.count >= 2 ? pinned : slots
    }

    /// Random draw that never repeats the previous slot while the pool has
    /// at least two entries.
    private static func randomSequence(
        pool: [PracticeTarget],
        all: [PracticeTarget],
        count: Int,
        using rng: inout PracticeRandom
    ) -> [PracticeTarget] {
        let source = pool.isEmpty ? all : pool
        var result: [PracticeTarget] = []
        var previous: Int?
        for _ in 0..<count {
            var candidates = source.filter { $0.slotIndex != previous }
            if candidates.isEmpty { candidates = source }
            let pick = candidates[Int.random(in: 0..<candidates.count, using: &rng)]
            result.append(pick)
            previous = pick.slotIndex
        }
        return result
    }

    // MARK: - Direction labels

    /// Compass label ("N", "NE", … "NW") for a slot sitting exactly on one
    /// of the eight compass points; `nil` otherwise, so the UI can fall back
    /// to the slot number.
    public static func compassLabel(slot: Int, slotCount n: Int) -> String? {
        guard n > 0, (0..<n).contains(slot) else { return nil }
        // Slot angle in eighths of a turn: slot * 8 / n must be integral.
        let scaled = slot * 8
        guard scaled % n == 0 else { return nil }
        let labels = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return labels[(scaled / n) % 8]
    }
}
