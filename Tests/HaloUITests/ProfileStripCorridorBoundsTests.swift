import CoreGraphics
import Foundation
import XCTest
import HaloCore
@testable import HaloUI

final class ProfileStripCorridorBoundsTests: XCTestCase {
    private let defaultDiscDiameter: CGFloat = 380
    private let defaultTotalDiameter: CGFloat = 660
    private let defaultDeadzoneRadius: CGFloat = 48
    private let defaultIconSize: CGFloat = 46
    private let defaultIconRadius: CGFloat = 114

    private func makeLayout(slotCount: Int) -> RadialRingLayout {
        RadialGeometry.ringLayout(
            slotCount: slotCount,
            baseDiscDiameter: defaultDiscDiameter,
            baseTotalDiameter: defaultTotalDiameter,
            deadzoneRadius: defaultDeadzoneRadius,
            baseIconSize: defaultIconSize,
            baseIconRadius: defaultIconRadius
        )
    }

    private func makePills(_ names: [String], includeAll: Bool = true) -> [ProfilePill] {
        var result: [ProfilePill] = []
        if includeAll {
            result.append(ProfilePill(id: GridProfile.id, name: "ALL", tint: nil))
        }
        for name in names {
            result.append(ProfilePill(id: UUID(), name: name, tint: nil))
        }
        return result
    }

    // MARK: - 1. Diagonal flicks stay live (8-slot and 12-slot, all edge anchors)

