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

    func test_scrollAnchor_negative_isAccepted_butWrapsCorrectly() {
        // Defensive: negative anchor isn't a normal value but math
        // shouldn't trap. Fallback via the `< slotCount` predicate; -1
        // satisfies it. Wrap-around modulo handles the rest.
        let next = SlotCycle.nextIndex(
            delta: 1, slotCount: 8,
            currentHover: nil, scrollAnchor: -1
        )
        // (-1 + 1) % 8 = 0 → 0
        XCTAssertEqual(next, 0)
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
}
