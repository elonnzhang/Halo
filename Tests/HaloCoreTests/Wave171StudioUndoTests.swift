import XCTest
import HaloCore

final class Wave171StudioUndoTests: XCTestCase {
    // MARK: - StudioHistory.discardTopIfEqual(to:)

    func testDiscardTopIfEqualOnEmptyStackReturnsFalse() {
        var history = StudioHistory<String>()
        XCTAssertFalse(history.discardTopIfEqual(to: "A"))
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.undoCount, 0)
    }

    func testDiscardTopIfEqualPopsOnlyMatchingTop() {
        var history = StudioHistory<String>()
        history.record("A")
        XCTAssertFalse(history.discardTopIfEqual(to: "B"))
        XCTAssertEqual(history.undoCount, 1)

        XCTAssertTrue(history.discardTopIfEqual(to: "A"))
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.undoCount, 0)

        // Multi-entry stack: only the top entry matching current is removed.
        history.record("T_prev")
        history.record("T0")
        XCTAssertFalse(history.discardTopIfEqual(to: "T_prev"))
        XCTAssertEqual(history.undoCount, 2)

        XCTAssertTrue(history.discardTopIfEqual(to: "T0"))
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undo(current: "T0"), "T_prev")
        XCTAssertFalse(history.canUndo)
    }

    // MARK: - StudioDraft continuous gesture phantom-entry elimination

    func testContinuousGestureRoundTripDiscardsPhantomUndoEntry() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.75

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: "curve")
        draft.edit(t0, coalescing: "curve")
        draft.endGesture()

        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func testPriorHistoryFollowedByRoundTripGestureUndoesStraightToPriorState() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.shape = .leaf
        var t1 = t0
        t1.curve = 0.8

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)

        draft.edit(t1, coalescing: "curve")
        draft.edit(t0, coalescing: "curve")
        draft.endGesture()

        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        draft.undo()
        XCTAssertEqual(draft.theme, tPrev, "Single undo must jump straight to T_prev without a phantom stop at T0")
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.theme, t0)
    }

    func testUndoMidGestureWhenReturnedToOriginDiscardsPhantomWithoutEndGesture() {
        // Case 1: No prior history.
        let t0 = StudioTheme()
        var t1 = t0
        t1.dim = 0.6

        var emptyPriorDraft = StudioDraft(theme: t0)
        emptyPriorDraft.edit(t1, coalescing: "dim")
        emptyPriorDraft.edit(t0, coalescing: "dim")
        emptyPriorDraft.undo()

        XCTAssertEqual(emptyPriorDraft.theme, t0)
        XCTAssertFalse(emptyPriorDraft.canUndo)
        XCTAssertFalse(emptyPriorDraft.canRedo)

        // Case 2: With prior history T_prev -> T0.
        let tPrev = StudioTheme()
        var midOrigin = tPrev
        midOrigin.color = "#4A90E2"
        var midMoved = midOrigin
        midMoved.dim = 0.45

        var priorDraft = StudioDraft(theme: tPrev)
        priorDraft.edit(midOrigin)
        priorDraft.edit(midMoved, coalescing: "dim")
        priorDraft.edit(midOrigin, coalescing: "dim")
        priorDraft.undo()

        XCTAssertEqual(priorDraft.theme, tPrev)
        XCTAssertFalse(priorDraft.canUndo)
        XCTAssertTrue(priorDraft.canRedo)

        priorDraft.redo()
        XCTAssertEqual(priorDraft.theme, midOrigin)
    }

    func testUndoMidGestureWhenStillModifiedUndoesCleanlyWithRedo() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.65

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: "curve")
        draft.undo()

        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func testReplaceCurrentWithoutHistorySnappingBackToOriginClearsPhantomEntry() {
        // Case 1: No prior history — interrupted widget drag snaps back to origin T0.
        let t0 = StudioTheme()
        var tMid = t0
        tMid.clock.x = 0.5
        tMid.clock.y = 0.5

        var draft = StudioDraft(theme: t0)
        draft.edit(tMid, coalescing: "widget-clock")
        draft.replaceCurrentWithoutHistory(t0)

        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // Case 2: Prior history T_prev -> T0 — interrupted drag snaps back to T0; single undo goes to T_prev.
        let tPrev = StudioTheme()
        var tBeforeDrag = tPrev
        tBeforeDrag.shape = .leaf
        var tDuringDrag = tBeforeDrag
        tDuringDrag.clock.x = 0.5

        var priorDraft = StudioDraft(theme: tPrev)
        priorDraft.edit(tBeforeDrag)
        priorDraft.edit(tDuringDrag, coalescing: "widget-clock")
        priorDraft.replaceCurrentWithoutHistory(tBeforeDrag)

        XCTAssertEqual(priorDraft.theme, tBeforeDrag)
        XCTAssertTrue(priorDraft.canUndo)
        priorDraft.undo()
        XCTAssertEqual(priorDraft.theme, tPrev)
        XCTAssertFalse(priorDraft.canUndo)

        // Case 3: Interrupted drag settles to a distinct valid position T_settled != T0.
        var tSettled = t0
        tSettled.clock.x = 1.0
        tSettled.clock.y = 1.0

        var settledDraft = StudioDraft(theme: t0)
        settledDraft.edit(tMid, coalescing: "widget-clock")
        settledDraft.replaceCurrentWithoutHistory(tSettled)

        XCTAssertEqual(settledDraft.theme, tSettled)
        XCTAssertTrue(settledDraft.canUndo)
        settledDraft.undo()
        XCTAssertEqual(settledDraft.theme, t0)
        XCTAssertFalse(settledDraft.canUndo)
        XCTAssertTrue(settledDraft.canRedo)
    }

    func testNormalNonReturningContinuousDragPreservesSingleStepUndoRedo() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.3
        var t2 = t0
        t2.curve = 0.9

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: "curve")
        draft.edit(t2, coalescing: "curve")
        draft.endGesture()

        XCTAssertEqual(draft.theme, t2)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.theme, t2)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    // MARK: - Accurate canUndo during open continuous gestures

    func testOpenContinuousGestureRoundTripWithoutPriorHistoryTracksEffectiveCanUndo() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.72
        var t2 = t0
        t2.curve = 0.35

        var draft = StudioDraft(theme: t0)
        XCTAssertFalse(draft.canUndo)

        draft.edit(t1, coalescing: "curve")
        XCTAssertTrue(draft.canUndo)

        // Still inside open gesture (no endGesture()), returned to origin T0.
        draft.edit(t0, coalescing: "curve")
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo, "open round-trip with no prior history has no effective undo")

        // Continuing the same open gesture away from T0 restores canUndo and still undoes to T0.
        draft.edit(t2, coalescing: "curve")
        XCTAssertTrue(draft.canUndo)
        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
    }

    func testOpenContinuousGestureRoundTripWithPriorHistoryKeepsCanUndoTrueAndUndoesToPriorState() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.shape = .leaf
        var t1 = t0
        t1.curve = 0.85

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)

        draft.edit(t1, coalescing: "curve")
        XCTAssertTrue(draft.canUndo)

        // Still inside open gesture, returned to T0: T_prev underneath keeps canUndo true.
        draft.edit(t0, coalescing: "curve")
        XCTAssertTrue(draft.canUndo)

        draft.undo()
        XCTAssertEqual(draft.theme, tPrev, "single undo must jump straight to T_prev")
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
    }

    func testDiscreteRoundTripWithoutCoalescingPreservesCanUndo() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.shape = .petal

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: nil)
        draft.edit(t0, coalescing: nil)

        XCTAssertEqual(draft.theme, t0)
        XCTAssertTrue(draft.canUndo, "discrete round-trip edits remain undoable step by step")

        draft.undo()
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo)

        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
    }
}
