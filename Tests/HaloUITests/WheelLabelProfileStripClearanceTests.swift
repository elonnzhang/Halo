import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

@MainActor
final class WheelLabelProfileStripClearanceTests: XCTestCase {
    private let accuracy: CGFloat = 0.001

    func test_hasVisibleProfileStripFalse_preservesLegacyBehaviorIdentically() {
        let canvasHalf: CGFloat = 330
        let topEdgeVisible = CGRect(x: -330, y: -190, width: 660, height: 520)
        let cases: [(CGPoint, CGRect?, CGFloat, SummonEdgeAnchor)] = [
            (CGPoint(x: 0, y: 248), nil, 22, .none),
            (CGPoint(x: 0, y: -248), nil, 22, .top),
            (CGPoint(x: 240, y: 0), nil, 16, .none),
            (CGPoint(x: 0, y: 226), topEdgeVisible, 22, .none),
            (CGPoint(x: 0, y: -226), topEdgeVisible, 11, .top),
        ]

        for (center, bounds, halfH, anchor) in cases {
            let legacy = RadialView.clampedLabelLayout(
                center: center,
                canvasHalf: canvasHalf,
                visibleBounds: bounds,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                minWidth: 88,
                edgeMargin: 8,
                chipHalfHeight: halfH
            )
            let explicitFalse = RadialView.clampedLabelLayout(
                center: center,
                canvasHalf: canvasHalf,
                visibleBounds: bounds,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                minWidth: 88,
                edgeMargin: 8,
                chipHalfHeight: halfH,
                hasVisibleProfileStrip: false,
                edgeAnchor: anchor
            )
            XCTAssertEqual(explicitFalse.center.x, legacy.center.x, accuracy: accuracy)
            XCTAssertEqual(explicitFalse.center.y, legacy.center.y, accuracy: accuracy)
            XCTAssertEqual(explicitFalse.maxWidth, legacy.maxWidth, accuracy: accuracy)
        }
    }

    func test_unclampedLargeWheelWithSubtitle_twelveOClockClearsTopStripWhileOthersUntouched() {
        // 440 pt disc sits inside a 660 pt canvas (canvasHalf = 330);
        // top ProfileTabBar sits at basePadding = 38, height = 36 => inner edge y = 330 - 38 - 36 = 256.
        // A 440 pt wheel label with subtitle (chipHalfHeight = 22) placed at y = 246 would reach
        // 246 + 22 = 268, overlapping the strip by 12 pt without profile-strip clearance.
        let canvasHalf: CGFloat = 330
        let stripPadding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasHalf * 2,
            placeBelow: false,
            visibleBounds: nil,
            stripHeight: 36
        )
        let stripInnerY = canvasHalf - stripPadding - 36 // 256

        let twelveOClock = CGPoint(x: 0, y: 246)
        let clampedTwelve = RadialView.clampedLabelLayout(
            center: twelveOClock,
            canvasHalf: canvasHalf,
            visibleBounds: nil,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22,
            hasVisibleProfileStrip: true,
            edgeAnchor: .none
        )
        XCTAssertLessThan(clampedTwelve.center.y, twelveOClock.y)
        XCTAssertLessThanOrEqual(clampedTwelve.center.y + 22, stripInnerY - 6 + accuracy)
        XCTAssertEqual(clampedTwelve.center.y, stripInnerY - 6 - 22, accuracy: accuracy)
        XCTAssertEqual(clampedTwelve.center.x, 0, accuracy: accuracy)

        // 3, 6, and 9 o'clock labels are untouched.
        for untouched in [CGPoint(x: 246, y: 0), CGPoint(x: 0, y: -246), CGPoint(x: -246, y: 0)] {
            let result = RadialView.clampedLabelLayout(
                center: untouched,
                canvasHalf: canvasHalf,
                visibleBounds: nil,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                minWidth: 88,
                edgeMargin: 8,
                chipHalfHeight: 22,
                hasVisibleProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(result.center.y, untouched.y, accuracy: accuracy)
        }
    }

    func test_topClippedVisibleBounds_twelveOClockLabelChipAndCompactLabelClearClampedTopStrip() {
        let canvasHalf: CGFloat = 330
        // SwiftUI center-origin y-down rect: minY = -250 (top of screen is +250 y-up), maxY = +330.
        let topClipped = CGRect(x: -330, y: -250, width: 660, height: 580)
        let stripPadding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasHalf * 2,
            placeBelow: false,
            visibleBounds: topClipped,
            stripHeight: 36
        )
        let stripInnerY = canvasHalf - stripPadding - 36

