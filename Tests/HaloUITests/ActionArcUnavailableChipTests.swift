import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ActionArcUnavailableChipTests: XCTestCase {
    private func makeCustomAction() -> HaloAction {
        HaloAction(
            id: UUID(),
            label: "Open Docs",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "globe"
        )
    }

    private func makeArc(slotIndex: Int = 2, isAppRunning: Bool) -> ActiveArc {
        ActiveArc(
            slotIndex: slotIndex,
            bundleID: "com.test.stopped",
            appName: "Stopped",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .custom(makeCustomAction()),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: isAppRunning
        )
    }

    // MARK: - HaloWindow.resolveArcPointerHit

    func test_resolveArcPointerHit_matrix() {
        let runningArc = makeArc(isAppRunning: true)
        let stoppedArc = makeArc(isAppRunning: false)

        // Running app: built-in chips (0...2) and custom/add chips (3...4) resolve directly.
        for idx in 0..<runningArc.chips.count {
            XCTAssertEqual(
                HaloWindow.resolveArcPointerHit(
                    rawChipIndex: idx,
                    rawWindowIndex: nil,
                    arc: runningArc
                ),
                .init(chip: idx, window: nil, clearSlotHover: false),
                "Running arc chip \(idx) must resolve as available"
            )
        }

        // Non-running app: built-in chips (0...2) clear slot hover and never leak to window capsules.
        for builtinIdx in 0...2 {
            XCTAssertEqual(
                HaloWindow.resolveArcPointerHit(
                    rawChipIndex: builtinIdx,
                    rawWindowIndex: 0,
                    arc: stoppedArc
                ),
                .init(chip: nil, window: nil, clearSlotHover: true),
                "Unavailable built-in chip \(builtinIdx) must clear underlying slot hover"
            )
        }

        // Non-running app: custom (3) and +Add (4) chips remain available.
        for availableIdx in 3...4 {
            XCTAssertEqual(
                HaloWindow.resolveArcPointerHit(
                    rawChipIndex: availableIdx,
                    rawWindowIndex: nil,
                    arc: stoppedArc
                ),
                .init(chip: availableIdx, window: nil, clearSlotHover: false),
                "Non-running arc chip \(availableIdx) must remain available"
            )
        }

        // Out-of-range rawChipIndex is unavailable and clears slot hover safely.
        XCTAssertEqual(
            HaloWindow.resolveArcPointerHit(
                rawChipIndex: 99,
                rawWindowIndex: nil,
                arc: stoppedArc
            ),
            .init(chip: nil, window: nil, clearSlotHover: true)
        )

        // Window capsule hit when no chip is hit.
        XCTAssertEqual(
            HaloWindow.resolveArcPointerHit(
                rawChipIndex: nil,
                rawWindowIndex: 1,
                arc: runningArc
            ),
            .init(chip: nil, window: 1, clearSlotHover: false)
        )

        // Complete miss: neither chip nor window nor forced slot-hover clear.
        XCTAssertEqual(
            HaloWindow.resolveArcPointerHit(
                rawChipIndex: nil,
                rawWindowIndex: nil,
                arc: stoppedArc
            ),
            .init(chip: nil, window: nil, clearSlotHover: false)
        )
    }

    // MARK: - RadialView.handleGestureChanged regression

    func test_handleGestureChanged_hoveringUnavailableBuiltInClearsSlotHoverAndPreservesArc() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(2)
        state.showArc(makeArc(slotIndex: 2, isAppRunning: false))

        for builtinIdx in 0...2 {
            state.phase = .hovering(2)
            state.arcHoverChip = 3

            RadialView.handleGestureChanged(
                on: state,
                arcChipIndex: { _ in builtinIdx },
                sectorIndex: { 2 }
            )

            XCTAssertEqual(
                state.phase,
                .idle,
                "Hovering unavailable chip \(builtinIdx) must clear underlying slot hover so release cancels safely"
            )
            XCTAssertNil(state.currentHoverSlot)
            XCTAssertNotNil(state.activeArc)
            XCTAssertNil(state.arcHoverChip)
        }

        // Moving onto an available custom chip sets arcHoverChip == 3.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 3 },
            sectorIndex: { 2 }
        )
        XCTAssertEqual(state.arcHoverChip, 3)
        XCTAssertNotNil(state.activeArc)
    }

    // MARK: - HaloWindow.updateHover & parked-cursor keyboard ownership

    func test_haloWindow_updateHover_unavailableChipClearsSlotHover_andParkedCursorRespectsKeyboardOwnership() {
        let state = HaloState()
        state.slotCount = 8
        state.layoutEnvelopeSlotCount = 8
        state.phase = .hovering(2)
        let stoppedArc = makeArc(slotIndex: 2, isAppRunning: false)
        state.showArc(stoppedArc)

        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let window = HaloWindow(state: state)
        let side = layout.totalDiameter * state.wheelScale
        let frame = NSRect(x: 320, y: 180, width: side, height: side)
        window.panel.setFrame(frame, display: false)
        window.panel.orderFrontRegardless()
        addTeardownBlock { window.panel.orderOut(nil) }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        let unavailableChipCenter = ActionArcGeometry.chipCenter(
            chipIndex: 0, // .quit (unavailable when not running)
            slotIndex: stoppedArc.slotIndex,
            layout: layout,
            chipCount: stoppedArc.chips.count
        )
        let unavailableChipScreenPoint = CGPoint(
            x: center.x + unavailableChipCenter.x * state.wheelScale,
            y: center.y + unavailableChipCenter.y * state.wheelScale
        )

        // 1. Moving the pointer onto unavailable Quit clears currentHoverSlot (.idle) while keeping arc open.
        window.updateHover(forScreenCursor: unavailableChipScreenPoint)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.currentHoverSlot)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNotNil(state.activeArc)

        // 2. Keyboard takes ownership (advanceSelection sets inputOwnsSelection = true),
        //    then re-open the non-running arc while inputOwnsSelection stays true and cursor stays parked.
        state.advanceSelection(by: 1) // slot 0, inputOwnsSelection = true
        XCTAssertTrue(state.inputOwnsSelection)
        let keyboardSlot = state.currentHoverSlot
        XCTAssertNotNil(keyboardSlot)
        state.showArc(makeArc(slotIndex: 2, isAppRunning: false))

        // First poll records the parked baseline at `unavailableChipScreenPoint` (pointerMoved == false).
        window.updateHover(forScreenCursor: unavailableChipScreenPoint)
        XCTAssertEqual(state.currentHoverSlot, keyboardSlot, "Parked cursor over unavailable chip must not clear keyboard-owned slot selection")
        XCTAssertTrue(state.inputOwnsSelection)

        // Second poll at the exact same point stays parked (pointerMoved == false).
        window.updateHover(forScreenCursor: unavailableChipScreenPoint)
        XCTAssertEqual(state.currentHoverSlot, keyboardSlot)
        XCTAssertTrue(state.inputOwnsSelection)

        // Direct pointerMoved == false check on HaloState also preserves keyboard ownership.
        state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: false)
        state.updateHover(slot: nil, pointerMoved: false)
        XCTAssertEqual(state.currentHoverSlot, keyboardSlot)
        XCTAssertTrue(state.inputOwnsSelection)

        // Moving the cursor past the reclaim threshold hands ownership back to the pointer and clears slot hover.
        let movedWithinUnavailableChip = CGPoint(
            x: unavailableChipScreenPoint.x + 8,
            y: unavailableChipScreenPoint.y
        )
        window.updateHover(forScreenCursor: movedWithinUnavailableChip)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.currentHoverSlot)
        XCTAssertFalse(state.inputOwnsSelection)
        XCTAssertNotNil(state.activeArc)
    }

    // MARK: - ActionArcView.chipAccessibilityTraits

    func test_chipAccessibilityTraits_allFourCombinations() {
        XCTAssertEqual(
            ActionArcView.chipAccessibilityTraits(isAvailable: false, isHovered: false),
            []
        )
        XCTAssertEqual(
            ActionArcView.chipAccessibilityTraits(isAvailable: false, isHovered: true),
            []
        )
        XCTAssertEqual(
            ActionArcView.chipAccessibilityTraits(isAvailable: true, isHovered: false),
            .isButton
        )
        XCTAssertEqual(
            ActionArcView.chipAccessibilityTraits(isAvailable: true, isHovered: true),
            [.isButton, .isSelected]
        )
    }
}
