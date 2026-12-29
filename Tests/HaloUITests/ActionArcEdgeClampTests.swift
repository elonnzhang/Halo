import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

@MainActor
final class ActionArcEdgeClampTests: XCTestCase {
    private let edgeMargin: CGFloat = 8

    private func withDefaultPrefs(_ body: () -> Void) {
        let prefs = AppPreferences.shared
        let saved = (prefs.haloDiameter, prefs.iconSize, prefs.iconRadius, prefs.panelScale)
        defer {
            prefs.haloDiameter = saved.0
            prefs.iconSize = saved.1
            prefs.iconRadius = saved.2
            prefs.panelScale = saved.3
        }
        prefs.haloDiameter = AppPreferences.defaultHaloDiameter
        prefs.iconSize = AppPreferences.defaultIconSize
        prefs.iconRadius = prefs.defaultIconRadius
        prefs.panelScale = 1.0
        body()
    }

    private func makeArc(slotIndex: Int, chipCount: Int) -> ActiveArc {
        let base: [ArcChip] = [
            .builtin(.quit),
            .builtin(.fullscreenToggle),
            .builtin(.hide),
            .emptyCustom,
        ]
        var chips = Array(base.prefix(min(chipCount, base.count)))
        while chips.count < chipCount {
            chips.append(.emptyCustom)
        }
        return ActiveArc(
            slotIndex: slotIndex,
            bundleID: "com.test.edgeclamp",
            appName: "TestApp",
            chips: chips,
            appIsFullscreen: false,
            axGranted: true
        )
    }

    private func expectedSafeBounds(
        visibleBounds: CGRect,
        canvasDiameter: CGFloat,
        margin: CGFloat = 8
    ) -> (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let half = canvasDiameter / 2
        let left = max(-half, visibleBounds.minX)
        let right = min(half, visibleBounds.maxX)
        let bottom = max(-half, -visibleBounds.maxY)
        let top = min(half, -visibleBounds.minY)
        let d = ActionArcGeometry.chipDiameter
        let badgeReach = max(d / 2, d * 0.36 + 6.5)
        let leftInset = badgeReach + margin
        let rightInset = d / 2 + margin
        let topInset = badgeReach + margin
        let bottomInset = d / 2 + 11 + 9 + margin
        return (
            minX: left + leftInset,
            maxX: right - rightInset,
            minY: bottom + bottomInset,
            maxY: top - topInset
        )
    }

    // MARK: - 1. Parity when visibleBounds == nil

