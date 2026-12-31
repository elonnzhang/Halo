import Combine
import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave192WheelHapticsAndLabelTests: XCTestCase {
    private let bundleID = "com.test.wave192.app"
    private let accuracy: CGFloat = 0.001

    private func makeArc(slot: Int = 2) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: bundleID,
            appName: "Wave192App",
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

    private func makeWindows(_ count: Int) -> [AppWindowSummary] {
        (0..<count).map { idx in
            AppWindowSummary(id: 100 + idx, title: "Window \(idx)", isMinimized: false)
        }
    }

    private func makeStateWithArc(windowCount: Int = 3, slot: Int = 2) -> HaloState {
        let state = HaloState()
        state.phase = .hovering(slot)
        state.showArc(makeArc(slot: slot))
        state.updateActiveArcWindows(makeWindows(windowCount), forBundleID: bundleID, slotIndex: slot)
        return state
    }

    private func makeLayout(
        slotCount: Int,
        haloDiameter: CGFloat = 380,
        iconSize: CGFloat = 48
    ) -> RadialRingLayout {
        let deadzoneRadius = AppPreferences.layoutDeadzoneDiameter / 2
        let visibleOuterFactor = AppPreferences.visibleOuterFactor
        let defaultIconRadius = (deadzoneRadius + haloDiameter / 2 * visibleOuterFactor) / 2
        return RadialGeometry.ringLayout(
            slotCount: slotCount,
            baseDiscDiameter: haloDiameter,
            baseTotalDiameter: haloDiameter + 280,
            deadzoneRadius: deadzoneRadius,
            baseIconSize: iconSize,
            baseIconRadius: defaultIconRadius,
            visibleOuterFactor: visibleOuterFactor,
            softEdgeStart: 0.80,
            baseGapDegrees: 1.0
        )
    }

    /// Finds the outer-ring slot closest to `targetAngle` (radians, math y-up:
    /// `0` = 3 o'clock, `.pi` = 9 o'clock).
    private func outerSlotClosest(to targetAngle: Double, in layout: RadialRingLayout) -> Int {
        let outerRing = layout.rings.last!
        var bestSlot = outerRing.startIndex
        var bestDelta = Double.greatestFiniteMagnitude
        for slotID in outerRing.startIndex..<(outerRing.startIndex + outerRing.count) {
            let angle = layout.bearingRadians(forSlot: slotID)
            var delta = (angle - targetAngle).truncatingRemainder(dividingBy: 2 * .pi)
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            if abs(delta) < bestDelta {
                bestDelta = abs(delta)
                bestSlot = slotID
            }
        }
        return bestSlot
    }

    // MARK: - Task 1: Action Arc Window-Capsule Haptic Helpers & Combine Pipeline

    func test_resolvedHapticArcWindowIndex_prefersSelectedOverHovered() {
        XCTAssertNil(HaloWindow.resolvedHapticArcWindowIndex(selected: nil, hovered: nil))
        XCTAssertEqual(HaloWindow.resolvedHapticArcWindowIndex(selected: 0, hovered: nil), 0)
        XCTAssertEqual(HaloWindow.resolvedHapticArcWindowIndex(selected: nil, hovered: 2), 2)
        XCTAssertEqual(HaloWindow.resolvedHapticArcWindowIndex(selected: 1, hovered: 3), 1)
        XCTAssertEqual(HaloWindow.resolvedHapticArcWindowIndex(selected: 2, hovered: 2), 2)
    }

    func test_shouldFireHapticArcWindowTick_transitions() {
        XCTAssertFalse(HaloWindow.shouldFireHapticArcWindowTick(previous: nil, next: nil))
        XCTAssertTrue(HaloWindow.shouldFireHapticArcWindowTick(previous: nil, next: 0))
        XCTAssertFalse(HaloWindow.shouldFireHapticArcWindowTick(previous: 0, next: 0))
        XCTAssertTrue(HaloWindow.shouldFireHapticArcWindowTick(previous: 0, next: 1))
        XCTAssertFalse(HaloWindow.shouldFireHapticArcWindowTick(previous: 1, next: nil))
        XCTAssertTrue(HaloWindow.shouldFireHapticArcWindowTick(previous: nil, next: 1))
    }

    func test_hapticArcWindowCombinePipeline_tracksKeyboardPointerHandoffAndHideArc() {
        let state = makeStateWithArc(windowCount: 3)
        var lastHapticArcWindow: Int?
        var tickedIndices: [Int] = []
        var emissions: [Int?] = []

        let cancellable = Publishers.CombineLatest(
            state.$arcSelectedWindowIndex,
            state.$arcHoverWindowIndex
        )
            .map { HaloWindow.resolvedHapticArcWindowIndex(selected: $0, hovered: $1) }
            .removeDuplicates()
            .sink { windowIndex in
                emissions.append(windowIndex)
                let shouldFire = HaloWindow.shouldFireHapticArcWindowTick(
                    previous: lastHapticArcWindow,
                    next: windowIndex
                )
                lastHapticArcWindow = windowIndex
                if shouldFire, let windowIndex {
                    tickedIndices.append(windowIndex)
                }
            }
        defer { cancellable.cancel() }

        // Initial subscription emits (nil, nil) -> nil without ticking.
        XCTAssertEqual(emissions, [nil])
        XCTAssertTrue(tickedIndices.isEmpty)

        // 1. Keyboard stepping fires a tick for every newly focused capsule (including wrap).
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))  // -> 0
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))  // -> 1
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))  // -> 2
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))  // -> 0 (wrap)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0])

        // 2. Parked pointer re-sample does not disturb keyboard selection or fire a tick.
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: false)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0])

        // 3. Real pointer movement onto capsule 2 hands focus to pointer and ticks once
        //    with ZERO transient `nil` emission across the keyboard → pointer switch.
        let emissionsBeforeCrossHandoff = emissions.count
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 2)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2])
        XCTAssertEqual(Array(emissions.dropFirst(emissionsBeforeCrossHandoff)), [2])

        // 4. Production same-index handoffs in BOTH directions must produce ZERO
        //    transient `nil` emission and ZERO duplicate haptic tick:
        //    a) pointer 2 → keyboard 2 via `stepArcWindowSelection(by: 0)`
        let emissionsBeforeSameIndexPointerToKeyboard = emissions.count
        XCTAssertTrue(state.stepArcWindowSelection(by: 0))
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2])
        XCTAssertEqual(emissions.count, emissionsBeforeSameIndexPointerToKeyboard)

        //    b) keyboard 2 → pointer 2 via `updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)`
        let emissionsBeforeSameIndexKeyboardToPointer = emissions.count
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 2)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2])
        XCTAssertEqual(emissions.count, emissionsBeforeSameIndexKeyboardToPointer)

        //    c) pointer 2 → keyboard 2 via full-cycle wrap (`by: 3` on 3 windows)
        let emissionsBeforeFullWrapPointerToKeyboard = emissions.count
        XCTAssertTrue(state.stepArcWindowSelection(by: 3))
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2])
        XCTAssertEqual(emissions.count, emissionsBeforeFullWrapPointerToKeyboard)

        // 5. Stepping backward from hovered capsule 2 → 1 fires a single tick for 1
        //    with ZERO transient `nil` emission.
        state.updateArcPointer(chip: nil, windowIndex: 2, pointerMoved: true)
        let emissionsBeforeStepFromHover = emissions.count
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1])
        XCTAssertEqual(Array(emissions.dropFirst(emissionsBeforeStepFromHover)), [1])

        // 6. Moving pointer to an Action Arc chip clears window focus without a window tick.
        state.updateArcPointer(chip: 0, windowIndex: nil, pointerMoved: true)
        XCTAssertNil(state.activeArcWindowIndex)
        XCTAssertNil(lastHapticArcWindow)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1])

        // 7. Stepping onto capsule 0 after chip hover ticks again.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1, 0])

        // 8. Moving pointer onto empty space releases keyboard window focus cleanly.
        state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(lastHapticArcWindow)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1, 0])

        // 9. Re-stepping onto capsule 0 after clearing fires a fresh tick, and
        //    `hideArc()` clears to nil without ticking so a fresh arc selecting
        //    the same index (0) fires a new tick.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1, 0, 0])

        state.hideArc()
        XCTAssertNil(lastHapticArcWindow)
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1, 0, 0])

        state.showArc(makeArc(slot: 2))
        state.updateActiveArcWindows(makeWindows(3), forBundleID: bundleID, slotIndex: 2)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(tickedIndices, [0, 1, 2, 0, 2, 1, 0, 0, 0])
    }

    // MARK: - Task 2: Edge-Clamped Label Width Recovery

    func test_clampedLabelLayout_recoversFullWidthForSingleAndMultiRingEdgeClippedSlots() {
        let baseMaxWidth = HaloUI.Geometry.labelMaxWidth // 220
        let edgeMargin: CGFloat = 8
        let singleRingLabelRadius: CGFloat = 380 / 2 + 36 // 226

        for slotCount in [8, 16, 24, 36] {
            let layout = makeLayout(slotCount: slotCount)
            let canvasHalf = layout.totalDiameter / 2
            let slot3 = outerSlotClosest(to: 0, in: layout)
            let slot9 = outerSlotClosest(to: .pi, in: layout)

            let raw3 = RadialView.labelCenter(
                forSlot: slot3,
                chipHalfW: 50,
                chipHalfH: 14,
                rimGap: 8,
                layout: layout,
                singleRingLabelRadius: singleRingLabelRadius
            )
            let raw9 = RadialView.labelCenter(
                forSlot: slot9,
                chipHalfW: 50,
                chipHalfH: 14,
                rimGap: 8,
                layout: layout,
                singleRingLabelRadius: singleRingLabelRadius
            )

            // Baseline with nil visibleBounds: unshifted and narrower than 220pt near 3/9 o'clock.
            let nil3 = RadialView.clampedLabelLayout(
                center: raw3,
                canvasHalf: canvasHalf,
                visibleBounds: nil,
                baseMaxWidth: baseMaxWidth
            )
            let nil9 = RadialView.clampedLabelLayout(
                center: raw9,
                canvasHalf: canvasHalf,
                visibleBounds: nil,
                baseMaxWidth: baseMaxWidth
            )
            XCTAssertEqual(nil3.center.x, raw3.x, accuracy: accuracy, "n=\(slotCount)")
            XCTAssertEqual(nil9.center.x, raw9.x, accuracy: accuracy, "n=\(slotCount)")
            XCTAssertLessThan(nil3.maxWidth, baseMaxWidth, "n=\(slotCount) 3 o'clock should be canvas-capped when unshifted")
            XCTAssertLessThan(nil9.maxWidth, baseMaxWidth, "n=\(slotCount) 9 o'clock should be canvas-capped when unshifted")

            // Right-edge summon: right overhang clipped at +180.
            let rightEdgeVisible = CGRect(
                x: -canvasHalf,
                y: -canvasHalf,
                width: canvasHalf + 180,
                height: canvasHalf * 2
            )
            let rightLeftBound = -canvasHalf + edgeMargin
            let rightRightBound = 180 - edgeMargin

            let clamped3Right = RadialView.clampedLabelLayout(
                center: raw3,
                canvasHalf: canvasHalf,
                visibleBounds: rightEdgeVisible,
                baseMaxWidth: baseMaxWidth
            )
            XCTAssertEqual(
                clamped3Right.maxWidth,
                baseMaxWidth,
                accuracy: accuracy,
                "n=\(slotCount) 3 o'clock should recover full 220pt width at right screen edge"
            )
            XCTAssertLessThan(clamped3Right.center.x, raw3.x, "n=\(slotCount) 3 o'clock must shift inward")
            XCTAssertGreaterThanOrEqual(clamped3Right.center.x - clamped3Right.maxWidth / 2, rightLeftBound - accuracy)
            XCTAssertLessThanOrEqual(clamped3Right.center.x + clamped3Right.maxWidth / 2, rightRightBound + accuracy)
            XCTAssertEqual(clamped3Right.center.x + clamped3Right.maxWidth / 2, rightRightBound, accuracy: accuracy)

            // Opposite 9 o'clock slot is NOT horizontally clipped on a right-edge summon: stays unshifted.
            let clamped9Right = RadialView.clampedLabelLayout(
                center: raw9,
                canvasHalf: canvasHalf,
                visibleBounds: rightEdgeVisible,
                baseMaxWidth: baseMaxWidth
            )
            XCTAssertEqual(
                clamped9Right.center.x,
                raw9.x,
                accuracy: accuracy,
                "n=\(slotCount) opposite 9 o'clock slot must stay unshifted on right-edge summon"
            )
            XCTAssertEqual(
                clamped9Right.maxWidth,
                nil9.maxWidth,
                accuracy: accuracy,
                "n=\(slotCount) opposite 9 o'clock slot must retain its unshifted canvas cap"
            )

            // Left-edge summon: left overhang clipped at -180.
            let leftEdgeVisible = CGRect(
                x: -180,
                y: -canvasHalf,
                width: canvasHalf + 180,
                height: canvasHalf * 2
            )
            let leftLeftBound = -180 + edgeMargin
            let leftRightBound = canvasHalf - edgeMargin

            let clamped9Left = RadialView.clampedLabelLayout(
                center: raw9,
                canvasHalf: canvasHalf,
                visibleBounds: leftEdgeVisible,
                baseMaxWidth: baseMaxWidth
            )
            XCTAssertEqual(
                clamped9Left.maxWidth,
                baseMaxWidth,
                accuracy: accuracy,
                "n=\(slotCount) 9 o'clock should recover full 220pt width at left screen edge"
            )
            XCTAssertGreaterThan(clamped9Left.center.x, raw9.x, "n=\(slotCount) 9 o'clock must shift inward")
            XCTAssertGreaterThanOrEqual(clamped9Left.center.x - clamped9Left.maxWidth / 2, leftLeftBound - accuracy)
            XCTAssertLessThanOrEqual(clamped9Left.center.x + clamped9Left.maxWidth / 2, leftRightBound + accuracy)
            XCTAssertEqual(clamped9Left.center.x - clamped9Left.maxWidth / 2, leftLeftBound, accuracy: accuracy)

            // Opposite 3 o'clock slot is NOT horizontally clipped on a left-edge summon: stays unshifted.
            let clamped3Left = RadialView.clampedLabelLayout(
                center: raw3,
                canvasHalf: canvasHalf,
                visibleBounds: leftEdgeVisible,
                baseMaxWidth: baseMaxWidth
            )
            XCTAssertEqual(
                clamped3Left.center.x,
                raw3.x,
                accuracy: accuracy,
                "n=\(slotCount) opposite 3 o'clock slot must stay unshifted on left-edge summon"
            )
            XCTAssertEqual(
                clamped3Left.maxWidth,
                nil3.maxWidth,
                accuracy: accuracy,
                "n=\(slotCount) opposite 3 o'clock slot must retain its unshifted canvas cap"
            )
        }
    }

    func test_clampedLabelLayout_topOnlyEdgeSummonDoesNotShiftOrExpandSideSlotsDespiteRounding() {
        let layout = makeLayout(slotCount: 36)
        let canvasHalf = layout.totalDiameter / 2
        let topEdgeVisible = CGRect(x: -canvasHalf, y: -190, width: canvasHalf * 2, height: canvasHalf + 190)

        for slotID in 0..<36 {
            let raw = RadialView.labelCenter(
                forSlot: slotID,
                chipHalfW: 50,
                chipHalfH: 14,
                rimGap: 8,
                layout: layout,
                singleRingLabelRadius: 226
            )
            let baseline = RadialView.clampedLabelLayout(
                center: raw,
                canvasHalf: canvasHalf,
                visibleBounds: nil,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth
            )
            let topClamped = RadialView.clampedLabelLayout(
                center: raw,
                canvasHalf: canvasHalf,
                visibleBounds: topEdgeVisible,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth
            )
            XCTAssertEqual(topClamped.center.x, baseline.center.x, accuracy: accuracy, "slot=\(slotID)")
            XCTAssertEqual(topClamped.maxWidth, baseline.maxWidth, accuracy: accuracy, "slot=\(slotID)")
        }
    }

    func test_clampedLabelLayout_handlesIntermediateNarrowAndCornerVisibleBounds() {
        let canvasHalf: CGFloat = 330
        let baseMaxWidth = HaloUI.Geometry.labelMaxWidth // 220
        let minWidth: CGFloat = 88
        let edgeMargin: CGFloat = 8
        let slot3Center = CGPoint(x: 248, y: 0)

        // 1. Intermediate visibleSpan (160pt: between 88pt minWidth and 220pt baseMaxWidth).
        //    [-40, +136] inset by 8 -> [-32, +128], span = 160.
        let mediumVisible = CGRect(x: -40, y: -canvasHalf, width: 176, height: canvasHalf * 2)
        let medium = RadialView.clampedLabelLayout(
            center: slot3Center,
            canvasHalf: canvasHalf,
            visibleBounds: mediumVisible,
            baseMaxWidth: baseMaxWidth,
            minWidth: minWidth,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(medium.maxWidth, 160, accuracy: accuracy)
        XCTAssertEqual(medium.center.x, 48, accuracy: accuracy)
        XCTAssertEqual(medium.center.x - medium.maxWidth / 2, -32, accuracy: accuracy)
        XCTAssertEqual(medium.center.x + medium.maxWidth / 2, 128, accuracy: accuracy)

        // 2. Narrow visibleBounds (width = 60 -> visibleSpan = 44 < 88 minWidth):
        //    clamps width to minWidth (88) and centers at midpoint of [leftBound, rightBound].
        let narrowVisible = CGRect(x: -30, y: -canvasHalf, width: 60, height: canvasHalf * 2)
        let narrow = RadialView.clampedLabelLayout(
            center: slot3Center,
            canvasHalf: canvasHalf,
            visibleBounds: narrowVisible,
            baseMaxWidth: baseMaxWidth,
            minWidth: minWidth,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(narrow.maxWidth, minWidth, accuracy: accuracy)
        XCTAssertEqual(narrow.center.x, 0, accuracy: accuracy)

        // 3. Corner clipping (right + top corner, slot near upper-right where canvasAvailable < 220):
        //    recovers full 220pt width horizontally while simultaneously clamping Y within top edge.
        let rightTopVisible = CGRect(x: -canvasHalf, y: -190, width: canvasHalf + 180, height: canvasHalf + 190)
        let upperRight = CGPoint(x: 248, y: 210)
        let chipHalfH: CGFloat = 22
        let corner = RadialView.clampedLabelLayout(
            center: upperRight,
            canvasHalf: canvasHalf,
            visibleBounds: rightTopVisible,
            baseMaxWidth: baseMaxWidth,
            minWidth: minWidth,
            edgeMargin: edgeMargin,
            chipHalfHeight: chipHalfH
        )
        XCTAssertEqual(corner.maxWidth, baseMaxWidth, accuracy: accuracy)
        XCTAssertEqual(corner.center.x, (180 - edgeMargin) - baseMaxWidth / 2, accuracy: accuracy)
        XCTAssertEqual(corner.center.y, (190 - edgeMargin) - chipHalfH, accuracy: accuracy)
        XCTAssertGreaterThanOrEqual(corner.center.x - corner.maxWidth / 2, -canvasHalf + edgeMargin - accuracy)
        XCTAssertLessThanOrEqual(corner.center.x + corner.maxWidth / 2, 180 - edgeMargin + accuracy)
        XCTAssertLessThanOrEqual(corner.center.y + chipHalfH, 190 - edgeMargin + accuracy)

        // 4. Corner clipping (left + bottom corner, symmetric check).
        let leftBottomVisible = CGRect(x: -180, y: -canvasHalf, width: canvasHalf + 180, height: canvasHalf + 190)
        let lowerLeft = CGPoint(x: -248, y: -210)
        let leftBottom = RadialView.clampedLabelLayout(
            center: lowerLeft,
            canvasHalf: canvasHalf,
            visibleBounds: leftBottomVisible,
            baseMaxWidth: baseMaxWidth,
            minWidth: minWidth,
            edgeMargin: edgeMargin,
            chipHalfHeight: chipHalfH
        )
        XCTAssertEqual(leftBottom.maxWidth, baseMaxWidth, accuracy: accuracy)
        XCTAssertEqual(leftBottom.center.x, (-180 + edgeMargin) + baseMaxWidth / 2, accuracy: accuracy)
        XCTAssertEqual(leftBottom.center.y, (-190 + edgeMargin) + chipHalfH, accuracy: accuracy)
        XCTAssertGreaterThanOrEqual(leftBottom.center.x - leftBottom.maxWidth / 2, -180 + edgeMargin - accuracy)
        XCTAssertLessThanOrEqual(leftBottom.center.x + leftBottom.maxWidth / 2, canvasHalf - edgeMargin + accuracy)
        XCTAssertGreaterThanOrEqual(leftBottom.center.y - chipHalfH, -190 + edgeMargin - accuracy)
    }
}
