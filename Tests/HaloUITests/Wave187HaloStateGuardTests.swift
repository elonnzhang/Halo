import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave187HaloStateGuardTests: XCTestCase {
    private func makeArc(slot: Int = 3) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: "com.test.app",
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

    private func makeWindows(count: Int) -> [AppWindowSummary] {
        (0..<count).map { idx in
            AppWindowSummary(id: idx * 10, title: "Window \(idx)", isMinimized: idx % 2 == 1)
        }
    }

    func test_updateHover_hiddenAndCommitting_preservesInputOwnershipAndArcWindowSelection() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.advanceSelection(by: 1)
        XCTAssertEqual(state.phase, .hovering(4))
        XCTAssertTrue(state.inputOwnsSelection)

        state.showArc(makeArc(slot: 4))
        state.updateActiveArcWindows(makeWindows(count: 3), forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertTrue(state.inputOwnsSelection)

        // While committing, pointer movement must not disturb input ownership,
        // arc window selection, or phase.
        state.phase = .committing(4)
        state.updateHover(slot: 1, pointerMoved: true)
        XCTAssertEqual(state.phase, .committing(4))
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        state.updateHover(slot: nil, pointerMoved: true)
        XCTAssertEqual(state.phase, .committing(4))
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        state.updateHover(slot: 2, pointerMoved: false)
        XCTAssertEqual(state.phase, .committing(4))
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // While hidden, updateHover must also return early without mutating
        // arcSelectedWindowIndex or phase.
        state.phase = .hidden
        state.arcSelectedWindowIndex = 2
        state.updateHover(slot: 1, pointerMoved: true)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)

        state.updateHover(slot: nil, pointerMoved: true)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)

        state.updateHover(slot: 5, pointerMoved: false)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)

        // Once back in an active phase, real pointer movement still releases
        // arcSelectedWindowIndex and updates phase normally.
        state.phase = .hovering(4)
        state.updateHover(slot: 5, pointerMoved: true)
        XCTAssertEqual(state.phase, .hovering(5))
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_updateArcPointer_hiddenAndCommitting_isStrictNoOp() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.advanceSelection(by: 1)
        XCTAssertEqual(state.phase, .hovering(4))
        XCTAssertTrue(state.inputOwnsSelection)

        state.showArc(makeArc(slot: 4))
        state.updateActiveArcWindows(makeWindows(count: 3), forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertTrue(state.inputOwnsSelection)

        // Committing + keyboard window selection + inputOwnsSelection: strict no-op.
        state.phase = .committing(4)
        state.updateArcPointer(chip: 0, windowIndex: nil, pointerMoved: true)
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)
        state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: true)
        state.updateArcPointer(chip: 1, windowIndex: 1, pointerMoved: false)
        XCTAssertEqual(state.phase, .committing(4))
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)

        // Committing + hovered chip: strict no-op.
        state.arcHoverChip = 2
        XCTAssertNil(state.arcSelectedWindowIndex)
        state.updateArcPointer(chip: nil, windowIndex: 1, pointerMoved: true)
        state.updateArcPointer(chip: 0, windowIndex: nil, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertTrue(state.inputOwnsSelection)

        // Committing + hovered window capsule: strict no-op.
        state.arcHoverWindowIndex = 1
        XCTAssertNil(state.arcHoverChip)
        state.updateArcPointer(chip: 0, windowIndex: nil, pointerMoved: true)
        state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: true)
        XCTAssertEqual(state.arcHoverWindowIndex, 1)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertTrue(state.inputOwnsSelection)

        // Hidden + keyboard window selection: strict no-op.
        state.phase = .hidden
        state.arcSelectedWindowIndex = 1
        state.updateArcPointer(chip: 0, windowIndex: nil, pointerMoved: true)
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)
        state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: true)
        state.updateArcPointer(chip: 2, windowIndex: nil, pointerMoved: false)
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)

        // Hidden + hovered chip: strict no-op.
        state.arcHoverChip = 3
        state.updateArcPointer(chip: nil, windowIndex: 0, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 3)
        XCTAssertNil(state.arcHoverWindowIndex)

        // Hidden + hovered window capsule: strict no-op.
        state.arcHoverWindowIndex = 2
        state.updateArcPointer(chip: 1, windowIndex: nil, pointerMoved: true)
        XCTAssertEqual(state.arcHoverWindowIndex, 2)
        XCTAssertNil(state.arcHoverChip)
    }

    func test_stepArcWindowSelection_extremeDeltas_wrapWithoutOverflow() {
        let extremeDeltas = [Int.max, Int.min, Int.max - 1, Int.min + 1, 0, 1, -1]

        for displayed in 2...WindowSwitcher.maxDisplayedWindows {
            let windows = makeWindows(count: displayed)
            let state = HaloState()
            state.slotCount = 8
            state.phase = .hovering(3)
            state.showArc(makeArc(slot: 3))
            state.updateActiveArcWindows(windows, forBundleID: "com.test.app", slotIndex: 3)

            // From nil selection: delta >= 0 lands on 0, delta < 0 lands on displayed - 1.
            for delta in extremeDeltas {
                state.arcSelectedWindowIndex = nil
                state.arcHoverWindowIndex = nil
                XCTAssertTrue(
                    state.stepArcWindowSelection(by: delta),
                    "displayed=\(displayed) delta=\(delta)"
                )
                let expected = delta >= 0 ? 0 : displayed - 1
                XCTAssertEqual(
                    state.arcSelectedWindowIndex,
                    expected,
                    "nil start: displayed=\(displayed) delta=\(delta)"
                )
                XCTAssertEqual(state.selectedArcWindow, windows[expected])
                XCTAssertNil(state.arcHoverChip)
                XCTAssertNil(state.arcHoverWindowIndex)
            }

            // From every valid keyboard-selected index: wraps modulo displayed without overflow.
            for start in 0..<displayed {
                for delta in extremeDeltas {
                    state.arcSelectedWindowIndex = start
                    let rem = delta % displayed
                    let normalizedDelta = rem >= 0 ? rem : rem + displayed
                    let expected = (start + normalizedDelta) % displayed

                    XCTAssertTrue(
                        state.stepArcWindowSelection(by: delta),
                        "start=\(start) displayed=\(displayed) delta=\(delta)"
                    )
                    XCTAssertEqual(
                        state.arcSelectedWindowIndex,
                        expected,
                        "start=\(start) displayed=\(displayed) delta=\(delta)"
                    )
                    XCTAssertEqual(
                        state.arcSelectedWindowIndex,
                        SlotCycle.nextIndex(
                            delta: delta,
                            slotCount: displayed,
                            currentHover: start,
                            scrollAnchor: nil
                        )
                    )
                    XCTAssertEqual(state.selectedArcWindow, windows[expected])
                    XCTAssertNil(state.arcHoverChip)
                    XCTAssertNil(state.arcHoverWindowIndex)
                }
            }

            // From pointer-hovered window capsule: steps from arcHoverWindowIndex and promotes to keyboard focus.
            for delta in [Int.max, Int.min, 0] {
                let hoverStart = displayed - 1
                state.arcHoverWindowIndex = hoverStart
                XCTAssertNil(state.arcSelectedWindowIndex)
                let expected = SlotCycle.nextIndex(
                    delta: delta,
                    slotCount: displayed,
                    currentHover: hoverStart,
                    scrollAnchor: nil
                )
                XCTAssertTrue(state.stepArcWindowSelection(by: delta))
                XCTAssertEqual(state.arcSelectedWindowIndex, expected)
                XCTAssertNil(state.arcHoverWindowIndex)
            }
        }
    }
}
