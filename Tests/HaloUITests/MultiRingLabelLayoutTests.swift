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
}
