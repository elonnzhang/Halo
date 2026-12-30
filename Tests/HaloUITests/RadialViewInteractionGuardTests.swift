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

    func test_gestureChanged_validArcChip_routesThroughUpdateArcPointerAndClearsKeyboardSelection() {
        let state = makeState(phase: .hovering(1))
        state.advanceSelection(by: 1)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertTrue(state.inputOwnsSelection)

        state.showArc(makeArc(slot: 2))
        state.arcSelectedWindowIndex = 1
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 2 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(state.arcHoverChip, 2)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertEqual(state.phase, .hovering(2))

        // Even when hovering the same chip index again after keyboard focus is re-established,
        // `updateArcPointer` still clears `arcSelectedWindowIndex` and `inputOwnsSelection`.
        state.phase = .hovering(1)
        state.advanceSelection(by: 1)
        state.showArc(makeArc(slot: 2))
        state.arcHoverChip = 2
        state.arcSelectedWindowIndex = 0
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 2 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(state.arcHoverChip, 2)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertEqual(state.phase, .hovering(2))

        // Dragging off the chip into the arc deadzone clears arc selection and returns to idle.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in nil },
            sectorIndex: { nil }
        )
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertEqual(state.phase, .idle)
    }

    func test_gestureChanged_outOfBoundsArcChip_doesNotCorruptStateOrHijackSelection() {
        let state = makeState(phase: .hovering(1))
        state.advanceSelection(by: 1)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertTrue(state.inputOwnsSelection)

        state.showArc(makeArc(slot: 2))

        // 1. Valid hovered chip (with `arcSelectedWindowIndex == nil`).
        state.arcHoverChip = 1
        XCTAssertNil(state.arcSelectedWindowIndex)

        for invalidChip in [-1, 4, 99] {
            RadialView.handleGestureChanged(
                on: state,
                arcChipIndex: { _ in invalidChip },
                sectorIndex: { 6 }
            )
            XCTAssertEqual(state.arcHoverChip, 1)
            XCTAssertNil(state.arcSelectedWindowIndex)
            XCTAssertTrue(state.inputOwnsSelection)
            XCTAssertEqual(state.phase, .hovering(2))
        }

        // 2. Keyboard-selected window (which clears `arcHoverChip` under 3-way mutual exclusion).
        state.arcSelectedWindowIndex = 0
        XCTAssertNil(state.arcHoverChip)

        for invalidChip in [-1, 4, 99] {
            RadialView.handleGestureChanged(
                on: state,
                arcChipIndex: { _ in invalidChip },
                sectorIndex: { 5 }
            )
            XCTAssertNil(state.arcHoverChip)
            XCTAssertEqual(state.arcSelectedWindowIndex, 0)
            XCTAssertTrue(state.inputOwnsSelection)
            XCTAssertEqual(state.phase, .hovering(2))
        }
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

    func test_selectArcChip_isNoOpWhenCommitting() {
        let state = makeState(phase: .hovering(2))
        var commitCount = 0
        state.onCommit = { commitCount += 1 }
        state.showArc(makeArc(slot: 2))
        XCTAssertNotNil(state.activeArc)
        state.phase = .committing(2)

        // Preserves keyboard window focus without setting chip hover or committing.
        state.arcSelectedWindowIndex = 1
        RadialView.handleSelectArcChip(2, on: state)
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertEqual(commitCount, 0)

        // Preserves existing chip hover without switching chips or committing.
        state.arcHoverChip = 0
        RadialView.handleSelectArcChip(2, on: state)
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertEqual(state.arcHoverChip, 0)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(commitCount, 0)
    }

    func test_gestureEnded_arcChipAndWindow_blockedWhenCommitting_andDifferentSlotRedirectPreserved() {
        let state = makeState(slotCount: 8, phase: .hovering(2))
        var commitCount = 0
        var selectedWindows: [(Int, String)] = []
        state.onCommit = { commitCount += 1 }
        state.onSelectArcWindow = { id, bundleID in selectedWindows.append((id, bundleID)) }

        var arc = makeArc(slot: 2)
        arc.windows = [
            AppWindowSummary(id: 101, title: "Window One", isMinimized: false),
            AppWindowSummary(id: 202, title: "Window Two", isMinimized: false),
        ]
        state.showArc(arc)
        XCTAssertNotNil(state.activeArc)
        state.phase = .committing(2)
        state.arcSelectedWindowIndex = 0

        // 1. Chip release during `.committing` is a no-op and preserves arc selection.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in 1 },
            arcWindowIndex: { _ in nil },
            sectorIndex: { 5 }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(commitCount, 0)
        XCTAssertTrue(selectedWindows.isEmpty)

        // 2. Window capsule release during `.committing` is a no-op and does not invoke onSelectArcWindow.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in 1 },
            sectorIndex: { 5 }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(commitCount, 0)
        XCTAssertTrue(selectedWindows.isEmpty)

        // 3. Deadzone release during `.committing` is a no-op and leaves stale arc selection untouched.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in nil },
            sectorIndex: { nil }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(commitCount, 0)
        XCTAssertTrue(selectedWindows.isEmpty)

        // 4. Same-slot release during `.committing` is a no-op and leaves stale arc selection untouched.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in nil },
            sectorIndex: { 2 }
        )
        XCTAssertEqual(state.phase, .committing(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(commitCount, 0)
        XCTAssertTrue(selectedWindows.isEmpty)

        // 5. Different-slot redirect during `.committing` clears stale arc selection and commits.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in nil },
            sectorIndex: { 5 }
        )
        XCTAssertEqual(state.phase, .previewing(5))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(commitCount, 1)
        XCTAssertTrue(selectedWindows.isEmpty)
    }

    func test_embeddedHoverChanged_blocksStationaryAndSubThreshold_reclaimsOnRealMovement() {
        let state = makeState(slotCount: 8, phase: .idle)
        var gate = PointerReclaimGate()

        // Keyboard/scroll advances selection so input owns the highlight.
        state.advanceSelection(by: 1)
        XCTAssertTrue(state.inputOwnsSelection)
        let firstKeyboardPhase = state.phase

        // Initial hover callback establishes baseline without stealing selection.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 100, y: 100),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 5 }
        )
        XCTAssertEqual(state.phase, firstKeyboardPhase)
        XCTAssertTrue(state.inputOwnsSelection)

        // Sub-threshold jitter (< 4 pt) must not steal keyboard/scroll selection.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 102, y: 102),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 5 }
        )
        XCTAssertEqual(state.phase, firstKeyboardPhase)
        XCTAssertTrue(state.inputOwnsSelection)

        // Another keyboard step starts a fresh generation baseline so jitter
        // across steps never accumulates into a false takeover.
        state.advanceSelection(by: 1)
        let secondKeyboardPhase = state.phase
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 105, y: 100),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 5 }
        )
        XCTAssertEqual(state.phase, secondKeyboardPhase)
        XCTAssertTrue(state.inputOwnsSelection)

        // Real pointer movement (>= 4 pt from current generation baseline) reclaims selection.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 110, y: 100),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 5 }
        )
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertEqual(state.phase, .hovering(5))

        // Once reclaimed, pointer drives hover directly (including clearing to .idle).
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 111, y: 100),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 7 }
        )
        XCTAssertEqual(state.phase, .hovering(7))
    }

    func test_embeddedHoverEnded_preservesKeyboardSelectionAndResetsPointerGate() {
        let state = makeState(slotCount: 8, phase: .idle)
        var gate = PointerReclaimGate()

        state.advanceSelection(by: 1)
        let keyboardPhase = state.phase
        XCTAssertTrue(state.inputOwnsSelection)

        // Establish a baseline inside the canvas.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 100, y: 100),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 6 }
        )

        // Leaving the canvas must preserve keyboard/scroll selection and reset the gate.
        RadialView.handleEmbeddedHoverEnded(
            pointerGate: &gate,
            on: state,
            isInteractive: true
        )
        XCTAssertEqual(state.phase, keyboardPhase)
        XCTAssertTrue(state.inputOwnsSelection)

        // Re-entering far away from the old exit point must establish a new baseline
        // (proving pointerGate was reset) instead of immediately stealing selection.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 240, y: 240),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 6 }
        )
        XCTAssertEqual(state.phase, keyboardPhase)
        XCTAssertTrue(state.inputOwnsSelection)

        // Real movement after re-entry reclaims selection, and subsequent .ended clears to .idle.
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 246, y: 240),
            pointerGate: &gate,
            on: state,
            isInteractive: true,
            sectorIndex: { _ in 6 }
        )
        XCTAssertEqual(state.phase, .hovering(6))
        XCTAssertFalse(state.inputOwnsSelection)

        RadialView.handleEmbeddedHoverEnded(
            pointerGate: &gate,
            on: state,
            isInteractive: true
        )
        XCTAssertEqual(state.phase, .idle)
    }

    func test_embeddedHoverHelpers_respectNonInteractiveHiddenAndCommitting() {
        var gate = PointerReclaimGate()
        var sectorCalls = 0

        let inactiveState = makeState(slotCount: 8, phase: .hovering(2))
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 100, y: 100),
            pointerGate: &gate,
            on: inactiveState,
            isInteractive: false,
            sectorIndex: { _ in sectorCalls += 1; return 4 }
        )
        RadialView.handleEmbeddedHoverEnded(
            pointerGate: &gate,
            on: inactiveState,
            isInteractive: false
        )
        XCTAssertEqual(inactiveState.phase, .hovering(2))
        XCTAssertEqual(sectorCalls, 0)

        let hiddenState = makeState(slotCount: 8, phase: .hidden)
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 100, y: 100),
            pointerGate: &gate,
            on: hiddenState,
            isInteractive: true,
            sectorIndex: { _ in sectorCalls += 1; return 4 }
        )
        RadialView.handleEmbeddedHoverEnded(
            pointerGate: &gate,
            on: hiddenState,
            isInteractive: true
        )
        XCTAssertEqual(hiddenState.phase, .hidden)
        XCTAssertEqual(sectorCalls, 0)

        let committingState = makeState(slotCount: 8, phase: .committing(3))
        RadialView.handleEmbeddedHoverChanged(
            location: CGPoint(x: 100, y: 100),
            pointerGate: &gate,
            on: committingState,
            isInteractive: true,
            sectorIndex: { _ in sectorCalls += 1; return 4 }
        )
        RadialView.handleEmbeddedHoverEnded(
            pointerGate: &gate,
            on: committingState,
            isInteractive: true
        )
        XCTAssertEqual(committingState.phase, .committing(3))
        XCTAssertEqual(sectorCalls, 0)
    }

    func test_emptySlotAccessibility_resolvesLabelAndActivationAcrossSourcesAndModes() {
        // Live .usageAndPins: promises pin picker and allows activation when interactive.
        XCTAssertEqual(
            RadialView.emptySlotAccessibility(
                slotSource: .usageAndPins,
                isPracticeMode: false,
                isInteractive: true
            ),
            RadialView.EmptySlotAccessibility(
                labelKey: "Empty slot — tap to pin an app",
                allowsActivate: true
            )
        )
        XCTAssertEqual(
            RadialView.emptySlotAccessibility(
                slotSource: .usageAndPins,
                isPracticeMode: false,
                isInteractive: false
            ),
            RadialView.EmptySlotAccessibility(
                labelKey: "Empty slot — tap to pin an app",
                allowsActivate: false
            )
        )

        // Live .runningDockApps: neutral "Empty slot" label and never activatable.
        XCTAssertEqual(
            RadialView.emptySlotAccessibility(
                slotSource: .runningDockApps,
                isPracticeMode: false,
                isInteractive: true
            ),
            RadialView.EmptySlotAccessibility(
                labelKey: "Empty slot",
                allowsActivate: false
            )
        )
        XCTAssertEqual(
            RadialView.emptySlotAccessibility(
                slotSource: .runningDockApps,
                isPracticeMode: false,
                isInteractive: false
            ),
            RadialView.EmptySlotAccessibility(
                labelKey: "Empty slot",
                allowsActivate: false
            )
        )

        // Practice / Onboarding interactive: neutral "Empty slot" label while keeping activation intact.
        for source in ProfileSlotSource.allCases {
            XCTAssertEqual(
                RadialView.emptySlotAccessibility(
                    slotSource: source,
                    isPracticeMode: true,
                    isInteractive: true
                ),
                RadialView.EmptySlotAccessibility(
                    labelKey: "Empty slot",
                    allowsActivate: true
                )
            )
        }

        // Practice / Onboarding non-interactive: neutral "Empty slot" label and non-activatable.
        for source in ProfileSlotSource.allCases {
            XCTAssertEqual(
                RadialView.emptySlotAccessibility(
                    slotSource: source,
                    isPracticeMode: true,
                    isInteractive: false
                ),
                RadialView.EmptySlotAccessibility(
                    labelKey: "Empty slot",
                    allowsActivate: false
                )
            )
        }
    }
}
