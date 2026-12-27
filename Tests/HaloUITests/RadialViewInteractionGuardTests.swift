import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class RadialViewInteractionGuardTests: XCTestCase {
    private func makeState(slotCount: Int = 8, phase: HaloState.Phase = .idle) -> HaloState {
        let state = HaloState()
        state.slotCount = slotCount
        state.phase = phase
        return state
    }

    private func makeArc(slot: Int = 2) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: "com.test.app",
            appName: "TestApp",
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

    func test_hiddenPhase_blocksAllInteractionHelpers() {
        let state = makeState(phase: .hidden)
        var commitCount = 0
        state.onCommit = { commitCount += 1 }
        var hitTestCalls = 0

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in hitTestCalls += 1; return 0 },
            sectorIndex: { hitTestCalls += 1; return 3 }
        )
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(hitTestCalls, 0)
        XCTAssertEqual(commitCount, 0)

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in hitTestCalls += 1; return 0 },
            sectorIndex: { hitTestCalls += 1; return 3 }
        )
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(hitTestCalls, 0)
        XCTAssertEqual(commitCount, 0)

        RadialView.handleSlotActivate(slotID: 3, on: state)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(commitCount, 0)

        // Even if a stale activeArc reference lingered, `.hidden` must block chip commits.
        state.activeArc = makeArc(slot: 2)
        state.arcSelectedWindowIndex = 0
        RadialView.handleSelectArcChip(1, on: state)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(commitCount, 0)
    }

    func test_gestureChanged_blocksCommittingAndNonInteractive() {
        let state = makeState(phase: .committing(2))
        var hitTestCalls = 0

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in hitTestCalls += 1; return 0 },
            sectorIndex: { hitTestCalls += 1; return 5 }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertEqual(hitTestCalls, 0)

        let idleState = makeState(phase: .idle)
        RadialView.handleGestureChanged(
            on: idleState,
            isInteractive: false,
            isPracticeMode: true,
            arcChipIndex: { _ in hitTestCalls += 1; return nil },
            sectorIndex: { hitTestCalls += 1; return 1 }
        )
        XCTAssertEqual(idleState.phase, .idle)
        XCTAssertEqual(hitTestCalls, 0)
    }

    func test_gestureChanged_updatesSlotHoverAndArcChipWhenActive() {
        let state = makeState(phase: .idle)

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 3 }
        )
        XCTAssertEqual(state.phase, .hovering(3))

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { nil }
        )
        XCTAssertEqual(state.phase, .idle)

        // With Action Arc open, hovering a chip sets `arcHoverChip` without disturbing slot phase.
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 1 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(state.arcHoverChip, 1)
        XCTAssertEqual(state.phase, .hovering(2))

        // Dragging off the chips clears stale arc selection and resumes slot hover.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 6 }
        )
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .hovering(6))
    }

    func test_gestureEnded_commitsFromIdleAndHovering_andHonorsInteractiveFlag() {
        let state = makeState(phase: .idle)
        var commitCount = 0
        state.onCommit = { commitCount += 1 }

        RadialView.handleGestureEnded(
            on: state,
            isInteractive: false,
            isPracticeMode: true,
            arcChipIndex: { _ in nil },
            sectorIndex: { 4 }
        )
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(commitCount, 0)

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { nil }
        )
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(commitCount, 0)

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 4 }
        )
        XCTAssertEqual(state.phase, .previewing(4))
        XCTAssertEqual(commitCount, 1)

        state.phase = .hovering(1)
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 1 }
        )
        XCTAssertEqual(state.phase, .previewing(1))
        XCTAssertEqual(commitCount, 2)
    }

    func test_gestureEnded_blocksDuplicateSameSlotCommitting_allowsDifferentSlotRedirect() {
        let state = makeState(phase: .committing(2))
        var commitCount = 0
        state.onCommit = { commitCount += 1 }

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 2 }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertEqual(commitCount, 0)

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { 5 }
        )
        XCTAssertEqual(state.phase, .previewing(5))
        XCTAssertEqual(commitCount, 1)
    }

    func test_slotActivate_guardsHiddenDuplicateAndOutOfRange_preservesOtherSlotRedirect() {
        let state = makeState(slotCount: 8, phase: .committing(3))
        var commitCount = 0
        state.onCommit = { commitCount += 1 }

        // Duplicate same-slot activation during cold launch is ignored.
        RadialView.handleSlotActivate(slotID: 3, on: state)
        XCTAssertEqual(state.phase, .committing(3))
        XCTAssertEqual(commitCount, 0)

        // Out-of-range slot indices are ignored.
        RadialView.handleSlotActivate(slotID: -1, on: state)
        RadialView.handleSlotActivate(slotID: 8, on: state)
        XCTAssertEqual(state.phase, .committing(3))
        XCTAssertEqual(commitCount, 0)

        // Redirecting to a different slot during cold launch is preserved.
        RadialView.handleSlotActivate(slotID: 6, on: state)
        XCTAssertEqual(state.phase, .previewing(6))
        XCTAssertEqual(commitCount, 1)

        // Activating a slot clears stale arc chip / window focus first.
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        state.arcHoverChip = 1
        state.arcSelectedWindowIndex = 0
        RadialView.handleSlotActivate(slotID: 4, on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .previewing(4))
        XCTAssertEqual(commitCount, 2)
    }

    func test_selectArcChip_guardsHiddenMissingArcAndOutOfRange_commitsValidChip() {
        let state = makeState(phase: .hovering(2))
        var commitCount = 0
        state.onCommit = { commitCount += 1 }

        // No active arc -> ignored.
        RadialView.handleSelectArcChip(0, on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(commitCount, 0)

        // Active arc with out-of-range chip -> ignored.
        state.showArc(makeArc(slot: 2))
        RadialView.handleSelectArcChip(-1, on: state)
        RadialView.handleSelectArcChip(4, on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(commitCount, 0)

        // Valid chip selection clears window focus, sets hover chip, and commits.
        state.arcSelectedWindowIndex = 1
        RadialView.handleSelectArcChip(2, on: state)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverChip, 2)
        XCTAssertEqual(commitCount, 1)

        // Gesture release over an arc chip commits through the same path.
        state.arcHoverChip = nil
        state.arcSelectedWindowIndex = 0
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in 1 },
            sectorIndex: { 7 }
        )
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverChip, 1)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertEqual(commitCount, 2)
    }
}
