import XCTest
import HaloCore

final class Wave200StudioHistoryApplyTests: XCTestCase {
    // MARK: - StudioHistory.discardRedoTopIfEqual(to:)

    func testDiscardRedoTopIfEqualOnEmptyStackReturnsFalse() {
        var history = StudioHistory<String>()
        XCTAssertFalse(history.discardRedoTopIfEqual(to: "A"))
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.redoCount, 0)
    }

    func testDiscardRedoTopIfEqualPopsOnlyMatchingTopAndPreservesDeeperRedoStack() {
        var history = StudioHistory<String>()
        history.record("T0")
        history.record("T1")
        // Current is T2; undo twice so future = [T2, T1] (T1 on top), current = T0.
        XCTAssertEqual(history.undo(current: "T2"), "T1")
        XCTAssertEqual(history.undo(current: "T1"), "T0")
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.redoCount, 2)

        // Mismatch against top ("T1") — including matching a deeper entry ("T2") — must not pop.
        XCTAssertFalse(history.discardRedoTopIfEqual(to: "T0"))
        XCTAssertFalse(history.discardRedoTopIfEqual(to: "T2"))
        XCTAssertEqual(history.redoCount, 2)

        // Matching top ("T1") pops only "T1" while preserving deeper "T2".
        XCTAssertTrue(history.discardRedoTopIfEqual(to: "T1"))
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redoCount, 1)
        XCTAssertEqual(history.redo(current: "T1"), "T2")
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.redoCount, 0)
    }

    // MARK: - StudioDraft.replaceThemeAndMarkApplied(_:)

    func testReplaceThemeAndMarkAppliedWhenClearedPictureMatchesUndoTopPrunesNoOpUndo() {
        let stalePicID = UUID()

        // Case 1: With earlier history beneath past.last (tPrev -> t0 -> t1WithStalePic).
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.backdrop = .pond
        t0.picture = nil
        var t1WithStalePic = t0
        t1WithStalePic.picture = stalePicID

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)
        draft.edit(t1WithStalePic)
        XCTAssertTrue(draft.modified)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // Apply strips the dangling picture ID, producing t0 == past.last.
        draft.replaceThemeAndMarkApplied(t0)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertEqual(draft.applied, t0)
        XCTAssertFalse(draft.modified)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // Single undo must jump directly to tPrev with no no-op stop at t0.
        draft.undo()
        XCTAssertEqual(draft.theme, tPrev)
        XCTAssertTrue(draft.modified)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.modified)

        // Case 2: Sole undo entry matches normalized theme -> canUndo becomes false.
        var soleDraft = StudioDraft(theme: t0)
        soleDraft.edit(t1WithStalePic)
        XCTAssertTrue(soleDraft.canUndo)

        soleDraft.replaceThemeAndMarkApplied(t0)
        XCTAssertEqual(soleDraft.theme, t0)
        XCTAssertEqual(soleDraft.applied, t0)
        XCTAssertFalse(soleDraft.modified)
        XCTAssertFalse(soleDraft.canUndo)
        XCTAssertFalse(soleDraft.canRedo)
    }

    func testReplaceThemeAndMarkAppliedWhenNextMatchesRedoTopPrunesNoOpRedo() {
        let stalePicID = UUID()

        // Build history: t0 -> t1 -> t2, then undo twice so future = [t2, t1], theme = t0.
        // Wait: use t0WithStalePic -> t1 -> t2 so apply normalizing t0WithStalePic -> t1 matches future.last!
        var t0WithStalePic = StudioTheme()
        t0WithStalePic.backdrop = .pond
        t0WithStalePic.picture = stalePicID

        var t1 = t0WithStalePic
        t1.picture = nil

        var t2 = t1
        t2.shape = .leaf

        var draft = StudioDraft(theme: t0WithStalePic)
        draft.edit(t1)
        draft.edit(t2)
        draft.undo() // theme = t1, future = [t2]
        draft.undo() // theme = t0WithStalePic, future = [t2, t1]
        XCTAssertEqual(draft.theme, t0WithStalePic)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Apply clears stale picture -> next == t1 == future.last.
        draft.replaceThemeAndMarkApplied(t1)
        XCTAssertEqual(draft.theme, t1)
        XCTAssertEqual(draft.applied, t1)
        XCTAssertFalse(draft.modified)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Single redo must jump directly to t2 with no no-op stop at t1.
        draft.redo()
        XCTAssertEqual(draft.theme, t2)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // Case 2: Sole redo entry matches next -> canRedo becomes false.
        var soleRedoDraft = StudioDraft(theme: t0WithStalePic)
        soleRedoDraft.edit(t1)
        soleRedoDraft.undo() // theme = t0WithStalePic, future = [t1]
        XCTAssertTrue(soleRedoDraft.canRedo)

        soleRedoDraft.replaceThemeAndMarkApplied(t1)
        XCTAssertEqual(soleRedoDraft.theme, t1)
        XCTAssertEqual(soleRedoDraft.applied, t1)
        XCTAssertFalse(soleRedoDraft.modified)
        XCTAssertFalse(soleRedoDraft.canRedo)
    }

    func testReplaceThemeAndMarkAppliedEndsActiveContinuousGestureAndPrunesMatchingTop() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.72

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: "curve")
        XCTAssertTrue(draft.canUndo)

        draft.replaceThemeAndMarkApplied(t0)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertEqual(draft.applied, t0)
        XCTAssertFalse(draft.modified)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    // MARK: - StudioDraft.replaceCurrentWithoutHistory(_:)

    func testReplaceCurrentWithoutHistoryWhenNextMatchesRedoTopPrunesRedoAndReturnsFalse() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.clock.x = 0.35
        var t2 = t1
        t2.clock.x = 0.85

        // Build past = [], theme = t0, future = [t2, t1].
        var draft = StudioDraft(theme: t0)
        draft.edit(t1)
        draft.edit(t2)
        draft.undo()
        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Settling in-place to t1 (== future.last, != past.last) prunes future.last
        // and MUST return false (return value reflects only collapsed undo).
        let discardedUndo = draft.replaceCurrentWithoutHistory(t1)
        XCTAssertFalse(discardedUndo)
        XCTAssertEqual(draft.theme, t1)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Single redo skips pruned t1 and goes straight to t2.
        draft.redo()
        XCTAssertEqual(draft.theme, t2)
        XCTAssertFalse(draft.canRedo)
    }

    func testReplaceCurrentWithoutHistoryWhenNextMatchesUndoTopPreservesDistinctRedo() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.shape = .leaf
        var t2 = t1
        t2.backdrop = .pond

        // Build past = [t0], theme = t1, future = [t2].
        var draft = StudioDraft(theme: t0)
        draft.edit(t1)
        draft.edit(t2)
        draft.undo()
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Replacing with t0 == past.last (while future.last == t2 != t0) returns true and preserves future.
        let discardedUndo = draft.replaceCurrentWithoutHistory(t0)
        XCTAssertTrue(discardedUndo)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.theme, t2)
        XCTAssertFalse(draft.canRedo)
    }

    func testReplaceCurrentWithoutHistoryWhenNextMatchesBothUndoAndRedoTopsPrunesBothAndReturnsTrue() {
        let tPrev = StudioTheme()
        var tX = tPrev
        tX.color = "#336699"
        var tMid = tX
        tMid.clock.x = 0.5
        var tNext = tX
        tNext.shape = .leaf

        // Build: tPrev -> tX -> tMid -> tX -> tNext, then undo twice:
        // past = [tPrev, tX], theme = tMid, future = [tNext, tX].
        var draft = StudioDraft(theme: tPrev)
        draft.edit(tX)
        draft.edit(tMid)
        draft.edit(tX)
        draft.edit(tNext)
        draft.undo() // theme = tX, future = [tNext]
        draft.undo() // theme = tMid, past = [tPrev, tX], future = [tNext, tX]
        XCTAssertEqual(draft.theme, tMid)
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Replacing tMid with tX matches BOTH past.last and future.last.
        let discardedUndo = draft.replaceCurrentWithoutHistory(tX)
        XCTAssertTrue(discardedUndo)
        XCTAssertEqual(draft.theme, tX)
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Verify undo branch jumps straight to tPrev (no no-op at tX).
        var undoBranch = draft
        undoBranch.undo()
        XCTAssertEqual(undoBranch.theme, tPrev)
        XCTAssertFalse(undoBranch.canUndo)

        // Verify redo branch jumps straight to tNext (no no-op at tX).
        var redoBranch = draft
        redoBranch.redo()
        XCTAssertEqual(redoBranch.theme, tNext)
        XCTAssertFalse(redoBranch.canRedo)
    }
}
