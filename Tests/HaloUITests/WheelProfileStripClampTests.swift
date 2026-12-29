import XCTest
import CoreGraphics
@testable import HaloUI

final class WheelProfileStripClampTests: XCTestCase {
    private let canvasDiameter: CGFloat = 660
    private let edgeMargin: CGFloat = 8

    // MARK: - 1. Unclamped (visibleBounds == nil)

    func test_nilVisibleBounds_usesFullCanvasMinusMarginsAndCentersAtZero() {
        let bounds = RadialView.profileTabStripHorizontalBounds(
            canvasDiameter: canvasDiameter,
            visibleBounds: nil,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(bounds.left, -322, accuracy: 1e-6)
        XCTAssertEqual(bounds.right, 322, accuracy: 1e-6)
        XCTAssertEqual(bounds.maxWidth, canvasDiameter - 16, accuracy: 1e-6)

        for width in [CGFloat(0), 120, 240, 440, 644, 800] {
            XCTAssertEqual(
                RadialView.clampedHorizontalCenter(
                    contentWidth: width,
                    leftBound: bounds.left,
                    rightBound: bounds.right
                ),
                0,
                accuracy: 1e-6,
                "width=\(width)"
            )
        }
    }

    // MARK: - 2. Left & right screen-edge clamping

    func test_leftEdgeClamping_keepsShortCenteredSlidesMediumMinimallyAndCentersFullWidth() {
        // Wheel near screen left edge: canvas [-330, +330], visible [-190, +330].
        let visible = CGRect(x: -190, y: -330, width: 520, height: 660)
        let bounds = RadialView.profileTabStripHorizontalBounds(
            canvasDiameter: canvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(bounds.left, -182, accuracy: 1e-6)
        XCTAssertEqual(bounds.right, 322, accuracy: 1e-6)
        XCTAssertEqual(bounds.maxWidth, 504, accuracy: 1e-6)

        // Short strip (240pt) fits centered at 0 without shifting.
        let shortCenter = RadialView.clampedHorizontalCenter(
            contentWidth: 240,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(shortCenter, 0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(shortCenter - 120, bounds.left - 1e-6)
        XCTAssertLessThanOrEqual(shortCenter + 120, bounds.right + 1e-6)

        // Medium strip (440pt) slides minimally inward (+38pt) so its left edge
        // sits exactly at bounds.left (-182pt = -190pt + 8pt margin).
        let mediumCenter = RadialView.clampedHorizontalCenter(
            contentWidth: 440,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(mediumCenter, 38, accuracy: 1e-6)
        XCTAssertEqual(mediumCenter - 220, bounds.left, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(mediumCenter + 220, bounds.right + 1e-6)

        // Full-width strip (504pt == maxWidth) centers at +70pt with exact 8pt margins.
        let fullCenter = RadialView.clampedHorizontalCenter(
            contentWidth: bounds.maxWidth,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(fullCenter, 70, accuracy: 1e-6)
        XCTAssertEqual(fullCenter - bounds.maxWidth / 2, visible.minX + edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(fullCenter + bounds.maxWidth / 2, visible.maxX - edgeMargin, accuracy: 1e-6)
    }

    func test_rightEdgeClamping_keepsShortCenteredSlidesMediumMinimallyAndCentersFullWidth() {
        // Wheel near screen right edge: canvas [-330, +330], visible [-330, +190].
        let visible = CGRect(x: -330, y: -330, width: 520, height: 660)
        let bounds = RadialView.profileTabStripHorizontalBounds(
            canvasDiameter: canvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(bounds.left, -322, accuracy: 1e-6)
        XCTAssertEqual(bounds.right, 182, accuracy: 1e-6)
        XCTAssertEqual(bounds.maxWidth, 504, accuracy: 1e-6)

        // Short strip (240pt) stays centered at 0.
        let shortCenter = RadialView.clampedHorizontalCenter(
            contentWidth: 240,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(shortCenter, 0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(shortCenter - 120, bounds.left - 1e-6)
        XCTAssertLessThanOrEqual(shortCenter + 120, bounds.right + 1e-6)

        // Medium strip (440pt) slides minimally inward (-38pt) so its right edge
        // sits exactly at bounds.right (+182pt = +190pt - 8pt margin).
        let mediumCenter = RadialView.clampedHorizontalCenter(
            contentWidth: 440,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(mediumCenter, -38, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(mediumCenter - 220, bounds.left - 1e-6)
        XCTAssertEqual(mediumCenter + 220, bounds.right, accuracy: 1e-6)

        // Full-width strip (504pt == maxWidth) centers at -70pt with exact 8pt margins.
        let fullCenter = RadialView.clampedHorizontalCenter(
            contentWidth: bounds.maxWidth,
            leftBound: bounds.left,
            rightBound: bounds.right
        )
        XCTAssertEqual(fullCenter, -70, accuracy: 1e-6)
        XCTAssertEqual(fullCenter - bounds.maxWidth / 2, visible.minX + edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(fullCenter + bounds.maxWidth / 2, visible.maxX - edgeMargin, accuracy: 1e-6)
    }

    // MARK: - 3. Non-finite, degenerate, and narrow inputs

    func test_nonFiniteDegenerateAndNarrowInputs_stayFiniteWithoutNaN() {
        let badVisibleRects: [CGRect?] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 300, height: 300),
            CGRect(x: 0, y: CGFloat.infinity, width: 300, height: 300),
            CGRect(x: -100, y: -100, width: CGFloat.nan, height: 300),
            CGRect(x: -100, y: -100, width: 300, height: -CGFloat.infinity),
            CGRect(x: -100, y: -100, width: 0, height: 300),
            CGRect(x: -100, y: -100, width: -20, height: 300),
            // Disjoint from canvas [-330, +330]
            CGRect(x: 500, y: -330, width: 200, height: 660),
            // Narrower than 2 * edgeMargin -> falls back to canvas bounds
            CGRect(x: -5, y: -330, width: 10, height: 660),
        ]

        for rect in badVisibleRects {
            let bounds = RadialView.profileTabStripHorizontalBounds(
                canvasDiameter: canvasDiameter,
                visibleBounds: rect,
                edgeMargin: edgeMargin
            )
            XCTAssertTrue(bounds.left.isFinite && bounds.right.isFinite && bounds.maxWidth.isFinite)
            XCTAssertEqual(bounds.left, -322, accuracy: 1e-6)
            XCTAssertEqual(bounds.right, 322, accuracy: 1e-6)
            XCTAssertEqual(bounds.maxWidth, 644, accuracy: 1e-6)
        }

        // Degenerate canvas diameters & margins
        for diameter in [CGFloat.nan, .infinity, -.infinity, 0, -100, 10] {
            for margin in [CGFloat.nan, .infinity, -5, 8] {
                let bounds = RadialView.profileTabStripHorizontalBounds(
                    canvasDiameter: diameter,
                    visibleBounds: nil,
                    edgeMargin: margin
                )
                XCTAssertTrue(bounds.left.isFinite && bounds.right.isFinite && bounds.maxWidth.isFinite)
                XCTAssertGreaterThanOrEqual(bounds.maxWidth, 0)

                let center = RadialView.clampedHorizontalCenter(
                    contentWidth: 200,
                    leftBound: bounds.left,
                    rightBound: bounds.right
                )
                XCTAssertTrue(center.isFinite)
            }
        }

        // Non-finite inputs directly into clampedHorizontalCenter
        let badCenters: [CGFloat] = [
            RadialView.clampedHorizontalCenter(contentWidth: .nan, leftBound: -182, rightBound: 322),
            RadialView.clampedHorizontalCenter(contentWidth: .infinity, leftBound: -182, rightBound: 322),
            RadialView.clampedHorizontalCenter(contentWidth: -40, leftBound: -182, rightBound: 322),
            RadialView.clampedHorizontalCenter(contentWidth: 200, leftBound: .nan, rightBound: 322),
            RadialView.clampedHorizontalCenter(contentWidth: 200, leftBound: -182, rightBound: .infinity),
            RadialView.clampedHorizontalCenter(contentWidth: 200, leftBound: 100, rightBound: -100),
            RadialView.clampedHorizontalCenter(
                contentWidth: 200,
                leftBound: -CGFloat.greatestFiniteMagnitude,
                rightBound: CGFloat.greatestFiniteMagnitude
            ),
        ]
        for value in badCenters {
            XCTAssertTrue(value.isFinite, "expected finite clamped center, got \(value)")
        }
    }
}