    func test_diagonalFlicks_8SlotAnd12Slot_returnFalseAcrossAnchors() {
        let pills = makePills(["Default", "Work", "Dev"])

        // 8-slot diagonal flicks: 45° / 135° (1:30 / 10:30) and 4:30 / 7:30 (-45° / -135°)
        let layout8 = makeLayout(slotCount: 8)
        let range8 = RadialGeometry.profileStripHorizontalBounds(
            pills: pills,
            canvasDiameter: layout8.totalDiameter,
            visibleBounds: nil
        )
        XCTAssertNotNil(range8)
        let bandInner8 = RadialGeometry.profileStripBandInnerRadius(
            canvasDiameter: layout8.totalDiameter,
            edgeAnchor: .none,
            visibleBounds: nil
        )

        for r in stride(from: CGFloat(226), through: 285, by: 10) {
            for angleDeg in [45.0, 135.0] {
                let rad = angleDeg * .pi / 180
                let pt = CGPoint(x: r * cos(rad), y: r * sin(rad))
                for anchor in [SummonEdgeAnchor.none, .bottom] {
                    XCTAssertFalse(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: pt,
                            edgeAnchor: anchor,
                            visibleOuterRadius: layout8.visibleOuterRadius,
                            profileCount: pills.count,
                            hasActiveArc: false,
                            stripHorizontalRange: range8,
                            stripBandInnerRadius: bandInner8
                        ),
                        "8-slot diagonal angle=\(angleDeg) r=\(r) anchor=\(anchor) must not trigger corridor"
                    )
                    // Legacy 4-arg fallback also clips diagonally.
                    XCTAssertFalse(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: pt,
                            edgeAnchor: anchor,
                            visibleOuterRadius: layout8.visibleOuterRadius,
                            profileCount: pills.count
                        ),
                        "8-slot legacy diagonal angle=\(angleDeg) r=\(r) anchor=\(anchor)"
                    )
                }

                // Mirrored lower diagonals (4:30 / 7:30) under .top anchor.
                let lowerPt = CGPoint(x: pt.x, y: -pt.y)
                let bandInnerTop8 = RadialGeometry.profileStripBandInnerRadius(
                    canvasDiameter: layout8.totalDiameter,
                    edgeAnchor: .top,
                    visibleBounds: nil
                )
                XCTAssertFalse(
                    RadialGeometry.isInProfileStripCorridor(
                        centeredPoint: lowerPt,
                        edgeAnchor: .top,
                        visibleOuterRadius: layout8.visibleOuterRadius,
                        profileCount: pills.count,
                        hasActiveArc: false,
                        stripHorizontalRange: range8,
                        stripBandInnerRadius: bandInnerTop8
                    ),
                    "8-slot .top lower diagonal angle=\(-angleDeg) r=\(r)"
                )
            }
        }

        // 12-slot diagonal flicks: 60° / 120° (1:00 / 11:00) and 5:00 / 7:00 (-60° / -120°)
        let layout12 = makeLayout(slotCount: 12)
        let range12 = RadialGeometry.profileStripHorizontalBounds(
            pills: pills,
            canvasDiameter: layout12.totalDiameter,
            visibleBounds: nil
        )
        XCTAssertNotNil(range12)
        let bandInner12 = RadialGeometry.profileStripBandInnerRadius(
            canvasDiameter: layout12.totalDiameter,
            edgeAnchor: .none,
            visibleBounds: nil
        )

        for r in stride(from: CGFloat(185), through: 280, by: 15) {
            for angleDeg in [60.0, 120.0] {
                let rad = angleDeg * .pi / 180
                let pt = CGPoint(x: r * cos(rad), y: r * sin(rad))
                for anchor in [SummonEdgeAnchor.none, .bottom] {
                    XCTAssertFalse(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: pt,
                            edgeAnchor: anchor,
                            visibleOuterRadius: layout12.visibleOuterRadius,
                            profileCount: pills.count,
                            hasActiveArc: false,
                            stripHorizontalRange: range12,
                            stripBandInnerRadius: bandInner12
                        ),
                        "12-slot diagonal angle=\(angleDeg) r=\(r) anchor=\(anchor) must not trigger corridor"
                    )
                }

                // Mirrored lower diagonals (5:00 / 7:00) under .top anchor.
                let lowerPt = CGPoint(x: pt.x, y: -pt.y)
                let bandInnerTop12 = RadialGeometry.profileStripBandInnerRadius(
                    canvasDiameter: layout12.totalDiameter,
                    edgeAnchor: .top,
                    visibleBounds: nil
                )
                XCTAssertFalse(
                    RadialGeometry.isInProfileStripCorridor(
                        centeredPoint: lowerPt,
                        edgeAnchor: .top,
                        visibleOuterRadius: layout12.visibleOuterRadius,
                        profileCount: pills.count,
                        hasActiveArc: false,
                        stripHorizontalRange: range12,
                        stripBandInnerRadius: bandInnerTop12
                    ),
                    "12-slot .top lower diagonal angle=\(-angleDeg) r=\(r)"
                )
            }
        }
    }

    // MARK: - 2. Straight 12 / 6 o'clock approach returns true

    func test_straightApproach_12And6OClock_returnsTrue() {
        let layout = makeLayout(slotCount: 8)
        let pills = makePills(["Default", "Work"])
        let range = RadialGeometry.profileStripHorizontalBounds(
            pills: pills,
            canvasDiameter: layout.totalDiameter,
            visibleBounds: nil
        )
        XCTAssertNotNil(range)

        for yOffset: CGFloat in [0.5, 16, 48, 100] {
            let depth = layout.visibleOuterRadius + yOffset
            for anchor in [SummonEdgeAnchor.none, .bottom] {
                let bandInner = RadialGeometry.profileStripBandInnerRadius(
                    canvasDiameter: layout.totalDiameter,
                    edgeAnchor: anchor,
                    visibleBounds: nil
                )
                XCTAssertTrue(
                    RadialGeometry.isInProfileStripCorridor(
                        centeredPoint: CGPoint(x: 0, y: depth),
                        edgeAnchor: anchor,
                        visibleOuterRadius: layout.visibleOuterRadius,
                        profileCount: pills.count,
                        hasActiveArc: false,
                        stripHorizontalRange: range,
                        stripBandInnerRadius: bandInner
                    ),
                    "12 o'clock straight approach y=\(depth) anchor=\(anchor)"
                )
            }

            let topBandInner = RadialGeometry.profileStripBandInnerRadius(
                canvasDiameter: layout.totalDiameter,
                edgeAnchor: .top,
                visibleBounds: nil
            )
            XCTAssertTrue(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: CGPoint(x: 0, y: -depth),
                    edgeAnchor: .top,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: pills.count,
                    hasActiveArc: false,
                    stripHorizontalRange: range,
                    stripBandInnerRadius: topBandInner
                ),
                "6 o'clock straight approach y=\(-depth) anchor=.top"
            )
        }
    }

    // MARK: - 3. Wide 7-profile bar protects outer pills in strip Y band (centered + edge-clamped)

    func test_wideSevenProfileBar_protectsOuterPillsInStripBandAndAllowsDiagonalsBelow() throws {
        let layout = makeLayout(slotCount: 8)
        let longNames = (1...7).map { String(format: "LongProfileName_%02d_Extra", $0) }
        let pills = makePills(longNames, includeAll: true)
        let canvasDiameter = layout.totalDiameter // 660

        // Unclamped centered wide bar spans ~[-322, +322] (+12pt padding).
        let centeredRange = try XCTUnwrap(
            RadialGeometry.profileStripHorizontalBounds(
                pills: pills,
                canvasDiameter: canvasDiameter,
                visibleBounds: nil
            )
        )
        let bandInner = RadialGeometry.profileStripBandInnerRadius(
            canvasDiameter: canvasDiameter,
            edgeAnchor: .none,
            visibleBounds: nil
        )
        let stripMidY = canvasDiameter / 2 - 38 - 18 // 274pt

        XCTAssertGreaterThan(stripMidY, bandInner)
        XCTAssertLessThanOrEqual(centeredRange.lowerBound, -300)
        XCTAssertGreaterThanOrEqual(centeredRange.upperBound, 300)

        // Outer pills on both ends are protected inside the strip Y band.
        for outerX: CGFloat in [-315, -260, -180, 0, 180, 260, 315] {
            XCTAssertTrue(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: CGPoint(x: outerX, y: stripMidY),
                    edgeAnchor: .none,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: pills.count,
                    hasActiveArc: false,
                    stripHorizontalRange: centeredRange,
                    stripBandInnerRadius: bandInner
                ),
                "wide bar outer pill x=\(outerX) at strip row y=\(stripMidY) must be protected"
            )
        }

        // Diagonal approach below stripBandInnerRadius still stays live.
        let diagBelowBand = CGPoint(x: 170, y: bandInner - 20)
        XCTAssertGreaterThan(diagBelowBand.y, layout.visibleOuterRadius)
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: diagBelowBand,
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: pills.count,
                hasActiveArc: false,
                stripHorizontalRange: centeredRange,
                stripBandInnerRadius: bandInner
            ),
            "diagonal below wide bar strip band must return false"
        )

        // Near left screen edge: visibleBounds = [-190, +330] shifts bar right.
        let leftEdgeVisible = CGRect(x: -190, y: -330, width: 520, height: 660)
        let leftEdgeRange = try XCTUnwrap(
            RadialGeometry.profileStripHorizontalBounds(
                pills: pills,
                canvasDiameter: canvasDiameter,
                visibleBounds: leftEdgeVisible
            )
        )
        XCTAssertGreaterThan(leftEdgeRange.lowerBound, -210)
        XCTAssertGreaterThanOrEqual(leftEdgeRange.upperBound, 322)
        // Rightmost outer pill is protected; far-left off-strip X is excluded.
        XCTAssertTrue(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: CGPoint(x: 315, y: stripMidY),
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: pills.count,
                hasActiveArc: false,
                stripHorizontalRange: leftEdgeRange,
                stripBandInnerRadius: bandInner
            )
        )
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: CGPoint(x: -240, y: stripMidY),
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: pills.count,
                hasActiveArc: false,
                stripHorizontalRange: leftEdgeRange,
                stripBandInnerRadius: bandInner
            )
        )

        // Near right screen edge: visibleBounds = [-330, +190] shifts bar left.
        let rightEdgeVisible = CGRect(x: -330, y: -330, width: 520, height: 660)
        let rightEdgeRange = try XCTUnwrap(
            RadialGeometry.profileStripHorizontalBounds(
                pills: pills,
                canvasDiameter: canvasDiameter,
                visibleBounds: rightEdgeVisible
            )
        )
        XCTAssertLessThanOrEqual(rightEdgeRange.lowerBound, -322)
        XCTAssertLessThan(rightEdgeRange.upperBound, 210)
        XCTAssertTrue(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: CGPoint(x: -315, y: stripMidY),
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: pills.count,
                hasActiveArc: false,
                stripHorizontalRange: rightEdgeRange,
                stripBandInnerRadius: bandInner
            )
        )
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: CGPoint(x: 240, y: stripMidY),
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: pills.count,
                hasActiveArc: false,
                stripHorizontalRange: rightEdgeRange,
                stripBandInnerRadius: bandInner
            )
        )
    }

    // MARK: - 4. Compact 3-ring clamped corridor keeps outer-ring wing slots interactive

    func test_compactThreeRingClampedCorridor_protectsStraightStripAndLeavesWingSlotsFree() throws {
        let layout3 = makeLayout(slotCount: 30)
        let canvasDiameter = layout3.totalDiameter
        let compactPills = makePills(["Default"], includeAll: true)

        // Compact display (700pt visible height at 1.50x panelScale -> half-height ~233pt,
        // or short 660pt screen at 1.50x -> half-height 220pt) clamps ProfileTabBar inward
        // past visibleOuterRadius so outer-ring wing slots flank the compact strip.
        let visibleHalfHeight: CGFloat = 220
        let clampedVisible = CGRect(
            x: -canvasDiameter / 2,
            y: -visibleHalfHeight,
            width: canvasDiameter,
            height: visibleHalfHeight * 2
        )
        let corridorRadius = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout3.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout3.visibleOuterRadius,
            canvasDiameter: canvasDiameter,
            edgeAnchor: .none,
            visibleBounds: clampedVisible,
            deadzoneRadius: layout3.deadzoneRadius
        )
        XCTAssertLessThan(corridorRadius, layout3.visibleOuterRadius)

        let stripRange = try XCTUnwrap(
            RadialGeometry.profileStripHorizontalBounds(
                pills: compactPills,
                canvasDiameter: canvasDiameter,
                visibleBounds: clampedVisible
            )
        )
        let bandInner = RadialGeometry.profileStripBandInnerRadius(
            canvasDiameter: canvasDiameter,
            edgeAnchor: .none,
            visibleBounds: clampedVisible
        )

        let clampedY = corridorRadius + 6
        XCTAssertLessThan(clampedY, layout3.visibleOuterRadius)
        // Directly under the compact 2-pill strip (x = 0): protected.
        XCTAssertTrue(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: CGPoint(x: 0, y: clampedY),
                edgeAnchor: .none,
                visibleOuterRadius: corridorRadius,
                profileCount: compactPills.count,
                hasActiveArc: false,
                stripHorizontalRange: stripRange,
                stripBandInnerRadius: bandInner
            )
        )

        // Outer-ring wing slot at the same clamped Y but outside `stripRange` remains interactive.
        let maxWingX = sqrt(max(0, layout3.visibleOuterRadius * layout3.visibleOuterRadius - clampedY * clampedY))
        XCTAssertGreaterThan(
            maxWingX,
            stripRange.upperBound + 8,
            "compact strip must leave visible outer-ring wing room outside stripRange"
        )
        let wingX = (stripRange.upperBound + maxWingX) * 0.5
        for signedX in [-wingX, wingX] {
            let wingPoint = CGPoint(x: signedX, y: clampedY)
            XCTAssertNotNil(
                layout3.sectorIndex(for: wingPoint, outerReachRadius: layout3.visibleOuterRadius),
                "wing point \(wingPoint) should lie inside a real outer-ring sector"
            )
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: wingPoint,
                    edgeAnchor: .none,
                    visibleOuterRadius: corridorRadius,
                    profileCount: compactPills.count,
                    hasActiveArc: false,
                    stripHorizontalRange: stripRange,
                    stripBandInnerRadius: bandInner
                ),
                "visible outer-ring wing slot outside compact stripHorizontalRange must stay live"
            )
        }
    }

    // MARK: - 5. Non-finite, single-profile, and active-arc guards

    func test_guards_nonFiniteSingleProfileAndActiveArc_returnFalseAndNil() {
        let layout = makeLayout(slotCount: 8)
        let singlePill = makePills(["Default"], includeAll: false)
        let twoPills = makePills(["Default"], includeAll: true)

        // Single-profile or invalid canvasDiameter -> profileStripHorizontalBounds returns nil.
        XCTAssertNil(RadialGeometry.profileStripHorizontalBounds(pills: [], canvasDiameter: 660, visibleBounds: nil))
        XCTAssertNil(RadialGeometry.profileStripHorizontalBounds(pills: singlePill, canvasDiameter: 660, visibleBounds: nil))
        for badDiameter: CGFloat in [0, -100, .nan, .infinity, -.infinity] {
            XCTAssertNil(
                RadialGeometry.profileStripHorizontalBounds(
                    pills: twoPills,
                    canvasDiameter: badDiameter,
                    visibleBounds: nil
                ),
                "badDiameter=\(badDiameter)"
            )
            XCTAssertEqual(
                RadialGeometry.profileStripBandInnerRadius(
                    canvasDiameter: badDiameter,
                    edgeAnchor: .none,
                    visibleBounds: nil
                ),
                0
            )
        }

        let validRange: ClosedRange<CGFloat> = -120...120
        let validBandInner: CGFloat = 244
        let straightAbove = CGPoint(x: 0, y: layout.visibleOuterRadius + 40)

        // Single-profile guard returns false even with explicit range.
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: straightAbove,
                edgeAnchor: .none,
                visibleOuterRadius: layout.visibleOuterRadius,
                profileCount: 1,
                hasActiveArc: false,
                stripHorizontalRange: validRange,
                stripBandInnerRadius: validBandInner
            )
        )

        // hasActiveArc == true guard returns false across all anchors.
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            let pt = anchor == .top ? CGPoint(x: 0, y: -straightAbove.y) : straightAbove
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: pt,
                    edgeAnchor: anchor,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: twoPills.count,
                    hasActiveArc: true,
                    stripHorizontalRange: validRange,
                    stripBandInnerRadius: validBandInner
                ),
                "active arc must disable strip corridor for anchor=\(anchor)"
            )
        }

        // Non-finite points, radii, and ranges all return false safely.
        let badPoints: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 260),
            CGPoint(x: 0, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 260),
            CGPoint(x: -CGFloat.infinity, y: 260),
            CGPoint(x: 0, y: CGFloat.infinity),
            CGPoint(x: 0, y: -CGFloat.infinity),
        ]
        for pt in badPoints {
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: pt,
                    edgeAnchor: .none,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: 2,
                    hasActiveArc: false,
                    stripHorizontalRange: validRange,
                    stripBandInnerRadius: validBandInner
                )
            )
        }

        for badRadius: CGFloat in [-1, .nan, .infinity, -.infinity] {
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: straightAbove,
                    edgeAnchor: .none,
                    visibleOuterRadius: badRadius,
                    profileCount: 2,
                    hasActiveArc: false,
                    stripHorizontalRange: validRange,
                    stripBandInnerRadius: validBandInner
                )
            )
        }

        let infiniteRanges: [ClosedRange<CGFloat>] = [
            (-.infinity)...100,
            (-100)...(.infinity),
            (-.infinity)...(.infinity),
        ]
        for badRange in infiniteRanges {
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: straightAbove,
                    edgeAnchor: .none,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: 2,
                    hasActiveArc: false,
                    stripHorizontalRange: badRange,
                    stripBandInnerRadius: validBandInner
                )
            )
        }

        // Non-finite bandInner falls back cleanly to the bounded approach corridor without crashing.
        for badBandInner: CGFloat in [.nan, .infinity, -.infinity] {
            XCTAssertTrue(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: straightAbove,
                    edgeAnchor: .none,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: 2,
                    hasActiveArc: false,
                    stripHorizontalRange: validRange,
                    stripBandInnerRadius: badBandInner
                )
            )
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: CGPoint(x: 110, y: 270),
                    edgeAnchor: .none,
                    visibleOuterRadius: layout.visibleOuterRadius,
                    profileCount: 2,
                    hasActiveArc: false,
                    stripHorizontalRange: validRange,
                    stripBandInnerRadius: badBandInner
                )
            )
        }
    }
}
