import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

final class Wave187StudioObstacleTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let widgetSize = CGSize(width: 220, height: 80)

    func test_widgetAndSettledWidget_ignoreZeroAreaAndCollapsedObstacles() throws {
        let center = StudioTheme.Widget(x: 0.5, y: 0.5)
        let topLeft = StudioTheme.Widget(x: 0.0, y: 0.0)

        let expectedCenterFrame = try XCTUnwrap(
            StudioGeometry.widget(center, size: widgetSize, in: area, avoiding: [])
        )
        let expectedTopLeftFrame = try XCTUnwrap(
            StudioGeometry.widget(topLeft, size: widgetSize, in: area, avoiding: [])
        )

        let collapsedObstacles: [CGRect] = [
            .zero,
            CGRect(x: expectedCenterFrame.midX, y: expectedCenterFrame.midY, width: 0, height: 0),
            CGRect(x: expectedCenterFrame.minX, y: expectedCenterFrame.midY, width: expectedCenterFrame.width, height: 0),
            CGRect(x: expectedCenterFrame.midX, y: expectedCenterFrame.minY, width: 0, height: expectedCenterFrame.height),
            CGRect(x: expectedTopLeftFrame.minX, y: expectedTopLeftFrame.minY, width: 300, height: 0),
            CGRect(x: expectedTopLeftFrame.minX, y: expectedTopLeftFrame.minY, width: 0, height: 300),
        ]

        // Center widget must stay at preferred frame without corner relocation.
        let centerFrame = try XCTUnwrap(
            StudioGeometry.widget(center, size: widgetSize, in: area, avoiding: collapsedObstacles)
        )
        XCTAssertEqual(centerFrame.minX, expectedCenterFrame.minX, accuracy: 1e-6)
        XCTAssertEqual(centerFrame.minY, expectedCenterFrame.minY, accuracy: 1e-6)

        let settledCenter = StudioGeometry.settledWidget(
            center,
            size: widgetSize,
            in: area,
            avoiding: collapsedObstacles
        )
        XCTAssertEqual(settledCenter.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(settledCenter.y, 0.5, accuracy: 1e-9)

        // Top-left widget must also ignore `.zero` (previously expanded by 8pt to [-8, 8]x[-8, 8])
        // and collapsed Wx0 / 0xH rects directly on its corner.
        let topLeftFrame = try XCTUnwrap(
            StudioGeometry.widget(topLeft, size: widgetSize, in: area, avoiding: collapsedObstacles)
        )
        XCTAssertEqual(topLeftFrame.minX, expectedTopLeftFrame.minX, accuracy: 1e-6)
        XCTAssertEqual(topLeftFrame.minY, expectedTopLeftFrame.minY, accuracy: 1e-6)

        let settledTopLeft = StudioGeometry.settledWidget(
            topLeft,
            size: widgetSize,
            in: area,
            avoiding: collapsedObstacles
        )
        XCTAssertEqual(settledTopLeft.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(settledTopLeft.y, 0.0, accuracy: 1e-9)

        // Control check: a genuinely positive-area obstacle still relocates the widget.
        let positiveObstacle = CGRect(
            x: expectedCenterFrame.midX,
            y: expectedCenterFrame.midY,
            width: 1,
            height: 1
        )
        let relocated = try XCTUnwrap(
            StudioGeometry.widget(center, size: widgetSize, in: area, avoiding: [positiveObstacle])
        )
        XCTAssertNotEqual(relocated.minX, expectedCenterFrame.minX)
    }

    func test_nudgedWidget_passesThroughCollapsedZeroAreaObstacles() throws {
        let start = StudioTheme.Widget(x: 0.4, y: 0.4)
        let startFrame = try XCTUnwrap(
            StudioGeometry.widget(start, size: widgetSize, in: area, avoiding: [])
        )

        // Place collapsed zero-area obstacles directly across the horizontal and vertical nudge paths,
        // as well as directly on top of the starting frame.
        let collapsedObstacles: [CGRect] = [
            .zero,
            CGRect(x: startFrame.midX, y: startFrame.midY, width: 0, height: 0),
            CGRect(x: startFrame.maxX + 4, y: startFrame.minY - 20, width: 0, height: startFrame.height + 40),
            CGRect(x: startFrame.minX - 20, y: startFrame.maxY + 4, width: startFrame.width + 40, height: 0),
        ]

        let steps = [
            CGSize(width: 24, height: 0),
            CGSize(width: -24, height: 0),
            CGSize(width: 0, height: 24),
            CGSize(width: 0, height: -24),
        ]

        for step in steps {
            let expected = StudioGeometry.moved(start, by: step, size: widgetSize, area: area.size)
            let nudged = StudioGeometry.nudgedWidget(
                start,
                by: step,
                size: widgetSize,
                in: area,
                avoiding: collapsedObstacles
            )
            XCTAssertEqual(nudged.x, expected.x, accuracy: 1e-9, "Nudge by \(step) must pass through collapsed obstacles")
            XCTAssertEqual(nudged.y, expected.y, accuracy: 1e-9, "Nudge by \(step) must pass through collapsed obstacles")
        }
    }

    func test_widget_ignoresNegativeSizeAndInsetOverflowObstacles() throws {
        let center = StudioTheme.Widget(x: 0.5, y: 0.5)
        let expectedFrame = try XCTUnwrap(
            StudioGeometry.widget(center, size: widgetSize, in: area, avoiding: [])
        )

        let gfm = CGFloat.greatestFiniteMagnitude
        let invalidObstacles: [CGRect] = [
            // Negative width, negative height, and both negative covering the preferred frame.
            CGRect(x: expectedFrame.maxX, y: expectedFrame.minY, width: -expectedFrame.width, height: expectedFrame.height),
            CGRect(x: expectedFrame.minX, y: expectedFrame.maxY, width: expectedFrame.width, height: -expectedFrame.height),
            CGRect(x: expectedFrame.maxX, y: expectedFrame.maxY, width: -expectedFrame.width, height: -expectedFrame.height),
            // Negative-size rects covering the entire viewport when standardized.
            CGRect(x: area.maxX, y: area.maxY, width: -area.width, height: -area.height),
            // Extreme finite components whose maxX / maxY overflow to infinity.
            CGRect(x: gfm * 0.75, y: 0, width: gfm * 0.5, height: 100),
            CGRect(x: 0, y: gfm * 0.75, width: 100, height: gfm * 0.5),
            // Exact CGRect.infinite numeric equivalent and extreme finite off-screen rects.
            CGRect(x: -gfm / 2, y: -gfm / 2, width: gfm, height: gfm),
            CGRect(x: gfm, y: 0, width: 100, height: 100),
            CGRect(x: -gfm, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: gfm, width: 100, height: 100),
            CGRect(x: 0, y: -gfm, width: 100, height: 100),
            // Non-finite / sentinel rects.
            .infinite,
            .null,
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100),
        ]

        let resolved = try XCTUnwrap(
            StudioGeometry.widget(center, size: widgetSize, in: area, avoiding: invalidObstacles)
        )
        XCTAssertEqual(resolved.minX, expectedFrame.minX, accuracy: 1e-6)
        XCTAssertEqual(resolved.minY, expectedFrame.minY, accuracy: 1e-6)

        let settled = StudioGeometry.settledWidget(
            center,
            size: widgetSize,
            in: area,
            avoiding: invalidObstacles
        )
        XCTAssertEqual(settled.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(settled.y, 0.5, accuracy: 1e-9)

        let step = CGSize(width: 20, height: -15)
        let expectedNudged = StudioGeometry.moved(center, by: step, size: widgetSize, area: area.size)
        let nudged = StudioGeometry.nudgedWidget(
            center,
            by: step,
            size: widgetSize,
            in: area,
            avoiding: invalidObstacles
        )
        XCTAssertEqual(nudged.x, expectedNudged.x, accuracy: 1e-9)
        XCTAssertEqual(nudged.y, expectedNudged.y, accuracy: 1e-9)
    }
}
