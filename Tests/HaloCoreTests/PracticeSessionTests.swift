import XCTest
@testable import HaloCore

final class PracticeSessionTests: XCTestCase {

    // MARK: Fixtures

    /// `slotCount` slots; the first `pinned` carry a bundle ID, and the first
    /// `colored` of those also carry an identity colour.
    private func makeSlots(_ slotCount: Int, pinned: Int? = nil, colored: Int? = nil) -> [PracticeTarget] {
        let pinnedCount = pinned ?? slotCount
        let coloredCount = colored ?? pinnedCount
        return (0..<slotCount).map { i in
            let isPinned = i < pinnedCount
            return PracticeTarget(
                slotIndex: i,
                appName: isPinned ? "App \(i)" : "Slot \(i + 1)",
                bundleID: isPinned ? "com.example.app\(i)" : nil,
                color: isPinned && i < coloredCount
                    ? IdentityColor(lightness: 0.7, chroma: 0.15, hue: Double(i) * 30)
                    : nil
            )
        }
    }

    private func assertNoConsecutiveRepeats(_ targets: [PracticeTarget], file: StaticString = #filePath, line: UInt = #line) {
        for (a, b) in zip(targets, targets.dropFirst()) {
            XCTAssertNotEqual(a.slotIndex, b.slotIndex, "consecutive repeat of slot \(a.slotIndex)", file: file, line: line)
        }
    }

    /// Answer every round, hitting the target when `pattern[i]` is true.
    private func play(_ session: inout PracticeSession, pattern: [Bool], times: [Int]) {
        for (i, hit) in pattern.enumerated() {
            guard let target = session.currentTarget else { return XCTFail("ran out of rounds at \(i)") }
            let chosen = hit ? target.slotIndex : (target.slotIndex + 1) % session.slotCount
            session.submit(slotIndex: chosen, elapsedMs: times[i])
        }
    }

    // MARK: Mode metadata

    func test_roundCounts() {
        XCTAssertEqual(PracticeMode.guided.roundCount, 4)
        XCTAssertEqual(PracticeMode.speedDrill.roundCount, 8)
        XCTAssertEqual(PracticeMode.colorMemory.roundCount, 8)
        XCTAssertEqual(PracticeMode.allCases.count, 3)
    }

    // MARK: Guided

    func test_guided_targetsCardinalDirections_forBoundarySlotCounts() {
        XCTAssertEqual(PracticeSession.guidedSlotIndices(slotCount: 4), [0, 1, 2, 3])
        XCTAssertEqual(PracticeSession.guidedSlotIndices(slotCount: 8), [0, 2, 4, 6])
        XCTAssertEqual(PracticeSession.guidedSlotIndices(slotCount: 12), [0, 3, 6, 9])
        for n in 4...12 {
            let session = PracticeSession(mode: .guided, slots: makeSlots(n), seed: 1)
            XCTAssertEqual(session.targets.count, 4)
            XCTAssertEqual(Set(session.targets.map(\.slotIndex)).count, 4, "n=\(n)")
            XCTAssertEqual(session.targets.first?.slotIndex, 0)
        }
    }

    func test_guided_ignoresSeed() {
        let a = PracticeSession(mode: .guided, slots: makeSlots(8), seed: 1)
        let b = PracticeSession(mode: .guided, slots: makeSlots(8), seed: 99)
        XCTAssertEqual(a.targets, b.targets)
    }

    func test_guided_multiRing_targetsInnerRingCardinals() {
        for n in 13...WheelSlotResolver.maxDynamicSlotCount {
            let expectedInner: Int
            if n <= 20 {
                expectedInner = max(6, min(8, (n * 4) / 9))
            } else {
                expectedInner = max(6, min(8, Int((Double(n) * 0.24).rounded())))
            }

            let indices = PracticeSession.guidedSlotIndices(slotCount: n)
            XCTAssertEqual(indices.count, 4, "n=\(n)")
            XCTAssertEqual(indices.first, 0, "n=\(n)")
            XCTAssertTrue(
                zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 },
                "n=\(n) indices should be strictly increasing: \(indices)"
            )
            XCTAssertTrue(
                indices.allSatisfy { (0..<expectedInner).contains($0) },
                "n=\(n) indices \(indices) must stay inside inner ring 0..<\(expectedInner)"
            )
            if expectedInner == 8 {
                XCTAssertEqual(indices, [0, 2, 4, 6], "n=\(n) with 8-slot inner ring should hit exact 12/3/6/9 cardinals")
            }
        }

        // Spot-check representative 2-ring and 3-ring wheels end-to-end.
        let session18 = PracticeSession(mode: .guided, slots: makeSlots(18), seed: 1)
        XCTAssertEqual(session18.targets.map(\.slotIndex), [0, 2, 4, 6])

        let session24 = PracticeSession(mode: .guided, slots: makeSlots(24), seed: 1)
        XCTAssertEqual(session24.targets.map(\.slotIndex), [0, 1, 3, 4])

