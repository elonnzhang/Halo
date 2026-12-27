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

    // MARK: - Non-finite & degenerate input hardening

    func testCenterGuardsNonFiniteSpacing() {
        for spacing in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertEqual(HoneycombGeometry.center(row: 0, col: 2, spacing: spacing), .zero)
            XCTAssertEqual(HoneycombGeometry.center(row: 1, col: -3, spacing: spacing), .zero)
        }
    }

    func testRimOpacityHandlesValidAndNonFiniteInputs() {
        XCTAssertEqual(HoneycombGeometry.rimOpacity(distance: 0, radius: 100, depth: 0.36), 1.0, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.rimOpacity(distance: 50, radius: 100, depth: 0.36), 0.91, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.rimOpacity(distance: 150, radius: 100, depth: 0.36), 0.64, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.rimOpacity(distance: 50, radius: 0, depth: 0.36), 0.64, accuracy: 0.0001)

        // Non-finite depth is treated as 0 (full opacity).
        for badDepth in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertEqual(HoneycombGeometry.rimOpacity(distance: 80, radius: 100, depth: badDepth), 1.0, accuracy: 0.0001)
        }

        // All non-finite combinations of distance, radius, and depth stay finite within 0...1.
        let values: [CGFloat] = [.nan, .infinity, -.infinity, -10, 0, 50]
        for distance in values {
            for radius in values {
                for depth in [CGFloat(0.36), .nan, .infinity, -.infinity] {
                    let opacity = HoneycombGeometry.rimOpacity(distance: distance, radius: radius, depth: depth)
                    XCTAssertTrue(opacity.isFinite, "distance=\(distance) radius=\(radius) depth=\(depth)")
                    XCTAssertGreaterThanOrEqual(opacity, 0, "distance=\(distance) radius=\(radius) depth=\(depth)")
                    XCTAssertLessThanOrEqual(opacity, 1, "distance=\(distance) radius=\(radius) depth=\(depth)")
                }
            }
        }
    }

    func testStripFadeOpacityGuardsNonFiniteInputs() {
        let validStrip = CGRect(x: 100, y: 100, width: 200, height: 40)
        let insidePoint = CGPoint(x: 200, y: 120)

        for badBand in [CGFloat.nan, .infinity, -.infinity, -20] {
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: insidePoint, strip: validStrip, band: badBand), 1)
        }

        for badPoint in [CGPoint(x: CGFloat.nan, y: 120), CGPoint(x: 200, y: CGFloat.nan), CGPoint(x: CGFloat.infinity, y: 120), CGPoint(x: 200, y: -CGFloat.infinity)] {
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: badPoint, strip: validStrip, band: 20), 1)
        }

        let badStrips: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 100, width: 200, height: 40),
            CGRect(x: 100, y: CGFloat.infinity, width: 200, height: 40),
            CGRect(x: 100, y: 100, width: CGFloat.nan, height: 40),
            CGRect(x: 100, y: 100, width: 200, height: CGFloat.infinity),
        ]
        for badStrip in badStrips {
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: insidePoint, strip: badStrip, band: 20), 1)
        }
    }

    func testStripFadeOpacityGuardsZeroAreaAndOverflowingRectsAndHugeBand() {
        // CGRect.zero and zero-width / zero-height strips must never create a ghost fade box near (0, 0).
        let zeroAreaStrips: [CGRect] = [
            .zero,
            CGRect(x: 0, y: 0, width: 0, height: 40),
            CGRect(x: 0, y: 0, width: 200, height: 0),
            CGRect(x: 100, y: 100, width: 0, height: 0),
        ]
        for strip in zeroAreaStrips {
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: .zero, strip: strip, band: 20), 1)
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 5, y: 5), strip: strip, band: 20), 1)
            XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 100, y: 100), strip: strip, band: 20), 1)
        }

        // Huge coordinates where origin + size overflows maxX / maxY to +.infinity return 1 cleanly.
        let overflowStrips: [CGRect] = [
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: 100, height: 40),
            CGRect(x: 0, y: CGFloat.greatestFiniteMagnitude, width: 100, height: 40),
            CGRect(x: CGFloat.greatestFiniteMagnitude * 0.75, y: 0, width: CGFloat.greatestFiniteMagnitude * 0.75, height: 40),
        ]
        for strip in overflowStrips {
            let opacity = HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 10, y: 10), strip: strip, band: 20)
            XCTAssertEqual(opacity, 1)
        }

        // Huge band (.greatestFiniteMagnitude) must not overflow insetBy and must stay finite in 0...1.
        let strip = CGRect(x: 100, y: 100, width: 200, height: 40)
        XCTAssertEqual(
            HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 200, y: 120), strip: strip, band: .greatestFiniteMagnitude),
            0
        )
        let outsideHugeBand = HoneycombGeometry.stripFadeOpacity(
            cellCenter: CGPoint(x: 50, y: 120),
            strip: strip,
            band: .greatestFiniteMagnitude
        )
        XCTAssertTrue(outsideHugeBand.isFinite)
        XCTAssertGreaterThanOrEqual(outsideHugeBand, 0)
        XCTAssertLessThanOrEqual(outsideHugeBand, 1)

        // Distance overflow (cellCenter far from strip) returns 1 cleanly.
        let farStrip = CGRect(x: -CGFloat.greatestFiniteMagnitude * 0.75, y: 0, width: 100, height: 40)
        XCTAssertEqual(
            HoneycombGeometry.stripFadeOpacity(
                cellCenter: CGPoint(x: CGFloat.greatestFiniteMagnitude * 0.75, y: 20),
                strip: farStrip,
                band: .greatestFiniteMagnitude
            ),
            1
        )

        // Normal inside, border (all 4 edges), band ramp, corner, and outside behavior.
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 100, y: 120), strip: strip, band: 20), 0)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 300, y: 140), strip: strip, band: 20), 0)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 90, y: 85), strip: strip, band: 20), 0.75, accuracy: 0.0001)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 80, y: 120), strip: strip, band: 20), 1)
        XCTAssertEqual(HoneycombGeometry.stripFadeOpacity(cellCenter: CGPoint(x: 350, y: 120), strip: strip, band: 20), 1)
    }
}
