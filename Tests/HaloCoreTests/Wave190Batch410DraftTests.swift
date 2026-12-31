import XCTest
import HaloCore

final class Wave190Batch410DraftTests: XCTestCase {
    func test_replaceCurrentWithoutHistory_afterDiscreteEdit_deduplicatesMatchingTopSnapshot() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.shape = .leaf

        var draft = StudioDraft(theme: t0)
        // Discrete edit leaves continuousKey == nil and records t0 on top of history.
        draft.edit(t1)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        let didCollapse = draft.replaceCurrentWithoutHistory(t0)
        XCTAssertTrue(didCollapse, "replaceCurrentWithoutHistory(t0) must discard matching top snapshot even when continuousKey == nil")
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func test_replaceCurrentWithoutHistory_multiStep_collapsesOnlyRedundantTopAndSingleUndoReachesOrigin() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.shape = .leaf
        var t2 = t1
        t2.backdrop = .pond

        var draft = StudioDraft(theme: t0)
        draft.edit(t1)
        draft.edit(t2)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // Replacing t2 in-place with t1 collapses only the redundant t1 top entry.
        XCTAssertTrue(draft.replaceCurrentWithoutHistory(t1))
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // A single undo must jump directly to t0 with no phantom stop at t1.
        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Redo returns cleanly to t1 (never t2).
        draft.redo()
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func test_replaceCurrentWithoutHistory_postGestureBounce_dropsPhantomTop() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.clock.x = 0.5
        t1.clock.y = 0.5

        var draft = StudioDraft(theme: t0)
        draft.edit(t1, coalescing: "widget-clock")
        XCTAssertFalse(draft.endGesture(), "endGesture keeps t0 while current theme is t1")
        XCTAssertTrue(draft.canUndo)

        // Late/post-gesture settlement bounces back to t0 after continuousKey is already nil.
        XCTAssertTrue(draft.replaceCurrentWithoutHistory(t0))
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func test_replaceCurrentWithoutHistory_withDistinctSettledOrRepeatedReplacement_returnsFalseAndPreservesHistory() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.color = "#4477BB"
        var t1 = t0
        t1.clock.x = 0.5
        var tSettled = t0
        tSettled.clock.x = 0.95

        // Case 1: Replacing with tSettled != past.last returns false and keeps history intact.
        var settledDraft = StudioDraft(theme: tPrev)
        settledDraft.edit(t0)
        settledDraft.edit(t1)
        XCTAssertFalse(settledDraft.replaceCurrentWithoutHistory(tSettled))
        XCTAssertEqual(settledDraft.theme, tSettled)
        XCTAssertTrue(settledDraft.canUndo)
        XCTAssertFalse(settledDraft.canRedo)

        settledDraft.undo()
        XCTAssertEqual(settledDraft.theme, t0)
        settledDraft.undo()
        XCTAssertEqual(settledDraft.theme, tPrev)
        XCTAssertFalse(settledDraft.canUndo)

        // Case 2: Repeated replacement back to t0 when remaining top is tPrev != t0 returns false and preserves tPrev.
        var bounceDraft = StudioDraft(theme: tPrev)
        bounceDraft.edit(t0)
        bounceDraft.edit(t1)
        XCTAssertTrue(bounceDraft.replaceCurrentWithoutHistory(t0))
        XCTAssertFalse(bounceDraft.replaceCurrentWithoutHistory(t0))
        XCTAssertEqual(bounceDraft.theme, t0)
        XCTAssertTrue(bounceDraft.canUndo)
        XCTAssertFalse(bounceDraft.canRedo)

        bounceDraft.undo()
        XCTAssertEqual(bounceDraft.theme, tPrev)
        XCTAssertFalse(bounceDraft.canUndo)
    }
}