        for anchor in [SummonEdgeAnchor.none, .bottom] {
            // Hover labelChip with subtitle
            let labelChip = RadialView.clampedLabelLayout(
                center: CGPoint(x: 0, y: 230),
                canvasHalf: canvasHalf,
                visibleBounds: topClipped,
                baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                minWidth: 88,
                edgeMargin: 8,
                chipHalfHeight: 22,
                hasVisibleProfileStrip: true,
                edgeAnchor: anchor
            )
            XCTAssertLessThanOrEqual(labelChip.center.y + 22, stripInnerY - 6 + accuracy)
            XCTAssertEqual(labelChip.center.y, stripInnerY - 6 - 22, accuracy: accuracy)

            // Resting compactSlotLabel
            let compact = RadialView.clampedLabelLayout(
                center: CGPoint(x: 0, y: 220),
                canvasHalf: canvasHalf,
                visibleBounds: topClipped,
                baseMaxWidth: 94,
                minWidth: 56,
                edgeMargin: 6,
                chipHalfHeight: 11,
                hasVisibleProfileStrip: true,
                edgeAnchor: anchor
            )
            XCTAssertLessThanOrEqual(compact.center.y + 11, stripInnerY - 6 + accuracy)
            XCTAssertEqual(compact.center.y, stripInnerY - 6 - 11, accuracy: accuracy)
        }
    }

    func test_topEdgeAnchorFlippedBottomStrip_sixOClockClearsBottomStripAndTwelveUnaffectedByStrip() {
        let canvasHalf: CGFloat = 330
        // Bottom clipped: SwiftUI maxY = +250 (math bottom is -250 y-up), minY = -330 (math top is +330 y-up).
        let bottomTight = CGRect(x: -330, y: -330, width: 660, height: 580)
        let stripPadding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasHalf * 2,
            placeBelow: true,
            visibleBounds: bottomTight,
            stripHeight: 36
        )
        let stripInnerY = -(canvasHalf - stripPadding - 36)

        // 6 o'clock label clears the bottom ProfileTabBar by >= 6 pt.
        let sixOClock = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: -230),
            canvasHalf: canvasHalf,
            visibleBounds: bottomTight,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22,
            hasVisibleProfileStrip: true,
            edgeAnchor: .top
        )
        XCTAssertGreaterThan(sixOClock.center.y, -230)
        XCTAssertGreaterThanOrEqual(sixOClock.center.y - 22, stripInnerY + 6 - accuracy)
        XCTAssertEqual(sixOClock.center.y, stripInnerY + 6 + 22, accuracy: accuracy)

        // 12 o'clock label is not pulled down by the bottom strip.
        let twelveWithStrip = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: 246),
            canvasHalf: canvasHalf,
            visibleBounds: bottomTight,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22,
            hasVisibleProfileStrip: true,
            edgeAnchor: .top
        )
        let twelveWithoutStrip = RadialView.clampedLabelLayout(
            center: CGPoint(x: 0, y: 246),
            canvasHalf: canvasHalf,
            visibleBounds: bottomTight,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: 22,
            hasVisibleProfileStrip: false,
            edgeAnchor: .top
        )
        XCTAssertEqual(twelveWithStrip.center.y, twelveWithoutStrip.center.y, accuracy: accuracy)
        XCTAssertEqual(twelveWithStrip.center.y, 246, accuracy: accuracy)
    }

    func test_degenerateTinyViewportAndInvalidStripMetrics_stayFiniteAndSafe() {
        let tinyVisible = CGRect(x: -100, y: -20, width: 200, height: 40)
        let badMetrics: [(CGFloat, CGFloat)] = [
            (.nan, 36),
            (6, .nan),
            (.infinity, .infinity),
            (-.infinity, -10),
            (-8, 0),
            (.greatestFiniteMagnitude, .greatestFiniteMagnitude),
        ]

        for anchor in [SummonEdgeAnchor.none, .top] {
            for (gap, height) in badMetrics {
                let res = RadialView.clampedLabelLayout(
                    center: CGPoint(x: 0, y: anchor == .top ? -220 : 220),
                    canvasHalf: 330,
                    visibleBounds: tinyVisible,
                    baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
                    minWidth: 88,
                    edgeMargin: 8,
                    chipHalfHeight: 22,
                    hasVisibleProfileStrip: true,
                    edgeAnchor: anchor,
                    profileStripGap: gap,
                    profileStripHeight: height
                )
                XCTAssertTrue(res.center.x.isFinite && res.center.y.isFinite, "gap=\(gap) height=\(height)")
                XCTAssertTrue(res.maxWidth.isFinite && res.maxWidth >= 0, "gap=\(gap) height=\(height)")
            }

            // Tiny canvas where strip height exceeds available height must not invert or produce NaN.
            let tinyCanvas = RadialView.clampedLabelLayout(
                center: CGPoint(x: 0, y: 12),
                canvasHalf: 20,
                visibleBounds: nil,
                baseMaxWidth: 120,
                minWidth: 40,
                edgeMargin: 8,
                chipHalfHeight: 14,
                hasVisibleProfileStrip: true,
                edgeAnchor: anchor
            )
            XCTAssertTrue(tinyCanvas.center.x.isFinite && tinyCanvas.center.y.isFinite)
            XCTAssertTrue(tinyCanvas.maxWidth.isFinite && tinyCanvas.maxWidth >= 0)
        }
    }
}
