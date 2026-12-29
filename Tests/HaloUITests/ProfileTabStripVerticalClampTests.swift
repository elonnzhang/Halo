import XCTest
import CoreGraphics
@testable import HaloUI

final class ProfileTabStripVerticalClampTests: XCTestCase {
    private let defaultCanvasDiameter: CGFloat = 660
    private let basePadding: CGFloat = 38
    private let edgeMargin: CGFloat = 8
    private let stripHeight: CGFloat = 36

    // MARK: - 1. Unclamped (visibleBounds == nil)

    func test_nilVisibleBounds_returnsExactBasePaddingForTopAndBottom() {
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: false,
                visibleBounds: nil
            ),
            basePadding,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: true,
                visibleBounds: nil
            ),
            basePadding,
            accuracy: 1e-6
        )
    }

    // MARK: - 2. Standard display room keeps exact 38pt padding

    func test_standard1440x900At1x_returnsExactBasePadding() {
        // 1440x900 at 1.0x: full 660pt canvas fits vertically (minY = -330, maxY = +330).
        let visible = CGRect(x: -330, y: -330, width: 660, height: 660)

        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: false,
                visibleBounds: visible
            ),
            basePadding,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: true,
                visibleBounds: visible
            ),
            basePadding,
            accuracy: 1e-6
        )
    }

    // MARK: - 3. 1280x800 MacBook Air at panelScale 1.35x pushes top strip inside visible display

    func test_macBookAir1280x800At135x_clampsTopStripInsideVisibleDisplay() {
        // visibleFrame.height = 700pt, panelScale = 1.35x, canvasDiameter = 660pt.
        // Centered half-height in canvas coords = (700 / 2) / 1.35 = 259.259259...
        // visibleTop in canvas-origin y-down = -259.259259... + 330 = 70.740740...
        let visibleHalfHeight = (CGFloat(700) / 2) / CGFloat(1.35)
        let visible = CGRect(
            x: -330,
            y: -visibleHalfHeight,
            width: 660,
            height: visibleHalfHeight * 2
        )
        let expectedVisibleTop = defaultCanvasDiameter / 2 - visibleHalfHeight // ~70.74074pt

        let padding = RadialView.profileTabStripVerticalPadding(
            canvasDiameter: defaultCanvasDiameter,
            placeBelow: false,
            visibleBounds: visible
        )

        XCTAssertEqual(expectedVisibleTop, 70.74074, accuracy: 0.01)
        XCTAssertEqual(padding, expectedVisibleTop + edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(padding, 78.74074, accuracy: 0.01)
        // Strip top edge clears the visible display top by edgeMargin (8pt).
        XCTAssertGreaterThanOrEqual(padding, expectedVisibleTop + edgeMargin - 1e-6)
        XCTAssertLessThanOrEqual(padding + stripHeight, defaultCanvasDiameter - expectedVisibleTop - edgeMargin + 1e-6)
    }

    // MARK: - 4. placeBelow == true with bottom overhang (short display / 3-ring 760pt canvas)

    func test_placeBelowWithBottomOverhang_clampsBottomStripInsideVisibleDisplay() {
        // 3-ring canvas (760pt) pushed down so bottom 90pt overhangs below the visible frame.
        let canvasDiameter: CGFloat = 760
        let canvasHalf = canvasDiameter / 2 // 380
        let bottomOverhang: CGFloat = 90
        let visible = CGRect(
            x: -canvasHalf,
            y: -canvasHalf,
            width: canvasDiameter,
            height: canvasDiameter - bottomOverhang
        )

        let padding = RadialView.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: true,
            visibleBounds: visible
        )

        XCTAssertEqual(padding, bottomOverhang + edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(padding, 98, accuracy: 1e-6)

        // Also verify symmetric short-display overhang on default 660pt canvas.
        let shortHalfHeight = (CGFloat(700) / 2) / CGFloat(1.35)
        let shortVisible = CGRect(
            x: -330,
            y: -shortHalfHeight,
            width: 660,
            height: shortHalfHeight * 2
        )
        let expectedBottomInset = defaultCanvasDiameter / 2 - shortHalfHeight
        let shortPadding = RadialView.profileTabStripVerticalPadding(
            canvasDiameter: defaultCanvasDiameter,
            placeBelow: true,
            visibleBounds: shortVisible
        )
        XCTAssertEqual(shortPadding, expectedBottomInset + edgeMargin, accuracy: 1e-6)
    }

    // MARK: - 5. Extreme tight viewport & non-finite / zero-height bounds safety

    func test_extremeTightViewportAndDegenerateBounds_stayFiniteAndValid() {
        // Tight viewport where visibleBottom - visibleTop (20pt) < stripHeight + 2 * edgeMargin (52pt).
        let tightVisible = CGRect(x: -330, y: -10, width: 660, height: 20)
        for placeBelow in [false, true] {
            let padding = RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: placeBelow,
                visibleBounds: tightVisible
            )
            XCTAssertTrue(padding.isFinite, "placeBelow=\(placeBelow)")
            XCTAssertGreaterThanOrEqual(padding, 0)
            XCTAssertLessThanOrEqual(padding, defaultCanvasDiameter - stripHeight)
        }

        // Tight viewport near the very bottom of the canvas should still cap at maxCanvasPadding.
        let bottomEdgeTight = CGRect(x: -330, y: 315, width: 660, height: 15)
        let topClamped = RadialView.profileTabStripVerticalPadding(
            canvasDiameter: defaultCanvasDiameter,
            placeBelow: false,
            visibleBounds: bottomEdgeTight
        )
        XCTAssertTrue(topClamped.isFinite)
        XCTAssertLessThanOrEqual(topClamped, defaultCanvasDiameter - stripHeight)

        // Non-finite, zero-height, and negative-height visibleBounds fall back cleanly to basePadding.
        let badVisibleRects: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: -100, width: 300, height: 300),
            CGRect(x: -100, y: CGFloat.nan, width: 300, height: 300),
            CGRect(x: -100, y: CGFloat.infinity, width: 300, height: 300),
            CGRect(x: -100, y: -100, width: 300, height: 0),
            CGRect(x: -100, y: -100, width: 300, height: -40),
            CGRect(x: -100, y: -100, width: 0, height: 300),
            CGRect(x: -100, y: -100, width: 300, height: CGFloat.infinity),
        ]
        for rect in badVisibleRects {
            for placeBelow in [false, true] {
                let padding = RadialView.profileTabStripVerticalPadding(
                    canvasDiameter: defaultCanvasDiameter,
                    placeBelow: placeBelow,
                    visibleBounds: rect
                )
                XCTAssertEqual(padding, basePadding, accuracy: 1e-6, "rect=\(rect) placeBelow=\(placeBelow)")
            }
        }

        // Degenerate scalar parameters stay finite and non-negative.
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: .nan,
                placeBelow: false,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200)
            ),
            basePadding,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: false,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200),
                basePadding: .nan
            ),
            38,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: false,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200),
                edgeMargin: -5
            ),
            basePadding,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialView.profileTabStripVerticalPadding(
                canvasDiameter: defaultCanvasDiameter,
                placeBelow: true,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200),
                stripHeight: .infinity
            ),
            basePadding,
            accuracy: 1e-6
        )
    }
}
