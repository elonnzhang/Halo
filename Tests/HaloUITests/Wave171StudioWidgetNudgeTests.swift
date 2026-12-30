import XCTest
import CoreGraphics
import HaloCore
import HaloUI

final class Wave171StudioWidgetNudgeTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 600, height: 480)
    private let widgetSize = CGSize(width: 120, height: 48)
    // Center wheel obstacle: x ∈ [200, 400], y ∈ [140, 340]; with 8pt margin: [192, 408] × [132, 348].
    private let wheelObstacle = CGRect(x: 200, y: 140, width: 200, height: 200)

    func testFourDirectionNudgeInOpenSpaceMovesCleanly() throws {
        // Place widget in open space near top-left away from center wheel.
        let start = StudioTheme.Widget(x: 0.15, y: 0.1)
        let startFrame = try XCTUnwrap(
            StudioGeometry.widget(start, size: widgetSize, in: area, avoiding: [])
        )

        let cases: [(CGSize, CGFloat, CGFloat)] = [
            (CGSize(width: 0, height: -10), 0, -10),
            (CGSize(width: 0, height: 10), 0, 10),
            (CGSize(width: -10, height: 0), -10, 0),
            (CGSize(width: 10, height: 0), 10, 0),
        ]

        for (step, expectedDX, expectedDY) in cases {
            let nudged = StudioGeometry.nudgedWidget(
                start,
                by: step,
                size: widgetSize,
                in: area,
                avoiding: []
            )
            let movedFrame = try XCTUnwrap(
                StudioGeometry.widget(nudged, size: widgetSize, in: area, avoiding: [])
            )
            XCTAssertEqual(movedFrame.minX - startFrame.minX, expectedDX, accuracy: 0.01)
            XCTAssertEqual(movedFrame.minY - startFrame.minY, expectedDY, accuracy: 0.01)
        }
    }

    func testNudgeFromBottomRightTowardWheelNeverTeleportsAndStopsFlushAtMargin() throws {
        // Bottom-right widget positioned 4pt to the right of the wheel's 8pt margin (wheel maxX = 400 -> safe minX = 408).
        // With bounds minX = 10, spanX = 580 - 120 = 460 -> minX = 412 => x = (412 - 10) / 460.
        let startFrame = CGRect(x: 412, y: 260, width: widgetSize.width, height: widgetSize.height)
        let start = StudioGeometry.normalizedWidget(
            StudioTheme.Widget(x: 1, y: 1),
            forFrame: startFrame,
            in: area
        )

        let nudged = StudioGeometry.nudgedWidget(
            start,
            by: CGSize(width: -10, height: 0),
            size: widgetSize,
            in: area,
            avoiding: [wheelObstacle]
        )

        XCTAssertNotEqual(nudged, start, "Should advance across the remaining 4pt gap")
        XCTAssertGreaterThan(nudged.x, 0.5, "Must never teleport to (0, 0) when hitting obstacle from bottom-right")
        XCTAssertEqual(nudged.y, start.y, accuracy: 1e-6)

        let resolved = try XCTUnwrap(
            StudioGeometry.widget(nudged, size: widgetSize, in: area, avoiding: [wheelObstacle])
        )
        XCTAssertFalse(wheelObstacle.insetBy(dx: -8, dy: -8).intersects(resolved))
        XCTAssertEqual(resolved.minX, wheelObstacle.maxX + 8, accuracy: 0.01, "Should stop flush at the 8pt margin")

        // When already flush at the exact 8pt margin, nudging further left must return start unchanged.
        let flushFrame = CGRect(x: wheelObstacle.maxX + 8, y: 260, width: widgetSize.width, height: widgetSize.height)
        let flushStart = StudioGeometry.normalizedWidget(start, forFrame: flushFrame, in: area)
        let flushResult = StudioGeometry.nudgedWidget(
            flushStart,
            by: CGSize(width: -10, height: 0),
            size: widgetSize,
            in: area,
            avoiding: [wheelObstacle]
        )
        XCTAssertEqual(flushResult, flushStart, "Already flush against obstacle must return start unchanged")

        // Also check starting from exact bottom-right corner (1, 1) and nudging upward into a lower wheel edge.
        let lowWheel = CGRect(x: 420, y: 200, width: 180, height: 210) // maxY = 410, safe maxY = 418
        // Bottom-right widget sits at minY = 480 - 10 - 48 = 422 (4pt below safe margin 418).
        let cornerStart = StudioTheme.Widget(x: 1, y: 1)
        let cornerNudged = StudioGeometry.nudgedWidget(
            cornerStart,
            by: CGSize(width: 0, height: -10),
            size: widgetSize,
            in: area,
            avoiding: [lowWheel]
        )
        XCTAssertEqual(cornerNudged.x, 1, accuracy: 1e-6, "Must not teleport from (1, 1) to (0, 0)")
        let cornerFrame = try XCTUnwrap(
            StudioGeometry.widget(cornerNudged, size: widgetSize, in: area, avoiding: [lowWheel])
        )
        XCTAssertFalse(lowWheel.insetBy(dx: -8, dy: -8).intersects(cornerFrame))
        XCTAssertEqual(cornerFrame.minY, lowWheel.maxY + 8, accuracy: 0.01)
    }

    func testNudgeFromMidLeftTowardWheelAndAgentTowardClockNeverTeleports() throws {
        // Mid-left (0, 0.5): start frame is x = 10, maxX = 130; place wheel at x = 142 (safe minX = 134 -> 4pt gap).
        let nearLeftWheel = CGRect(x: 142, y: 140, width: 200, height: 200)
        let midLeftStart = StudioTheme.Widget(x: 0, y: 0.5)

        let nudgedRight = StudioGeometry.nudgedWidget(
            midLeftStart,
            by: CGSize(width: 10, height: 0),
            size: widgetSize,
            in: area,
            avoiding: [nearLeftWheel]
        )
        XCTAssertEqual(nudgedRight.y, 0.5, accuracy: 1e-6, "Mid-left widget must stay on mid-left row, not jump to (0, 0)")
        let midLeftFrame = try XCTUnwrap(
            StudioGeometry.widget(nudgedRight, size: widgetSize, in: area, avoiding: [nearLeftWheel])
        )
        XCTAssertFalse(nearLeftWheel.insetBy(dx: -8, dy: -8).intersects(midLeftFrame))
        XCTAssertEqual(midLeftFrame.maxX, nearLeftWheel.minX - 8, accuracy: 0.01)

        // Agent widget nudging upward toward Clock obstacle at top-right.
        let clockObstacle = CGRect(x: 450, y: 10, width: 140, height: 48) // safe maxY = 66
        let agentSize = CGSize(width: 140, height: 44)
        let agentStartFrame = CGRect(x: 450, y: 71, width: agentSize.width, height: agentSize.height) // 5pt gap
        let agentStart = StudioGeometry.normalizedWidget(
            StudioTheme.Widget(x: 1, y: 0.2),
            forFrame: agentStartFrame,
            in: area
        )

        let agentNudged = StudioGeometry.nudgedWidget(
            agentStart,
            by: CGSize(width: 0, height: -10),
            size: agentSize,
            in: area,
            avoiding: [wheelObstacle, clockObstacle]
        )
        XCTAssertGreaterThan(agentNudged.x, 0.9, "Agent must stay on the right side instead of teleporting to (0, 0)")
        let agentFrame = try XCTUnwrap(
            StudioGeometry.widget(agentNudged, size: agentSize, in: area, avoiding: [wheelObstacle, clockObstacle])
        )
        XCTAssertFalse(clockObstacle.insetBy(dx: -8, dy: -8).intersects(agentFrame))
        XCTAssertEqual(agentFrame.minY, clockObstacle.maxY + 8, accuracy: 0.01)
    }

    func testAlreadyOverlappingStartEscapesToValidNonOverlappingPosition() throws {
        // Widget sits dead-center inside the wheel obstacle (e.g. window shrank onto widget).
        let overlappingStart = StudioTheme.Widget(x: 0.5, y: 0.5)

        let escaped = StudioGeometry.nudgedWidget(
            overlappingStart,
            by: CGSize(width: 10, height: 0),
            size: widgetSize,
            in: area,
            avoiding: [wheelObstacle]
        )
        let escapedFrame = try XCTUnwrap(
            StudioGeometry.widget(escaped, size: widgetSize, in: area, avoiding: [wheelObstacle])
        )
        XCTAssertFalse(
            wheelObstacle.insetBy(dx: -8, dy: -8).intersects(escapedFrame),
            "Overlapping start must still escape to a valid non-overlapping position"
        )
    }

    func testNonFiniteAndInvalidInputsDegradeSafelyReturningStart() {
        let start = StudioTheme.Widget(x: 0.72, y: 0.34)
        let validStep = CGSize(width: 10, height: 0)

        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: CGSize(width: CGFloat.nan, height: 0), size: widgetSize, in: area, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: CGSize(width: 0, height: CGFloat.infinity), size: widgetSize, in: area, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: CGSize(width: CGFloat.nan, height: 48), in: area, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: CGSize(width: 120, height: CGFloat.infinity), in: area, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: CGSize(width: 0, height: 48), in: area, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: widgetSize, in: .zero, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: widgetSize, in: .null, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(start, by: validStep, size: widgetSize, in: .infinite, avoiding: [wheelObstacle]),
            start
        )
        XCTAssertEqual(
            StudioGeometry.nudgedWidget(
                start,
                by: validStep,
                size: widgetSize,
                in: CGRect(x: 0, y: 0, width: CGFloat.nan, height: 480),
                avoiding: [wheelObstacle]
            ),
            start
        )
    }
}
