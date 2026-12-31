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

    var defaultShareLabel: String {
        switch self {
        case .guided: return "Guided"
        case .speedDrill: return "Speed Drill"
        case .colorMemory: return "Color Memory"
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

    public var isApp: Bool { bundleID != nil }

    /// True when this slot holds an app with a chromatic (non-neutral) identity
    /// colour suitable for Color Memory drills.
    public var hasChromaticColor: Bool {
        bundleID != nil && (color?.chroma ?? 0) > 0
    }
}

/// Plan describing how Practice Arena should warm missing app identity colours
/// for the current wheel snapshot: either hydrating directly from newly cached
/// shared colours, extracting missing bundle IDs off-main, or both.
public struct PracticeColorWarmupPlan: Equatable, Sendable {
    public let hasNewlyCachedColors: Bool
    public let missingBundleIDs: [String]

    public init(hasNewlyCachedColors: Bool, missingBundleIDs: [String]) {
        self.hasNewlyCachedColors = hasNewlyCachedColors
        self.missingBundleIDs = missingBundleIDs
    }
}

/// Reason why a practice mode cannot build a valid quiz from the current wheel
/// snapshot (for example, when fewer than 2 real apps are present — empty slots
/// never masquerade as apps).
public enum PracticeUnavailableReason: Equatable, Sendable {
    case noSlots
    case insufficientApps(required: Int, available: Int)
    case insufficientColoredApps(required: Int, available: Int)
}

public extension WheelSlotSnapshot {
    /// Convert a resolved live-wheel snapshot into `PracticeTarget` entries,
    /// preserving exact slot indices, display slot count, app names, and final
    /// conflict-resolved identity colours. Empty slots keep `bundleID == nil`
    /// and `color == nil` so they never masquerade as apps.
    func practiceTargets(emptyLabel: (Int) -> String = { "Slot \($0 + 1)" }) -> [PracticeTarget] {
        slots.map { slot in
            guard let app = slot.app else {
                return PracticeTarget(
                    slotIndex: slot.index,
                    appName: emptyLabel(slot.index),
                    bundleID: nil,
                    color: nil
                )
            }
            return PracticeTarget(
                slotIndex: slot.index,
                appName: app.name,
                bundleID: app.bundleID,
                color: slot.hasCandidateColor ? slot.identityColor : nil
            )
        }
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

    /// Privacy-safe 1-line plain-text summary suitable for copying or sharing.
    /// Contains only `modeLabel` and aggregate performance stats — never bundle
    /// IDs, file paths, or app names.
    public func shareableSummaryText(modeLabel: String) -> String {
        let sanitizedMode = modeLabel
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let resolvedMode = sanitizedMode.isEmpty ? mode.defaultShareLabel : sanitizedMode
        let clampedAccuracy = accuracy.isFinite ? min(1, max(0, accuracy)) : 0
        let accuracyPercent = Int((clampedAccuracy * 100).rounded())
        let safeMedian = max(0, medianReactionMs)
        let safeBest = max(0, bestReactionMs)
        let medianText = correctCount > 0 ? "\(safeMedian) ms median" : "— median"
        let fastestText = correctCount > 0 ? "\(safeBest) ms fastest" : "— fastest"
        let safeStreak = max(0, longestStreak)
        return "Halo Practice · \(resolvedMode) · \(accuracyPercent)% accuracy · \(medianText) · \(fastestText) · \(safeStreak) streak"
    }
}

/// Coaching insight pointing to the single wheel direction with the most misses
/// or slowest reaction time in a finished Speed Drill or Color Memory run.
public struct PracticeDirectionInsight: Equatable, Sendable {
    public var slotIndex: Int
    public var appName: String
    public var directionLabel: String
    public var averageReactionMs: Int
    public var missCount: Int
    public var attempts: Int

    public init(
        slotIndex: Int,
        appName: String,
        directionLabel: String,
        averageReactionMs: Int,
        missCount: Int,
        attempts: Int
    ) {
        self.slotIndex = slotIndex
        self.appName = appName
        self.directionLabel = directionLabel
        self.averageReactionMs = averageReactionMs
        self.missCount = missCount
        self.attempts = attempts
    }
}

/// Pause-aware round stopwatch backed by monotonic uptime timestamps.
/// Accumulates only active (non-paused) intervals so minimizing Practice Arena
/// or locking the screen mid-round never inflates reaction-time stats.
public struct PracticeRoundClock: Equatable, Sendable {
    public private(set) var accumulatedSeconds: Double = 0
    public private(set) var activeSegmentStart: Double?
    public private(set) var isPaused: Bool = false
    public private(set) var isRunning: Bool = false

    public init() {}

    /// Starts (or restarts) timing a fresh round at `uptime`. When `isPaused`
    /// is `true`, the clock enters the running-but-paused state at 0 ms until
    /// `resume(at:)` is called.
    public mutating func start(at uptime: Double, isPaused: Bool = false) {
        accumulatedSeconds = 0
        isRunning = true
        self.isPaused = isPaused
        activeSegmentStart = (!isPaused && uptime.isFinite) ? uptime : nil
    }

    /// Pauses the active segment at `uptime` and folds any positive finite
    /// elapsed delta into `accumulatedSeconds`. Idempotent when already paused
    /// or not running.
    public mutating func pause(at uptime: Double) {
        guard isRunning, !isPaused else { return }
        if let start = activeSegmentStart, start.isFinite, uptime.isFinite {
            let delta = uptime - start
            if delta.isFinite, delta > 0 {
                let sum = accumulatedSeconds + delta
                accumulatedSeconds = sum.isFinite ? sum : Double.greatestFiniteMagnitude
            }
        }
        activeSegmentStart = nil
        isPaused = true
    }

    /// Resumes a paused running round at `uptime`. Idempotent when already
    /// active or not running.
    public mutating func resume(at uptime: Double) {
        guard isRunning, isPaused else { return }
        isPaused = false
        activeSegmentStart = uptime.isFinite ? uptime : nil
    }

    /// Total active elapsed time in milliseconds at `uptime`, clamped to
    /// `0...Int.max` and resilient to non-finite or backwards timestamps.
    public func elapsedMs(at uptime: Double) -> Int {
        guard isRunning else { return 0 }
        let base = (accumulatedSeconds.isFinite && accumulatedSeconds > 0) ? accumulatedSeconds : 0
        let active: Double
        if !isPaused, let start = activeSegmentStart, start.isFinite, uptime.isFinite {
            let delta = uptime - start
            active = (delta.isFinite && delta > 0) ? delta : 0
        } else {
            active = 0
        }
        let total = base + active
        guard total > 0 else { return 0 }
        guard total.isFinite else { return Int.max }
        let ms = (total * 1000).rounded()
        guard ms > 0 else { return 0 }
        guard ms.isFinite, ms < Double(Int.max) else { return Int.max }
        return Int(ms)
    }

    /// Stops and zeroes the clock.
    public mutating func reset() {
        accumulatedSeconds = 0
        activeSegmentStart = nil
        isPaused = false
        isRunning = false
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
        case unavailable(PracticeUnavailableReason)
    }

    public let mode: PracticeMode
    /// One entry per wheel slot, indexed by `slotIndex`.
    public private(set) var slots: [PracticeTarget]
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

    public var isUnavailable: Bool {
        if case .unavailable = state { return true }
        return false
    }

    public var unavailableReason: PracticeUnavailableReason? {
        if case .unavailable(let reason) = state { return reason }
        return nil
    }

    public var appCount: Int { slots.filter(\.isApp).count }
    public var coloredAppCount: Int { slots.filter(\.hasChromaticColor).count }

    /// 0...1 share of rounds answered.
    public var progress: Double {
        guard !targets.isEmpty else { return isUnavailable ? 0 : 1 }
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

    /// Hydrate slot metadata (for example newly warmed identity colours in
    /// Color Memory) without swapping Round 1's live target mid-aim.
    ///
    /// - If the session is `.unavailable`, rebuilds from `updatedSlots` so the
    ///   run unlocks as soon as warmup yields enough eligible apps.
    /// - If the session is still on Round 1 (`round == 0`, `attempts.isEmpty`),
    ///   preserves `targets[0]`'s slot with its refreshed metadata when it
    ///   remains eligible for `mode` and regenerates `targets[1...]` from the
    ///   hydrated pool (with `previous = current.slotIndex` so Round 2 never
    ///   repeats Round 1). If Round 1 is no longer eligible, falls back cleanly
    ///   to `PracticeSession(mode:slots:seed:)`.
    /// - If the user has already advanced past Round 1, recorded attempts, or
    ///   completed the run, returns `self` unchanged.
    public func hydratingSlots(_ updatedSlots: [PracticeTarget], seed: UInt64) -> PracticeSession {
        if case .unavailable = state {
            return PracticeSession(mode: mode, slots: updatedSlots, seed: seed)
        }

        guard case .inProgress(let round) = state,
              round == 0,
              attempts.isEmpty,
              let current = currentTarget
        else {
            return self
        }

        let normalizedSlots = updatedSlots.enumerated().map { offset, slot in
            var s = slot
            s.slotIndex = offset
            return s
        }

        guard Self.unavailability(mode: mode, slots: normalizedSlots) == nil,
              let refreshedCurrent = normalizedSlots.first(where: { $0.slotIndex == current.slotIndex }),
              Self.bundleIDsMatch(refreshedCurrent.bundleID, current.bundleID)
        else {
            return PracticeSession(mode: mode, slots: normalizedSlots, seed: seed)
        }

        let remainingCount = max(0, mode.roundCount - 1)
        var rng = PracticeRandom(seed: seed)
        let tail: [PracticeTarget]
        switch mode {
        case .guided:
            let guidedIndices = Self.guidedSlotIndices(slotCount: normalizedSlots.count)
            guard guidedIndices.first == refreshedCurrent.slotIndex else {
                return PracticeSession(mode: mode, slots: normalizedSlots, seed: seed)
            }
            tail = guidedIndices.dropFirst().map { normalizedSlots[$0] }
        case .speedDrill:
            let apps = normalizedSlots.filter(\.isApp)
            guard refreshedCurrent.isApp, apps.count >= 2 else {
                return PracticeSession(mode: mode, slots: normalizedSlots, seed: seed)
            }
            tail = Self.randomSequence(
                pool: apps,
                count: remainingCount,
                initialPrevious: refreshedCurrent.slotIndex,
                using: &rng
            )
        case .colorMemory:
            let colored = normalizedSlots.filter(\.hasChromaticColor)
            guard refreshedCurrent.hasChromaticColor, colored.count >= 2 else {
                return PracticeSession(mode: mode, slots: normalizedSlots, seed: seed)
            }
            tail = Self.randomSequence(
                pool: colored,
                count: remainingCount,
                initialPrevious: refreshedCurrent.slotIndex,
                using: &rng
            )
        }

        var copy = self
        copy.slots = normalizedSlots
        copy.seed = seed
        copy.targets = [refreshedCurrent] + tail
        return copy
    }

    /// Updates `appName` in place across `slots` and `targets` for any entry
    /// whose `bundleID` matches a non-empty trimmed value in `namesByBundleID`.
    ///
    /// Strictly preserves `mode`, `seed`, `targets` order and `slotIndex`,
    /// `attempts`, `currentStreak`, `longestStreak`, and `state` across
    /// `.inProgress(round:)`, `.completed`, and `.unavailable` sessions.
    public func updatingDisplayNames(_ namesByBundleID: [String: String]) -> PracticeSession {
        guard !namesByBundleID.isEmpty else { return self }

        var copy = self
        var changed = false
        for index in copy.slots.indices {
            guard let rawBundleID = copy.slots[index].bundleID,
                  let updatedName = WheelSlotNameWarmupPolicy.resolvedCachedName(
                      for: rawBundleID,
                      nameCache: namesByBundleID,
                      runningNames: [:],
                      usageNames: [:]
                  ),
                  copy.slots[index].appName != updatedName
            else { continue }
            copy.slots[index].appName = updatedName
            changed = true
        }
        for index in copy.targets.indices {
            guard let rawBundleID = copy.targets[index].bundleID,
                  let updatedName = WheelSlotNameWarmupPolicy.resolvedCachedName(
                      for: rawBundleID,
                      nameCache: namesByBundleID,
                      runningNames: [:],
                      usageNames: [:]
                  ),
                  copy.targets[index].appName != updatedName
            else { continue }
            copy.targets[index].appName = updatedName
            changed = true
        }
        return changed ? copy : self
    }

    private static func normalizedBundleID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private static func bundleIDKey(_ raw: String?) -> String? {
        normalizedBundleID(raw)?.lowercased()
    }

    private static func bundleIDsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case (let l?, let r?):
            guard let lKey = bundleIDKey(l), let rKey = bundleIDKey(r) else {
                return false
            }
            return lKey == rKey
        default:
            return false
        }
    }

    // MARK: - Statistics

    /// Median of `values`; mean of the two middle values (rounded down) for
    /// an even count; 0 for an empty list.
    public static func median(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            let lo = sorted[mid - 1]
            let hi = sorted[mid]
            // Overflow-free exact floor((lo + hi) / 2) for all signed Int pairs.
            return (lo & hi) + ((lo ^ hi) >> 1)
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
        attempts = []
        currentStreak = 0
        longestStreak = 0

        if let reason = Self.unavailability(mode: mode, slots: slots) {
            targets = []
            state = .unavailable(reason)
            return
        }

        targets = Self.makeTargets(mode: mode, slots: slots, using: &rng)
        state = targets.isEmpty ? .completed(makeSummary()) : .inProgress(round: 0)
    }

    public static func unavailability(
        mode: PracticeMode,
        slots: [PracticeTarget]
    ) -> PracticeUnavailableReason? {
        guard !slots.isEmpty else { return .noSlots }
        switch mode {
        case .guided:
            return nil
        case .speedDrill:
            let apps = slots.filter(\.isApp).count
            return apps >= 2 ? nil : .insufficientApps(required: 2, available: apps)
        case .colorMemory:
            let colored = slots.filter(\.hasChromaticColor).count
            return colored >= 2 ? nil : .insufficientColoredApps(required: 2, available: colored)
        }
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
            let apps = slots.filter(\.isApp)
            guard apps.count >= 2 else { return [] }
            return randomSequence(pool: apps, count: mode.roundCount, using: &rng)
        case .colorMemory:
            let colored = slots.filter(\.hasChromaticColor)
            guard colored.count >= 2 else { return [] }
            return randomSequence(pool: colored, count: mode.roundCount, using: &rng)
        }
    }

    /// Slots nearest 12, 3, 6 and 9 o'clock, in that order. On single-ring
    /// wheels (`1...12`) this spans the full ring; on multi-ring wheels
    /// (`13...WheelSlotResolver.maxDynamicSlotCount`) it spans the inner ring
    /// (matching `RadialGeometry.ringCounts(for:)`'s inner ring count) so
    /// guided cardinals stay on the true inner directions instead of jumping
    /// into outer rings. Distinct for any slot count >= 4; smaller wheels
    /// cycle through what they have.
    public static func guidedSlotIndices(slotCount n: Int) -> [Int] {
        guard n > 0 else { return [] }
        let ringCount: Int
        if n > 12 && n <= WheelSlotResolver.maxDynamicSlotCount {
            ringCount = WheelRingPartition.ringCounts(for: n).first ?? n
        } else {
            ringCount = n
        }
        return (0..<PracticeMode.guided.roundCount).map { k in
            ringCount >= 4 ? k * (ringCount / 4) + (k * (ringCount % 4)) / 4 : k % ringCount
        }
    }

    /// Random draw that never repeats the previous slot while the pool has
    /// at least two entries.
    private static func randomSequence(
        pool: [PracticeTarget],
        count: Int,
        initialPrevious: Int? = nil,
        using rng: inout PracticeRandom
    ) -> [PracticeTarget] {
        guard !pool.isEmpty, count > 0 else { return [] }
        var result: [PracticeTarget] = []
        result.reserveCapacity(count)
        var previous = initialPrevious
        for _ in 0..<count {
            var candidates = pool.filter { $0.slotIndex != previous }
            if candidates.isEmpty { candidates = pool }
            let pick = candidates[Int.random(in: 0..<candidates.count, using: &rng)]
            result.append(pick)
            previous = pick.slotIndex
        }
        return result
    }

    // MARK: - Coaching & Sharing

    /// Aggregates per-slot reaction times and misses across a finished Speed
    /// Drill or Color Memory run and returns the single weakest direction to
    /// practise next.
    ///
    /// Returns `nil` when the session is not completed, for `.guided` mode,
    /// when fewer than 2 distinct slots were quizzed, or when the worst slot
    /// had zero misses and its average reaction time is within
    /// `medianReactionMs + 40`.
    public var weakestDirection: PracticeDirectionInsight? {
        guard case .completed(let summary) = state else { return nil }
        return Self.computeWeakestDirection(
            mode: mode,
            slots: slots,
            attempts: attempts,
            medianReactionMs: summary.medianReactionMs
        )
    }

    static func computeWeakestDirection(
        mode: PracticeMode,
        slots: [PracticeTarget],
        attempts: [PracticeAttempt],
        medianReactionMs: Int
    ) -> PracticeDirectionInsight? {
        guard mode == .speedDrill || mode == .colorMemory else { return nil }

        var bySlot: [Int: [PracticeAttempt]] = [:]
        for attempt in attempts where slots.indices.contains(attempt.targetSlot) {
            bySlot[attempt.targetSlot, default: []].append(attempt)
        }
        guard bySlot.count >= 2 else { return nil }

        let insights: [PracticeDirectionInsight] = bySlot.compactMap { slotIndex, slotAttempts in
            let count = slotAttempts.count
            guard count > 0 else { return nil }
            var quotient = 0
            var remainder = 0
            var misses = 0
            for attempt in slotAttempts {
                let reaction = max(0, attempt.reactionTimeMs)
                quotient += reaction / count
                remainder += reaction % count
                if remainder >= count {
                    quotient += 1
                    remainder -= count
                }
                if !attempt.isCorrect {
                    misses += 1
                }
            }
            let slot = slots[slotIndex]
            return PracticeDirectionInsight(
                slotIndex: slotIndex,
                appName: slot.appName,
                directionLabel: Self.directionLabel(slot: slotIndex, slotCount: slots.count),
                averageReactionMs: quotient,
                missCount: misses,
                attempts: count
            )
        }

        guard let weakest = insights.min(by: { lhs, rhs in
            if lhs.missCount != rhs.missCount { return lhs.missCount > rhs.missCount }
            if lhs.averageReactionMs != rhs.averageReactionMs { return lhs.averageReactionMs > rhs.averageReactionMs }
            return lhs.slotIndex < rhs.slotIndex
        }) else {
            return nil
        }

        let safeMedian = max(0, medianReactionMs)
        guard weakest.missCount > 0 || weakest.averageReactionMs - safeMedian > 40 else {
            return nil
        }
        return weakest
    }

    /// Privacy-safe 1-line plain-text summary of this session's performance.
    /// Zero bundle IDs, zero paths, zero app names.
    public func shareableSummaryText(modeLabel: String) -> String {
        let summary: PracticeSummary
        if case .completed(let completed) = state {
            summary = completed
        } else {
            summary = makeSummary()
        }
        return summary.shareableSummaryText(modeLabel: modeLabel)
    }

    // MARK: - Direction labels

    /// Compass label ("N", "NE", … "NW") for a slot sitting exactly on one
    /// of the eight compass points; `nil` otherwise, so the UI can fall back
    /// to the slot number.
    public static func compassLabel(slot: Int, slotCount n: Int) -> String? {
        guard n > 0, (0..<n).contains(slot) else { return nil }
        // Reduce 8 / n by common powers of 2 so slot * 8 never overflows.
        var step = n
        var multiplier = 8
        while multiplier > 1 && step.isMultiple(of: 2) {
            step /= 2
            multiplier /= 2
        }
        guard slot.isMultiple(of: step) else { return nil }
        let labels = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return labels[((slot / step) * multiplier) % 8]
    }

    /// Display direction label for a slot: compass point on single-ring wheels
    /// (`slotCount <= 12`) when aligned to an 8-point compass direction, else
    /// the 1-based slot number.
    public static func directionLabel(slot: Int, slotCount n: Int) -> String {
        if n <= 12, let compass = compassLabel(slot: slot, slotCount: n) {
            return compass
        }
        return slot >= 0 ? "\(UInt64(slot) + 1)" : "\(slot + 1)"
    }

    // MARK: - Window interaction policies

    /// Whether Practice Arena's keyboard monitor should honour OS key-repeat
    /// events for `keyCode`. Only arrow navigation (`123...126`) repeats;
    /// discrete keys (`Esc`, `Return`/`Enter`/`Space`, digit keys `1–=`) return
    /// `false` so holding a key never submits a ~0 ms ghost attempt or replays runs.
    public static func allowsKeyRepeat(forKeyCode keyCode: UInt16) -> Bool {
        switch keyCode {
        case 123, 124, 125, 126:
            return true
        default:
            return false
        }
    }

    /// Whether Practice Arena's local key monitor should route a non-Command
    /// key event (after `⌘` shortcuts have already been handled).
    ///
    /// Unmodified keys always pass this gate. Any `⌥` or `⌃` modifier always
    /// returns `false` so system shortcuts (`⌃Space`, `⌃←/→`, `⌥←/→`, `⌥1`,
    /// etc.) are never hijacked. Pure `⇧` returns `true` only for top-row
    /// digit slot keys while `numberKeyCommit` is enabled and a round is
    /// active (supporting AZERTY and other international keyboard layouts
    /// where digits live on the shifted layer).
    public static func allowsNonCommandKeyEvent(
        hasOption: Bool,
        hasControl: Bool,
        hasShift: Bool,
        isDigitSlotKey: Bool,
        numberKeyCommit: Bool,
        showsSummary: Bool,
        isUnavailable: Bool
    ) -> Bool {
        guard !hasOption && !hasControl else { return false }
        if !hasShift { return true }
        return isDigitSlotKey && numberKeyCommit && !showsSummary && !isUnavailable
    }

    /// Whether Practice Arena's digit-key quick-commit shortcut may highlight
    /// and submit a wheel slot. Blocked while feedback is animating, once the
    /// run is completed, or when the mode is unavailable so digit presses never
    /// play `.slide` audio or leak hover state (especially in Color Memory).
    public static func allowsDigitCommit(
        hasFeedback: Bool,
        isCompleted: Bool,
        isUnavailable: Bool
    ) -> Bool {
        allowsWheelInteraction(
            isAwaitingInitialDockScan: false,
            hasFeedback: hasFeedback,
            isCompleted: isCompleted,
            isUnavailable: isUnavailable
        )
    }

    /// Whether Practice Arena should accept wheel interactions (click/drag,
    /// arrow navigation, Return/Space commit, digit quick-commit, and scroll
    /// cycling). Blocked while the initial `.runningDockApps` Dock scan is
    /// still in flight so input never commits against the 1-slot empty
    /// placeholder wheel, as well as during feedback animation, after run
    /// completion, when the mode is unavailable, while a reset-confirmation
    /// dialog is open, or while the window is paused (Dock-miniaturized or
    /// system-suspended).
    public static func allowsWheelInteraction(
        isAwaitingInitialDockScan: Bool,
        hasFeedback: Bool,
        isCompleted: Bool,
        isUnavailable: Bool,
        isConfirmingReset: Bool = false,
        isPaused: Bool = false
    ) -> Bool {
        !isAwaitingInitialDockScan
            && !hasFeedback
            && !isCompleted
            && !isUnavailable
            && !isConfirmingReset
            && !isPaused
    }

    /// Routing decision for Practice Arena's local scroll-wheel monitor.
    public enum ScrollWheelRoutingDecision: Equatable, Sendable {
        case passThrough
        case swallow
        case route
    }

    /// Determines whether Practice Arena's local scroll monitor should pass
    /// the scroll event through to AppKit (e.g. scroll-to-switch disabled,
    /// summary/unavailable/compact ScrollView, paused, or confirming a record
    /// reset), swallow it while the wheel is temporarily locked (such as
    /// feedback animation or initial Dock scan), or route it to wheel slot
    /// cycling.
    public static func scrollWheelRoutingDecision(
        scrollToSwitch: Bool,
        showsSummary: Bool,
        isUnavailable: Bool,
        isPaused: Bool,
        isConfirmingReset: Bool,
        isWindowTallEnough: Bool,
        canInteractWithWheel: Bool
    ) -> ScrollWheelRoutingDecision {
        if !scrollToSwitch
            || showsSummary
            || isUnavailable
            || isPaused
            || isConfirmingReset
            || !isWindowTallEnough {
            return .passThrough
        }
        if !canInteractWithWheel {
            return .swallow
        }
        return .route
    }

    /// Whether the Practice window's local `⌘R` shortcut should trigger
    /// `playAgain()` directly. When the summary screen is visible, its
    /// "Play Again" button binds `⌘R` through the responder chain.
    public static func allowsRestartShortcut(showsSummary: Bool) -> Bool {
        !showsSummary
    }

    /// Whether Practice Arena's summary-screen actions (`Play Again` / `⌘R`,
    /// `Copy result` / `⌘C`, `Switch Mode`, and Return/Enter replay) may run.
    /// Blocked whenever the summary is not visible, the window is paused
    /// (Dock-miniaturized or system-suspended), or a reset-confirmation dialog
    /// is active.
    public static func allowsSummaryAction(
        showsSummary: Bool,
        isPaused: Bool,
        isConfirmingReset: Bool
    ) -> Bool {
        showsSummary && !isPaused && !isConfirmingReset
    }

    /// Whether Practice Arena's summary-screen keyboard shortcuts (`⌘R` Play
    /// Again, `⌘C` Copy result) should stay attached to their buttons. Mirrors
    /// `allowsSummaryAction` so shortcuts detach while paused or confirming a
    /// record reset.
    public static func summaryShortcutsEnabled(
        showsSummary: Bool,
        isPaused: Bool,
        isConfirmingReset: Bool
    ) -> Bool {
        allowsSummaryAction(
            showsSummary: showsSummary,
            isPaused: isPaused,
            isConfirmingReset: isConfirmingReset
        )
    }

    /// Whether the personal-best strip's record-options reset menu may open or
    /// trigger destructive reset actions. Blocked while the window is paused,
    /// while a reset-confirmation dialog is already open, or while answer
    /// feedback is animating.
    public static func allowsRecordResetMenu(
        isPaused: Bool,
        isConfirmingReset: Bool,
        hasFeedback: Bool
    ) -> Bool {
        !isPaused && !isConfirmingReset && !hasFeedback
    }

    /// Whether Practice Arena's unavailable-banner actions (`Try Guided Mode`,
    /// `Try Speed Drill`, `Open Apps & Profiles…`, and `Refresh`) may run.
    /// Blocked whenever the mode is not currently unavailable, the window is
    /// paused (Dock-miniaturized or system-suspended), or a reset-confirmation
    /// dialog is active.
    public static func allowsUnavailableAction(
        isUnavailable: Bool,
        isPaused: Bool,
        isConfirmingReset: Bool
    ) -> Bool {
        isUnavailable && !isPaused && !isConfirmingReset
    }

    /// Whether Practice Arena's window-level commands (`⌘1`/`⌘2`/`⌘3` mode
    /// switches, `⌘[`/`⌘]` profile cycling, `⌘R` restart, `Esc` window close,
    /// wheel key handling, and header mode/profile selectors) may run. Blocked
    /// while paused (Dock-miniaturized or system-suspended) or while a
    /// reset-confirmation dialog is active.
    public static func allowsWindowCommand(
        isPaused: Bool,
        isConfirmingReset: Bool
    ) -> Bool {
        !isPaused && !isConfirmingReset
    }

    /// Whether Practice Arena should actively run background refreshes (Dock
    /// scans, running-state probes, icon/colour warmups, and Studio artwork
    /// reloads). Returns `false` while the window is Dock-miniaturized or the
    /// system is sleeping, display-asleep, locked, or switched away.
    public static func shouldProcessLiveRefresh(
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isMiniaturized && !isSystemSuspended
    }

    /// Whether Practice Arena's round stopwatch should pause. Returns `true`
    /// while the window is Dock-miniaturized, the system is sleeping/locked/
    /// switched away, or a reset-confirmation dialog is blocking input so
    /// reaction-time stats never count time spent away from an answerable round.
    public static func shouldPauseRoundClock(
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isConfirmingReset: Bool
    ) -> Bool {
        isMiniaturized || isSystemSuspended || isConfirmingReset
    }

    /// Whether Practice Arena may emit VoiceOver announcements right now.
    /// Returns `false` while paused (Dock-miniaturized or system-suspended) or
    /// while a reset-confirmation dialog is open so announcements never leak
    /// into the lock screen, Dock, or on top of the modal dialog.
    public static func shouldAnnounce(
        isPaused: Bool,
        isConfirmingReset: Bool = false
    ) -> Bool {
        !isPaused && !isConfirmingReset
    }

    /// Whether Practice Arena is in a clean idle/unavailable state that can
    /// safely refresh its wheel snapshot without disrupting an active run,
    /// feedback animation, completed summary screen, or open reset-confirmation
    /// dialog.
    public static func canRefreshIdleSession(
        isMidRound: Bool,
        showsSummary: Bool,
        hasFeedback: Bool,
        isConfirmingReset: Bool = false
    ) -> Bool {
        !isMidRound && !showsSummary && !hasFeedback && !isConfirmingReset
    }

    /// Whether Practice Arena should auto-refresh its wheel snapshot when open
    /// Dock apps change. Applies only to `.runningDockApps` profiles and never
    /// disrupts an in-progress run, feedback animation, completed summary,
    /// paused (miniaturized/suspended) window, or open reset-confirmation dialog.
    public static func shouldAutoRefreshRunningDock(
        slotSource: ProfileSlotSource,
        isMidRound: Bool,
        showsSummary: Bool,
        hasFeedback: Bool,
        isPaused: Bool = false,
        isConfirmingReset: Bool = false
    ) -> Bool {
        !isPaused && slotSource == .runningDockApps && canRefreshIdleSession(
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: hasFeedback,
            isConfirmingReset: isConfirmingReset
        )
    }

    /// Whether Practice Arena should auto-refresh its wheel snapshot when
    /// 7-day usage history is cleared. Applies only to `.usageAndPins`
    /// profiles and never disrupts an in-progress run, feedback animation,
    /// completed summary, paused (miniaturized/suspended) window, or open
    /// reset-confirmation dialog.
    public static func shouldAutoRefreshUsageReset(
        slotSource: ProfileSlotSource,
        isMidRound: Bool,
        showsSummary: Bool,
        hasFeedback: Bool,
        isPaused: Bool = false,
        isConfirmingReset: Bool = false
    ) -> Bool {
        !isPaused && slotSource == .usageAndPins && canRefreshIdleSession(
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: hasFeedback,
            isConfirmingReset: isConfirmingReset
        )
    }

    /// Whether a completed background Dock-app scan should rebuild the active
    /// Practice session. Requires `shouldAutoRefreshRunningDock(...)` and an
    /// actual change in resolved slot bundle IDs.
    public static func shouldApplyRunningDockRefresh(
        slotSource: ProfileSlotSource,
        previousBundleIDs: [String?],
        updatedBundleIDs: [String?],
        isMidRound: Bool,
        showsSummary: Bool,
        hasFeedback: Bool,
        isPaused: Bool = false,
        isConfirmingReset: Bool = false
    ) -> Bool {
        shouldAutoRefreshRunningDock(
            slotSource: slotSource,
            isMidRound: isMidRound,
            showsSummary: showsSummary,
            hasFeedback: hasFeedback,
            isPaused: isPaused,
            isConfirmingReset: isConfirmingReset
        ) && previousBundleIDs != updatedBundleIDs
    }

    /// Whether Practice Arena is still waiting for the initial
    /// `.runningDockApps` Dock scan to complete (no cached Dock apps yet and
    /// no synchronous snapshot provider).
    public static func isPendingInitialDockScan(
        slotSource: ProfileSlotSource,
        hasCachedRunningDockBundleIDs: Bool,
        hasSnapshotProvider: Bool
    ) -> Bool {
        slotSource == .runningDockApps
            && !hasCachedRunningDockBundleIDs
            && !hasSnapshotProvider
    }

    /// Whether the unavailable banner should stay hidden while an initial
    /// `.runningDockApps` scan or Color Memory colour warmup is still in flight
    /// or deferred across pause/minimize so Practice Arena does not flash a
    /// false-negative unavailable state.
    public static func shouldDeferUnavailableBanner(
        reason: PracticeUnavailableReason?,
        isAwaitingInitialDockScan: Bool,
        isWarmingUpColors: Bool,
        hasPendingColorWarmup: Bool = false
    ) -> Bool {
        guard let reason else { return false }
        if isAwaitingInitialDockScan { return true }
        if case .insufficientColoredApps = reason, isWarmingUpColors || hasPendingColorWarmup {
            return true
        }
        return false
    }

    /// Plans icon-color warmup work for the current wheel targets.
    ///
    /// Inspects app targets that currently have no resolved identity color
    /// (`target.color == nil`) and no user color override:
    /// - If the bundle ID is present in `cachedChromaticBundleIDs`, sets
    ///   `hasNewlyCachedColors = true` so the UI can hydrate directly from the
    ///   shared cache without running background extraction.
    /// - Else if the bundle ID is present in `cachedMonochromeBundleIDs`, skips
    ///   it cleanly (already known monochrome — triggers neither cache hydration
    ///   nor redundant background extraction).
    /// - Otherwise appends the bundle ID to `missingBundleIDs` (deduplicated,
    ///   preserving slot order) for off-main extraction.
    public static func planColorWarmup(
        targets: [PracticeTarget],
        overrideBundleIDs: Set<String>,
        cachedChromaticBundleIDs: Set<String>,
        cachedMonochromeBundleIDs: Set<String> = []
    ) -> PracticeColorWarmupPlan {
        let normalizedOverrides = Set(overrideBundleIDs.compactMap { bundleIDKey($0) })
        let normalizedChromatic = Set(cachedChromaticBundleIDs.compactMap { bundleIDKey($0) })
        let normalizedMonochrome = Set(cachedMonochromeBundleIDs.compactMap { bundleIDKey($0) })

        var hasNewlyCachedColors = false
        var missingBundleIDs: [String] = []
        var seenMissingKeys = Set<String>()
        for target in targets {
            guard target.isApp,
                  let trimmed = normalizedBundleID(target.bundleID),
                  target.color == nil
            else { continue }
            let key = trimmed.lowercased()
            guard !normalizedOverrides.contains(key) else { continue }
            if normalizedChromatic.contains(key) {
                hasNewlyCachedColors = true
            } else if normalizedMonochrome.contains(key) {
                continue
            } else if seenMissingKeys.insert(key).inserted {
                missingBundleIDs.append(trimmed)
            }
        }
        return PracticeColorWarmupPlan(
            hasNewlyCachedColors: hasNewlyCachedColors,
            missingBundleIDs: missingBundleIDs
        )
    }

    /// Whether newly resolved identity colors (from off-main extraction or the
    /// shared identity-color cache) may hydrate an active Color Memory session.
    /// Allowed only before any round is answered (`!isMidRound && attemptCount == 0`),
    /// while neither the summary screen, answer feedback, nor reset-confirmation
    /// dialog is visible.
    public static func shouldHydrateColorMemorySession(
        resolvedColorCount: Int,
        isMidRound: Bool,
        attemptCount: Int,
        showsSummary: Bool,
        hasFeedback: Bool,
        isConfirmingReset: Bool = false
    ) -> Bool {
        resolvedColorCount > 0
            && !isMidRound
            && attemptCount == 0
            && !showsSummary
            && !hasFeedback
            && !isConfirmingReset
    }
}
