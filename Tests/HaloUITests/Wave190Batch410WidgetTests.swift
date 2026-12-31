import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

final class Wave190Batch410WidgetTests: XCTestCase {
    private let widgetSize = CGSize(width: 120, height: 60)
    // spanX = 540 - 120 - 20 = 400, spanY = 380 - 60 - 20 = 300
    private let standardArea = CGSize(width: 540, height: 380)

    func test_moved_outOfRangeFiniteStartRespondsImmediatelyInwardFromUnitEdge() {
        let outOfRangeStarts: [(start: StudioTheme.Widget, step: CGSize, expectedX: Double, expectedY: Double)] = [
            // x > 1, y < 0 -> clamped to (1, 0), then small inward step (-20, +15) moves immediately off both edges.
            (
                StudioTheme.Widget(x: 1.5, y: -0.4),
                CGSize(width: -20, height: 15),
                1.0 - 20.0 / 400.0,
                0.0 + 15.0 / 300.0
            ),
            // x > 1, y < 0 with larger out-of-range values (1.8, -0.25) and 10pt inward nudge.
            (
                StudioTheme.Widget(x: 1.8, y: -0.25),
                CGSize(width: -10, height: 10),
                1.0 - 10.0 / 400.0,
                0.0 + 10.0 / 300.0
            ),
            // x < 0, y > 1 -> clamped to (0, 1), then small inward step (+16, -12).
            (
                StudioTheme.Widget(x: -0.4, y: 1.8),
                CGSize(width: 16, height: -12),
                0.0 + 16.0 / 400.0,
                1.0 - 12.0 / 300.0
            ),
            // Single-axis out-of-range with in-range perpendicular axis.
            (
                StudioTheme.Widget(x: 1.5, y: 0.4),
                CGSize(width: -8, height: 0),
                1.0 - 8.0 / 400.0,
                0.4
            ),
            (
                StudioTheme.Widget(x: 0.4, y: -0.25),
                CGSize(width: 0, height: 6),
                0.4,
                0.0 + 6.0 / 300.0
            ),
        ]

        for sample in outOfRangeStarts {
            let moved = StudioGeometry.moved(sample.start, by: sample.step, size: widgetSize, area: standardArea)
            XCTAssertEqual(moved.x, sample.expectedX, accuracy: 1e-9, "Failed x for start=\(sample.start), step=\(sample.step)")
            XCTAssertEqual(moved.y, sample.expectedY, accuracy: 1e-9, "Failed y for start=\(sample.start), step=\(sample.step)")
        }

        // Also verify nudgedWidget from an out-of-range start responds immediately on a small inward keyboard nudge.
        let areaRect = CGRect(origin: .zero, size: standardArea)
        let nudged = StudioGeometry.nudgedWidget(
            StudioTheme.Widget(x: 1.8, y: -0.25),
            by: CGSize(width: -10, height: 10),
            size: widgetSize,
            in: areaRect,
            avoiding: []
        )
        XCTAssertEqual(nudged.x, 1.0 - 10.0 / 400.0, accuracy: 1e-9)
        XCTAssertEqual(nudged.y, 0.0 + 10.0 / 300.0, accuracy: 1e-9)
    }

    func test_moved_zeroDeltaNormalizesOutOfRangeStartIntoUnitInterval() {
        let cases: [(StudioTheme.Widget, Double, Double)] = [
            (StudioTheme.Widget(x: 1.5, y: -0.4), 1.0, 0.0),
            (StudioTheme.Widget(x: -0.25, y: 1.8), 0.0, 1.0),
            (StudioTheme.Widget(x: 100.0, y: -50.0), 1.0, 0.0),
            (StudioTheme.Widget(x: .nan, y: .infinity), 0.5, 0.5),
            (StudioTheme.Widget(x: -.infinity, y: 0.3), 0.5, 0.3),
        ]

        for (start, expectedX, expectedY) in cases {
            let normalized = StudioGeometry.moved(start, by: .zero, size: widgetSize, area: standardArea)
            XCTAssertEqual(normalized.x, expectedX, accuracy: 1e-9, "Zero-delta x normalization failed for \(start)")
            XCTAssertEqual(normalized.y, expectedY, accuracy: 1e-9, "Zero-delta y normalization failed for \(start)")
        }
    }

