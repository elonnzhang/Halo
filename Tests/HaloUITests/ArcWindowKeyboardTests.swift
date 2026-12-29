import XCTest
import HaloCore
@testable import HaloUI

/// Keyboard focus (`↑`/`↓` + `Return`) across the Action Arc's window
/// capsules, driven through `HaloState`.
@MainActor
final class ArcWindowKeyboardTests: XCTestCase {
    private let bundleID = "com.test.app"

    private func makeArc(slot: Int = 3) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: bundleID,
            appName: "Test",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )
    }

    private func windows(_ count: Int) -> [AppWindowSummary] {
        (0..<count).map {
            AppWindowSummary(id: $0 * 10 + 1, title: "Doc \($0)", isMinimized: $0 % 2 == 1)
        }
    }

    private func makeState(windowCount: Int, slot: Int = 3) -> HaloState {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: slot))
        state.updateActiveArcWindows(windows(windowCount), forBundleID: bundleID, slotIndex: slot)
        return state
    }

    // MARK: - Guards

    func test_step_returnsFalseWhenHidden() {
        let state = makeState(windowCount: 3)
        state.phase = .hidden
        XCTAssertFalse(state.stepArcWindowSelection(by: 1))
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_step_returnsFalseWithoutArc() {
        let state = HaloState()
        state.phase = .idle
        XCTAssertFalse(state.stepArcWindowSelection(by: 1))
        XCTAssertFalse(state.stepArcWindowSelection(by: -1))
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_step_returnsFalseWithFewerThanTwoWindows() {
        for count in 0...1 {
            let state = makeState(windowCount: count)
            state.arcHoverChip = 2
            XCTAssertFalse(state.stepArcWindowSelection(by: 1), "count=\(count)")
            XCTAssertFalse(state.stepArcWindowSelection(by: -1), "count=\(count)")
            XCTAssertNil(state.arcSelectedWindowIndex, "count=\(count)")
            XCTAssertEqual(state.arcHoverChip, 2, "a rejected step must not mutate chip hover")
        }
    }

    // MARK: - Stepping

    func test_firstDown_selectsTopCapsule() {
        let state = makeState(windowCount: 3)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    func test_firstUp_selectsBottomCapsule() {
        let state = makeState(windowCount: 3)
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
    }

    func test_step_wrapsForward() {
        let state = makeState(windowCount: 3)
        let visited = (0..<4).map { _ -> Int? in
            state.stepArcWindowSelection(by: 1)
            return state.arcSelectedWindowIndex
        }
        XCTAssertEqual(visited, [0, 1, 2, 0])
    }

    func test_step_wrapsBackward() {
        let state = makeState(windowCount: 3)
        let visited = (0..<4).map { _ -> Int? in
            state.stepArcWindowSelection(by: -1)
            return state.arcSelectedWindowIndex
        }
        XCTAssertEqual(visited, [2, 1, 0, 2])
    }

    func test_step_continuesFromHoveredWindowIndex_forwardBackwardAndWrap() {
        let state = makeState(windowCount: 3)

        // From hovered index 1: +1 -> 2, and clears pointer hover.
        state.arcHoverWindowIndex = 1
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertNil(state.arcHoverWindowIndex)

        // From hovered index 1: -1 -> 0, and clears pointer hover.
        state.arcHoverWindowIndex = 1
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertNil(state.arcHoverWindowIndex)

        // From hovered index 2: +1 wraps -> 0, and clears pointer hover.
        state.arcHoverWindowIndex = 2
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertNil(state.arcHoverWindowIndex)

        // From hovered index 0: -1 wraps -> 2, and clears pointer hover.
        state.arcHoverWindowIndex = 0
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
    }

    func test_step_capsAtMaxDisplayedWindows() {
        let maxDisplayed = WindowSwitcher.maxDisplayedWindows
        XCTAssertEqual(maxDisplayed, 5)
        let state = makeState(windowCount: maxDisplayed + 3)
        state.stepArcWindowSelection(by: -1)
        XCTAssertEqual(state.arcSelectedWindowIndex, maxDisplayed - 1)
        state.stepArcWindowSelection(by: 1)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        for _ in 0..<maxDisplayed { state.stepArcWindowSelection(by: 1) }
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    // MARK: - Mutual exclusion with chip hover

    func test_step_clearsChipHover() {
        let state = makeState(windowCount: 2)
        state.arcHoverChip = 1
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    func test_chipHover_clearsWindowSelection() {
        let state = makeState(windowCount: 2)
        state.stepArcWindowSelection(by: 1)
        state.arcHoverChip = 0
        XCTAssertEqual(state.arcHoverChip, 0)
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_clearingChipHover_keepsWindowSelection() {
        let state = makeState(windowCount: 2)
        state.stepArcWindowSelection(by: 1)
        state.arcHoverChip = nil
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    func test_directArcSelectedWindowIndex_clearsChipHoverAndWindowHover() {
        let state = makeState(windowCount: 3)

        state.arcHoverChip = 2
        XCTAssertEqual(state.arcHoverChip, 2)
        state.arcSelectedWindowIndex = 1
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)

        state.arcHoverWindowIndex = 0
        XCTAssertEqual(state.arcHoverWindowIndex, 0)
        XCTAssertNil(state.arcSelectedWindowIndex)
        state.arcSelectedWindowIndex = 1
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
    }

    // MARK: - Lifecycle resets

    func test_showArc_resetsSelection() {
        let state = makeState(windowCount: 3)
        state.stepArcWindowSelection(by: 1)
        state.showArc(makeArc(slot: 4))
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_hideArc_resetsSelection() {
        let state = makeState(windowCount: 3)
        state.stepArcWindowSelection(by: 1)
        state.hideArc()
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_updateWindows_removedSelectedWindowClearsSelection() {
        let state = makeState(windowCount: 4)
        state.stepArcWindowSelection(by: -1)
        XCTAssertEqual(state.selectedArcWindow?.id, windows(4)[3].id)
        state.updateActiveArcWindows(windows(3), forBundleID: bundleID, slotIndex: 3)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_updateWindows_reorderedWindowsFollowSelectedWindowID() {
        let state = makeState(windowCount: 3)
        let originalFirstID = windows(3)[0].id
        state.stepArcWindowSelection(by: 1)
        XCTAssertEqual(state.selectedArcWindow?.id, originalFirstID)
        let reordered = [windows(3)[2], windows(3)[0], windows(3)[1]]
        state.updateActiveArcWindows(reordered, forBundleID: bundleID, slotIndex: 3)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertEqual(state.selectedArcWindow?.id, originalFirstID)
    }

    func test_updateArcPointer_parkedCursorPreservesWindowFocus_movedCursorReleasesIt() {
        let state = makeState(windowCount: 3)
        state.stepArcWindowSelection(by: 1)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // Parked cursor hovering a chip must not steal focus from the window capsule.
        state.updateArcPointer(chip: 2, pointerMoved: false)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertNil(state.arcHoverChip)

        // Real pointer movement releases keyboard window focus even when not over a chip.
        state.updateArcPointer(chip: nil, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.arcHoverChip)

        // Moving onto a chip after keyboard focus hands highlight straight to that chip.
        state.stepArcWindowSelection(by: -1)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        state.updateArcPointer(chip: 1, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverChip, 1)
    }

    func test_advanceSelection_clearsArcWindowSelection() {
        let state = makeState(windowCount: 3, slot: 3)
        state.phase = .hovering(3)
        state.stepArcWindowSelection(by: 1)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertNotNil(state.activeArc)

        state.advanceSelection(by: 1)

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .hovering(4))
        XCTAssertTrue(state.inputOwnsSelection)
    }

    func test_advanceSelection_dismissesActiveArcAndClearsHoveredChip() {
        let state = makeState(windowCount: 1, slot: 3)
        state.phase = .hovering(3)
        state.arcHoverChip = 0

        state.advanceSelection(by: -1)

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertTrue(state.inputOwnsSelection)
    }

    func test_advanceSelection_dropsLateArcCallbacks() {
        let state = makeState(windowCount: 2, slot: 3)
        state.phase = .hovering(3)
        state.advanceSelection(by: 1)
        XCTAssertNil(state.activeArc)
        XCTAssertEqual(state.phase, .hovering(4))

        // Late fullscreen and window fetches for either the previous or new slot
        // must be dropped and never resurrect the dismissed arc.
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 3)
        state.updateActiveArcWindows(windows(3), forBundleID: bundleID, slotIndex: 3)
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 4)
        state.updateActiveArcWindows(windows(3), forBundleID: bundleID, slotIndex: 4)

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_advanceSelection_isNoOpWhenHiddenOrCommitting_preservingActiveArc() {
        // Hidden: no-op, leaves arc and focus untouched.
        let hiddenState = makeState(windowCount: 3, slot: 3)
        hiddenState.stepArcWindowSelection(by: 1)
        hiddenState.phase = .hidden
        let hiddenGen = hiddenState.inputSelectionGeneration

        hiddenState.advanceSelection(by: 1)

        XCTAssertEqual(hiddenState.phase, .hidden)
        XCTAssertEqual(hiddenState.activeArc?.slotIndex, 3)
        XCTAssertEqual(hiddenState.arcSelectedWindowIndex, 0)
        XCTAssertEqual(hiddenState.inputSelectionGeneration, hiddenGen)

        // Committing: no-op, leaves arc and chip hover untouched.
        let committingState = makeState(windowCount: 3, slot: 0)
        committingState.arcHoverChip = 1
        committingState.phase = .committing(0)
        let committingGen = committingState.inputSelectionGeneration

        committingState.advanceSelection(by: 1)

        XCTAssertEqual(committingState.phase, .committing(0))
        XCTAssertEqual(committingState.activeArc?.slotIndex, 0)
        XCTAssertEqual(committingState.arcHoverChip, 1)
        XCTAssertNil(committingState.arcSelectedWindowIndex)
        XCTAssertEqual(committingState.inputSelectionGeneration, committingGen)
    }

    func test_updateWindows_inBoundsKeepsSelection() {
        let state = makeState(windowCount: 4)
        state.stepArcWindowSelection(by: 1)
        state.updateActiveArcWindows(windows(2), forBundleID: bundleID, slotIndex: 3)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    func test_updateWindows_droppingBelowTwoClearsSelection() {
        let state = makeState(windowCount: 3)
        state.stepArcWindowSelection(by: 1)
        state.updateActiveArcWindows(windows(1), forBundleID: bundleID, slotIndex: 3)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_updateWindows_staleFetchLeavesSelection() {
        let state = makeState(windowCount: 3)
        state.stepArcWindowSelection(by: -1)
        state.updateActiveArcWindows(windows(1), forBundleID: "com.other.app", slotIndex: 3)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
    }

    // MARK: - selectedArcWindow

    func test_selectedArcWindow_returnsMatchingSummary() {
        let state = makeState(windowCount: 4)
        XCTAssertNil(state.selectedArcWindow)
        state.stepArcWindowSelection(by: 1)
        state.stepArcWindowSelection(by: 1)
        XCTAssertEqual(state.selectedArcWindow, windows(4)[1])
        XCTAssertEqual(state.selectedArcWindow?.id, 11)
    }

    func test_selectedArcWindow_nilForOutOfRangeIndex() {
        let state = makeState(windowCount: WindowSwitcher.maxDisplayedWindows + 2)
        state.arcSelectedWindowIndex = WindowSwitcher.maxDisplayedWindows
        XCTAssertNil(state.selectedArcWindow)
        state.arcSelectedWindowIndex = -1
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_selectedArcWindow_nilWithoutArc() {
        let state = HaloState()
        state.phase = .idle
        state.arcSelectedWindowIndex = 0
        XCTAssertNil(state.selectedArcWindow)
    }
}
