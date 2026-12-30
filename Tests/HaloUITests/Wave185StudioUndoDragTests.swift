import XCTest
import HaloCore
@testable import HaloUI

final class Wave185StudioUndoDragTests: XCTestCase {

    // MARK: - StudioDraft.endGesture() & replaceCurrentWithoutHistory(_:) return values

    func test_studioDraft_endGesture_returnsTrueOnlyWhenPhantomUndoEntryIsDiscarded() {
        let t0 = StudioTheme()
        var t1 = t0
        t1.curve = 0.72

        var draft = StudioDraft(theme: t0)
        // No active continuous gesture.
        XCTAssertFalse(draft.endGesture())

        // Non-returning gesture: keeps undo snapshot -> returns false.
        draft.edit(t1, coalescing: "curve")
        XCTAssertFalse(draft.endGesture())
        XCTAssertTrue(draft.canUndo)
        // Calling endGesture() again after gesture closed returns false.
        XCTAssertFalse(draft.endGesture())

        // Returning gesture (round-trip back to t1): discards phantom entry -> returns true.
        var t2 = t1
        t2.curve = 0.91
        draft.edit(t2, coalescing: "curve")
        draft.edit(t1, coalescing: "curve")
        XCTAssertTrue(draft.endGesture())
        XCTAssertEqual(draft.theme, t1)
        XCTAssertTrue(draft.canUndo, "prior t0 snapshot must remain intact")
        draft.undo()
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
    }

    func test_studioDraft_replaceCurrentWithoutHistory_reportsWhetherDragUndoCollapsed() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.shape = .leaf
        var tMid = t0
        tMid.clock.x = 0.5
        tMid.clock.y = 0.5
        var tSettled = t0
        tSettled.clock.x = 1.0
        tSettled.clock.y = 0.0

