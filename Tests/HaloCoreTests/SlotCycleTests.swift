import XCTest
@testable import HaloCore

/// Regression coverage for the "next slot lights up on summon" flash.
/// Before the fix, AppDelegate seeded `state.phase = .hovering(frontmostIdx)`
/// directly; the 1/60s cursor poll then cleared it back to `.idle`, and
/// the 0.14s sector animation in RadialView made the brief transition
/// visible as a flash on the frontmost slot — even when the user was
/// clicking somewhere else entirely. The fix routes the frontmost slot
/// through `scrollAnchor`, which only affects scroll routing — never the
/// rendered phase. These tests pin that routing in place.
final class SlotCycleTests: XCTestCase {
    func test_cursorHover_winsOverScrollAnchor() {
        // User has cursor on slot 2, scroll anchor (frontmost) is slot 5.
        // Scroll down → advance from hover (2), not anchor (5).
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: 2, scrollAnchor: 5
        )
        XCTAssertEqual(next, 3)
    }

    func test_scrollAnchor_seedsFirstScroll_whenNoHover() {
        // No cursor hover. Anchor = 5 (frontmost). Scroll down by 1.
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: nil, scrollAnchor: 5
        )
        XCTAssertEqual(next, 6)
    }

    func test_scrollAnchor_ignored_whenOutOfRange() {
        // Anchor 12 but slotCount shrunk to 8. Fall back to slot 0.
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: nil, scrollAnchor: 12
        )
        XCTAssertEqual(next, 1)
    }

    func test_scrollAnchor_ignored_atBoundary() {
        // Boundary: anchor == slotCount should be rejected (slots are
        // 0..<slotCount). Pre-fix the `< slotCount` check would have
        // been satisfied by `<=` and called 8 a valid index in an 8-slot
        // wheel, advancing into slot 9 (which doesn't exist).
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: nil, scrollAnchor: 8
        )
        XCTAssertEqual(next, 1, "anchor == slotCount must fall back to slot 0, advance to 1")
    }

    func test_scrollAnchor_negative_isRejectedAndFallsBackToSlotZero() {
        // Negative scrollAnchor values are outside 0..<slotCount and must
        // be rejected cleanly (falling back to slot 0), not accepted as an anchor.
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: 1, slotCount: 8, currentHover: nil, scrollAnchor: -1),
            1
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: -1, slotCount: 8, currentHover: nil, scrollAnchor: -1),
            7
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: 1, slotCount: 8, currentHover: nil, scrollAnchor: Int.min),
            1
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: -1, slotCount: 8, currentHover: nil, scrollAnchor: Int.min),
            7
        )
        XCTAssertFalse(
            SlotCycle.consumedScrollAnchor(currentHover: nil, scrollAnchor: -1, slotCount: 8)
        )
        XCTAssertFalse(
            SlotCycle.consumedScrollAnchor(currentHover: nil, scrollAnchor: Int.min, slotCount: 8)
        )
        XCTAssertFalse(
            SlotCycle.consumedScrollAnchor(currentHover: nil, scrollAnchor: 0, slotCount: 0)
        )
    }

    func test_noHoverNoAnchor_anchorsToSlotZero() {
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: nil, scrollAnchor: nil
        )
        XCTAssertEqual(next, 1)
    }

    func test_negativeDelta_wrapsCounterClockwise() {
        let next = SlotCycle.nextIndex(
            delta: -1, slotCount: 8,
            currentHover: 0, scrollAnchor: nil
        )
        XCTAssertEqual(next, 7)
    }

    func test_consumesAnchor_onlyWhenAnchorIsUsed() {
        XCTAssertTrue(SlotCycle.consumedScrollAnchor(
            currentHover: nil, scrollAnchor: 5, slotCount: 8))
        XCTAssertFalse(SlotCycle.consumedScrollAnchor(
            currentHover: 2, scrollAnchor: 5, slotCount: 8))
        XCTAssertFalse(SlotCycle.consumedScrollAnchor(
            currentHover: nil, scrollAnchor: nil, slotCount: 8))
        XCTAssertFalse(SlotCycle.consumedScrollAnchor(
            currentHover: nil, scrollAnchor: 12, slotCount: 8))
    }

    // MARK: - adjacentSlot

    func test_adjacentSlot_wrapsAtZeroAndLastIndex() {
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 0, delta: -1, slotCount: 8), 7)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 7, delta: 1, slotCount: 8), 0)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 0, delta: -1, slotCount: 4), 3)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 3, delta: 1, slotCount: 4), 0)
    }

    func test_adjacentSlot_stepsWithinBounds() {
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 3, delta: -1, slotCount: 8), 2)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 3, delta: 1, slotCount: 8), 4)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 0, delta: 1, slotCount: 2), 1)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 1, delta: -1, slotCount: 2), 0)
    }

    func test_adjacentSlot_returnsNilForInvalidInputsAndFullTurns() {
        // slotCount <= 1
        XCTAssertNil(SlotCycle.adjacentSlot(from: 0, delta: 1, slotCount: 1))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 0, delta: 1, slotCount: 0))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 0, delta: 1, slotCount: -4))

        // out-of-range index
        XCTAssertNil(SlotCycle.adjacentSlot(from: -1, delta: 1, slotCount: 8))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 8, delta: 1, slotCount: 8))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 12, delta: -1, slotCount: 8))

        // zero delta and full-turn multiples
        XCTAssertNil(SlotCycle.adjacentSlot(from: 2, delta: 0, slotCount: 8))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 2, delta: 8, slotCount: 8))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 2, delta: -8, slotCount: 8))
        XCTAssertNil(SlotCycle.adjacentSlot(from: 2, delta: 16, slotCount: 8))
    }

    func test_adjacentSlot_handlesLargePositiveAndNegativeDeltas() {
        // -9 on 8 slots is equivalent to -1 mod 8
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 0, delta: -9, slotCount: 8), 7)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 3, delta: -9, slotCount: 8), 2)

        // +11 on 8 slots is equivalent to +3 mod 8
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 6, delta: 11, slotCount: 8), 1)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 0, delta: 25, slotCount: 8), 1)
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 1, delta: -19, slotCount: 8), 6)
    }

    func test_nextIndex_andAdjacentSlot_extremeIntBoundsNeverOverflow() {
        // Standard slotCount with Int.max / Int.min deltas and anchors.
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.max, slotCount: 8, currentHover: 2, scrollAnchor: nil),
            1
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.min, slotCount: 8, currentHover: 3, scrollAnchor: nil),
            3
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.min, slotCount: 6, currentHover: 1, scrollAnchor: nil),
            5
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.min, slotCount: 1, currentHover: Int.min, scrollAnchor: nil),
            0
        )

        // Large slotCount (n > Int.max / 2, including Int.max) with extreme anchors & deltas.
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.max, slotCount: Int.max, currentHover: Int.max - 1, scrollAnchor: nil),
            Int.max - 1
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.max - 1, slotCount: Int.max, currentHover: Int.max - 1, scrollAnchor: nil),
            Int.max - 2
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.min, slotCount: Int.max, currentHover: 0, scrollAnchor: nil),
            Int.max - 1
        )
        XCTAssertEqual(
            SlotCycle.nextIndex(delta: Int.min, slotCount: Int.max, currentHover: Int.min, scrollAnchor: nil),
            Int.max - 2
        )

        // adjacentSlot with extreme deltas and slotCount == Int.max.
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 2, delta: Int.max, slotCount: 8), 1)
        XCTAssertNil(SlotCycle.adjacentSlot(from: 2, delta: Int.min, slotCount: 8))
        XCTAssertEqual(SlotCycle.adjacentSlot(from: 2, delta: Int.min, slotCount: 6), 0)
        XCTAssertEqual(
            SlotCycle.adjacentSlot(from: Int.max - 1, delta: Int.max - 1, slotCount: Int.max),
            Int.max - 2
        )
        XCTAssertEqual(
            SlotCycle.adjacentSlot(from: 0, delta: Int.min, slotCount: Int.max),
            Int.max - 1
        )
        XCTAssertNil(SlotCycle.adjacentSlot(from: 5, delta: Int.max, slotCount: Int.max))
    }

    // MARK: - SlotScrollAccumulator

    func test_scrollAccumulator_fractionalAccumulationAndRemainderPreservation() {
        var acc = SlotScrollAccumulator()
        XCTAssertEqual(acc.threshold, 32.0)
        XCTAssertEqual(acc.discreteScale, 8.0)
        XCTAssertEqual(acc.maxStepsPerEvent, 24)
        XCTAssertEqual(acc.remainder, 0)

        // Sub-threshold precise ticks accumulate without emitting a step.
        XCTAssertEqual(acc.consume(delta: 12, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 12, accuracy: 1e-9)

        XCTAssertEqual(acc.consume(delta: 15, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 27, accuracy: 1e-9)

        // Crossing 32 emits 1 step and retains the fractional remainder (37 - 32 = 5).
        XCTAssertEqual(acc.consume(delta: 10, hasPreciseDeltas: true, isPhaseEnd: false), 1)
        XCTAssertEqual(acc.remainder, 5, accuracy: 1e-9)

        // Remainder carries into subsequent multi-step ticks (5 + 63 = 68 → 2 steps, rem 4).
        XCTAssertEqual(acc.consume(delta: 63, hasPreciseDeltas: true, isPhaseEnd: false), 2)
        XCTAssertEqual(acc.remainder, 4, accuracy: 1e-9)
    }

    func test_scrollAccumulator_discreteWheelScalingByEight() {
        var acc = SlotScrollAccumulator()

        // Discrete wheel ticks multiply by discreteScale = 8 (2 * 8 = 16, below 32).
        XCTAssertEqual(acc.consume(delta: 2, hasPreciseDeltas: false, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 16, accuracy: 1e-9)

        // Another discrete tick of 2 reaches 32 → emits +1, remainder 0.
        XCTAssertEqual(acc.consume(delta: 2, hasPreciseDeltas: false, isPhaseEnd: false), 1)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Negative discrete tick of -5 → -40 → emits -1, remainder -8.
        XCTAssertEqual(acc.consume(delta: -5, hasPreciseDeltas: false, isPhaseEnd: false), -1)
        XCTAssertEqual(acc.remainder, -8, accuracy: 1e-9)
    }

    func test_scrollAccumulator_clampsLargeFlickToMaxStepsPerEvent() {
        var acc = SlotScrollAccumulator()

        // 10_000 / 32 = 312.5 → clamped to +24 and remainder cleared.
        XCTAssertEqual(acc.consume(delta: 10_000, hasPreciseDeltas: true, isPhaseEnd: false), 24)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Negative extreme flick → clamped to -24 and remainder cleared.
        XCTAssertEqual(acc.consume(delta: -10_000, hasPreciseDeltas: true, isPhaseEnd: false), -24)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Exact boundary (24 * 32 + 7 = 775) is NOT clamped, keeps remainder 7.
        XCTAssertEqual(acc.consume(delta: 775, hasPreciseDeltas: true, isPhaseEnd: false), 24)
        XCTAssertEqual(acc.remainder, 7, accuracy: 1e-9)
    }

    func test_scrollAccumulator_phaseEndConsumesFinalDeltaThenResets() {
        var acc = SlotScrollAccumulator()

        XCTAssertEqual(acc.consume(delta: 20, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 20, accuracy: 1e-9)

        // Final delta on phase-end pushes total to 40 → emits +1 FIRST, then resets remainder to 0.
        XCTAssertEqual(acc.consume(delta: 20, hasPreciseDeltas: true, isPhaseEnd: true), 1)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Zero-delta phase-end also clears carried remainder.
        XCTAssertEqual(acc.consume(delta: -18, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, -18, accuracy: 1e-9)
        XCTAssertEqual(acc.consume(delta: 0, hasPreciseDeltas: true, isPhaseEnd: true), 0)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)
    }

    func test_scrollAccumulator_nonFiniteDeltasAreIgnoredSafely() {
        var acc = SlotScrollAccumulator()
        _ = acc.consume(delta: 14, hasPreciseDeltas: true, isPhaseEnd: false)
        XCTAssertEqual(acc.remainder, 14, accuracy: 1e-9)

        // Non-finite values without phase end do not corrupt remainder or emit steps.
        XCTAssertEqual(acc.consume(delta: .nan, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 14, accuracy: 1e-9)
        XCTAssertEqual(acc.consume(delta: .infinity, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 14, accuracy: 1e-9)
        XCTAssertEqual(acc.consume(delta: -.infinity, hasPreciseDeltas: false, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, 14, accuracy: 1e-9)

        // Non-finite value WITH phase end resets remainder to 0.
        XCTAssertEqual(acc.consume(delta: .nan, hasPreciseDeltas: true, isPhaseEnd: true), 0)
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Overflowing discrete multiplication is also ignored safely.
        _ = acc.consume(delta: 10, hasPreciseDeltas: true, isPhaseEnd: false)
        XCTAssertEqual(
            acc.consume(delta: Double.greatestFiniteMagnitude, hasPreciseDeltas: false, isPhaseEnd: false),
            0
        )
        XCTAssertEqual(acc.remainder, 10, accuracy: 1e-9)
    }

    func test_scrollAccumulator_signFlipAndReset() {
        var acc = SlotScrollAccumulator()

        // Accumulate +20, then reverse with -25 → net -5 (no step yet).
        XCTAssertEqual(acc.consume(delta: 20, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.consume(delta: -25, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(acc.remainder, -5, accuracy: 1e-9)

        // Continuing negative by -30 → -35 → emits -1, remainder -3.
        XCTAssertEqual(acc.consume(delta: -30, hasPreciseDeltas: true, isPhaseEnd: false), -1)
        XCTAssertEqual(acc.remainder, -3, accuracy: 1e-9)

        // Explicit reset clears carried remainder.
        acc.reset()
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)
    }

    func test_scrollAccumulator_intMaxStepsPerEventNeverTrapsOnHugeDeltas() {
        var acc = SlotScrollAccumulator(threshold: 1.0, discreteScale: 8.0, maxStepsPerEvent: Int.max)

        // Double(Int.max) rounds up to 2^63, which is outside Int range; must clamp safely.
        XCTAssertEqual(
            acc.consume(delta: Double(Int.max), hasPreciseDeltas: true, isPhaseEnd: false),
            Int.max
        )
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // -Double(Int.max) == -2^63 == Double(Int.min); must not trap on abs(Int.min).
        XCTAssertEqual(
            acc.consume(delta: -Double(Int.max), hasPreciseDeltas: true, isPhaseEnd: false),
            -Int.max
        )
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        // Huge finite precise deltas clamp cleanly without trapping.
        XCTAssertEqual(
            acc.consume(delta: 1e308, hasPreciseDeltas: true, isPhaseEnd: false),
            Int.max
        )
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)

        XCTAssertEqual(
            acc.consume(delta: -Double.greatestFiniteMagnitude, hasPreciseDeltas: true, isPhaseEnd: false),
            -Int.max
        )
        XCTAssertEqual(acc.remainder, 0, accuracy: 1e-9)
    }

    func test_scrollAccumulator_invalidConfigGuardsReturnZero() {
        var badThresholdZero = SlotScrollAccumulator(threshold: 0)
        XCTAssertEqual(badThresholdZero.consume(delta: 64, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(badThresholdZero.remainder, 0, accuracy: 1e-9)

        var badThresholdNeg = SlotScrollAccumulator(threshold: -32)
        XCTAssertEqual(badThresholdNeg.consume(delta: 64, hasPreciseDeltas: true, isPhaseEnd: true), 0)
        XCTAssertEqual(badThresholdNeg.remainder, 0, accuracy: 1e-9)

        var badScaleZero = SlotScrollAccumulator(discreteScale: 0)
        XCTAssertEqual(badScaleZero.consume(delta: 10, hasPreciseDeltas: false, isPhaseEnd: false), 0)
        XCTAssertEqual(badScaleZero.remainder, 0, accuracy: 1e-9)

        var badScaleNeg = SlotScrollAccumulator(discreteScale: -8)
        XCTAssertEqual(badScaleNeg.consume(delta: 10, hasPreciseDeltas: false, isPhaseEnd: false), 0)
        XCTAssertEqual(badScaleNeg.remainder, 0, accuracy: 1e-9)

        var badMaxZero = SlotScrollAccumulator(maxStepsPerEvent: 0)
        XCTAssertEqual(badMaxZero.consume(delta: 64, hasPreciseDeltas: true, isPhaseEnd: false), 0)
        XCTAssertEqual(badMaxZero.remainder, 0, accuracy: 1e-9)

        var badMaxNeg = SlotScrollAccumulator(maxStepsPerEvent: -4)
        XCTAssertEqual(badMaxNeg.consume(delta: 64, hasPreciseDeltas: true, isPhaseEnd: true), 0)
        XCTAssertEqual(badMaxNeg.remainder, 0, accuracy: 1e-9)
    }
}
