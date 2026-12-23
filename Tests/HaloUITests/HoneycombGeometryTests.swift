import XCTest
@testable import HaloUI

/// Pure-math unit tests for the honeycomb lens helpers in `HoneycombGeometry`.
/// No SwiftUI / AppKit; all assertions are on `CGPoint` / `CGFloat` / `Double`
/// values returned directly.
final class HoneycombGeometryTests: XCTestCase {

    // MARK: - center

    func testEvenRowsAlignToOrigin() {
        // Even rows sit on the lattice's x-grid (no shift). Two cells
        // on the same even row are exactly `spacing` apart in x.
        let a = HoneycombGeometry.center(row: 0, col: 0, spacing: 100)
        let b = HoneycombGeometry.center(row: 0, col: 1, spacing: 100)
        XCTAssertEqual(a.x, 0, accuracy: 0.001)
        XCTAssertEqual(b.x, 100, accuracy: 0.001)
        XCTAssertEqual(a.y, b.y, accuracy: 0.001)
    }

    func testOddRowsShiftRightByHalfSpacing() {
        // Odd rows offset by `spacing / 2` so adjacent rows interlock.
        let even = HoneycombGeometry.center(row: 0, col: 0, spacing: 100)
        let odd  = HoneycombGeometry.center(row: 1, col: 0, spacing: 100)
        XCTAssertEqual(odd.x - even.x, 50, accuracy: 0.001)
    }

    func testVerticalPitchIsSineSixty() {
        // Vertical pitch = spacing * sin(60°) ≈ spacing * 0.8660254.
        let r0 = HoneycombGeometry.center(row: 0, col: 0, spacing: 100)
        let r1 = HoneycombGeometry.center(row: 1, col: 0, spacing: 100)
        XCTAssertEqual(r1.y - r0.y, 86.60254, accuracy: 0.001)
    }

    // MARK: - stripFadeOpacity

    func testStripFadeOpacityIsOneWhenStripIsNilOrBandNonPositive() {
        let strip = CGRect(x: 100, y: 100, width: 200, height: 40)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 150, y: 120), strip: nil, band: 20), 1)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 150, y: 120), strip: strip, band: 0), 1)
    }

    func testStripFadeOpacityRampsFromZeroInsideToOneOutsideBand() {
        let strip = CGRect(x: 100, y: 100, width: 200, height: 40)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 200, y: 120), strip: strip, band: 20), 0)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 90, y: 120), strip: strip, band: 20), 0.5, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 200, y: 155), strip: strip, band: 20), 0.75, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 60, y: 120), strip: strip, band: 20), 1)
    }

    // MARK: - focusRadiusFactor

    func testFocusRadiusFactorTightensWithCatalogueDensity() {
        XCTAssertEqual(HoneycombGeometry.focusRadiusFactor(count: 10), 0.52)
        XCTAssertEqual(HoneycombGeometry.focusRadiusFactor(count: 50), 0.48)
        XCTAssertEqual(HoneycombGeometry.focusRadiusFactor(count: 80), 0.44)
        XCTAssertEqual(HoneycombGeometry.focusRadiusFactor(count: 150), 0.40)
    }
}
