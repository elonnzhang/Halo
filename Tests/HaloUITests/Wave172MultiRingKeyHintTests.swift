import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

@MainActor
final class Wave172MultiRingKeyHintTests: XCTestCase {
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

    private func signedClearanceToDrawnIcon(
        point: CGPoint,
        iconCenter: CGPoint,
        iconSize: CGFloat,
        badgeRadius: CGFloat
    ) -> CGFloat {
        let iconHalf = max(14.0, iconSize - 6.0) * 0.5
        let dx = abs(point.x - iconCenter.x) - iconHalf
        let dy = abs(point.y - iconCenter.y) - iconHalf
        let boxDistance: CGFloat
        if dx > 0 || dy > 0 {
            boxDistance = hypot(max(dx, 0), max(dy, 0))
        } else {
            boxDistance = max(dx, dy)
        }
        return boxDistance - badgeRadius
    }

    private func shortestAngleDelta(_ a: Double, _ b: Double) -> Double {
        var delta = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        return delta
    }

    func test_multiRingKeyHintPlacement_clearsIconBandAndSectorWedgeAcrossFullSweep() throws {
        var worstClearance: CGFloat = .infinity
        var casesChecked = 0

        for haloDiameter in haloDiameters {
            let visibleOuter = haloDiameter / 2 * AppPreferences.visibleOuterFactor
            let singleRimRadius = visibleOuter - 10
            for iconSize in iconSizes {
                let defaultIconRadius = (AppPreferences.layoutDeadzoneDiameter / 2 + visibleOuter) / 2
                let singleHintFloor = defaultIconRadius + iconSize / 2 + 10

                for slotCount in 13...36 {
                    let layout = makeLayout(
                        slotCount: slotCount,
                        haloDiameter: haloDiameter,
                        iconSize: iconSize
                    )
                    XCTAssertTrue(layout.isMultiRing, "Expected multi-ring layout for n=\(slotCount)")

                    for highContrast in [false, true] {
                        let expectedRadius: CGFloat = highContrast ? 8.0 : 6.0

                        for slotID in 0..<min(12, slotCount) {
                            casesChecked += 1
                            let context = "halo=\(haloDiameter) icon=\(iconSize) n=\(slotCount) slot=\(slotID) hc=\(highContrast)"
                            let ring = try XCTUnwrap(layout.ring(forSlot: slotID), context)
                            let placement = RadialView.keyHintPlacement(
                                forSlot: slotID,
                                layout: layout,
                                center: .zero,
                                highContrast: highContrast,
                                singleRingRimRadius: singleRimRadius,
                                singleRingHintFloor: singleHintFloor
                            )

                            XCTAssertTrue(placement.center.x.isFinite && placement.center.y.isFinite, context)
                            XCTAssertTrue(placement.compactBadge, context)
                            XCTAssertEqual(placement.badgeRadius, expectedRadius, accuracy: 0.001, context)

                            // 1. Strictly inside concentric ring band [innerRadius + 1, outerRadius - 1].
                            let hintR = hypot(placement.center.x, placement.center.y)
                            XCTAssertGreaterThanOrEqual(
                                hintR - placement.badgeRadius,
                                ring.innerRadius + 1.0 - 0.001,
                                "KeyHint protruded across inner ring boundary (\(context))"
                            )
                            XCTAssertLessThanOrEqual(
                                hintR + placement.badgeRadius,
                                ring.outerRadius - 1.0 + 0.001,
                                "KeyHint protruded across outer ring boundary (\(context))"
                            )

                            // 2. Clearance >= 1.5pt from the slot's axis-aligned drawn icon box.
                            let iconCenter = layout.iconCenter(forSlot: slotID)
                            let clearance = signedClearanceToDrawnIcon(
                                point: placement.center,
                                iconCenter: iconCenter,
                                iconSize: ring.iconSize,
                                badgeRadius: placement.badgeRadius
                            )
                            worstClearance = min(worstClearance, clearance)
                            XCTAssertGreaterThanOrEqual(
                                clearance,
                                1.5,
                                "KeyHint overlapped or crowded icon (clearance=\(clearance), \(context))"
                            )

                            // 3. Strictly inside its own sector angular wedge (zero neighbor overlap).
                            let slotAngle = layout.bearingRadians(forSlot: slotID)
                            let hintAngle = atan2(Double(placement.center.y), Double(placement.center.x))
                            let angularOffset = abs(shortestAngleDelta(hintAngle, slotAngle))
                            let halfSlice = Double.pi / Double(ring.count)
                            XCTAssertLessThan(
                                angularOffset,
                                halfSlice,
                                "KeyHint escaped sector angular wedge (\(context))"
                            )
                            let distToWedgeEdge = hintR * CGFloat(sin(halfSlice - angularOffset))
                            XCTAssertGreaterThanOrEqual(
                                distToWedgeEdge,
                                placement.badgeRadius + 1.0 - 0.001,
                                "KeyHint badge encroached on sector boundary ray (dist=\(distToWedgeEdge), \(context))"
                            )
                        }
                    }
                }
            }
        }

        XCTAssertEqual(casesChecked, 3 * 3 * 24 * 2 * 12)
        XCTAssertGreaterThanOrEqual(worstClearance, 1.5)
    }