    func test_nilVisibleBounds_returnsZeroTranslationAndBitIdenticalCentersAndHits() {
        withDefaultPrefs {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let canvasDiameter = layout.totalDiameter
        let radius = ActionArcGeometry.arcRadius(for: layout)

        for chipCount in [4, 5, 6] {
            for slot in 0..<8 {
                let angle = ActionArcGeometry.slotAngle(slotIndex: slot, in: layout)
                let shift = ActionArcGeometry.arcGroupTranslation(
                    forSlotAngle: angle,
                    chipCount: chipCount,
                    radius: radius,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: nil
                )
                XCTAssertEqual(shift, .zero, "slot=\(slot) chips=\(chipCount)")

                for chip in 0..<chipCount {
                    let nominalLayout = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: chipCount
                    )
                    let withNilLayout = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: chipCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: nil
                    )
                    XCTAssertEqual(withNilLayout.x.bitPattern, nominalLayout.x.bitPattern)
                    XCTAssertEqual(withNilLayout.y.bitPattern, nominalLayout.y.bitPattern)

                    let nominalSector = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: slot,
                        sectorCount: 8,
                        chipCount: chipCount
                    )
                    let withNilSector = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: slot,
                        sectorCount: 8,
                        chipCount: chipCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: nil
                    )
                    XCTAssertEqual(withNilSector.x.bitPattern, nominalSector.x.bitPattern)
                    XCTAssertEqual(withNilSector.y.bitPattern, nominalSector.y.bitPattern)

                    XCTAssertEqual(
                        ActionArcGeometry.chipIndex(
                            forCenteredPoint: nominalLayout,
                            slotIndex: slot,
                            layout: layout,
                            chipCount: chipCount,
                            canvasDiameter: canvasDiameter,
                            visibleBounds: nil
                        ),
                        chip
                    )
                    XCTAssertEqual(
                        ActionArcGeometry.chipIndex(
                            forCenteredPoint: nominalSector,
                            slotIndex: slot,
                            sectorCount: 8,
                            chipCount: chipCount,
                            canvasDiameter: canvasDiameter,
                            visibleBounds: nil
                        ),
                        chip
                    )
                }
            }
        }
        }
    }

    // MARK: - 2. Rigid-body clamping across edges and corner (4-chip and 6-chip)

    func test_edgeAndCornerClamping_preservesRigidGeometryClearsEnvelopeAndHitsEveryChip() {
        withDefaultPrefs {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let canvasDiameter = layout.totalDiameter
        let half = canvasDiameter / 2
        let radius = ActionArcGeometry.arcRadius(for: layout)

        // Visible bounds in SwiftUI center-origin y-down coordinates simulating
        // the wheel panel clipped against each screen edge / corner (keeping the
        // wheel disc on screen while the outer panel breathing margin clips).
        struct EdgeCase {
            let name: String
            let slotIndex: Int
            let visibleBounds: CGRect
            let expectNonZeroX: Bool
            let expectNonZeroY: Bool
        }

        let cases: [EdgeCase] = [
            // Right edge, 3 o'clock (slot 2): right side clipped to +190.
            EdgeCase(
                name: "right-edge-3-oclock",
                slotIndex: 2,
                visibleBounds: CGRect(x: -half, y: -half, width: half + 190, height: canvasDiameter),
                expectNonZeroX: true,
                expectNonZeroY: false
            ),
            // Left edge, 9 o'clock (slot 6): left side clipped to -190.
            EdgeCase(
                name: "left-edge-9-oclock",
                slotIndex: 6,
                visibleBounds: CGRect(x: -190, y: -half, width: half + 190, height: canvasDiameter),
                expectNonZeroX: true,
                expectNonZeroY: false
            ),
            // Top edge, 12 o'clock (slot 0): top clipped to y-down minY = -190 (math y-up maxY = +190).
            EdgeCase(
                name: "top-edge-12-oclock",
                slotIndex: 0,
                visibleBounds: CGRect(x: -half, y: -190, width: canvasDiameter, height: half + 190),
                expectNonZeroX: false,
                expectNonZeroY: true
            ),
            // Bottom edge, 6 o'clock (slot 4): bottom clipped to y-down maxY = +190 (math y-up minY = -190).
            EdgeCase(
                name: "bottom-edge-6-oclock",
                slotIndex: 4,
                visibleBounds: CGRect(x: -half, y: -half, width: canvasDiameter, height: half + 190),
                expectNonZeroX: false,
                expectNonZeroY: true
            ),
            // Top-right corner, 1:30 / 45° (slot 1): right clipped to +190 and top clipped to y-down minY = -190.
            EdgeCase(
                name: "top-right-corner-45deg",
                slotIndex: 1,
                visibleBounds: CGRect(x: -half, y: -190, width: half + 190, height: half + 190),
                expectNonZeroX: true,
                expectNonZeroY: true
            ),
        ]

        for chipCount in [4, 6] {
            for edgeCase in cases {
                let context = "\(edgeCase.name) chips=\(chipCount)"
                let baseAngle = ActionArcGeometry.slotAngle(slotIndex: edgeCase.slotIndex, in: layout)
                let shift = ActionArcGeometry.arcGroupTranslation(
                    forSlotAngle: baseAngle,
                    chipCount: chipCount,
                    radius: radius,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: edgeCase.visibleBounds,
                    edgeMargin: edgeMargin
                )

                if edgeCase.expectNonZeroX {
                    XCTAssertNotEqual(shift.x, 0, accuracy: 0.5, "\(context): expected horizontal shift")
                }
                if edgeCase.expectNonZeroY {
                    XCTAssertNotEqual(shift.y, 0, accuracy: 0.5, "\(context): expected vertical shift")
                }

                let safe = expectedSafeBounds(
                    visibleBounds: edgeCase.visibleBounds,
                    canvasDiameter: canvasDiameter,
                    margin: edgeMargin
                )

                let nominalCenters = (0..<chipCount).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: edgeCase.slotIndex,
                        layout: layout,
                        chipCount: chipCount
                    )
                }
                let shiftedCenters = (0..<chipCount).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: edgeCase.slotIndex,
                        layout: layout,
                        chipCount: chipCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: edgeCase.visibleBounds
                    )
                }
                let shiftedSectorCenters = (0..<chipCount).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: edgeCase.slotIndex,
                        sectorCount: 8,
                        chipCount: chipCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: edgeCase.visibleBounds
                    )
                }

                // 1. Every shifted chip center lies strictly within the safe envelope
                //    (clearing disc, top-left digit badge, and bottom caption pill).
                for idx in 0..<chipCount {
                    let c = shiftedCenters[idx]
                    XCTAssertGreaterThanOrEqual(c.x, safe.minX - 1e-6, "\(context) chip \(idx) left")
                    XCTAssertLessThanOrEqual(c.x, safe.maxX + 1e-6, "\(context) chip \(idx) right")
                    XCTAssertGreaterThanOrEqual(c.y, safe.minY - 1e-6, "\(context) chip \(idx) bottom")
                    XCTAssertLessThanOrEqual(c.y, safe.maxY + 1e-6, "\(context) chip \(idx) top")

                    XCTAssertEqual(shiftedSectorCenters[idx].x, c.x, accuracy: 1e-6, "\(context) chip \(idx)")
                    XCTAssertEqual(shiftedSectorCenters[idx].y, c.y, accuracy: 1e-6, "\(context) chip \(idx)")
                }

                // 2. Rigid-body invariant: every pairwise chord distance matches the
                //    unshifted arc, guaranteeing zero overlap or angular distortion.
                for i in 0..<chipCount {
                    for j in (i + 1)..<chipCount {
                        let dNominal = hypot(
                            nominalCenters[i].x - nominalCenters[j].x,
                            nominalCenters[i].y - nominalCenters[j].y
                        )
                        let dShifted = hypot(
                            shiftedCenters[i].x - shiftedCenters[j].x,
                            shiftedCenters[i].y - shiftedCenters[j].y
                        )
                        XCTAssertEqual(
                            dShifted,
                            dNominal,
                            accuracy: 1e-6,
                            "\(context) pair (\(i),\(j)) chord distance drifted"
                        )
                    }
                }

                // 3. Hit-testing via both ActionArcGeometry.chipIndex and
                //    RadialView.arcChipIndex hits every shifted chip center accurately.
                let arc = makeArc(slotIndex: edgeCase.slotIndex, chipCount: chipCount)
                for scale in [CGFloat(1.0), CGFloat(0.85)] {
                    for idx in 0..<chipCount {
                        let c = shiftedCenters[idx]
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(
                                forCenteredPoint: c,
                                slotIndex: edgeCase.slotIndex,
                                layout: layout,
                                chipCount: chipCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: edgeCase.visibleBounds
                            ),
                            idx,
                            "\(context) ActionArcGeometry(layout) hit chip \(idx)"
                        )
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(
                                forCenteredPoint: c,
                                slotIndex: edgeCase.slotIndex,
                                sectorCount: 8,
                                chipCount: chipCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: edgeCase.visibleBounds
                            ),
                            idx,
                            "\(context) ActionArcGeometry(sectorCount) hit chip \(idx)"
                        )

                        // Convert math y-up center -> SwiftUI y-down gesture location.
                        let gestureLocation = CGPoint(
                            x: (c.x + canvasDiameter / 2) * scale,
                            y: (canvasDiameter / 2 - c.y) * scale
                        )
                        XCTAssertEqual(
                            RadialView.arcChipIndex(
                                atGestureLocation: gestureLocation,
                                for: arc,
                                layout: layout,
                                panelScale: scale,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: edgeCase.visibleBounds
                            ),
                            idx,
                            "\(context) RadialView.arcChipIndex scale=\(scale) hit chip \(idx)"
                        )
                    }
                }
            }
        }
        }
    }

    // MARK: - 3. Non-finite, empty, disjoint, and tiny bounds safety

    func test_nonFiniteEmptyAndTinyVisibleBounds_produceFiniteCoordinatesWithoutNaN() {
        withDefaultPrefs {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let canvasDiameter = layout.totalDiameter
        let radius = ActionArcGeometry.arcRadius(for: layout)

        let degenerateBounds: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
            CGRect(x: 0, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: -100, y: -100, width: CGFloat.nan, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: CGFloat.infinity),
            CGRect(x: -100, y: -100, width: 0, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: -50),
            // Disjoint from canvas [-330, +330]
            CGRect(x: 1000, y: 1000, width: 200, height: 200),
            // Tiny screen smaller than chip envelope insets (safeMin > safeMax)
            CGRect(x: -15, y: -15, width: 30, height: 30),
            // Very narrow vertical strip where groupSpan > safeSpan
            CGRect(x: -45, y: -180, width: 90, height: 360),
        ]

        for bounds in degenerateBounds {
            for chipCount in [4, 6] {
                let shift = ActionArcGeometry.arcGroupTranslation(
                    forSlotAngle: .pi / 4,
                    chipCount: chipCount,
                    radius: radius,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: bounds
                )
                XCTAssertTrue(shift.x.isFinite && shift.y.isFinite, "bounds=\(bounds)")

                for chip in 0..<chipCount {
                    let center = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: 1,
                        layout: layout,
                        chipCount: chipCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: bounds
                    )
                    XCTAssertTrue(center.x.isFinite && center.y.isFinite, "bounds=\(bounds) chip=\(chip)")
                }

                _ = ActionArcGeometry.chipIndex(
                    forCenteredPoint: CGPoint(x: 10, y: 10),
                    slotIndex: 1,
                    layout: layout,
                    chipCount: chipCount,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: bounds
                )
            }
        }

        // Invalid scalar arguments also return .zero cleanly.
        XCTAssertEqual(
            ActionArcGeometry.arcGroupTranslation(
                forSlotAngle: .nan,
                chipCount: 4,
                radius: radius,
                canvasDiameter: canvasDiameter,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200)
            ),
            .zero
        )
        XCTAssertEqual(
            ActionArcGeometry.arcGroupTranslation(
                forSlotAngle: 0,
                chipCount: 0,
                radius: radius,
                canvasDiameter: canvasDiameter,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200)
            ),
            .zero
        )
        XCTAssertEqual(
            ActionArcGeometry.arcGroupTranslation(
                forSlotAngle: 0,
                chipCount: 4,
                radius: .nan,
                canvasDiameter: canvasDiameter,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200)
            ),
            .zero
        )
        let badMarginShift = ActionArcGeometry.arcGroupTranslation(
            forSlotAngle: 0,
            chipCount: 4,
            radius: radius,
            canvasDiameter: canvasDiameter,
            visibleBounds: CGRect(x: -330, y: -330, width: 520, height: 660),
            edgeMargin: .nan
        )
        XCTAssertTrue(badMarginShift.x.isFinite && badMarginShift.y.isFinite)
        }
    }
}
