import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

@MainActor
final class WheelLabelVerticalClampTests: XCTestCase {
    private let accuracy: CGFloat = 0.001
    private let canvasHalf: CGFloat = 330

    func test_nilVisibleBounds_leavesCenterYUntouched() {
        let centers: [CGPoint] = [
            CGPoint(x: 0, y: 226),
            CGPoint(x: 0, y: -226),
            CGPoint(x: 248, y: 0),
            CGPoint(x: 160, y: 160),
            CGPoint(x: -160, y: -160),
        ]
        for center in centers {
            for chipHalfHeight in [CGFloat(11), 14, 16, 22] {
                let result = RadialView.clampedLabelLayout(
                    center: center,
                    canvasHalf: canvasHalf,
                    visibleBounds: nil,
                    baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                    minWidth: 88,
                    edgeMargin: 8,
                    chipHalfHeight: chipHalfHeight
                )
                XCTAssertEqual(result.center.x, center.x, accuracy: accuracy)
                XCTAssertEqual(result.center.y, center.y, accuracy: accuracy)
            }
        }
    }

    func test_topEdgeSummon_clampsTwelveOClockChipsAndLeavesSixOClockUntouched() {
        // SwiftUI center-origin y-down rect: minY = -190 (top of screen is +190 in math y-up),
        // maxY = +330 (bottom of canvas is -330 in math y-up).
        let topEdgeVisible = CGRect(x: -330, y: -190, width: 660, height: 520)
        let twelveOClock = CGPoint(x: 0, y: 226)
        let sixOClock = CGPoint(x: 0, y: -216)

        // 1. Hover labelChip without subtitle (chipHalfHeight = 16, edgeMargin = 8).
        let chipNoSub = RadialView.clampedLabelLayout(
            center: twelveOClock,
            canvasHalf: canvasHalf,
            visibleBounds: topEdgeVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 16
        )
        XCTAssertLessThan(chipNoSub.center.y, twelveOClock.y)
        XCTAssertLessThanOrEqual(chipNoSub.center.y + 16, 190 - 8 + accuracy)
        XCTAssertEqual(chipNoSub.center.y, 190 - 8 - 16, accuracy: accuracy)
        XCTAssertEqual(chipNoSub.center.x, 0, accuracy: accuracy)

        // 2. Hover labelChip with subtitle (chipHalfHeight = 22, edgeMargin = 8).
        let chipWithSub = RadialView.clampedLabelLayout(
            center: twelveOClock,
            canvasHalf: canvasHalf,
            visibleBounds: topEdgeVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22
        )
        XCTAssertLessThan(chipWithSub.center.y, chipNoSub.center.y)
        XCTAssertLessThanOrEqual(chipWithSub.center.y + 22, 190 - 8 + accuracy)
        XCTAssertEqual(chipWithSub.center.y, 190 - 8 - 22, accuracy: accuracy)

        // 3. Compact resting label (chipHalfHeight = 11, edgeMargin = 6).
        let compact = RadialView.clampedLabelLayout(
            center: twelveOClock,
            canvasHalf: canvasHalf,
            visibleBounds: topEdgeVisible,
            baseMaxWidth: 94,
            minWidth: 56,
            edgeMargin: 6,
            chipHalfHeight: 11
        )
        XCTAssertLessThan(compact.center.y, twelveOClock.y)
        XCTAssertLessThanOrEqual(compact.center.y + 11, 190 - 6 + accuracy)
        XCTAssertEqual(compact.center.y, 190 - 6 - 11, accuracy: accuracy)

        // 4. 6 o'clock label (-216) stays completely untouched on a top-edge summon.
        let sixResult = RadialView.clampedLabelLayout(
            center: sixOClock,
            canvasHalf: canvasHalf,
            visibleBounds: topEdgeVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22
        )
        XCTAssertEqual(sixResult.center.y, sixOClock.y, accuracy: accuracy)
        XCTAssertEqual(sixResult.center.x, sixOClock.x, accuracy: accuracy)
    }

    func test_bottomEdgeSummon_clampsSixOClockChipsAndLeavesTwelveOClockUntouched() {
        // SwiftUI y-down rect: minY = -330 (top is +330 y-up), maxY = +190 (bottom is -190 y-up).
        let bottomEdgeVisible = CGRect(x: -330, y: -330, width: 660, height: 520)
        let sixOClock = CGPoint(x: 0, y: -226)
        let twelveOClock = CGPoint(x: 0, y: 226)

        for (chipHalfH, edgeMargin, baseW, minW) in [
            (CGFloat(16), CGFloat(8), HaloUI.Geometry.labelMaxWidth, CGFloat(88)),
            (CGFloat(22), CGFloat(8), HaloUI.Geometry.labelMaxWidth, CGFloat(88)),
            (CGFloat(11), CGFloat(6), CGFloat(94), CGFloat(56)),
        ] {
            let clamped = RadialView.clampedLabelLayout(
                center: sixOClock,
                canvasHalf: canvasHalf,
                visibleBounds: bottomEdgeVisible,
                baseMaxWidth: baseW,
                minWidth: minW,
                edgeMargin: edgeMargin,
                chipHalfHeight: chipHalfH
            )
            XCTAssertGreaterThan(clamped.center.y, sixOClock.y)
            XCTAssertGreaterThanOrEqual(clamped.center.y - chipHalfH, -190 + edgeMargin - accuracy)
            XCTAssertEqual(clamped.center.y, -190 + edgeMargin + chipHalfH, accuracy: accuracy)
        }

        let twelveResult = RadialView.clampedLabelLayout(
            center: twelveOClock,
            canvasHalf: canvasHalf,
            visibleBounds: bottomEdgeVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22
        )
        XCTAssertEqual(twelveResult.center.y, twelveOClock.y, accuracy: accuracy)
    }