    func test_moved_zeroOrNegativeSizeOrAreaHoldsInvalidAxisWithoutBreakingValidAxis() {
        let start = StudioTheme.Widget(x: 0.4, y: 0.6)
        let drag = CGSize(width: 40, height: -30)

        // Invalid X size (0 and negative, including strongly negative where area.width - size.width - 20 > 0)
        // must hold X stationary while Y moves normally by -30 / 300 = -0.1.
        for badWidth in [CGFloat(0), -1, -200, -1000] {
            let size = CGSize(width: badWidth, height: widgetSize.height)
            let moved = StudioGeometry.moved(start, by: drag, size: size, area: standardArea)
            XCTAssertEqual(moved.x, start.x, accuracy: 1e-9, "Invalid size.width=\(badWidth) must hold x stationary")
            XCTAssertEqual(moved.y, start.y - 30.0 / 300.0, accuracy: 1e-9, "Valid y axis must still move when size.width=\(badWidth)")
        }

        // Invalid Y size (0 and negative) holds Y stationary while X moves normally by 40 / 400 = +0.1.
        for badHeight in [CGFloat(0), -1, -200, -1000] {
            let size = CGSize(width: widgetSize.width, height: badHeight)
            let moved = StudioGeometry.moved(start, by: drag, size: size, area: standardArea)
            XCTAssertEqual(moved.x, start.x + 40.0 / 400.0, accuracy: 1e-9, "Valid x axis must still move when size.height=\(badHeight)")
            XCTAssertEqual(moved.y, start.y, accuracy: 1e-9, "Invalid size.height=\(badHeight) must hold y stationary")
        }

        // Invalid area.width (0 and negative, even paired with a negative size.width that would otherwise make spanX > 0).
        for badAreaWidth in [CGFloat(0), -50] {
            for candidateSizeWidth in [widgetSize.width, -500] {
                let area = CGSize(width: badAreaWidth, height: standardArea.height)
                let size = CGSize(width: candidateSizeWidth, height: widgetSize.height)
                let moved = StudioGeometry.moved(start, by: drag, size: size, area: area)
                XCTAssertEqual(moved.x, start.x, accuracy: 1e-9, "Invalid area.width=\(badAreaWidth) must hold x stationary")
                XCTAssertEqual(moved.y, start.y - 30.0 / 300.0, accuracy: 1e-9, "Valid y axis must still move when area.width=\(badAreaWidth)")
            }
        }

        // Invalid area.height (0 and negative) holds Y stationary while X moves normally.
        for badAreaHeight in [CGFloat(0), -50] {
            for candidateSizeHeight in [widgetSize.height, -500] {
                let area = CGSize(width: standardArea.width, height: badAreaHeight)
                let size = CGSize(width: widgetSize.width, height: candidateSizeHeight)
                let moved = StudioGeometry.moved(start, by: drag, size: size, area: area)
                XCTAssertEqual(moved.x, start.x + 40.0 / 400.0, accuracy: 1e-9, "Valid x axis must still move when area.height=\(badAreaHeight)")
                XCTAssertEqual(moved.y, start.y, accuracy: 1e-9, "Invalid area.height=\(badAreaHeight) must hold y stationary")
            }
        }

        // Both axes invalid holds both axes at clamped start (including normalizing out-of-range start).
        let outOfRange = StudioTheme.Widget(x: 1.5, y: -0.4)
        let bothBadSize = StudioGeometry.moved(outOfRange, by: drag, size: CGSize(width: 0, height: -40), area: standardArea)
        XCTAssertEqual(bothBadSize.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(bothBadSize.y, 0.0, accuracy: 1e-9)

        let bothBadArea = StudioGeometry.moved(outOfRange, by: drag, size: widgetSize, area: CGSize(width: -10, height: 0))
        XCTAssertEqual(bothBadArea.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(bothBadArea.y, 0.0, accuracy: 1e-9)
    }
}
