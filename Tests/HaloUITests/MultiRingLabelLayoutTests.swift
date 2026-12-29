import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

@MainActor
final class MultiRingLabelLayoutTests: XCTestCase {
    private let haloDiameters: [CGFloat] = [280, 380, 440]
    private let iconSizes: [CGFloat] = [36, 48, 64]

    private func makeLayout(
        slotCount: Int,
        haloDiameter: CGFloat,
        iconSize: CGFloat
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

    func test_multiRingLabelCenter_clearsOuterRingAndProfileTabBarAcrossAllSlotCountsAndWheelSizes() {
        let chipHalfW: CGFloat = 50
        let chipHalfH: CGFloat = 14
        let subtitleChipHalfH: CGFloat = 20
        let rimGap: CGFloat = 8

        for haloDiameter in haloDiameters {
            let singleRingLabelRadius = haloDiameter / 2 + 36
            for iconSize in iconSizes {
                for slotCount in 13...36 {
                    let layout = makeLayout(
                        slotCount: slotCount,
                        haloDiameter: haloDiameter,
                        iconSize: iconSize
                    )
                    XCTAssertTrue(
                        layout.isMultiRing,
                        "Expected multi-ring layout for slotCount=\(slotCount)"
                    )

                    let profileTabBarInnerEdge = layout.totalDiameter / 2 - 38 - 36
                    let canvasHalf = layout.totalDiameter / 2
                    let botanicalTipRadius = layout.visibleOuterRadius * 1.02

                    for slotID in 0..<slotCount {
                        let center = RadialView.labelCenter(
                            forSlot: slotID,
                            chipHalfW: chipHalfW,
                            chipHalfH: chipHalfH,
                            rimGap: rimGap,
                            layout: layout,
                            singleRingLabelRadius: singleRingLabelRadius
                        )
                        let context = "halo=\(haloDiameter) icon=\(iconSize) n=\(slotCount) slot=\(slotID)"
                        XCTAssertTrue(center.x.isFinite && center.y.isFinite, context)

                        let angle = layout.bearingRadians(forSlot: slotID)
                        let bearingRad = .pi / 2 - angle
                        let proj = chipHalfW * CGFloat(abs(sin(bearingRad)))
                            + chipHalfH * CGFloat(abs(cos(bearingRad)))
                        let centerRadius = hypot(center.x, center.y)

                        // 1. Every slot's inner edge strictly clears botanical 1.02 outer tips.
                        let innerEdge = centerRadius - proj
                        XCTAssertGreaterThan(
                            innerEdge,
                            botanicalTipRadius,
                            "Inner edge must clear 1.02 * visibleOuterRadius (\(context))"
                        )

                        // 2. Vertical outer edge (including subtitle height) clears ProfileTabBar
                        //    inner edge (`totalDiameter / 2 - 38 - 36`). Cardinal 12/6 o'clock slots
                        //    keep >= 18pt clearance; every slot at any angle keeps >= 16pt positive clearance.
                        let verticalClearance = profileTabBarInnerEdge - (abs(center.y) + subtitleChipHalfH)
                        let isCardinalVertical = abs(cos(angle)) < 0.001
                        let minVerticalClearance: CGFloat = isCardinalVertical ? 18.0 : 16.0
                        XCTAssertGreaterThanOrEqual(
                            verticalClearance,
                            minVerticalClearance,
                            "Vertical chip edge must clear ProfileTabBar by >= \(minVerticalClearance)pt (got \(verticalClearance), \(context))"
                        )

                        // 3. Horizontal distance from label center to canvas boundary is >= 75pt
                        //    (including 3 o'clock / 9 o'clock slots, up from 42pt previously).
                        let horizontalEdgeDistance = canvasHalf - abs(center.x)
                        XCTAssertGreaterThanOrEqual(
                            horizontalEdgeDistance,
                            75.0,
                            "Horizontal distance to canvas edge must be >= 75pt (got \(horizontalEdgeDistance), \(context))"
                        )
                    }
                }
            }
        }
    }

    func test_singleRingLabelCenter_preservesExactLegacyPlacement() {
        let chipConfigs: [(w: CGFloat, h: CGFloat, gap: CGFloat)] = [
            (50, 14, 8), // labelChip
            (38, 10, 6), // compactSlotLabel
        ]

        for haloDiameter in haloDiameters {
            let singleRingLabelRadius = haloDiameter / 2 + 36
            for iconSize in iconSizes {
                for slotCount in 1...12 {
                    let layout = makeLayout(
                        slotCount: slotCount,
                        haloDiameter: haloDiameter,
                        iconSize: iconSize
                    )
                    XCTAssertFalse(
                        layout.isMultiRing,
                        "Expected single-ring layout for slotCount=\(slotCount)"
                    )

                    for config in chipConfigs {
                        for slotID in 0..<slotCount {
                            let actual = RadialView.labelCenter(
                                forSlot: slotID,
                                chipHalfW: config.w,
                                chipHalfH: config.h,
                                rimGap: config.gap,
                                layout: layout,
                                singleRingLabelRadius: singleRingLabelRadius
                            )

                            // Exact legacy single-ring formula.
                            let angle = layout.bearingRadians(forSlot: slotID)
                            let bearingRad = .pi / 2 - angle
                            let proj = config.w * CGFloat(abs(sin(bearingRad)))
                                + config.h * CGFloat(abs(cos(bearingRad)))
                            let innerEdgeRadius = layout.discDiameter / 2 + config.gap + proj
                            let expectedRadius = max(singleRingLabelRadius, innerEdgeRadius)
                            let expected = CGPoint(
                                x: CGFloat(cos(angle)) * expectedRadius,
                                y: CGFloat(sin(angle)) * expectedRadius
                            )

                            XCTAssertEqual(actual.x, expected.x, accuracy: 0.001)
                            XCTAssertEqual(actual.y, expected.y, accuracy: 0.001)
                        }
                    }
                }
            }
        }
    }

    func test_labelCenter_sanitizesNonFiniteInputs() {
        let multiLayout = makeLayout(slotCount: 18, haloDiameter: 380, iconSize: 48)
        let singleLayout = makeLayout(slotCount: 8, haloDiameter: 380, iconSize: 48)
        let degenerateMultiLayout = RadialRingLayout(
            slotCount: 13,
            rings: multiLayout.rings,
            deadzoneRadius: .nan,
            visibleOuterRadius: .infinity,
            discDiameter: -.infinity,
            totalDiameter: .nan,
            ringGap: .nan
        )

        let badScalars: [CGFloat] = [.nan, .infinity, -.infinity, -50, .greatestFiniteMagnitude]
        for layout in [multiLayout, singleLayout, degenerateMultiLayout] {
            for bad in badScalars {
                let p1 = RadialView.labelCenter(
                    forSlot: 0,
                    chipHalfW: bad,
                    chipHalfH: 14,
                    rimGap: 8,
                    layout: layout,
                    singleRingLabelRadius: 226
                )
                let p2 = RadialView.labelCenter(
                    forSlot: 3,
                    chipHalfW: 50,
                    chipHalfH: bad,
                    rimGap: bad,
                    layout: layout,
                    singleRingLabelRadius: bad
                )
                XCTAssertTrue(p1.x.isFinite && p1.y.isFinite, "p1 must be finite for bad=\(bad)")
                XCTAssertTrue(p2.x.isFinite && p2.y.isFinite, "p2 must be finite for bad=\(bad)")
            }
        }
    }

    func test_clampedLabelLayout_fitsCanvasAcrossAllWheelSizesIconSizesAndSlotCounts() {
        let baseLabelMaxWidth = HaloUI.Geometry.labelMaxWidth
        let labelMinWidth: CGFloat = 88
        let labelEdgeMargin: CGFloat = 8

        let compactMaxWidth: CGFloat = 94
        let compactMinWidth: CGFloat = 56
        let compactEdgeMargin: CGFloat = 6

        for haloDiameter in haloDiameters {
            let singleRingLabelRadius = haloDiameter / 2 + 36
            for iconSize in iconSizes {
                for slotCount in 1...36 {
                    let layout = makeLayout(
                        slotCount: slotCount,
                        haloDiameter: haloDiameter,
                        iconSize: iconSize
                    )
                    let canvasHalf = layout.totalDiameter / 2

                    for slotID in 0..<slotCount {
                        let context = "halo=\(haloDiameter) icon=\(iconSize) n=\(slotCount) slot=\(slotID)"
                        let angle = layout.bearingRadians(forSlot: slotID)
                        let isCardinalVertical = abs(cos(angle)) < 0.001

                        // 1. Hover labelChip stays strictly inside [-canvasHalf + 8, +canvasHalf - 8].
                        let rawCenter = RadialView.labelCenter(
                            forSlot: slotID,
                            chipHalfW: 50,
                            chipHalfH: 14,
                            rimGap: 8,
                            layout: layout,
                            singleRingLabelRadius: singleRingLabelRadius
                        )
                        let clamped = RadialView.clampedLabelLayout(
                            center: rawCenter,
                            canvasHalf: canvasHalf,
                            visibleBounds: nil,
                            baseMaxWidth: baseLabelMaxWidth,
                            minWidth: labelMinWidth,
                            edgeMargin: labelEdgeMargin
                        )

                        XCTAssertEqual(clamped.center.x, rawCenter.x, accuracy: 0.001, context)
                        XCTAssertEqual(clamped.center.y, rawCenter.y, accuracy: 0.001, context)
                        XCTAssertGreaterThanOrEqual(clamped.maxWidth, labelMinWidth, context)
                        XCTAssertLessThanOrEqual(clamped.maxWidth, baseLabelMaxWidth, context)
                        XCTAssertGreaterThanOrEqual(
                            clamped.center.x - clamped.maxWidth / 2,
                            -canvasHalf + labelEdgeMargin - 0.001,
                            "Left edge of labelChip clipped canvas (\(context))"
                        )
                        XCTAssertLessThanOrEqual(
                            clamped.center.x + clamped.maxWidth / 2,
                            canvasHalf - labelEdgeMargin + 0.001,
                            "Right edge of labelChip clipped canvas (\(context))"
                        )
                        if isCardinalVertical {
                            XCTAssertEqual(
                                clamped.maxWidth,
                                baseLabelMaxWidth,
                                accuracy: 0.001,
                                "12/6 o'clock must preserve full 220pt maxWidth (\(context))"
                            )
                        }

                        // 2. Resting compactSlotLabel fits strictly inside [-canvasHalf + 6, +canvasHalf - 6].
                        let compactRaw = RadialView.labelCenter(
                            forSlot: slotID,
                            chipHalfW: 38,
                            chipHalfH: 10,
                            rimGap: 6,
                            layout: layout,
                            singleRingLabelRadius: singleRingLabelRadius
                        )
                        let compactClamped = RadialView.clampedLabelLayout(
                            center: compactRaw,
                            canvasHalf: canvasHalf,
                            visibleBounds: nil,
                            baseMaxWidth: compactMaxWidth,
                            minWidth: compactMinWidth,
                            edgeMargin: compactEdgeMargin
                        )

                        XCTAssertEqual(compactClamped.center.x, compactRaw.x, accuracy: 0.001, context)
                        XCTAssertEqual(compactClamped.center.y, compactRaw.y, accuracy: 0.001, context)
                        XCTAssertGreaterThanOrEqual(compactClamped.maxWidth, compactMinWidth, context)
                        XCTAssertLessThanOrEqual(compactClamped.maxWidth, compactMaxWidth, context)
                        XCTAssertGreaterThanOrEqual(
                            compactClamped.center.x - compactClamped.maxWidth / 2,
                            -canvasHalf + compactEdgeMargin - 0.001,
                            "Left edge of compactSlotLabel clipped canvas (\(context))"
                        )
                        XCTAssertLessThanOrEqual(
                            compactClamped.center.x + compactClamped.maxWidth / 2,
                            canvasHalf - compactEdgeMargin + 0.001,
                            "Right edge of compactSlotLabel clipped canvas (\(context))"
                        )
                    }
                }
            }
        }
    }

    func test_clampedLabelLayout_shiftsInwardForScreenEdgeVisibleBoundsAndLeavesNilUntouched() {
        let layout = makeLayout(slotCount: 8, haloDiameter: 380, iconSize: 48)
        let canvasHalf = layout.totalDiameter / 2 // 330
        let singleRingLabelRadius: CGFloat = 380 / 2 + 36 // 226
        let edgeMargin: CGFloat = 8

        let slot12 = RadialView.labelCenter(
            forSlot: 0, chipHalfW: 50, chipHalfH: 14, rimGap: 8,
            layout: layout, singleRingLabelRadius: singleRingLabelRadius
        )
        let slot3 = RadialView.labelCenter(
            forSlot: 2, chipHalfW: 50, chipHalfH: 14, rimGap: 8,
            layout: layout, singleRingLabelRadius: singleRingLabelRadius
        )
        let slot9 = RadialView.labelCenter(
            forSlot: 6, chipHalfW: 50, chipHalfH: 14, rimGap: 8,
            layout: layout, singleRingLabelRadius: singleRingLabelRadius
        )

        // visibleBounds == nil keeps center identical and shrinks 3/9 o'clock cleanly to 148pt.
        let nilResult12 = RadialView.clampedLabelLayout(
            center: slot12,
            canvasHalf: canvasHalf,
            visibleBounds: nil,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth
        )
        XCTAssertEqual(nilResult12.center.x, slot12.x, accuracy: 0.001)
        XCTAssertEqual(nilResult12.center.y, slot12.y, accuracy: 0.001)
        XCTAssertEqual(nilResult12.maxWidth, 220, accuracy: 0.001)

        let nilResult3 = RadialView.clampedLabelLayout(
            center: slot3,
            canvasHalf: canvasHalf,
            visibleBounds: nil,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth
        )
        XCTAssertEqual(nilResult3.center.x, slot3.x, accuracy: 0.001)
        XCTAssertEqual(nilResult3.center.y, slot3.y, accuracy: 0.001)
        XCTAssertEqual(nilResult3.maxWidth, 148, accuracy: 0.01)

        // Right-edge summon: right portion of canvas (+180...+330) hangs off-screen.
        let rightEdgeVisible = CGRect(x: -canvasHalf, y: -canvasHalf, width: canvasHalf + 180, height: canvasHalf * 2)
        let rightLeftBound = max(-canvasHalf, rightEdgeVisible.minX) + edgeMargin
        let rightRightBound = min(canvasHalf, rightEdgeVisible.maxX) - edgeMargin

        for slotID in 0..<8 {
            let raw = RadialView.labelCenter(
                forSlot: slotID, chipHalfW: 50, chipHalfH: 14, rimGap: 8,
                layout: layout, singleRingLabelRadius: singleRingLabelRadius
            )
            let clamped = RadialView.clampedLabelLayout(
                center: raw,
                canvasHalf: canvasHalf,
                visibleBounds: rightEdgeVisible,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth
            )
            XCTAssertEqual(clamped.center.y, raw.y, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(clamped.center.x - clamped.maxWidth / 2, rightLeftBound - 0.001)
            XCTAssertLessThanOrEqual(clamped.center.x + clamped.maxWidth / 2, rightRightBound + 0.001)
            if slotID == 2 {
                XCTAssertLessThan(clamped.center.x, raw.x, "3 o'clock chip must shift inward on right-edge summon")
            }
            if slotID == 0 {
                XCTAssertEqual(clamped.center.x, raw.x, accuracy: 0.001, "12 o'clock chip fits without shifting")
                XCTAssertEqual(clamped.maxWidth, 220, accuracy: 0.001)
            }
        }

        // Left-edge summon: left portion of canvas (-330...-180) hangs off-screen.
        let leftEdgeVisible = CGRect(x: -180, y: -canvasHalf, width: canvasHalf + 180, height: canvasHalf * 2)
        let leftLeftBound = max(-canvasHalf, leftEdgeVisible.minX) + edgeMargin
        let leftRightBound = min(canvasHalf, leftEdgeVisible.maxX) - edgeMargin

        for slotID in 0..<8 {
            let raw = RadialView.labelCenter(
                forSlot: slotID, chipHalfW: 50, chipHalfH: 14, rimGap: 8,
                layout: layout, singleRingLabelRadius: singleRingLabelRadius
            )
            let clamped = RadialView.clampedLabelLayout(
                center: raw,
                canvasHalf: canvasHalf,
                visibleBounds: leftEdgeVisible,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth
            )
            XCTAssertEqual(clamped.center.y, raw.y, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(clamped.center.x - clamped.maxWidth / 2, leftLeftBound - 0.001)
            XCTAssertLessThanOrEqual(clamped.center.x + clamped.maxWidth / 2, leftRightBound + 0.001)
            if slotID == 6 {
                XCTAssertGreaterThan(clamped.center.x, raw.x, "9 o'clock chip must shift inward on left-edge summon")
            }
        }

        // Narrow visibleBounds (smaller than minWidth) centers cleanly without inverting bounds.
        let narrowVisible = CGRect(x: -30, y: -canvasHalf, width: 60, height: canvasHalf * 2)
        let narrowResult = RadialView.clampedLabelLayout(
            center: slot9,
            canvasHalf: canvasHalf,
            visibleBounds: narrowVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth
        )
        XCTAssertEqual(narrowResult.center.x, 0, accuracy: 0.001)
        XCTAssertEqual(narrowResult.maxWidth, 88, accuracy: 0.001)

        // canvasHalf <= edgeMargin clamps cleanly to min(baseMaxWidth, minWidth).
        let tinyCanvas = RadialView.clampedLabelLayout(
            center: .zero,
            canvasHalf: 6,
            visibleBounds: nil,
            baseMaxWidth: 220,
            minWidth: 88,
            edgeMargin: 8
        )
        XCTAssertEqual(tinyCanvas.maxWidth, 88, accuracy: 0.001)
        let smallerBase = RadialView.clampedLabelLayout(
            center: .zero,
            canvasHalf: 6,
            visibleBounds: nil,
            baseMaxWidth: 50,
            minWidth: 88,
            edgeMargin: 8
        )
        XCTAssertEqual(smallerBase.maxWidth, 50, accuracy: 0.001)
    }

    func test_clampedLabelLayout_sanitizesNonFiniteAndNegativeInputs() {
        let badScalars: [CGFloat] = [
            .nan,
            .infinity,
            -.infinity,
            -50,
            0,
            .greatestFiniteMagnitude,
            -.greatestFiniteMagnitude,
        ]
        let badRects: [CGRect?] = [
            nil,
            .null,
            .infinite,
            .zero,
            CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
            CGRect(x: 0, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: -100, y: -100, width: -50, height: 200),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: 100, height: 100),
            CGRect(x: CGFloat(-1e300), y: CGFloat(-1e300), width: CGFloat(2e300), height: CGFloat(2e300)),
        ]

        for bad in badScalars {
            for rect in badRects {
                let r1 = RadialView.clampedLabelLayout(
                    center: CGPoint(x: bad, y: bad),
                    canvasHalf: 330,
                    visibleBounds: rect,
                    baseMaxWidth: 220,
                    minWidth: 88,
                    edgeMargin: 8
                )
                XCTAssertTrue(r1.center.x.isFinite && r1.center.y.isFinite, "r1 center must be finite for bad=\(bad)")
                XCTAssertTrue(r1.maxWidth.isFinite && r1.maxWidth >= 0, "r1 maxWidth must be finite non-negative for bad=\(bad)")

                let r2 = RadialView.clampedLabelLayout(
                    center: CGPoint(x: 248, y: 0),
                    canvasHalf: bad,
                    visibleBounds: rect,
                    baseMaxWidth: bad,
                    minWidth: bad,
                    edgeMargin: bad
                )
                XCTAssertTrue(r2.center.x.isFinite && r2.center.y.isFinite, "r2 center must be finite for bad=\(bad)")
                XCTAssertTrue(r2.maxWidth.isFinite && r2.maxWidth >= 0, "r2 maxWidth must be finite non-negative for bad=\(bad)")
            }
        }
    }
}