    func test_singleRingKeyHintPlacement_preservesExactLegacyFormula() {
        let testCenter = CGPoint(x: 120, y: -40)

        for haloDiameter in haloDiameters {
            let visibleOuter = haloDiameter / 2 * AppPreferences.visibleOuterFactor
            let singleRimRadius = visibleOuter - 10
            for iconSize in iconSizes {
                let defaultIconRadius = (AppPreferences.layoutDeadzoneDiameter / 2 + visibleOuter) / 2
                let singleHintFloor = defaultIconRadius + iconSize / 2 + 10
                let expectedRadius = max(singleRimRadius, singleHintFloor)

                for slotCount in 1...12 {
                    let layout = makeLayout(
                        slotCount: slotCount,
                        haloDiameter: haloDiameter,
                        iconSize: iconSize
                    )
                    XCTAssertFalse(layout.isMultiRing)

                    for highContrast in [false, true] {
                        for slotID in 0..<slotCount {
                            let placement = RadialView.keyHintPlacement(
                                forSlot: slotID,
                                layout: layout,
                                center: testCenter,
                                highContrast: highContrast,
                                singleRingRimRadius: singleRimRadius,
                                singleRingHintFloor: singleHintFloor
                            )

                            let legacyOffset = RadialGeometry.center(
                                of: slotID,
                                sectorCount: slotCount,
                                radius: expectedRadius
                            )
                            XCTAssertFalse(placement.compactBadge)
                            XCTAssertEqual(placement.badgeRadius, highContrast ? 10.0 : 6.0, accuracy: 0.001)
                            XCTAssertEqual(placement.center.x, testCenter.x + legacyOffset.x, accuracy: 0.001)
                            XCTAssertEqual(placement.center.y, testCenter.y + legacyOffset.y, accuracy: 0.001)
                        }
                    }
                }
            }
        }
    }

    func test_keyHintPlacement_handlesNonFiniteAndDegenerateInputsSafely() {
        let validMulti = makeLayout(slotCount: 18, haloDiameter: 380, iconSize: 48)
        let validSingle = makeLayout(slotCount: 8, haloDiameter: 380, iconSize: 48)

        let degenerateMulti = RadialRingLayout(
            slotCount: 13,
            rings: [
                RadialRing(
                    ringIndex: 0,
                    startIndex: 0,
                    count: 6,
                    innerRadius: .nan,
                    outerRadius: .infinity,
                    iconRadius: -.infinity,
                    iconSize: .nan,
                    gapDegrees: 1.0
                ),
                RadialRing(
                    ringIndex: 1,
                    startIndex: 6,
                    count: 7,
                    innerRadius: 120,
                    outerRadius: 100, // inverted band
                    iconRadius: 110,
                    iconSize: 48,
                    gapDegrees: 1.0
                ),
            ],
            deadzoneRadius: .nan,
            visibleOuterRadius: .infinity,
            discDiameter: .nan,
            totalDiameter: .nan,
            ringGap: .nan
        )

        let emptyLayout = RadialRingLayout(
            slotCount: 0,
            rings: [],
            deadzoneRadius: 56,
            visibleOuterRadius: 160,
            discDiameter: 380,
            totalDiameter: 660,
            ringGap: 0
        )

        let badPoints: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 0),
            CGPoint(x: 0, y: CGFloat.infinity),
            CGPoint(x: -CGFloat.infinity, y: CGFloat.nan),
            CGPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude),
        ]
        let badScalars: [CGFloat] = [.nan, .infinity, -.infinity, -40, .greatestFiniteMagnitude]

        for layout in [validMulti, validSingle, degenerateMulti, emptyLayout] {
            for slotIndex in [-1, 0, 6, 99] {
                for center in badPoints {
                    for scalar in badScalars {
                        for highContrast in [false, true] {
                            let result = RadialView.keyHintPlacement(
                                forSlot: slotIndex,
                                layout: layout,
                                center: center,
                                highContrast: highContrast,
                                singleRingRimRadius: scalar,
                                singleRingHintFloor: scalar
                            )
                            XCTAssertTrue(result.center.x.isFinite && result.center.y.isFinite)
                            XCTAssertTrue(result.badgeRadius.isFinite && result.badgeRadius > 0)
                        }
                    }
                }
            }
        }
    }
}