    func test_cornerSummons_clampBothAxesSimultaneously() {
        let edgeMargin: CGFloat = 8
        let chipHalfH: CGFloat = 22

        // Left + Top corner: x in [-180, +330], SwiftUI y in [-190, +330] (math y in [-330, +190]).
        let leftTopVisible = CGRect(x: -180, y: -190, width: 510, height: 520)
        let upperLeftCenter = CGPoint(x: -200, y: 210)
        let leftTop = RadialView.clampedLabelLayout(
            center: upperLeftCenter,
            canvasHalf: canvasHalf,
            visibleBounds: leftTopVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: edgeMargin,
            chipHalfHeight: chipHalfH
        )
        XCTAssertGreaterThan(leftTop.center.x, upperLeftCenter.x)
        XCTAssertLessThan(leftTop.center.y, upperLeftCenter.y)
        XCTAssertGreaterThanOrEqual(leftTop.center.x - leftTop.maxWidth / 2, -180 + edgeMargin - accuracy)
        XCTAssertLessThanOrEqual(leftTop.center.x + leftTop.maxWidth / 2, 330 - edgeMargin + accuracy)
        XCTAssertLessThanOrEqual(leftTop.center.y + chipHalfH, 190 - edgeMargin + accuracy)
        XCTAssertGreaterThanOrEqual(leftTop.center.y - chipHalfH, -330 + edgeMargin - accuracy)

        // Right + Bottom corner: x in [-330, +180], SwiftUI y in [-330, +190] (math y in [-190, +330]).
        let rightBottomVisible = CGRect(x: -330, y: -330, width: 510, height: 520)
        let lowerRightCenter = CGPoint(x: 200, y: -210)
        let rightBottom = RadialView.clampedLabelLayout(
            center: lowerRightCenter,
            canvasHalf: canvasHalf,
            visibleBounds: rightBottomVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: edgeMargin,
            chipHalfHeight: chipHalfH
        )
        XCTAssertLessThan(rightBottom.center.x, lowerRightCenter.x)
        XCTAssertGreaterThan(rightBottom.center.y, lowerRightCenter.y)
        XCTAssertGreaterThanOrEqual(rightBottom.center.x - rightBottom.maxWidth / 2, -330 + edgeMargin - accuracy)
        XCTAssertLessThanOrEqual(rightBottom.center.x + rightBottom.maxWidth / 2, 180 - edgeMargin + accuracy)
        XCTAssertGreaterThanOrEqual(rightBottom.center.y - chipHalfH, -190 + edgeMargin - accuracy)
        XCTAssertLessThanOrEqual(rightBottom.center.y + chipHalfH, 330 - edgeMargin + accuracy)
    }

    func test_nonFiniteChipHalfHeightAndTightVerticalSpan_stayFiniteWithoutNaN() {
        let topEdgeVisible = CGRect(x: -330, y: -190, width: 660, height: 520)

        let badHalfHeights: [CGFloat] = [
            .nan,
            .infinity,
            -.infinity,
            -20,
            0,
            .greatestFiniteMagnitude,
            -.greatestFiniteMagnitude,
        ]
        for badH in badHalfHeights {
            let result = RadialView.clampedLabelLayout(
                center: CGPoint(x: 0, y: 226),
                canvasHalf: canvasHalf,
                visibleBounds: topEdgeVisible,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                minWidth: 88,
                edgeMargin: 8,
                chipHalfHeight: badH
            )
            XCTAssertTrue(result.center.x.isFinite && result.center.y.isFinite, "badH=\(badH)")
            XCTAssertTrue(result.maxWidth.isFinite && result.maxWidth >= 0, "badH=\(badH)")
        }

        // Tight vertical span smaller than 2 * chipHalfHeight centers cleanly inside [bottomBound, topBound].
        // SwiftUI y in [-20, +10] -> math y in [-10, +20]; inset by edgeMargin=8 -> [-2, +12], midpoint = +5.
        let tightVisible = CGRect(x: -330, y: -20, width: 660, height: 30)
        let tight = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: 226),
            canvasHalf: canvasHalf,
            visibleBounds: tightVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22
        )
        XCTAssertTrue(tight.center.y.isFinite)
        XCTAssertEqual(tight.center.y, 5, accuracy: accuracy)

        // Ultra-tight span where topBound <= bottomBound leaves y finite without inverting.
        let invertedSpanVisible = CGRect(x: -330, y: -5, width: 660, height: 10)
        let ultraTight = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: 226),
            canvasHalf: canvasHalf,
            visibleBounds: invertedSpanVisible,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22
        )
        XCTAssertTrue(ultraTight.center.y.isFinite)
        XCTAssertEqual(ultraTight.center.y, 226, accuracy: accuracy)

        // Non-standardized negative-height rect is ignored cleanly.
        let negativeRect = CGRect(x: -330, y: 100, width: 660, height: -200)
        let negResult = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: 226),
            canvasHalf: canvasHalf,
            visibleBounds: negativeRect,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 16
        )
        XCTAssertEqual(negResult.center.y, 226, accuracy: accuracy)
    }
}