        let session34 = PracticeSession(mode: .guided, slots: makeSlots(34), seed: 1)
        XCTAssertEqual(session34.targets.map(\.slotIndex), [0, 2, 4, 6])
    }

    // MARK: Speed drill

    func test_speedDrill_noConsecutiveRepeats_acrossSeedsAndSlotCounts() {
        for n in [4, 8, 12] {
            for seed in UInt64(0)..<50 {
                let s = PracticeSession(mode: .speedDrill, slots: makeSlots(n), seed: seed)
                XCTAssertEqual(s.targets.count, 8)
                XCTAssertTrue(s.targets.allSatisfy { (0..<n).contains($0.slotIndex) })
                assertNoConsecutiveRepeats(s.targets)
            }
        }
    }

    func test_speedDrill_drawsOnlyPinnedSlots_whenAtLeastTwoPinned() {
        for seed in UInt64(0)..<30 {
            let s = PracticeSession(mode: .speedDrill, slots: makeSlots(8, pinned: 2), seed: seed)
            XCTAssertTrue(s.targets.allSatisfy { $0.bundleID != nil })
            assertNoConsecutiveRepeats(s.targets)
        }
    }

    func test_speedDrill_unavailableWhenFewerThanTwoApps_neverQuizzesEmptySlots() {
        for appCount in [0, 1] {
            var s = PracticeSession(mode: .speedDrill, slots: makeSlots(8, pinned: appCount), seed: 5)
            XCTAssertTrue(s.isUnavailable)
            XCTAssertFalse(s.isCompleted)
            XCTAssertEqual(s.unavailableReason, .insufficientApps(required: 2, available: appCount))
            XCTAssertTrue(s.targets.isEmpty)
            XCTAssertEqual(s.progress, 0, accuracy: 1e-9)
            XCTAssertEqual(s.submit(slotIndex: 0, elapsedMs: 120).targetSlot, -1)
        }
    }

    func test_sameSeed_sameTargets_differentSeed_differs() {
        let a = PracticeSession(mode: .speedDrill, slots: makeSlots(12), seed: 42)
        let b = PracticeSession(mode: .speedDrill, slots: makeSlots(12), seed: 42)
        XCTAssertEqual(a.targets, b.targets)
        let others = (UInt64(43)..<53).map {
            PracticeSession(mode: .speedDrill, slots: makeSlots(12), seed: $0).targets
        }
        XCTAssertTrue(others.contains { $0 != a.targets })
    }

    // MARK: Color memory

    func test_colorMemory_drawsOnlyColoredSlots() {
        for seed in UInt64(0)..<30 {
            let s = PracticeSession(mode: .colorMemory, slots: makeSlots(8, pinned: 6, colored: 3), seed: seed)
            XCTAssertEqual(s.targets.count, 8)
            XCTAssertTrue(s.targets.allSatisfy { $0.color != nil })
            assertNoConsecutiveRepeats(s.targets)
        }
    }

    func test_colorMemory_unavailableWhenFewerThanTwoColoredApps_ignoresEmptyAndGreyscale() {
        // 4 apps present, only 1 has chromatic colour -> unavailable (does not quiz uncolored apps).
        let s1 = PracticeSession(mode: .colorMemory, slots: makeSlots(8, pinned: 4, colored: 1), seed: 1)
        XCTAssertTrue(s1.isUnavailable)
        XCTAssertEqual(s1.unavailableReason, .insufficientColoredApps(required: 2, available: 1))
        XCTAssertTrue(s1.targets.isEmpty)

        // Neutral chroma == 0 apps must not qualify for Color Memory.
        let neutralSlots = [
            PracticeTarget(slotIndex: 0, appName: "A", bundleID: "com.example.a", color: IdentityConflictResolver.neutral),
            PracticeTarget(slotIndex: 1, appName: "B", bundleID: "com.example.b", color: IdentityConflictResolver.neutral),
            PracticeTarget(slotIndex: 2, appName: "C", bundleID: "com.example.c", color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: 40)),
        ]
        let s2 = PracticeSession(mode: .colorMemory, slots: neutralSlots, seed: 2)
        XCTAssertTrue(s2.isUnavailable)
        XCTAssertEqual(s2.unavailableReason, .insufficientColoredApps(required: 2, available: 1))

        // Guided mode remains playable even when all slots are empty or wheel has 1 slot.
        let guidedEmpty = PracticeSession(mode: .guided, slots: makeSlots(1, pinned: 0), seed: 0)
        XCTAssertFalse(guidedEmpty.isUnavailable)
        XCTAssertEqual(guidedEmpty.targets.count, 4)
        XCTAssertEqual(guidedEmpty.targets.map(\.slotIndex), [0, 0, 0, 0])
    }

    // MARK: Submission

    func test_correctSubmission_recordsHitAndAdvances() {
        var s = PracticeSession(mode: .guided, slots: makeSlots(8), seed: 0)
        XCTAssertEqual(s.state, .inProgress(round: 0))
        let attempt = s.submit(slotIndex: 0, elapsedMs: 420)
        XCTAssertEqual(attempt, PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: 420))
        XCTAssertEqual(s.state, .inProgress(round: 1))
        XCTAssertEqual(s.currentTarget?.slotIndex, 2)
        XCTAssertEqual(s.currentStreak, 1)
        XCTAssertEqual(s.progress, 0.25, accuracy: 1e-9)
    }

    func test_wrongSubmission_recordsMissResetsStreakAndAdvances() {
        var s = PracticeSession(mode: .guided, slots: makeSlots(8), seed: 0)
        s.submit(slotIndex: 0, elapsedMs: 300)
        let miss = s.submit(slotIndex: 5, elapsedMs: 500)
        XCTAssertFalse(miss.isCorrect)
        XCTAssertEqual(miss.targetSlot, 2)
        XCTAssertEqual(miss.chosenSlot, 5)
        XCTAssertEqual(s.currentStreak, 0)
        XCTAssertEqual(s.longestStreak, 1)
        XCTAssertEqual(s.currentRound, 2)
    }

    func test_negativeElapsed_isClampedToZero() {
        var s = PracticeSession(mode: .guided, slots: makeSlots(4), seed: 0)
        XCTAssertEqual(s.submit(slotIndex: 0, elapsedMs: -15).reactionTimeMs, 0)
    }

    func test_streak_tracksLongestRun() {
        var s = PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 7)
        play(&s, pattern: [true, true, false, true, true, true, false, true],
             times: Array(repeating: 300, count: 8))
        XCTAssertEqual(s.longestStreak, 3)
        XCTAssertEqual(s.currentStreak, 1)
        guard case .completed(let summary) = s.state else { return XCTFail("not completed") }
        XCTAssertEqual(summary.longestStreak, 3)
    }

    // MARK: Summary

    func test_completion_summaryStatistics() {
        var s = PracticeSession(mode: .speedDrill, slots: makeSlots(12), seed: 3)
        // Hits at 400, 250, 900, 300, 500, 350; misses at 100 and 2000
        // (misses never count toward reaction stats).
        play(&s,
             pattern: [true, true, false, true, true, true, false, true],
             times:   [400,  250,  100,   900,  300,  500,  2000,  350])
        XCTAssertTrue(s.isCompleted)
        XCTAssertNil(s.currentTarget)
        XCTAssertEqual(s.progress, 1, accuracy: 1e-9)
        guard case .completed(let summary) = s.state else { return XCTFail("not completed") }
        XCTAssertEqual(summary.mode, .speedDrill)
        XCTAssertEqual(summary.totalRounds, 8)
        XCTAssertEqual(summary.correctCount, 6)
        XCTAssertEqual(summary.accuracy, 0.75, accuracy: 1e-9)
        // Sorted hits: 250 300 350 400 500 900 → (350 + 400) / 2 = 375.
        XCTAssertEqual(summary.medianReactionMs, 375)
        XCTAssertEqual(summary.bestReactionMs, 250)
        XCTAssertEqual(summary.longestStreak, 3)
    }

    func test_completion_allMisses_zeroReactionStats() {
        var s = PracticeSession(mode: .guided, slots: makeSlots(4), seed: 0)
        play(&s, pattern: [false, false, false, false], times: [100, 200, 300, 400])
        guard case .completed(let summary) = s.state else { return XCTFail("not completed") }
        XCTAssertEqual(summary.correctCount, 0)
        XCTAssertEqual(summary.accuracy, 0)
        XCTAssertEqual(summary.medianReactionMs, 0)
        XCTAssertEqual(summary.bestReactionMs, 0)
        XCTAssertEqual(summary.longestStreak, 0)
    }

    func test_median() {
        XCTAssertEqual(PracticeSession.median([]), 0)
        XCTAssertEqual(PracticeSession.median([7]), 7)
        XCTAssertEqual(PracticeSession.median([5, 1, 3]), 3)
        XCTAssertEqual(PracticeSession.median([4, 1, 3, 2]), 2)   // (2 + 3) / 2 rounded down
        XCTAssertEqual(PracticeSession.median([100, 200]), 150)
    }

    func test_median_extremeValues_neverOverflows() {
        XCTAssertEqual(PracticeSession.median([Int.max - 1, Int.max]), Int.max - 1)
        XCTAssertEqual(PracticeSession.median([Int.max, Int.max]), Int.max)
        XCTAssertEqual(PracticeSession.median([Int.min, Int.min]), Int.min)
        XCTAssertEqual(PracticeSession.median([Int.min, Int.min + 1]), Int.min)
        // floor((Int.min + Int.max) / 2) = floor(-0.5) = -1
        XCTAssertEqual(PracticeSession.median([Int.min, Int.max]), -1)
        XCTAssertEqual(PracticeSession.median([Int.max, Int.min]), -1)
        XCTAssertEqual(PracticeSession.median([0, Int.max]), Int.max / 2)
        XCTAssertEqual(PracticeSession.median([-3, 2]), -1)
        XCTAssertEqual(PracticeSession.median([-4, 3]), -1)
        XCTAssertEqual(PracticeSession.median([-3, -2]), -3)
    }

    func test_submitAfterCompletion_isIgnored() {
        var s = PracticeSession(mode: .guided, slots: makeSlots(4), seed: 0)
        play(&s, pattern: [true, true, true, true], times: [300, 300, 300, 300])
        let before = s
        let extra = s.submit(slotIndex: 0, elapsedMs: 100)
        XCTAssertEqual(extra.targetSlot, -1)
        XCTAssertFalse(extra.isCorrect)
        XCTAssertEqual(s, before)
    }

    func test_emptySlots_isUnavailable() {
        var s = PracticeSession(mode: .speedDrill, slots: [], seed: 0)
        XCTAssertTrue(s.isUnavailable)
        XCTAssertFalse(s.isCompleted)
        XCTAssertEqual(s.unavailableReason, .noSlots)
        XCTAssertTrue(s.targets.isEmpty)
        XCTAssertEqual(s.submit(slotIndex: 0, elapsedMs: 10).targetSlot, -1)
    }

    func test_slotIndices_areNormalizedToPosition() {
        let slots = [
            PracticeTarget(slotIndex: 7, appName: "A"),
            PracticeTarget(slotIndex: 7, appName: "B"),
            PracticeTarget(slotIndex: 7, appName: "C"),
            PracticeTarget(slotIndex: 7, appName: "D"),
        ]
        let s = PracticeSession(mode: .guided, slots: slots, seed: 0)
        XCTAssertEqual(s.slots.map(\.slotIndex), [0, 1, 2, 3])
        XCTAssertEqual(s.targets.map(\.appName), ["A", "B", "C", "D"])
    }

    // MARK: Restart

    func test_restart_isIdempotentAndReproducesTargets() {
        for mode in PracticeMode.allCases {
            let fresh = PracticeSession(mode: mode, slots: makeSlots(8), seed: 11)
            var s = fresh
            play(&s, pattern: [true, false, true], times: [200, 300, 400])
            s.restart()
            XCTAssertEqual(s, fresh, "\(mode)")
            s.restart()
            XCTAssertEqual(s, fresh, "\(mode)")
            XCTAssertEqual(s.state, .inProgress(round: 0))
            XCTAssertTrue(s.attempts.isEmpty)
            XCTAssertEqual(s.currentStreak, 0)
            XCTAssertEqual(s.longestStreak, 0)
        }
    }

    func test_restart_withNewSeed_reshufflesAndStillAvoidsRepeats() {
        var s = PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 1)
        s.restart(seed: 2)
        XCTAssertEqual(s.seed, 2)
        XCTAssertEqual(s.targets, PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 2).targets)
        assertNoConsecutiveRepeats(s.targets)
    }

    // MARK: Compass labels

    func test_compassLabel() {
        XCTAssertEqual((0..<4).map { PracticeSession.compassLabel(slot: $0, slotCount: 4) }, ["N", "E", "S", "W"])
        XCTAssertEqual((0..<8).map { PracticeSession.compassLabel(slot: $0, slotCount: 8) },
                       ["N", "NE", "E", "SE", "S", "SW", "W", "NW"])
        XCTAssertEqual(PracticeSession.compassLabel(slot: 3, slotCount: 12), "E")
        XCTAssertNil(PracticeSession.compassLabel(slot: 1, slotCount: 12))
        XCTAssertNil(PracticeSession.compassLabel(slot: 1, slotCount: 6))
        XCTAssertNil(PracticeSession.compassLabel(slot: 9, slotCount: 8))
    }

    func test_directionLabel_singleRingAndMultiRing() {
        XCTAssertEqual(PracticeSession.directionLabel(slot: 0, slotCount: 8), "N")
        XCTAssertEqual(PracticeSession.directionLabel(slot: 3, slotCount: 8), "SE")
        XCTAssertEqual(PracticeSession.directionLabel(slot: 1, slotCount: 12), "2")
        XCTAssertEqual(PracticeSession.directionLabel(slot: 3, slotCount: 12), "E")
        // Multi-ring wheels (>12 slots) always fall back to 1-based slot numbers.
        XCTAssertEqual(PracticeSession.directionLabel(slot: 0, slotCount: 16), "1")
        XCTAssertEqual(PracticeSession.directionLabel(slot: 4, slotCount: 16), "5")
    }

    func test_slotGeometryHelpers_handleIntMaxWithoutOverflow() {
        let guided = PracticeSession.guidedSlotIndices(slotCount: Int.max)
        XCTAssertEqual(guided.count, 4)
        XCTAssertEqual(guided[0], 0)
        XCTAssertTrue(guided.allSatisfy { $0 >= 0 && $0 < Int.max })
        XCTAssertEqual(PracticeSession.compassLabel(slot: 0, slotCount: Int.max), "N")
        XCTAssertNil(PracticeSession.compassLabel(slot: Int.max - 1, slotCount: Int.max))
        XCTAssertEqual(PracticeSession.compassLabel(slot: (Int.max - 1) / 2, slotCount: Int.max - 1), "S")
        XCTAssertEqual(PracticeSession.directionLabel(slot: Int.max, slotCount: Int.max), "\(UInt64(Int.max) + 1)")
    }

    // MARK: Weakest-direction coach

    func test_weakestDirection_nilOnGuidedInProgressUnavailableAndSingleDistinctSlot() {
        // Guided mode always returns nil even with misses and huge slowdowns.
        var guided = PracticeSession(mode: .guided, slots: makeSlots(8), seed: 0)
        play(&guided, pattern: [true, false, true, true], times: [200, 1200, 200, 200])
        XCTAssertTrue(guided.isCompleted)
        XCTAssertNil(guided.weakestDirection)

        // In-progress Speed Drill returns nil until completed.
        var inProgress = PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 4)
        XCTAssertNil(inProgress.weakestDirection)
        if let first = inProgress.currentTarget {
            inProgress.submit(slotIndex: (first.slotIndex + 1) % 8, elapsedMs: 900)
        }
        XCTAssertNil(inProgress.weakestDirection)

        // Unavailable Speed Drill returns nil.
        let unavailable = PracticeSession(mode: .speedDrill, slots: makeSlots(8, pinned: 1), seed: 4)
        XCTAssertNil(unavailable.weakestDirection)

        // Fewer than 2 distinct quizzed slots returns nil even with misses.
        let slots = makeSlots(8)
        let singleSlotAttempts = [
            PracticeAttempt(targetSlot: 2, chosenSlot: 3, isCorrect: false, reactionTimeMs: 900),
            PracticeAttempt(targetSlot: 2, chosenSlot: 3, isCorrect: false, reactionTimeMs: 950),
        ]
        XCTAssertNil(PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: singleSlotAttempts,
            medianReactionMs: 300
        ))
    }

    func test_weakestDirection_nilOnFlawlessUniformOrWithinThresholdRun() {
        // Completely uniform hit times -> nil (no nitpicky coaching noise).
        var uniform = PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 9)
        play(&uniform, pattern: Array(repeating: true, count: 8), times: Array(repeating: 300, count: 8))
        XCTAssertNil(uniform.weakestDirection)

        // Slowest slot is exactly median + 40 ms (boundary is strictly > median + 40) -> nil.
        let slots = makeSlots(8)
        let boundaryAttempts = [
            PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: 300),
            PracticeAttempt(targetSlot: 1, chosenSlot: 1, isCorrect: true, reactionTimeMs: 300),
            PracticeAttempt(targetSlot: 2, chosenSlot: 2, isCorrect: true, reactionTimeMs: 300),
            PracticeAttempt(targetSlot: 3, chosenSlot: 3, isCorrect: true, reactionTimeMs: 340),
        ]
        XCTAssertNil(PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: boundaryAttempts,
            medianReactionMs: 300
        ))
    }

    func test_weakestDirection_picksHighestMissOverSlowHitTarget() {
        var session = PracticeSession(mode: .speedDrill, slots: makeSlots(8), seed: 12)
        let targetSlots = session.targets.map(\.slotIndex)
        let missedSlot = targetSlots[0]
        let slowSlot = targetSlots.first { $0 != missedSlot }!

        for slot in targetSlots {
            if slot == missedSlot {
                // Fast miss on missedSlot.
                session.submit(slotIndex: (slot + 1) % 8, elapsedMs: 220)
            } else if slot == slowSlot {
                // Very slow hit on slowSlot.
                session.submit(slotIndex: slot, elapsedMs: 980)
            } else {
                session.submit(slotIndex: slot, elapsedMs: 280)
            }
        }

        let insight = session.weakestDirection
        XCTAssertNotNil(insight)
        XCTAssertEqual(insight?.slotIndex, missedSlot)
        XCTAssertEqual(insight?.appName, "App \(missedSlot)")
        XCTAssertEqual(insight?.directionLabel, PracticeSession.directionLabel(slot: missedSlot, slotCount: 8))
        XCTAssertEqual(insight?.missCount, targetSlots.filter { $0 == missedSlot }.count)
        XCTAssertEqual(insight?.attempts, targetSlots.filter { $0 == missedSlot }.count)
        XCTAssertEqual(insight?.averageReactionMs, 220)
    }

    func test_weakestDirection_picksSlowestExceedingMedianPlus40_andWorksInColorMemory() {
        var session = PracticeSession(mode: .colorMemory, slots: makeSlots(8), seed: 19)
        let targetSlots = session.targets.map(\.slotIndex)
        let slowSlot = targetSlots[0]

        for slot in targetSlots {
            let ms = (slot == slowSlot) ? 460 : 300
            session.submit(slotIndex: slot, elapsedMs: ms)
        }

        let insight = session.weakestDirection
        XCTAssertEqual(
            insight,
            PracticeDirectionInsight(
                slotIndex: slowSlot,
                appName: "App \(slowSlot)",
                directionLabel: PracticeSession.directionLabel(slot: slowSlot, slotCount: 8),
                averageReactionMs: 460,
                missCount: 0,
                attempts: targetSlots.filter { $0 == slowSlot }.count
            )
        )
    }

    func test_weakestDirection_tieBreaking_missesThenAverageReactionThenSlotIndex() {
        let slots = makeSlots(8)

        // Same miss count (1 each) -> slower average reaction wins.
        let slowTieAttempts = [
            PracticeAttempt(targetSlot: 1, chosenSlot: 0, isCorrect: false, reactionTimeMs: 320),
            PracticeAttempt(targetSlot: 5, chosenSlot: 0, isCorrect: false, reactionTimeMs: 640),
            PracticeAttempt(targetSlot: 2, chosenSlot: 2, isCorrect: true, reactionTimeMs: 260),
        ]
        let slowerWin = PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: slowTieAttempts,
            medianReactionMs: 260
        )
        XCTAssertEqual(slowerWin?.slotIndex, 5)
        XCTAssertEqual(slowerWin?.directionLabel, "SW")

        // Same miss count (0 each) and same average reaction (420 > 300 + 40) -> lower slotIndex wins.
        let indexTieAttempts = [
            PracticeAttempt(targetSlot: 6, chosenSlot: 6, isCorrect: true, reactionTimeMs: 420),
            PracticeAttempt(targetSlot: 2, chosenSlot: 2, isCorrect: true, reactionTimeMs: 420),
            PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: 300),
            PracticeAttempt(targetSlot: 4, chosenSlot: 4, isCorrect: true, reactionTimeMs: 300),
        ]
        let lowerIndexWin = PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: indexTieAttempts,
            medianReactionMs: 300
        )
        XCTAssertEqual(lowerIndexWin?.slotIndex, 2)
        XCTAssertEqual(lowerIndexWin?.directionLabel, "E")
    }

    func test_weakestDirection_extremeReactionTimesAndMedian_neverOverflows() {
        let slots = makeSlots(8)

        // Multiple Int.max reaction times on one slot must average to Int.max without sum overflow.
        let hugeReactionAttempts = [
            PracticeAttempt(targetSlot: 1, chosenSlot: 1, isCorrect: true, reactionTimeMs: Int.max),
            PracticeAttempt(targetSlot: 1, chosenSlot: 1, isCorrect: true, reactionTimeMs: Int.max),
            PracticeAttempt(targetSlot: 1, chosenSlot: 1, isCorrect: true, reactionTimeMs: Int.max),
            PracticeAttempt(targetSlot: 2, chosenSlot: 2, isCorrect: true, reactionTimeMs: 300),
        ]
        let hugeWin = PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: hugeReactionAttempts,
            medianReactionMs: 300
        )
        XCTAssertEqual(hugeWin?.slotIndex, 1)
        XCTAssertEqual(hugeWin?.averageReactionMs, Int.max)

        // medianReactionMs == Int.max must not overflow `medianReactionMs + 40`.
        XCTAssertNil(PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: hugeReactionAttempts,
            medianReactionMs: Int.max
        ))

        // Boundary: Int.max - (Int.max - 40) == 40 (not > 40) -> nil; Int.max - 41 -> triggers.
        XCTAssertNil(PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: hugeReactionAttempts,
            medianReactionMs: Int.max - 40
        ))
        let boundaryTrigger = PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: hugeReactionAttempts,
            medianReactionMs: Int.max - 41
        )
        XCTAssertEqual(boundaryTrigger?.slotIndex, 1)

        // Misses still report weakest even when medianReactionMs == Int.max.
        let missAtMaxMedian = [
            PracticeAttempt(targetSlot: 4, chosenSlot: 0, isCorrect: false, reactionTimeMs: Int.max),
            PracticeAttempt(targetSlot: 4, chosenSlot: 0, isCorrect: false, reactionTimeMs: Int.max),
            PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: Int.max),
        ]
        let missResult = PracticeSession.computeWeakestDirection(
            mode: .colorMemory,
            slots: slots,
            attempts: missAtMaxMedian,
            medianReactionMs: Int.max
        )
        XCTAssertEqual(missResult?.slotIndex, 4)
        XCTAssertEqual(missResult?.averageReactionMs, Int.max)
        XCTAssertEqual(missResult?.missCount, 2)

        // Negative reaction times and negative median clamp to 0 without overflow.
        let negativeAttempts = [
            PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: Int.min),
            PracticeAttempt(targetSlot: 0, chosenSlot: 0, isCorrect: true, reactionTimeMs: -50),
            PracticeAttempt(targetSlot: 3, chosenSlot: 3, isCorrect: true, reactionTimeMs: 41),
        ]
        let clampedResult = PracticeSession.computeWeakestDirection(
            mode: .speedDrill,
            slots: slots,
            attempts: negativeAttempts,
            medianReactionMs: Int.min
        )
        XCTAssertEqual(clampedResult?.slotIndex, 3)
        XCTAssertEqual(clampedResult?.averageReactionMs, 41)
    }

    // MARK: Shareable summary text

    func test_shareableSummaryText_exactFormatAndPrivacySafe() {
        let summary = PracticeSummary(
            mode: .speedDrill,
            totalRounds: 25,
            correctCount: 24,
            accuracy: 0.96,
            medianReactionMs: 412,
            bestReactionMs: 280,
            longestStreak: 8
        )
        XCTAssertEqual(
            summary.shareableSummaryText(modeLabel: "Speed Drill"),
            "Halo Practice · Speed Drill · 96% accuracy · 412 ms median · 280 ms fastest · 8 streak"
        )

        // Session wrapper must never leak bundle IDs, app names, or paths.
        let sensitiveSlots = [
            PracticeTarget(slotIndex: 0, appName: "SecretClient", bundleID: "com.acme.secret.client", color: IdentityColor(lightness: 0.7, chroma: 0.15, hue: 30)),
            PracticeTarget(slotIndex: 1, appName: "/Users/alice/Private.app", bundleID: "com.acme.private.vault", color: IdentityColor(lightness: 0.7, chroma: 0.15, hue: 150)),
            PracticeTarget(slotIndex: 2, appName: "FinanceTool", bundleID: "com.acme.finance", color: IdentityColor(lightness: 0.7, chroma: 0.15, hue: 260)),
            PracticeTarget(slotIndex: 3, appName: "InternalChat", bundleID: "com.acme.chat", color: IdentityColor(lightness: 0.7, chroma: 0.15, hue: 330)),
        ]
        var session = PracticeSession(mode: .speedDrill, slots: sensitiveSlots, seed: 5)
        play(&session,
             pattern: [true, true, true, true, true, true, false, true],
             times:   [400,  320,  280,  440,  380,  360,  500,   420])
        // Sorted hits (7): 280, 320, 360, 380, 400, 420, 440 -> median 380, fastest 280, streak 6, accuracy 7/8 = 88%.
        let text = session.shareableSummaryText(modeLabel: "Speed Drill")
        XCTAssertEqual(
            text,
            "Halo Practice · Speed Drill · 88% accuracy · 380 ms median · 280 ms fastest · 6 streak"
        )
        XCTAssertFalse(text.contains("\n"))
        for forbidden in ["com.acme", "SecretClient", "/Users/", "Private.app", "FinanceTool", "InternalChat"] {
            XCTAssertFalse(text.contains(forbidden), "Leaked sensitive token \(forbidden) in: \(text)")
        }

        // All misses uses em-dash placeholders rather than misleading 0 ms.
        var allMiss = PracticeSession(mode: .colorMemory, slots: sensitiveSlots, seed: 3)
        play(&allMiss, pattern: Array(repeating: false, count: 8), times: Array(repeating: 400, count: 8))
        XCTAssertEqual(
            allMiss.shareableSummaryText(modeLabel: "Color Memory"),
            "Halo Practice · Color Memory · 0% accuracy · — median · — fastest · 0 streak"
        )

        // Blank or multi-line modeLabel is sanitized cleanly to a single line.
        XCTAssertEqual(
            summary.shareableSummaryText(modeLabel: "  \n  "),
            "Halo Practice · Speed Drill · 96% accuracy · 412 ms median · 280 ms fastest · 8 streak"
        )
        XCTAssertEqual(
            summary.shareableSummaryText(modeLabel: "Speed\nDrill"),
            "Halo Practice · Speed Drill · 96% accuracy · 412 ms median · 280 ms fastest · 8 streak"
        )
    }

    func test_shareableSummaryText_handlesNonFiniteAndOutOfRangeAccuracyWithoutTrapping() {
        let cases: [(Double, String)] = [
            (.nan, "0% accuracy"),
            (.infinity, "0% accuracy"),
            (-.infinity, "0% accuracy"),
            (-0.5, "0% accuracy"),
            (1.5, "100% accuracy"),
        ]
        for (accuracy, expectedToken) in cases {
            let summary = PracticeSummary(
                mode: .speedDrill,
                totalRounds: 8,
                correctCount: 4,
                accuracy: accuracy,
                medianReactionMs: 400,
                bestReactionMs: 300,
                longestStreak: 2
            )
            let text = summary.shareableSummaryText(modeLabel: "Speed Drill")
            XCTAssertEqual(
                text,
                "Halo Practice · Speed Drill · \(expectedToken) · 400 ms median · 300 ms fastest · 2 streak",
                "accuracy=\(accuracy)"
            )
        }
    }

    func test_shareableSummaryText_clampsNegativeReactionTimesAndStreakToZero() {
        let negativeSummary = PracticeSummary(
            mode: .speedDrill,
            totalRounds: 8,
            correctCount: 4,
            accuracy: 0.5,
            medianReactionMs: -5,
            bestReactionMs: Int.min,
            longestStreak: -3
        )
        XCTAssertEqual(
            negativeSummary.shareableSummaryText(modeLabel: "Speed Drill"),
            "Halo Practice · Speed Drill · 50% accuracy · 0 ms median · 0 ms fastest · 0 streak"
        )
    }

    // MARK: Window interaction policies

    func test_allowsKeyRepeat_allowsArrowsOnlyAndBlocksDiscreteKeys() {
        // Arrow keys (←, →, ↓, ↑) remain repeatable.
        for arrowKeyCode: UInt16 in [123, 124, 125, 126] {
            XCTAssertTrue(
                PracticeSession.allowsKeyRepeat(forKeyCode: arrowKeyCode),
                "Arrow keyCode \(arrowKeyCode) must allow key-repeat"
            )
        }

        // Discrete keys (Esc, Return, keypad Enter, Space) block key-repeat.
        for discreteKeyCode: UInt16 in [53, 36, 76, 49] {
            XCTAssertFalse(
                PracticeSession.allowsKeyRepeat(forKeyCode: discreteKeyCode),
                "Discrete keyCode \(discreteKeyCode) must block key-repeat"
            )
        }

        // Digit row keys 1–9, 0, -, = (ANSI keyCodes) block key-repeat.
        let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24]
        for digitKeyCode in digitKeyCodes {
            XCTAssertFalse(
                PracticeSession.allowsKeyRepeat(forKeyCode: digitKeyCode),
                "Digit keyCode \(digitKeyCode) must block key-repeat"
            )
        }

        // Adjacent / boundary keyCodes outside 123...126 also return false.
        for otherKeyCode: UInt16 in [0, 48, 122, 127, UInt16.max] {
            XCTAssertFalse(
                PracticeSession.allowsKeyRepeat(forKeyCode: otherKeyCode),
                "Non-arrow keyCode \(otherKeyCode) must block key-repeat"
            )
        }
    }

    func test_allowsDigitCommit_coversAllStateCombinations() {
        for hasFeedback in [false, true] {
            for isCompleted in [false, true] {
                for isUnavailable in [false, true] {
                    let expected = !hasFeedback && !isCompleted && !isUnavailable
                    XCTAssertEqual(
                        PracticeSession.allowsDigitCommit(
                            hasFeedback: hasFeedback,
                            isCompleted: isCompleted,
                            isUnavailable: isUnavailable
                        ),
                        expected,
                        "hasFeedback=\(hasFeedback) isCompleted=\(isCompleted) isUnavailable=\(isUnavailable)"
                    )
                }
            }
        }
    }

    func test_allowsWheelInteraction_coversAllStateCombinationsIncludingConfirmingResetPausedAndDefaults() {
        // Verify backward-compatible 4-argument default (`isConfirmingReset == false`, `isPaused == false`).
        var default4CombinationsChecked = 0
        for isAwaitingInitialDockScan in [false, true] {
            for hasFeedback in [false, true] {
                for isCompleted in [false, true] {
                    for isUnavailable in [false, true] {
                        default4CombinationsChecked += 1
                        let expected = !isAwaitingInitialDockScan
                            && !hasFeedback
                            && !isCompleted
                            && !isUnavailable
                        XCTAssertEqual(
                            PracticeSession.allowsWheelInteraction(
                                isAwaitingInitialDockScan: isAwaitingInitialDockScan,
                                hasFeedback: hasFeedback,
                                isCompleted: isCompleted,
                                isUnavailable: isUnavailable
                            ),
                            expected,
                            "default4 isAwaitingInitialDockScan=\(isAwaitingInitialDockScan) hasFeedback=\(hasFeedback) isCompleted=\(isCompleted) isUnavailable=\(isUnavailable)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(default4CombinationsChecked, 16)

        // Verify backward-compatible 5-argument default (`isPaused == false`).
        var default5CombinationsChecked = 0
        for isAwaitingInitialDockScan in [false, true] {
            for hasFeedback in [false, true] {
                for isCompleted in [false, true] {
                    for isUnavailable in [false, true] {
                        for isConfirmingReset in [false, true] {
                            default5CombinationsChecked += 1
                            let expected = !isAwaitingInitialDockScan
                                && !hasFeedback
                                && !isCompleted
                                && !isUnavailable
                                && !isConfirmingReset
                            XCTAssertEqual(
                                PracticeSession.allowsWheelInteraction(
                                    isAwaitingInitialDockScan: isAwaitingInitialDockScan,
                                    hasFeedback: hasFeedback,
                                    isCompleted: isCompleted,
                                    isUnavailable: isUnavailable,
                                    isConfirmingReset: isConfirmingReset
                                ),
                                expected,
                                "default5 isAwaitingInitialDockScan=\(isAwaitingInitialDockScan) hasFeedback=\(hasFeedback) isCompleted=\(isCompleted) isUnavailable=\(isUnavailable) isConfirmingReset=\(isConfirmingReset)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(default5CombinationsChecked, 32)

        // Verify all 64 (2^6) combinations with explicit `isConfirmingReset` and `isPaused`.
        var combinationsChecked = 0
        for isAwaitingInitialDockScan in [false, true] {
            for hasFeedback in [false, true] {
                for isCompleted in [false, true] {
                    for isUnavailable in [false, true] {
                        for isConfirmingReset in [false, true] {
                            for isPaused in [false, true] {
                                combinationsChecked += 1
                                let expected = !isAwaitingInitialDockScan
                                    && !hasFeedback
                                    && !isCompleted
                                    && !isUnavailable
                                    && !isConfirmingReset
                                    && !isPaused
                                XCTAssertEqual(
                                    PracticeSession.allowsWheelInteraction(
                                        isAwaitingInitialDockScan: isAwaitingInitialDockScan,
                                        hasFeedback: hasFeedback,
                                        isCompleted: isCompleted,
                                        isUnavailable: isUnavailable,
                                        isConfirmingReset: isConfirmingReset,
                                        isPaused: isPaused
                                    ),
                                    expected,
                                    "isAwaitingInitialDockScan=\(isAwaitingInitialDockScan) hasFeedback=\(hasFeedback) isCompleted=\(isCompleted) isUnavailable=\(isUnavailable) isConfirmingReset=\(isConfirmingReset) isPaused=\(isPaused)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 64)
    }

    func test_allowsRestartShortcut_allowsActiveAndUnavailable_defersSummaryToResponderChain() {
        XCTAssertTrue(PracticeSession.allowsRestartShortcut(showsSummary: false))
        XCTAssertFalse(PracticeSession.allowsRestartShortcut(showsSummary: true))
    }

    func test_shouldProcessLiveRefresh_coversAllFourPauseCombinations() {
        var combinationsChecked = 0
        for isMiniaturized in [false, true] {
            for isSystemSuspended in [false, true] {
                combinationsChecked += 1
                let expected = !isMiniaturized && !isSystemSuspended
                XCTAssertEqual(
                    PracticeSession.shouldProcessLiveRefresh(
                        isMiniaturized: isMiniaturized,
                        isSystemSuspended: isSystemSuspended
                    ),
                    expected,
                    "isMiniaturized=\(isMiniaturized) isSystemSuspended=\(isSystemSuspended)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_autoRefreshHelpers_blockWhenPaused() {
        let initial: [String?] = ["com.apple.Safari", nil, nil, nil]
        let updated: [String?] = ["com.apple.Safari", "com.apple.Notes", nil, nil]

        for slotSource in ProfileSlotSource.allCases {
            for isMidRound in [false, true] {
                for showsSummary in [false, true] {
                    for hasFeedback in [false, true] {
                        XCTAssertFalse(
                            PracticeSession.shouldAutoRefreshRunningDock(
                                slotSource: slotSource,
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback,
                                isPaused: true
                            )
                        )
                        XCTAssertFalse(
                            PracticeSession.shouldAutoRefreshUsageReset(
                                slotSource: slotSource,
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback,
                                isPaused: true
                            )
                        )
                        XCTAssertFalse(
                            PracticeSession.shouldApplyRunningDockRefresh(
                                slotSource: slotSource,
                                previousBundleIDs: initial,
                                updatedBundleIDs: updated,
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback,
                                isPaused: true
                            )
                        )
                    }
                }
            }
        }

        // Explicit `isPaused: false` preserves idle refresh allowance.
        XCTAssertTrue(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false
            )
        )
        XCTAssertTrue(
            PracticeSession.shouldAutoRefreshUsageReset(
                slotSource: .usageAndPins,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false
            )
        )
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: updated,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false
            )
        )
    }

    func test_canRefreshIdleSession_coversAllStateCombinations() {
        for isMidRound in [false, true] {
            for showsSummary in [false, true] {
                for hasFeedback in [false, true] {
                    let expected = !isMidRound && !showsSummary && !hasFeedback
                    XCTAssertEqual(
                        PracticeSession.canRefreshIdleSession(
                            isMidRound: isMidRound,
                            showsSummary: showsSummary,
                            hasFeedback: hasFeedback
                        ),
                        expected,
                        "isMidRound=\(isMidRound) showsSummary=\(showsSummary) hasFeedback=\(hasFeedback)"
                    )
                }
            }
        }
    }

    func test_shouldAutoRefreshRunningDock_coversAllModesAndProtectionStates() {
        // Fresh idle or unavailable Open Apps profile -> auto-refresh allowed.
        XCTAssertTrue(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Mid-round run -> never disrupted.
        XCTAssertFalse(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: true,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Completed summary -> never disrupted.
        XCTAssertFalse(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: false,
                showsSummary: true,
                hasFeedback: false
            )
        )

        // Active feedback animation -> never disrupted.
        XCTAssertFalse(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: true
            )
        )

        // Non-.runningDockApps profiles never auto-refresh on Dock changes.
        for slotSource in ProfileSlotSource.allCases where slotSource != .runningDockApps {
            for isMidRound in [false, true] {
                for showsSummary in [false, true] {
                    for hasFeedback in [false, true] {
                        XCTAssertFalse(
                            PracticeSession.shouldAutoRefreshRunningDock(
                                slotSource: slotSource,
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback
                            ),
                            "slotSource=\(slotSource) isMidRound=\(isMidRound) showsSummary=\(showsSummary) hasFeedback=\(hasFeedback)"
                        )
                    }
                }
            }
        }
    }

    func test_shouldAutoRefreshUsageReset_coversAllSlotSourcesAndProtectionStates() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for isMidRound in [false, true] {
                for showsSummary in [false, true] {
                    for hasFeedback in [false, true] {
                        combinationsChecked += 1
                        let expected = slotSource == .usageAndPins
                            && !isMidRound
                            && !showsSummary
                            && !hasFeedback
                        XCTAssertEqual(
                            PracticeSession.shouldAutoRefreshUsageReset(
                                slotSource: slotSource,
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback
                            ),
                            expected,
                            "slotSource=\(slotSource) isMidRound=\(isMidRound) showsSummary=\(showsSummary) hasFeedback=\(hasFeedback)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 8)
    }

    func test_shouldApplyRunningDockRefresh_coversChangesReorderingSlotCountsAndProtection() {
        let initial: [String?] = ["com.apple.Safari", "com.apple.Finder", nil, nil]

        // Unchanged bundle IDs -> skip rebuild even when idle.
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: initial,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: [nil, nil, nil, nil],
                updatedBundleIDs: [nil, nil, nil, nil],
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Added/replaced app -> apply refresh.
        let added: [String?] = ["com.apple.Safari", "com.apple.Finder", "com.apple.Notes", nil]
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: added,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Reordered apps -> apply refresh.
        let reordered: [String?] = ["com.apple.Finder", "com.apple.Safari", nil, nil]
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: reordered,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Slot-count change -> apply refresh.
        let expanded: [String?] = ["com.apple.Safari", "com.apple.Finder", nil, nil, nil, nil]
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: expanded,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Non-.runningDockApps profiles never apply refresh even when bundle IDs differ.
        for slotSource in ProfileSlotSource.allCases where slotSource != .runningDockApps {
            XCTAssertFalse(
                PracticeSession.shouldApplyRunningDockRefresh(
                    slotSource: slotSource,
                    previousBundleIDs: initial,
                    updatedBundleIDs: added,
                    isMidRound: false,
                    showsSummary: false,
                    hasFeedback: false
                ),
                "slotSource=\(slotSource)"
            )
        }

        // Mid-round, summary, and feedback states block refresh even when bundle IDs differ.
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: added,
                isMidRound: true,
                showsSummary: false,
                hasFeedback: false
            )
        )
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: added,
                isMidRound: false,
                showsSummary: true,
                hasFeedback: false
            )
        )
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: initial,
                updatedBundleIDs: added,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: true
            )
        )
    }

    func test_isPendingInitialDockScan_coversAllCombinations() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for hasCachedRunningDockBundleIDs in [false, true] {
                for hasSnapshotProvider in [false, true] {
                    combinationsChecked += 1
                    let expected = slotSource == .runningDockApps
                        && !hasCachedRunningDockBundleIDs
                        && !hasSnapshotProvider
                    XCTAssertEqual(
                        PracticeSession.isPendingInitialDockScan(
                            slotSource: slotSource,
                            hasCachedRunningDockBundleIDs: hasCachedRunningDockBundleIDs,
                            hasSnapshotProvider: hasSnapshotProvider
                        ),
                        expected,
                        "slotSource=\(slotSource) cached=\(hasCachedRunningDockBundleIDs) snapshotProvider=\(hasSnapshotProvider)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    func test_shouldDeferUnavailableBanner_coversAllReasonsAndAsyncFlags() {
        let reasons: [PracticeUnavailableReason?] = [
            nil,
            .noSlots,
            .insufficientApps(required: 2, available: 0),
            .insufficientApps(required: 2, available: 1),
            .insufficientColoredApps(required: 2, available: 0),
            .insufficientColoredApps(required: 2, available: 1),
        ]

        // Verify backward-compatible 3-argument default (`hasPendingColorWarmup == false`).
        for reason in reasons {
            for isAwaitingInitialDockScan in [false, true] {
                for isWarmingUpColors in [false, true] {
                    let expected: Bool
                    switch reason {
                    case .none:
                        expected = false
                    case .some(.noSlots), .some(.insufficientApps):
                        expected = isAwaitingInitialDockScan
                    case .some(.insufficientColoredApps):
                        expected = isAwaitingInitialDockScan || isWarmingUpColors
                    }
                    XCTAssertEqual(
                        PracticeSession.shouldDeferUnavailableBanner(
                            reason: reason,
                            isAwaitingInitialDockScan: isAwaitingInitialDockScan,
                            isWarmingUpColors: isWarmingUpColors
                        ),
                        expected,
                        "default reason=\(String(describing: reason)) dockScan=\(isAwaitingInitialDockScan) colorWarmup=\(isWarmingUpColors)"
                    )
                }
            }
        }

        // Verify all 48 combinations with explicit `hasPendingColorWarmup`.
        var combinationsChecked = 0
        for reason in reasons {
            for isAwaitingInitialDockScan in [false, true] {
                for isWarmingUpColors in [false, true] {
                    for hasPendingColorWarmup in [false, true] {
                        combinationsChecked += 1
                        let expected: Bool
                        switch reason {
                        case .none:
                            expected = false
                        case .some(.noSlots), .some(.insufficientApps):
                            expected = isAwaitingInitialDockScan
                        case .some(.insufficientColoredApps):
                            expected = isAwaitingInitialDockScan || isWarmingUpColors || hasPendingColorWarmup
                        }
                        XCTAssertEqual(
                            PracticeSession.shouldDeferUnavailableBanner(
                                reason: reason,
                                isAwaitingInitialDockScan: isAwaitingInitialDockScan,
                                isWarmingUpColors: isWarmingUpColors,
                                hasPendingColorWarmup: hasPendingColorWarmup
                            ),
                            expected,
                            "reason=\(String(describing: reason)) dockScan=\(isAwaitingInitialDockScan) colorWarmup=\(isWarmingUpColors) pendingWarmup=\(hasPendingColorWarmup)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 48)
    }

    // MARK: Slot hydration

    func test_hydratingSlots_unlocksUnavailableColorMemoryWhenEnoughColorsArrive() {
        let initialSlots = makeSlots(6, pinned: 6, colored: 1)
        let unavailable = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 10)
        XCTAssertEqual(unavailable.unavailableReason, .insufficientColoredApps(required: 2, available: 1))

        // Still only 1 colored app -> stays unavailable with updated slots.
        let stillShort = unavailable.hydratingSlots(makeSlots(6, pinned: 6, colored: 1), seed: 11)
        XCTAssertEqual(stillShort.unavailableReason, .insufficientColoredApps(required: 2, available: 1))

        // Warmup brings 5 colored apps -> unlocks seamlessly into Round 1.
        let warmedSlots = makeSlots(6, pinned: 6, colored: 5)
        let unlocked = unavailable.hydratingSlots(warmedSlots, seed: 42)
        XCTAssertNil(unlocked.unavailableReason)
        XCTAssertEqual(unlocked.state, .inProgress(round: 0))
        XCTAssertEqual(unlocked.slots, warmedSlots)
        XCTAssertEqual(unlocked.targets.count, PracticeMode.colorMemory.roundCount)
        XCTAssertTrue(unlocked.targets.allSatisfy(\.hasChromaticColor))
        assertNoConsecutiveRepeats(unlocked.targets)
    }

    func test_hydratingSlots_roundZeroPreservesTargetAndExpandsRemainingRounds() {
        // Start with only slots 0 and 1 colored; warmup later colors slots 2..5
        // and refines slot 0/1 colors (e.g. post conflict-resolution).
        let initialSlots = makeSlots(6, pinned: 6, colored: 2)
        let initial = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 7)
        guard let round1 = initial.currentTarget else { return XCTFail("expected Round 1 target") }
        XCTAssertTrue([0, 1].contains(round1.slotIndex))

        var warmedSlots = makeSlots(6, pinned: 6, colored: 6)
        let refinedColor = IdentityColor(lightness: 0.62, chroma: 0.21, hue: 215)
        warmedSlots[round1.slotIndex].color = refinedColor

        // Sweep seeds to verify Round 1 is always preserved with its refreshed
        // color, Round 2 never repeats Round 1, and newly warmed slots (2..5)
        // participate in Rounds 2..8.
        var sawNewlyWarmedSlot = false
        for seed in UInt64(1)...40 {
            let hydrated = initial.hydratingSlots(warmedSlots, seed: seed)
            XCTAssertEqual(hydrated.state, .inProgress(round: 0))
            XCTAssertTrue(hydrated.attempts.isEmpty)
            XCTAssertEqual(hydrated.slots, warmedSlots)
            XCTAssertEqual(hydrated.targets.count, PracticeMode.colorMemory.roundCount)

            let preserved = hydrated.targets[0]
            XCTAssertEqual(preserved.slotIndex, round1.slotIndex)
            XCTAssertEqual(preserved.appName, round1.appName)
            XCTAssertEqual(preserved.bundleID, round1.bundleID)
            XCTAssertEqual(preserved.color, refinedColor)

            XCTAssertNotEqual(hydrated.targets[1].slotIndex, round1.slotIndex)
            assertNoConsecutiveRepeats(hydrated.targets)
            XCTAssertTrue(hydrated.targets.allSatisfy(\.hasChromaticColor))

            if hydrated.targets.dropFirst().contains(where: { $0.slotIndex >= 2 }) {
                sawNewlyWarmedSlot = true
            }
        }
        XCTAssertTrue(sawNewlyWarmedSlot, "newly warmed slots should participate in Rounds 2–8")
    }

    func test_hydratingSlots_roundZeroFallsBackWhenCurrentTargetBecomesIneligible() {
        let initialSlots = makeSlots(6, pinned: 6, colored: 3)
        let initial = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 5)
        guard let round1 = initial.currentTarget else { return XCTFail("expected Round 1 target") }

        // Case 1: Round 1's slot loses its chromatic color, >= 2 other colored slots remain.
        var strippedSlots = initialSlots
        strippedSlots[round1.slotIndex].color = nil
        let rebuilt = initial.hydratingSlots(strippedSlots, seed: 99)
        XCTAssertEqual(rebuilt, PracticeSession(mode: .colorMemory, slots: strippedSlots, seed: 99))
        XCTAssertEqual(rebuilt.state, .inProgress(round: 0))
        XCTAssertNotEqual(rebuilt.currentTarget?.slotIndex, round1.slotIndex)

        // Case 2: Warmup leaves < 2 colored apps -> falls back cleanly to `.unavailable`.
        let oneColored = makeSlots(6, pinned: 6, colored: 1)
        let nowUnavailable = initial.hydratingSlots(oneColored, seed: 100)
        XCTAssertEqual(nowUnavailable.unavailableReason, .insufficientColoredApps(required: 2, available: 1))
    }

    func test_hydratingSlots_midRoundAndCompletedReturnSelfUnchanged() {
        let initialSlots = makeSlots(6, pinned: 6, colored: 2)
        let warmedSlots = makeSlots(6, pinned: 6, colored: 6)

        // Mid-round (round > 0, !attempts.isEmpty) must return self unchanged.
        var midRound = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 13)
        guard let first = midRound.currentTarget else { return XCTFail("expected Round 1 target") }
        midRound.submit(slotIndex: first.slotIndex, elapsedMs: 280)
        XCTAssertEqual(midRound.currentRound, 1)
        XCTAssertEqual(midRound.hydratingSlots(warmedSlots, seed: 77), midRound)

        // Completed session must return self unchanged.
        var completed = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 13)
        play(&completed, pattern: Array(repeating: true, count: 8), times: Array(repeating: 250, count: 8))
        XCTAssertTrue(completed.isCompleted)
        XCTAssertEqual(completed.hydratingSlots(warmedSlots, seed: 88), completed)
    }

    // MARK: PracticeRoundClock & VoiceOver gating

    func test_practiceRoundClock_normalRunAndReset() {
        var clock = PracticeRoundClock()
        XCTAssertFalse(clock.isRunning)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 100.0), 0)

        // Pause/resume before start are no-ops.
        clock.pause(at: 100.0)
        clock.resume(at: 105.0)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.elapsedMs(at: 110.0), 0)

        clock.start(at: 100.0)
        XCTAssertTrue(clock.isRunning)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 100.0), 0)
        XCTAssertEqual(clock.elapsedMs(at: 100.425), 425)
        XCTAssertEqual(clock.elapsedMs(at: 101.2506), 1251)

        clock.reset()
        XCTAssertFalse(clock.isRunning)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.accumulatedSeconds, 0)
        XCTAssertNil(clock.activeSegmentStart)
        XCTAssertEqual(clock.elapsedMs(at: 200.0), 0)

        // Resume after reset stays stopped.
        clock.resume(at: 200.0)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.elapsedMs(at: 205.0), 0)
    }

    func test_practiceRoundClock_singleAndMultiplePauseResumeCycles() {
        var clock = PracticeRoundClock()
        clock.start(at: 10.0)

        // Active 250 ms, then minimized/locked for 5 minutes (300 s).
        clock.pause(at: 10.25)
        XCTAssertTrue(clock.isPaused)
        XCTAssertNil(clock.activeSegmentStart)
        XCTAssertEqual(clock.elapsedMs(at: 310.25), 250)

        // Resume after 5 minutes, answer 200 ms later -> 450 ms total (never ~300,450 ms).
        clock.resume(at: 310.25)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 310.45), 450)

        // Second pause (120 s) and third active segment (150 ms) -> 600 ms total.
        clock.pause(at: 310.45)
        XCTAssertEqual(clock.elapsedMs(at: 430.45), 450)
        clock.resume(at: 430.45)
        XCTAssertEqual(clock.elapsedMs(at: 430.60), 600)

        // Third pause/resume cycle (+100 ms) -> 700 ms total.
        clock.pause(at: 430.60)
        clock.resume(at: 1000.0)
        XCTAssertEqual(clock.elapsedMs(at: 1000.10), 700)

        // Starting a new round resets accumulated time.
        clock.start(at: 1000.5)
        XCTAssertEqual(clock.elapsedMs(at: 1000.8), 300)
    }

    func test_practiceRoundClock_idempotentDoublePauseAndDoubleResume() {
        var clock = PracticeRoundClock()
        clock.start(at: 50.0)

        // Double pause: second pause at a later timestamp must not add elapsed time.
        clock.pause(at: 50.3)
        clock.pause(at: 55.0)
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 99.0), 300)

        // Double resume: second resume at a later timestamp must not shift segment start forward.
        clock.resume(at: 100.0)
        clock.resume(at: 100.4)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.activeSegmentStart, 100.0)
        XCTAssertEqual(clock.elapsedMs(at: 100.5), 800)
    }

    func test_practiceRoundClock_startWhilePausedThenResumeLater() {
        var clock = PracticeRoundClock()
        clock.start(at: 20.0, isPaused: true)
        XCTAssertTrue(clock.isRunning)
        XCTAssertTrue(clock.isPaused)
        XCTAssertNil(clock.activeSegmentStart)
        XCTAssertEqual(clock.elapsedMs(at: 320.0), 0)

        // Additional pause while already paused is a no-op.
        clock.pause(at: 320.0)
        XCTAssertEqual(clock.elapsedMs(at: 400.0), 0)

        // Resuming starts timing from the resume uptime.
        clock.resume(at: 400.0)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 400.32), 320)
    }

    func test_practiceRoundClock_handlesNonFiniteBackwardsAndOverflowTimestamps() {
        // Non-finite start timestamp stays safe and never traps.
        for bad in [Double.nan, .infinity, -.infinity] {
            var clock = PracticeRoundClock()
            clock.start(at: bad)
            XCTAssertEqual(clock.elapsedMs(at: 10.0), 0)
            XCTAssertEqual(clock.elapsedMs(at: bad), 0)
            clock.pause(at: 10.0)
            clock.resume(at: 20.0)
            XCTAssertEqual(clock.elapsedMs(at: 20.5), 500)
        }

        // Non-finite pause / resume / elapsedMs preserve already-accumulated finite time.
        var clock = PracticeRoundClock()
        clock.start(at: 10.0)
        clock.pause(at: 10.4)
        XCTAssertEqual(clock.elapsedMs(at: .nan), 400)
        XCTAssertEqual(clock.elapsedMs(at: .infinity), 400)
        XCTAssertEqual(clock.elapsedMs(at: -.infinity), 400)

        clock.resume(at: .nan)
        XCTAssertEqual(clock.elapsedMs(at: 50.0), 400)
        clock.pause(at: .infinity)
        XCTAssertEqual(clock.elapsedMs(at: 50.0), 400)

        // Backwards clock jitter clamps delta to 0 and preserves accumulated time.
        clock.resume(at: 100.0)
        XCTAssertEqual(clock.elapsedMs(at: 95.0), 400)
        clock.pause(at: 95.0)
        XCTAssertEqual(clock.elapsedMs(at: 120.0), 400)

        // Extreme finite elapsed time clamps cleanly to Int.max without overflow trap.
        var huge = PracticeRoundClock()
        huge.start(at: 0.0)
        XCTAssertEqual(huge.elapsedMs(at: 1e20), Int.max)
        huge.pause(at: 1e20)
        XCTAssertEqual(huge.elapsedMs(at: 1e20), Int.max)
    }

    func test_shouldAnnounce_gatesOnPausedState() {
        XCTAssertTrue(PracticeSession.shouldAnnounce(isPaused: false))
        XCTAssertFalse(PracticeSession.shouldAnnounce(isPaused: true))
    }

    // MARK: Color warmup planning & Color Memory hydration

    func test_planColorWarmup_allCachedTriggersHydrationWithNoMissingExtraction() {
        let targets = [
            PracticeTarget(slotIndex: 0, appName: "Safari", bundleID: "com.apple.Safari", color: nil),
            PracticeTarget(slotIndex: 1, appName: "Notes", bundleID: "com.apple.Notes", color: nil),
            PracticeTarget(slotIndex: 2, appName: "Empty", bundleID: nil, color: nil),
        ]
        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: [],
            cachedChromaticBundleIDs: ["com.apple.Safari", "com.apple.Notes"],
            cachedMonochromeBundleIDs: []
        )
        XCTAssertEqual(
            plan,
            PracticeColorWarmupPlan(hasNewlyCachedColors: true, missingBundleIDs: [])
        )
    }

    func test_planColorWarmup_monochromeCachedEntriesDoNotTriggerRedundantHydrationOrExtraction() {
        let warmColor = IdentityColor(lightness: 0.7, chroma: 0.16, hue: 210)
        let targets = [
            // Already colored chromatic app on the wheel.
            PracticeTarget(slotIndex: 0, appName: "Safari", bundleID: "com.apple.Safari", color: warmColor),
            // Monochrome/greyscale apps cached as `.some(nil)` in identityColorCache keep `target.color == nil`.
            PracticeTarget(slotIndex: 1, appName: "Terminal", bundleID: "com.apple.Terminal", color: nil),
            PracticeTarget(slotIndex: 2, appName: "Console", bundleID: "com.apple.Console", color: nil),
            PracticeTarget(slotIndex: 3, appName: "Empty", bundleID: nil, color: nil),
        ]

        // Only monochrome entries cached -> neither cache hydration nor background extraction should fire.
        let monochromeOnlyPlan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: [],
            cachedChromaticBundleIDs: ["com.apple.Safari"],
            cachedMonochromeBundleIDs: ["com.apple.Terminal", "com.apple.Console"]
        )
        XCTAssertEqual(
            monochromeOnlyPlan,
            PracticeColorWarmupPlan(hasNewlyCachedColors: false, missingBundleIDs: [])
        )

        // Adding one newly cached chromatic app alongside monochrome apps flips `hasNewlyCachedColors = true`
        // while still excluding the monochrome apps from `missingBundleIDs`.
        let mixedTargets = targets + [
            PracticeTarget(slotIndex: 4, appName: "Notes", bundleID: "com.apple.Notes", color: nil),
            PracticeTarget(slotIndex: 5, appName: "Mail", bundleID: "com.apple.mail", color: nil),
        ]
        let mixedPlan = PracticeSession.planColorWarmup(
            targets: mixedTargets,
            overrideBundleIDs: [],
            cachedChromaticBundleIDs: ["com.apple.Safari", "com.apple.Notes"],
            cachedMonochromeBundleIDs: ["com.apple.Terminal", "com.apple.Console"]
        )
        XCTAssertEqual(
            mixedPlan,
            PracticeColorWarmupPlan(hasNewlyCachedColors: true, missingBundleIDs: ["com.apple.mail"])
        )
    }

    func test_planColorWarmup_partialCachedAndMissingSkipsOverridesColoredAndEmptyAndDeduplicatesInOrder() {
        let warmColor = IdentityColor(lightness: 0.7, chroma: 0.16, hue: 120)
        let targets = [
            // Already colored -> skipped (even if also in cachedChromaticBundleIDs or not).
            PracticeTarget(slotIndex: 0, appName: "Finder", bundleID: "com.apple.finder", color: warmColor),
            // Empty slot -> skipped.
            PracticeTarget(slotIndex: 1, appName: "Slot 2", bundleID: nil, color: nil),
            // Empty bundleID -> skipped.
            PracticeTarget(slotIndex: 2, appName: "Blank", bundleID: "", color: nil),
            // User override -> skipped even though color == nil.
            PracticeTarget(slotIndex: 3, appName: "OverrideApp", bundleID: "com.example.override", color: nil),
            // Cached monochrome -> skipped (neither newly cached chromatic nor missing).
            PracticeTarget(slotIndex: 4, appName: "MonochromeApp", bundleID: "com.example.mono", color: nil),
            // Uncolored and not cached -> first missing entry.
            PracticeTarget(slotIndex: 5, appName: "Mail", bundleID: "com.apple.mail", color: nil),
            // Uncolored and newly cached chromatic -> flips hasNewlyCachedColors = true.
            PracticeTarget(slotIndex: 6, appName: "Safari", bundleID: "com.apple.Safari", color: nil),
            // Duplicate missing bundleID -> deduplicated, preserving original order.
            PracticeTarget(slotIndex: 7, appName: "Mail Copy", bundleID: "com.apple.mail", color: nil),
            // Second unique missing bundleID -> preserved after Mail.
            PracticeTarget(slotIndex: 8, appName: "Terminal", bundleID: "com.apple.Terminal", color: nil),
        ]

        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: ["com.example.override"],
            cachedChromaticBundleIDs: ["com.apple.finder", "com.apple.Safari"],
            cachedMonochromeBundleIDs: ["com.example.mono"]
        )
        XCTAssertEqual(
            plan,
            PracticeColorWarmupPlan(
                hasNewlyCachedColors: true,
                missingBundleIDs: ["com.apple.mail", "com.apple.Terminal"]
            )
        )

        // When all uncolored apps are skipped (already colored, empty, overridden, or cached monochrome),
        // plan requires neither cache hydration nor background extraction.
        let noWorkTargets = [
            PracticeTarget(slotIndex: 0, appName: "Finder", bundleID: "com.apple.finder", color: warmColor),
            PracticeTarget(slotIndex: 1, appName: "Slot 2", bundleID: nil, color: nil),
            PracticeTarget(slotIndex: 2, appName: "OverrideApp", bundleID: "com.example.override", color: nil),
            PracticeTarget(slotIndex: 3, appName: "MonochromeApp", bundleID: "com.example.mono", color: nil),
        ]
        XCTAssertEqual(
            PracticeSession.planColorWarmup(
                targets: noWorkTargets,
                overrideBundleIDs: ["com.example.override"],
                cachedChromaticBundleIDs: ["com.apple.finder", "com.example.override"],
                cachedMonochromeBundleIDs: ["com.example.mono"]
            ),
            PracticeColorWarmupPlan(hasNewlyCachedColors: false, missingBundleIDs: [])
        )
    }

    func test_shouldHydrateColorMemorySession_coversAllStateCombinations() {
        var combinationsChecked = 0
        for resolvedColorCount in [-1, 0, 1, 4] {
            for isMidRound in [false, true] {
                for attemptCount in [0, 1, 3] {
                    for showsSummary in [false, true] {
                        for hasFeedback in [false, true] {
                            combinationsChecked += 1
                            let expected = resolvedColorCount > 0
                                && !isMidRound
                                && attemptCount == 0
                                && !showsSummary
                                && !hasFeedback
                            XCTAssertEqual(
                                PracticeSession.shouldHydrateColorMemorySession(
                                    resolvedColorCount: resolvedColorCount,
                                    isMidRound: isMidRound,
                                    attemptCount: attemptCount,
                                    showsSummary: showsSummary,
                                    hasFeedback: hasFeedback
                                ),
                                expected,
                                "resolved=\(resolvedColorCount) midRound=\(isMidRound) attempts=\(attemptCount) summary=\(showsSummary) feedback=\(hasFeedback)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 96)
    }

    func test_newlyCachedColors_planAndHydrationClearInsufficientColoredApps() {
        // Simulate starting Color Memory with all cold apps (cachedColorsOnly -> color == nil).
        let coldSlots = makeSlots(4, pinned: 4, colored: 0)
        let unavailable = PracticeSession(mode: .colorMemory, slots: coldSlots, seed: 21)
        XCTAssertEqual(unavailable.unavailableReason, .insufficientColoredApps(required: 2, available: 0))

        // While Practice was minimized, all 4 apps entered the shared identityColorCache as chromatic entries.
        let cachedIDs = Set(coldSlots.compactMap(\.bundleID))
        let plan = PracticeSession.planColorWarmup(
            targets: coldSlots,
            overrideBundleIDs: [],
            cachedChromaticBundleIDs: cachedIDs,
            cachedMonochromeBundleIDs: []
        )
        XCTAssertTrue(plan.hasNewlyCachedColors)
        XCTAssertTrue(plan.missingBundleIDs.isEmpty)

        // Hydrating from the newly cached colors satisfies the Color Memory gate
        // and clears `.insufficientColoredApps`.
        let hydratedSlots = makeSlots(4, pinned: 4, colored: 4)
        XCTAssertTrue(
            PracticeSession.shouldHydrateColorMemorySession(
                resolvedColorCount: hydratedSlots.count,
                isMidRound: false,
                attemptCount: unavailable.attempts.count,
                showsSummary: false,
                hasFeedback: false
            )
        )
        let playable = unavailable.hydratingSlots(hydratedSlots, seed: 22)
        XCTAssertNil(playable.unavailableReason)
        XCTAssertEqual(playable.state, .inProgress(round: 0))
        XCTAssertEqual(playable.targets.count, PracticeMode.colorMemory.roundCount)
        XCTAssertTrue(playable.targets.allSatisfy(\.hasChromaticColor))
        assertNoConsecutiveRepeats(playable.targets)
    }

    // MARK: Batch 271 / Wave-121: Reset-confirmation round-clock pause policy

    func test_shouldPauseRoundClock_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isMiniaturized in [false, true] {
            for isSystemSuspended in [false, true] {
                for isConfirmingReset in [false, true] {
                    combinationsChecked += 1
                    let expected = isMiniaturized || isSystemSuspended || isConfirmingReset
                    XCTAssertEqual(
                        PracticeSession.shouldPauseRoundClock(
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended,
                            isConfirmingReset: isConfirmingReset
                        ),
                        expected,
                        "miniaturized=\(isMiniaturized) suspended=\(isSystemSuspended) confirmingReset=\(isConfirmingReset)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    func test_roundClock_resetConfirmationPauseAndOverlappingSources() {
        var clock = PracticeRoundClock()
        var isMiniaturized = false
        var isSystemSuspended = false
        var isConfirmingReset = false

        func isPausedPolicy() -> Bool {
            PracticeSession.shouldPauseRoundClock(
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isConfirmingReset: isConfirmingReset
            )
        }

        func transition(at uptime: Double, _ mutate: () -> Void) {
            let wasPaused = isPausedPolicy()
            mutate()
            let nowPaused = isPausedPolicy()
            guard wasPaused != nowPaused else { return }
            if nowPaused {
                clock.pause(at: uptime)
            } else {
                clock.resume(at: uptime)
            }
        }

        // Round starts active at t=10.0s.
        clock.start(at: 10.0, isPaused: isPausedPolicy())
        XCTAssertEqual(clock.elapsedMs(at: 10.25), 250)

        // Open reset-confirmation dialog at t=10.25s -> pauses clock at 250 ms.
        transition(at: 10.25) { isConfirmingReset = true }
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 15.0), 250)

        // Miniaturize while dialog is already open at t=12.0s -> stays paused at 250 ms.
        transition(at: 12.0) { isMiniaturized = true }
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 15.0), 250)

        // Dismiss dialog while still miniaturized at t=15.0s -> must NOT resume early.
        transition(at: 15.0) { isConfirmingReset = false }
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 20.0), 250)

        // Un-miniaturize at t=20.0s -> combined policy flips to false, resumes from 250 ms.
        transition(at: 20.0) { isMiniaturized = false }
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 20.35), 600)

        // Feedback finishes and starts the next round while confirmation dialog is open:
        // clock must start paused at 0 ms until the dialog closes.
        transition(at: 20.4) { isConfirmingReset = true }
        clock.start(at: 21.0, isPaused: isPausedPolicy())
        XCTAssertTrue(clock.isRunning)
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 29.0), 0)

        // Also stays paused if system suspends then resumes while dialog remains open.
        transition(at: 22.0) { isSystemSuspended = true }
        transition(at: 25.0) { isSystemSuspended = false }
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 29.0), 0)

        // Closing the dialog at t=30.0s finally starts active elapsed accumulation from 0 ms.
        transition(at: 30.0) { isConfirmingReset = false }
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsedMs(at: 30.42), 420)
    }

    // MARK: Batch 275 / Wave-123: Reset-confirmation gating for announcements & background refreshes

    func test_shouldAnnounce_gatesOnPausedAndConfirmingReset() {
        // Default parameter preserves backward compatibility.
        XCTAssertTrue(PracticeSession.shouldAnnounce(isPaused: false))
        XCTAssertFalse(PracticeSession.shouldAnnounce(isPaused: true))

        var combinationsChecked = 0
        for isPaused in [false, true] {
            for isConfirmingReset in [false, true] {
                combinationsChecked += 1
                let expected = !isPaused && !isConfirmingReset
                XCTAssertEqual(
                    PracticeSession.shouldAnnounce(
                        isPaused: isPaused,
                        isConfirmingReset: isConfirmingReset
                    ),
                    expected,
                    "isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_canRefreshIdleSession_gatesOnConfirmingReset() {
        // Default parameter preserves backward compatibility.
        XCTAssertTrue(
            PracticeSession.canRefreshIdleSession(
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        var combinationsChecked = 0
        for isMidRound in [false, true] {
            for showsSummary in [false, true] {
                for hasFeedback in [false, true] {
                    for isConfirmingReset in [false, true] {
                        combinationsChecked += 1
                        let expected = !isMidRound && !showsSummary && !hasFeedback && !isConfirmingReset
                        XCTAssertEqual(
                            PracticeSession.canRefreshIdleSession(
                                isMidRound: isMidRound,
                                showsSummary: showsSummary,
                                hasFeedback: hasFeedback,
                                isConfirmingReset: isConfirmingReset
                            ),
                            expected,
                            "midRound=\(isMidRound) summary=\(showsSummary) feedback=\(hasFeedback) confirmingReset=\(isConfirmingReset)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 16)
    }

    func test_shouldAutoRefreshRunningDockAndUsageReset_gateOnConfirmingReset() {
        // Default parameter preserves backward compatibility.
        XCTAssertTrue(
            PracticeSession.shouldAutoRefreshRunningDock(
                slotSource: .runningDockApps,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )
        XCTAssertTrue(
            PracticeSession.shouldAutoRefreshUsageReset(
                slotSource: .usageAndPins,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for isMidRound in [false, true] {
                for showsSummary in [false, true] {
                    for hasFeedback in [false, true] {
                        for isPaused in [false, true] {
                            for isConfirmingReset in [false, true] {
                                combinationsChecked += 1
                                let idleAndLive = !isPaused
                                    && !isMidRound
                                    && !showsSummary
                                    && !hasFeedback
                                    && !isConfirmingReset
                                XCTAssertEqual(
                                    PracticeSession.shouldAutoRefreshRunningDock(
                                        slotSource: slotSource,
                                        isMidRound: isMidRound,
                                        showsSummary: showsSummary,
                                        hasFeedback: hasFeedback,
                                        isPaused: isPaused,
                                        isConfirmingReset: isConfirmingReset
                                    ),
                                    idleAndLive && slotSource == .runningDockApps,
                                    "dock source=\(slotSource) midRound=\(isMidRound) summary=\(showsSummary) feedback=\(hasFeedback) paused=\(isPaused) confirmingReset=\(isConfirmingReset)"
                                )
                                XCTAssertEqual(
                                    PracticeSession.shouldAutoRefreshUsageReset(
                                        slotSource: slotSource,
                                        isMidRound: isMidRound,
                                        showsSummary: showsSummary,
                                        hasFeedback: hasFeedback,
                                        isPaused: isPaused,
                                        isConfirmingReset: isConfirmingReset
                                    ),
                                    idleAndLive && slotSource == .usageAndPins,
                                    "usage source=\(slotSource) midRound=\(isMidRound) summary=\(showsSummary) feedback=\(hasFeedback) paused=\(isPaused) confirmingReset=\(isConfirmingReset)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 32)
    }

    func test_shouldApplyRunningDockRefresh_gatesOnConfirmingReset() {
        let before: [String?] = ["com.apple.Safari", "com.apple.Notes"]
        let after: [String?] = ["com.apple.Safari", "com.apple.Mail"]

        // Default parameter allows refresh when idle, unpaused, and slots changed.
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: before,
                updatedBundleIDs: after,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false
            )
        )

        // Confirming reset blocks refresh even when slots actually changed.
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: before,
                updatedBundleIDs: after,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false,
                isConfirmingReset: true
            )
        )

        // Clearing isConfirmingReset allows refresh again when slots changed, but not if unchanged.
        XCTAssertTrue(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: before,
                updatedBundleIDs: after,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false,
                isConfirmingReset: false
            )
        )
        XCTAssertFalse(
            PracticeSession.shouldApplyRunningDockRefresh(
                slotSource: .runningDockApps,
                previousBundleIDs: before,
                updatedBundleIDs: before,
                isMidRound: false,
                showsSummary: false,
                hasFeedback: false,
                isPaused: false,
                isConfirmingReset: false
            )
        )
    }

    func test_shouldHydrateColorMemorySession_gatesOnConfirmingReset() {
        // Default parameter preserves backward compatibility.
        XCTAssertTrue(
            PracticeSession.shouldHydrateColorMemorySession(
                resolvedColorCount: 2,
                isMidRound: false,
                attemptCount: 0,
                showsSummary: false,
                hasFeedback: false
            )
        )

        var combinationsChecked = 0
        for resolvedColorCount in [0, 2] {
            for isMidRound in [false, true] {
                for attemptCount in [0, 1] {
                    for showsSummary in [false, true] {
                        for hasFeedback in [false, true] {
                            for isConfirmingReset in [false, true] {
                                combinationsChecked += 1
                                let expected = resolvedColorCount > 0
                                    && !isMidRound
                                    && attemptCount == 0
                                    && !showsSummary
                                    && !hasFeedback
                                    && !isConfirmingReset
                                XCTAssertEqual(
                                    PracticeSession.shouldHydrateColorMemorySession(
                                        resolvedColorCount: resolvedColorCount,
                                        isMidRound: isMidRound,
                                        attemptCount: attemptCount,
                                        showsSummary: showsSummary,
                                        hasFeedback: hasFeedback,
                                        isConfirmingReset: isConfirmingReset
                                    ),
                                    expected,
                                    "resolved=\(resolvedColorCount) midRound=\(isMidRound) attempts=\(attemptCount) summary=\(showsSummary) feedback=\(hasFeedback) confirmingReset=\(isConfirmingReset)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 64)
    }

    // MARK: - Batch 292 / Wave-131: Summary actions & window command policies

    func test_allowsSummaryAction_coversAllCombinations() {
        var combinationsChecked = 0
        for showsSummary in [false, true] {
            for isPaused in [false, true] {
                for isConfirmingReset in [false, true] {
                    combinationsChecked += 1
                    let expected = showsSummary && !isPaused && !isConfirmingReset
                    XCTAssertEqual(
                        PracticeSession.allowsSummaryAction(
                            showsSummary: showsSummary,
                            isPaused: isPaused,
                            isConfirmingReset: isConfirmingReset
                        ),
                        expected,
                        "showsSummary=\(showsSummary) isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    func test_allowsWindowCommand_coversAllCombinations() {
        var combinationsChecked = 0
        for isPaused in [false, true] {
            for isConfirmingReset in [false, true] {
                combinationsChecked += 1
                let expected = !isPaused && !isConfirmingReset
                XCTAssertEqual(
                    PracticeSession.allowsWindowCommand(
                        isPaused: isPaused,
                        isConfirmingReset: isConfirmingReset
                    ),
                    expected,
                    "isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    // MARK: - Batch 294 / Wave-132: Unavailable-banner action policy

    func test_allowsUnavailableAction_coversAllCombinations() {
        var combinationsChecked = 0
        for isUnavailable in [false, true] {
            for isPaused in [false, true] {
                for isConfirmingReset in [false, true] {
                    combinationsChecked += 1
                    let expected = isUnavailable && !isPaused && !isConfirmingReset
                    XCTAssertEqual(
                        PracticeSession.allowsUnavailableAction(
                            isUnavailable: isUnavailable,
                            isPaused: isPaused,
                            isConfirmingReset: isConfirmingReset
                        ),
                        expected,
                        "isUnavailable=\(isUnavailable) isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    // MARK: - Batch 298 / Wave-134: Record reset menu & summary shortcut isolation

    func test_allowsRecordResetMenu_coversAllCombinations() {
        var combinationsChecked = 0
        for isPaused in [false, true] {
            for isConfirmingReset in [false, true] {
                for hasFeedback in [false, true] {
                    combinationsChecked += 1
                    let expected = !isPaused && !isConfirmingReset && !hasFeedback
                    XCTAssertEqual(
                        PracticeSession.allowsRecordResetMenu(
                            isPaused: isPaused,
                            isConfirmingReset: isConfirmingReset,
                            hasFeedback: hasFeedback
                        ),
                        expected,
                        "isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset) hasFeedback=\(hasFeedback)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    func test_summaryShortcutsEnabled_coversAllCombinations() {
        var combinationsChecked = 0
        for showsSummary in [false, true] {
            for isPaused in [false, true] {
                for isConfirmingReset in [false, true] {
                    combinationsChecked += 1
                    let expected = showsSummary && !isPaused && !isConfirmingReset
                    XCTAssertEqual(
                        PracticeSession.summaryShortcutsEnabled(
                            showsSummary: showsSummary,
                            isPaused: isPaused,
                            isConfirmingReset: isConfirmingReset
                        ),
                        expected,
                        "showsSummary=\(showsSummary) isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    // MARK: - Batch 311 / Wave-141: Scroll-wheel routing decision

    func test_scrollWheelRoutingDecision_coversAll128Combinations() {
        // Explicit spot-checks for key paused / confirm-reset / blocked-wheel branches.
        XCTAssertEqual(
            PracticeSession.scrollWheelRoutingDecision(
                scrollToSwitch: true,
                showsSummary: false,
                isUnavailable: false,
                isPaused: true,
                isConfirmingReset: false,
                isWindowTallEnough: true,
                canInteractWithWheel: false
            ),
            .passThrough
        )
        XCTAssertEqual(
            PracticeSession.scrollWheelRoutingDecision(
                scrollToSwitch: true,
                showsSummary: false,
                isUnavailable: false,
                isPaused: false,
                isConfirmingReset: true,
                isWindowTallEnough: true,
                canInteractWithWheel: false
            ),
            .passThrough
        )
        XCTAssertEqual(
            PracticeSession.scrollWheelRoutingDecision(
                scrollToSwitch: true,
                showsSummary: false,
                isUnavailable: false,
                isPaused: false,
                isConfirmingReset: false,
                isWindowTallEnough: true,
                canInteractWithWheel: false
            ),
            .swallow
        )
        XCTAssertEqual(
            PracticeSession.scrollWheelRoutingDecision(
                scrollToSwitch: true,
                showsSummary: false,
                isUnavailable: false,
                isPaused: false,
                isConfirmingReset: false,
                isWindowTallEnough: true,
                canInteractWithWheel: true
            ),
            .route
        )

        var combinationsChecked = 0
        for scrollToSwitch in [false, true] {
            for showsSummary in [false, true] {
                for isUnavailable in [false, true] {
                    for isPaused in [false, true] {
                        for isConfirmingReset in [false, true] {
                            for isWindowTallEnough in [false, true] {
                                for canInteractWithWheel in [false, true] {
                                    combinationsChecked += 1
                                    let expected: PracticeSession.ScrollWheelRoutingDecision
                                    if !scrollToSwitch
                                        || showsSummary
                                        || isUnavailable
                                        || isPaused
                                        || isConfirmingReset
                                        || !isWindowTallEnough {
                                        expected = .passThrough
                                    } else if !canInteractWithWheel {
                                        expected = .swallow
                                    } else {
                                        expected = .route
                                    }
                                    XCTAssertEqual(
                                        PracticeSession.scrollWheelRoutingDecision(
                                            scrollToSwitch: scrollToSwitch,
                                            showsSummary: showsSummary,
                                            isUnavailable: isUnavailable,
                                            isPaused: isPaused,
                                            isConfirmingReset: isConfirmingReset,
                                            isWindowTallEnough: isWindowTallEnough,
                                            canInteractWithWheel: canInteractWithWheel
                                        ),
                                        expected,
                                        "scrollToSwitch=\(scrollToSwitch) showsSummary=\(showsSummary) isUnavailable=\(isUnavailable) isPaused=\(isPaused) isConfirmingReset=\(isConfirmingReset) isWindowTallEnough=\(isWindowTallEnough) canInteractWithWheel=\(canInteractWithWheel)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 128)
    }

    // MARK: - Batch 319 / Wave-145: In-place display name updates

    func test_updatingDisplayNames_updatesRound0AndMidRoundPreservingAllSessionState() {
        let coldSlots: [PracticeTarget] = (0..<4).map { i in
            if i == 3 {
                return PracticeTarget(slotIndex: i, appName: "Slot 4", bundleID: nil, color: nil)
            }
            let bid = "com.example.app\(i)"
            return PracticeTarget(
                slotIndex: i,
                appName: bid,
                bundleID: bid,
                color: IdentityColor(lightness: 0.7, chroma: 0.15, hue: Double(i) * 90)
            )
        }

        // Round 0 (.inProgress(round: 0)):
        let round0 = PracticeSession(mode: .speedDrill, slots: coldSlots, seed: 77)
        let round0Updated = round0.updatingDisplayNames([
            " com.example.app0 ": "  Safari  ",
            "com.example.app1": "Notes\n",
        ])

        XCTAssertEqual(round0Updated.mode, round0.mode)
        XCTAssertEqual(round0Updated.seed, round0.seed)
        XCTAssertEqual(round0Updated.state, .inProgress(round: 0))
        XCTAssertEqual(round0Updated.attempts, round0.attempts)
        XCTAssertEqual(round0Updated.currentStreak, round0.currentStreak)
        XCTAssertEqual(round0Updated.longestStreak, round0.longestStreak)
        XCTAssertEqual(round0Updated.targets.map(\.slotIndex), round0.targets.map(\.slotIndex))
        XCTAssertEqual(round0Updated.slots[0].appName, "Safari")
        XCTAssertEqual(round0Updated.slots[1].appName, "Notes")
        XCTAssertEqual(round0Updated.slots[2].appName, "com.example.app2")
        XCTAssertEqual(round0Updated.slots[3].appName, "Slot 4")
        for target in round0Updated.targets {
            if target.bundleID == "com.example.app0" {
                XCTAssertEqual(target.appName, "Safari")
            } else if target.bundleID == "com.example.app1" {
                XCTAssertEqual(target.appName, "Notes")
            } else if target.bundleID == "com.example.app2" {
                XCTAssertEqual(target.appName, "com.example.app2")
            }
        }

        // Mid-round (.inProgress(round: 3)):
        var midRound = PracticeSession(mode: .speedDrill, slots: coldSlots, seed: 77)
        play(&midRound, pattern: [true, false, true], times: [310, 420, 290])
        XCTAssertEqual(midRound.state, .inProgress(round: 3))
        let midRoundUpdated = midRound.updatingDisplayNames([
            "com.example.app0": "Safari",
            "com.example.app1": "Notes",
            "com.example.app2": "Mail",
        ])

        XCTAssertEqual(midRoundUpdated.mode, midRound.mode)
        XCTAssertEqual(midRoundUpdated.seed, midRound.seed)
        XCTAssertEqual(midRoundUpdated.state, .inProgress(round: 3))
        XCTAssertEqual(midRoundUpdated.attempts, midRound.attempts)
        XCTAssertEqual(midRoundUpdated.currentStreak, midRound.currentStreak)
        XCTAssertEqual(midRoundUpdated.longestStreak, midRound.longestStreak)
        XCTAssertEqual(midRoundUpdated.targets.map(\.slotIndex), midRound.targets.map(\.slotIndex))
        XCTAssertEqual(midRoundUpdated.slots.map(\.appName), ["Safari", "Notes", "Mail", "Slot 4"])
        if let current = midRoundUpdated.currentTarget {
            XCTAssertNotEqual(current.appName, current.bundleID)
            XCTAssertEqual(current.appName, midRoundUpdated.slots[current.slotIndex].appName)
        } else {
            XCTFail("Expected non-nil currentTarget at round 3")
        }
    }

    func test_updatingDisplayNames_updatesCompletedSessionAndWeakestDirectionAppName() {
        let coldSlots: [PracticeTarget] = (0..<4).map { i in
            let bid = "com.example.app\(i)"
            return PracticeTarget(
                slotIndex: i,
                appName: bid,
                bundleID: bid,
                color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: Double(i) * 80)
            )
        }
        var completed = PracticeSession(mode: .speedDrill, slots: coldSlots, seed: 12)
        let targetSlots = completed.targets.map(\.slotIndex)
        let missedSlot = targetSlots[0]
        for slot in targetSlots {
            if slot == missedSlot {
                completed.submit(slotIndex: (slot + 1) % 4, elapsedMs: 360)
            } else {
                completed.submit(slotIndex: slot, elapsedMs: 260)
            }
        }
        XCTAssertTrue(completed.isCompleted)
        XCTAssertEqual(completed.weakestDirection?.slotIndex, missedSlot)
        XCTAssertEqual(completed.weakestDirection?.appName, "com.example.app\(missedSlot)")

        let updated = completed.updatingDisplayNames([
            "com.example.app\(missedSlot)": "  Localized Weakest  ",
        ])

        XCTAssertEqual(updated.mode, completed.mode)
        XCTAssertEqual(updated.seed, completed.seed)
        XCTAssertEqual(updated.state, completed.state)
        XCTAssertEqual(updated.attempts, completed.attempts)
        XCTAssertEqual(updated.currentStreak, completed.currentStreak)
        XCTAssertEqual(updated.longestStreak, completed.longestStreak)
        XCTAssertEqual(updated.targets.map(\.slotIndex), completed.targets.map(\.slotIndex))
        XCTAssertEqual(updated.slots[missedSlot].appName, "Localized Weakest")
        XCTAssertEqual(updated.weakestDirection?.slotIndex, missedSlot)
        XCTAssertEqual(updated.weakestDirection?.appName, "Localized Weakest")
    }

    func test_updatingDisplayNames_updatesUnavailableSessionAndHandlesEmptyWhitespaceAndNoOps() {
        let singleAppSlots = [
            PracticeTarget(slotIndex: 0, appName: "com.example.solo", bundleID: "com.example.solo", color: nil),
            PracticeTarget(slotIndex: 1, appName: "Slot 2", bundleID: nil, color: nil),
        ]
        let unavailable = PracticeSession(mode: .speedDrill, slots: singleAppSlots, seed: 5)
        XCTAssertEqual(unavailable.state, .unavailable(.insufficientApps(required: 2, available: 1)))

        let updatedUnavailable = unavailable.updatingDisplayNames([
            "com.example.solo": "Finder",
        ])
        XCTAssertEqual(updatedUnavailable.state, unavailable.state)
        XCTAssertEqual(updatedUnavailable.seed, unavailable.seed)
        XCTAssertTrue(updatedUnavailable.targets.isEmpty)
        XCTAssertTrue(updatedUnavailable.attempts.isEmpty)
        XCTAssertEqual(updatedUnavailable.currentStreak, 0)
        XCTAssertEqual(updatedUnavailable.longestStreak, 0)
        XCTAssertEqual(updatedUnavailable.slots[0].appName, "Finder")
        XCTAssertEqual(updatedUnavailable.slots[1].appName, "Slot 2")

        // Empty dict, whitespace-only keys/values, unmatched keys, and identical names are exact no-ops.
        XCTAssertEqual(updatedUnavailable.updatingDisplayNames([:]), updatedUnavailable)
        XCTAssertEqual(
            updatedUnavailable.updatingDisplayNames([
                "   ": "Ignored",
                "com.example.solo": "   \n\t ",
                "com.example.other": "Other App",
            ]),
            updatedUnavailable
        )
        XCTAssertEqual(
            updatedUnavailable.updatingDisplayNames([
                "com.example.solo": "  Finder  ",
            ]),
            updatedUnavailable
        )
    }

    func test_updatingDisplayNames_ignoresRawBundleIDPlaceholdersPreservingLocalizedNames() {
        let initialSlots: [PracticeTarget] = [
            PracticeTarget(
                slotIndex: 0,
                appName: "Safari",
                bundleID: "com.apple.Safari",
                color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: 220)
            ),
            PracticeTarget(
                slotIndex: 1,
                appName: "com.apple.Notes",
                bundleID: "com.apple.Notes",
                color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: 140)
            ),
            PracticeTarget(
                slotIndex: 2,
                appName: "Mail",
                bundleID: "com.apple.Mail",
                color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: 30)
            ),
            PracticeTarget(
                slotIndex: 3,
                appName: "Calendar",
                bundleID: "com.apple.iCal",
                color: IdentityColor(lightness: 0.7, chroma: 0.16, hue: 300)
            ),
        ]

        // .inProgress: raw & padded bundleID placeholders are exact no-ops
        var inProgress = PracticeSession(mode: .speedDrill, slots: initialSlots, seed: 42)
        play(&inProgress, pattern: [true, false], times: [300, 410])
        XCTAssertEqual(inProgress.state, .inProgress(round: 2))

        let noOpInProgress = inProgress.updatingDisplayNames([
            "com.apple.Safari": "com.apple.Safari",
            " com.apple.Mail ": "  com.apple.Mail \n",
            "com.apple.Notes": " com.apple.Notes ",
            "com.apple.iCal": "\tcom.apple.iCal\t",
        ])
        XCTAssertEqual(noOpInProgress, inProgress)
        XCTAssertEqual(noOpInProgress.slots[0].appName, "Safari")
        XCTAssertEqual(noOpInProgress.slots[2].appName, "Mail")

        // Mixed payload updates valid localized name while ignoring placeholders
        let mixedInProgress = inProgress.updatingDisplayNames([
            "com.apple.Safari": " com.apple.Safari ",
            " com.apple.Notes ": "  Notes  ",
            "com.apple.Mail": "com.apple.Mail",
        ])
        XCTAssertEqual(mixedInProgress.state, inProgress.state)
        XCTAssertEqual(mixedInProgress.slots.map(\.appName), ["Safari", "Notes", "Mail", "Calendar"])
        if let current = mixedInProgress.currentTarget {
            XCTAssertEqual(current.appName, mixedInProgress.slots[current.slotIndex].appName)
        } else {
            XCTFail("Expected non-nil currentTarget in .inProgress session")
        }

        // .completed (including weakestDirection): placeholder cannot overwrite localized weakestDirection
        var completed = PracticeSession(mode: .speedDrill, slots: initialSlots, seed: 19)
        let targetSlots = completed.targets.map(\.slotIndex)
        let missedSlot = targetSlots[0]
        let missedBundleID = initialSlots[missedSlot].bundleID!
        for slot in targetSlots {
            if slot == missedSlot {
                completed.submit(slotIndex: (slot + 1) % 4, elapsedMs: 380)
            } else {
                completed.submit(slotIndex: slot, elapsedMs: 250)
            }
        }
        XCTAssertTrue(completed.isCompleted)
        XCTAssertEqual(completed.weakestDirection?.slotIndex, missedSlot)

        // Ensure weakestDirection starts with a localized name (if slot 1 was picked, localize it first)
        let localizedCompleted = completed.updatingDisplayNames([
            "com.apple.Notes": "Notes",
        ])
        let localizedWeakestName = localizedCompleted.weakestDirection?.appName
        XCTAssertNotNil(localizedWeakestName)
        XCTAssertNotEqual(localizedWeakestName, missedBundleID)

        // Raw & padded placeholders must be an exact no-op and preserve weakestDirection.appName
        let afterPlaceholder = localizedCompleted.updatingDisplayNames([
            missedBundleID: " \(missedBundleID) \n",
            " \(missedBundleID) ": missedBundleID,
        ])
        XCTAssertEqual(afterPlaceholder, localizedCompleted)
        XCTAssertEqual(afterPlaceholder.weakestDirection?.slotIndex, missedSlot)
        XCTAssertEqual(afterPlaceholder.weakestDirection?.appName, localizedWeakestName)

        // Valid localized name still updates weakestDirection cleanly
        let renamedCompleted = afterPlaceholder.updatingDisplayNames([
            " \(missedBundleID) ": "  Localized Weakest  ",
        ])
        XCTAssertEqual(renamedCompleted.weakestDirection?.slotIndex, missedSlot)
        XCTAssertEqual(renamedCompleted.weakestDirection?.appName, "Localized Weakest")
    }

    func test_allowsNonCommandKeyEvent_exhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for hasOption in bools {
            for hasControl in bools {
                for hasShift in bools {
                    for isDigitSlotKey in bools {
                        for numberKeyCommit in bools {
                            for showsSummary in bools {
                                for isUnavailable in bools {
                                    checked += 1
                                    let expected: Bool
                                    if hasOption || hasControl {
                                        expected = false
                                    } else if !hasShift {
                                        expected = true
                                    } else {
                                        expected = isDigitSlotKey
                                            && numberKeyCommit
                                            && !showsSummary
                                            && !isUnavailable
                                    }
                                    XCTAssertEqual(
                                        PracticeSession.allowsNonCommandKeyEvent(
                                            hasOption: hasOption,
                                            hasControl: hasControl,
                                            hasShift: hasShift,
                                            isDigitSlotKey: isDigitSlotKey,
                                            numberKeyCommit: numberKeyCommit,
                                            showsSummary: showsSummary,
                                            isUnavailable: isUnavailable
                                        ),
                                        expected,
                                        "opt=\(hasOption) ctrl=\(hasControl) shift=\(hasShift) digit=\(isDigitSlotKey) commit=\(numberKeyCommit) summary=\(showsSummary) unavailable=\(isUnavailable)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 128)

        // Spot-check key user scenarios explicitly.
        // 1. Pure ⇧ + top-row digit slot during active round with numberKeyCommit enabled -> allowed.
        XCTAssertTrue(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: true,
            showsSummary: false,
            isUnavailable: false
        ))
        // 2. Pure ⇧ + non-digit key (Space / Return / Esc / Arrows) -> blocked.
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: false,
            numberKeyCommit: true,
            showsSummary: false,
            isUnavailable: false
        ))
        // 3. Pure ⇧ + digit slot blocked when numberKeyCommit is off, summary is shown, or unavailable.
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: false,
            showsSummary: false,
            isUnavailable: false
        ))
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: true,
            showsSummary: true,
            isUnavailable: false
        ))
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: true,
            showsSummary: false,
            isUnavailable: true
        ))
        // 4. ⌥⇧ and ⌃⇧ digit chords always pass through.
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: true,
            hasControl: false,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: true,
            showsSummary: false,
            isUnavailable: false
        ))
        XCTAssertFalse(PracticeSession.allowsNonCommandKeyEvent(
            hasOption: false,
            hasControl: true,
            hasShift: true,
            isDigitSlotKey: true,
            numberKeyCommit: true,
            showsSummary: false,
            isUnavailable: false
        ))
    }
}