        // Case 1: Snapping back to pre-drag origin t0 collapses the drag's undo entry -> true.
        var snapBackDraft = StudioDraft(theme: tPrev)
        snapBackDraft.edit(t0)
        snapBackDraft.edit(tMid, coalescing: StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true))
        XCTAssertTrue(snapBackDraft.replaceCurrentWithoutHistory(t0))
        XCTAssertEqual(snapBackDraft.theme, t0)
        XCTAssertTrue(snapBackDraft.canUndo)
        XCTAssertFalse(snapBackDraft.canRedo)

        // Calling again with no active gesture returns false.
        XCTAssertFalse(snapBackDraft.replaceCurrentWithoutHistory(t0))

        // Case 2: Settling to a distinct valid placement tSettled != t0 preserves t0 on undo stack -> false.
        var settledDraft = StudioDraft(theme: tPrev)
        settledDraft.edit(t0)
        settledDraft.edit(tMid, coalescing: StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true))
        XCTAssertFalse(settledDraft.replaceCurrentWithoutHistory(tSettled))
        XCTAssertEqual(settledDraft.theme, tSettled)
        XCTAssertTrue(settledDraft.canUndo)
        XCTAssertFalse(settledDraft.canRedo)
    }

    // MARK: - StudioWidgetDragPolicy.shouldExecuteHistoryStep

    func test_widgetDragPolicy_shouldExecuteHistoryStep_truthTable() {
        XCTAssertFalse(
            StudioWidgetDragPolicy.shouldExecuteHistoryStep(
                redo: false,
                didSettleCollapseDragUndo: true
            ),
            "mid-drag Cmd+Z whose settlement already reverted the drag to origin must not double-undo"
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldExecuteHistoryStep(
                redo: false,
                didSettleCollapseDragUndo: false
            ),
            "undo must execute when settlement moved to a distinct legal position or no drag was active"
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldExecuteHistoryStep(
                redo: true,
                didSettleCollapseDragUndo: true
            ),
            "redo always executes even if drag settlement collapsed an active gesture"
        )
        XCTAssertTrue(
            StudioWidgetDragPolicy.shouldExecuteHistoryStep(
                redo: true,
                didSettleCollapseDragUndo: false
            )
        )
    }

    // MARK: - End-to-end mid-drag Cmd+Z flow (no double-undo)

    /// Pure mirror of `StudioModel.history(redo:)` combining
    /// `StudioWidgetDragPolicy.preActionDragResolution`,
    /// `StudioDraft.replaceCurrentWithoutHistory(_:)` / `endGesture()`, and
    /// `StudioWidgetDragPolicy.shouldExecuteHistoryStep(redo:didSettleCollapseDragUndo:)`.
    private func simulateHistoryStep(
        draft: inout StudioDraft,
        redo: Bool,
        activeWidgetKind: StudioWidgets.Kind? = nil,
        pendingSettled: StudioTheme.Widget? = nil,
        activeGestureKey: String? = nil
    ) -> Bool {
        guard redo ? draft.canRedo : draft.canUndo else { return false }
        let resolution = StudioWidgetDragPolicy.preActionDragResolution(
            hasActiveWidgetDrag: activeWidgetKind != nil,
            hasPendingSettledPlacement: activeWidgetKind != nil && pendingSettled != nil,
            activeGestureKey: activeGestureKey
        )
        let didCollapseDragUndo: Bool
        switch resolution {
        case .none:
            didCollapseDragUndo = false
        case .invalidateOnly:
            didCollapseDragUndo = draft.endGesture()
        case .settleInPlaceAndInvalidate:
            if let kind = activeWidgetKind, let settled = pendingSettled {
                var next = draft.theme
                if kind == .clock { next.clock = settled } else { next.agents = settled }
                didCollapseDragUndo = draft.replaceCurrentWithoutHistory(next)
            } else {
                didCollapseDragUndo = draft.endGesture()
            }
        }
        if StudioWidgetDragPolicy.shouldExecuteHistoryStep(
            redo: redo,
            didSettleCollapseDragUndo: didCollapseDragUndo
        ) {
            if redo { draft.redo() } else { draft.undo() }
        }
        return didCollapseDragUndo
    }

    func test_midDragUndo_whenSettledMatchesPreDragOrigin_doesNotDoubleUndoPriorHistory() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.backdrop = .pond
        t0.clock.x = 0.0
        t0.clock.y = 0.0

        var tMidOverWheel = t0
        tMidOverWheel.clock.x = 0.5
        tMidOverWheel.clock.y = 0.5

        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)
        draft.edit(tMidOverWheel, coalescing: clockKey)

        // First Cmd+Z mid-drag: widget snaps back to pre-drag t0 without popping tPrev.
        let collapsed = simulateHistoryStep(
            draft: &draft,
            redo: false,
            activeWidgetKind: .clock,
            pendingSettled: t0.clock,
            activeGestureKey: clockKey
        )
        XCTAssertTrue(collapsed)
        XCTAssertEqual(draft.theme, t0, "first Cmd+Z must revert only the mid-drag widget movement")
        XCTAssertTrue(draft.canUndo, "prior history entry tPrev must remain available")
        XCTAssertFalse(draft.canRedo)

        // Second Cmd+Z (no active drag): undoes t0 -> tPrev.
        let secondCollapsed = simulateHistoryStep(draft: &draft, redo: false)
        XCTAssertFalse(secondCollapsed)
        XCTAssertEqual(draft.theme, tPrev)
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        // Redo restores t0.
        _ = simulateHistoryStep(draft: &draft, redo: true)
        XCTAssertEqual(draft.theme, t0)
    }

    func test_midDragUndo_withoutPriorHistory_settlesCleanlyToOriginWithEmptyStacks() {
        let t0 = StudioTheme()
        var tMid = t0
        tMid.agents.x = 0.5
        tMid.agents.y = 0.5

        let agentsKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)

        var draft = StudioDraft(theme: t0)
        draft.edit(tMid, coalescing: agentsKey)

        let collapsed = simulateHistoryStep(
            draft: &draft,
            redo: false,
            activeWidgetKind: .agents,
            pendingSettled: t0.agents,
            activeGestureKey: agentsKey
        )
        XCTAssertTrue(collapsed)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.canRedo)
    }

    func test_midDragUndo_whenSettledDiffersFromOrigin_undoesToOriginAndRedoesToSettled() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.backdrop = .night
        t0.clock.x = 0.0
        t0.clock.y = 0.0

        var tMid = t0
        tMid.clock.x = 0.52
        tMid.clock.y = 0.48

        var tSettled = t0
        tSettled.clock.x = 1.0
        tSettled.clock.y = 0.0

        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)
        draft.edit(tMid, coalescing: clockKey)

        // Mid-drag Cmd+Z settles to distinct valid position tSettled, then undoes once to t0.
        let collapsed = simulateHistoryStep(
            draft: &draft,
            redo: false,
            activeWidgetKind: .clock,
            pendingSettled: tSettled.clock,
            activeGestureKey: clockKey
        )
        XCTAssertFalse(collapsed)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertTrue(draft.canUndo, "tPrev must still be undoable")
        XCTAssertTrue(draft.canRedo, "settled valid placement must be redoable")

        // Redo restores legal settled placement tSettled (never temporary wheel-overlapping tMid).
        _ = simulateHistoryStep(draft: &draft, redo: true)
        XCTAssertEqual(draft.theme, tSettled)
    }

    func test_midDragUndo_invalidateOnlyReturningToOrigin_doesNotDoubleUndoPriorHistory() {
        let tPrev = StudioTheme()
        var t0 = tPrev
        t0.color = "#5588CC"
        var tMid = t0
        tMid.clock.x = 0.5

        let clockKey = StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)

        var draft = StudioDraft(theme: tPrev)
        draft.edit(t0)
        draft.edit(tMid, coalescing: clockKey)
        // Pointer returned to origin during drag without ending the gesture.
        draft.edit(t0, coalescing: clockKey)

        let collapsed = simulateHistoryStep(
            draft: &draft,
            redo: false,
            activeWidgetKind: nil,
            pendingSettled: nil,
            activeGestureKey: clockKey
        )
        XCTAssertTrue(collapsed)
        XCTAssertEqual(draft.theme, t0)
        XCTAssertTrue(draft.canUndo)
    }
}
