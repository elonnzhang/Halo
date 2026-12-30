import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

final class Wave180WidgetCornerRelocationTests: XCTestCase {
    private func cornerRect(
        x: Double,
        y: Double,
        size: CGSize,
        in area: CGRect
    ) -> CGRect {
        let bounds = area.insetBy(dx: 10, dy: 10)
        return CGRect(
            x: bounds.minX + (bounds.width - size.width) * x,
            y: bounds.minY + (bounds.height - size.height) * y,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - Nearest-unobstructed-corner relocation

    func test_agentsAtTopRightWithClockAtTopLeftAndTopRightWheel_relocatesToBottomRightNotBottomLeft() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let clockSize = CGSize(width: 232, height: 101)
        let agentSize = CGSize(width: 214, height: 54)

        let clock = StudioTheme.Widget(x: 0.04, y: 0.06)
        let agents = StudioTheme.Widget(x: 0.96, y: 0.06)

        // Wheel summoned over top-right corner, occluding agents' preferred position and (1, 0).
        let topRightWheel = CGRect(x: 960, y: 10, width: 460, height: 460)

        let clockFrame = try XCTUnwrap(
            StudioGeometry.widget(clock, size: clockSize, in: area, avoiding: [topRightWheel])
        )
        let agentsFrame = try XCTUnwrap(
            StudioGeometry.widget(agents, size: agentSize, in: area, avoiding: [topRightWheel, clockFrame])
        )

        let expectedBottomRight = cornerRect(x: 1, y: 1, size: agentSize, in: area)
        let bottomLeft = cornerRect(x: 0, y: 1, size: agentSize, in: area)

        XCTAssertEqual(agentsFrame.minX, expectedBottomRight.minX, accuracy: 1e-6)
        XCTAssertEqual(agentsFrame.minY, expectedBottomRight.minY, accuracy: 1e-6)
        XCTAssertNotEqual(agentsFrame.minX, bottomLeft.minX)
        XCTAssertFalse(agentsFrame.intersects(topRightWheel.insetBy(dx: -8, dy: -8)))
        XCTAssertFalse(agentsFrame.intersects(clockFrame.insetBy(dx: -8, dy: -8)))
    }

    func test_widgetNearBottomRightOccludedByWheel_relocatesToNearestTopRightCornerNotTopLeft() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 166, height: 72)
        let widget = StudioTheme.Widget(x: 0.90, y: 0.90)

        // Wheel covers bottom-right corner (1, 1) and preferred (0.90, 0.90).
        let bottomRightWheel = CGRect(x: 960, y: 420, width: 470, height: 470)

        let relocated = try XCTUnwrap(
            StudioGeometry.widget(widget, size: size, in: area, avoiding: [bottomRightWheel])
        )

        // On 1440x900 landscape, (1, 0) top-right is significantly closer to (0.90, 0.90)
        // than (0, 1) bottom-left or (0, 0) top-left.
        let expectedTopRight = cornerRect(x: 1, y: 0, size: size, in: area)
        let topLeft = cornerRect(x: 0, y: 0, size: size, in: area)

        XCTAssertEqual(relocated.minX, expectedTopRight.minX, accuracy: 1e-6)
        XCTAssertEqual(relocated.minY, expectedTopRight.minY, accuracy: 1e-6)
        XCTAssertNotEqual(relocated.minX, topLeft.minX)
        XCTAssertFalse(relocated.intersects(bottomRightWheel.insetBy(dx: -8, dy: -8)))
    }

    func test_settledWidget_droppedNearBottomRightRimWithCenterWheel_settlesToBottomRightNotTopLeft() throws {
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        let centerWheel = CGRect(x: 210, y: 50, width: 480, height: 500)
        let size = CGSize(width: 166, height: 72)

        var dropped = StudioTheme.Widget(x: 0.75, y: 0.85)
        dropped.visible = true
        dropped.scale = 1.15

        // Verify the dropped widget actually overlaps the center wheel safe margin so relocation triggers.
        let preferredFrame = try XCTUnwrap(
            StudioGeometry.widget(dropped, size: size, in: area, avoiding: [])
        )
        XCTAssertTrue(centerWheel.insetBy(dx: -8, dy: -8).intersects(preferredFrame))

        let settled = StudioGeometry.settledWidget(dropped, size: size, in: area, avoiding: [centerWheel])
        XCTAssertEqual(settled.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(settled.y, 1.0, accuracy: 1e-9)
        XCTAssertEqual(settled.visible, true)
        XCTAssertEqual(settled.scale, 1.15)

        let settledFrame = try XCTUnwrap(
            StudioGeometry.widget(settled, size: size, in: area, avoiding: [centerWheel])
        )
        XCTAssertFalse(settledFrame.intersects(centerWheel.insetBy(dx: -8, dy: -8)))
    }

    // MARK: - Tie-break preservation at exact center (0.5, 0.5)

    func test_exactCenter_preservesLegacyCanonicalCornerTieBreakOrder() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let centerWheel = CGRect(x: 470, y: 200, width: 500, height: 500)
        let size = CGSize(width: 166, height: 72)
        let center = StudioTheme.Widget(x: 0.5, y: 0.5)

        let c00 = cornerRect(x: 0, y: 0, size: size, in: area)
        let c10 = cornerRect(x: 1, y: 0, size: size, in: area)
        let c01 = cornerRect(x: 0, y: 1, size: size, in: area)
        let c11 = cornerRect(x: 1, y: 1, size: size, in: area)

        let first = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel])
        )
        XCTAssertEqual(first.minX, c00.minX, accuracy: 1e-6)
        XCTAssertEqual(first.minY, c00.minY, accuracy: 1e-6)

        let second = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel, first])
        )
        XCTAssertEqual(second.minX, c10.minX, accuracy: 1e-6)
        XCTAssertEqual(second.minY, c10.minY, accuracy: 1e-6)

        let third = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel, first, second])
        )
        XCTAssertEqual(third.minX, c01.minX, accuracy: 1e-6)
        XCTAssertEqual(third.minY, c01.minY, accuracy: 1e-6)

        let fourth = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel, first, second, third])
        )
        XCTAssertEqual(fourth.minX, c11.minX, accuracy: 1e-6)
        XCTAssertEqual(fourth.minY, c11.minY, accuracy: 1e-6)

        // All four corners blocked keeps existing nil fallback.
        XCTAssertNil(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel, first, second, third, fourth])
        )
    }

    func test_nearCenterTinyOffset_picksStrictlyNearestCornerNotFarthest() throws {
        let area = CGRect(x: 0, y: 0, width: 1020, height: 1020)
        let size = CGSize(width: 100, height: 100)
        let centerWheel = CGRect(x: 310, y: 310, width: 400, height: 400)
        let slightlyBottomRight = StudioTheme.Widget(x: 0.5 + 2.5e-9, y: 0.5 + 5.0e-9)

        let relocated = try XCTUnwrap(
            StudioGeometry.widget(slightlyBottomRight, size: size, in: area, avoiding: [centerWheel])
        )
        let expectedBottomRight = cornerRect(x: 1, y: 1, size: size, in: area)
        let topLeft = cornerRect(x: 0, y: 0, size: size, in: area)

        XCTAssertEqual(relocated.minX, expectedBottomRight.minX, accuracy: 1e-6)
        XCTAssertEqual(relocated.minY, expectedBottomRight.minY, accuracy: 1e-6)
        XCTAssertNotEqual(relocated.minX, topLeft.minX)
        XCTAssertNotEqual(relocated.minY, topLeft.minY)
    }

    func test_largeOriginDisplay_exactCenterPreservesCanonicalTopLeftTieBreak() throws {
        let area = CGRect(x: 1e12, y: 1e12, width: 1440, height: 900)
        let size = CGSize(width: 166, height: 72)
        let centerWheel = CGRect(x: 1e12 + 470, y: 1e12 + 200, width: 500, height: 500)
        let center = StudioTheme.Widget(x: 0.5, y: 0.5)

        let c00 = cornerRect(x: 0, y: 0, size: size, in: area)
        let c10 = cornerRect(x: 1, y: 0, size: size, in: area)

        let first = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel])
        )
        XCTAssertEqual(first.minX, c00.minX, accuracy: 1e-3)
        XCTAssertEqual(first.minY, c00.minY, accuracy: 1e-3)

        let second = try XCTUnwrap(
            StudioGeometry.widget(center, size: size, in: area, avoiding: [centerWheel, first])
        )
        XCTAssertEqual(second.minX, c10.minX, accuracy: 1e-3)
        XCTAssertEqual(second.minY, c10.minY, accuracy: 1e-3)
    }

    // MARK: - Extreme finite & non-finite coordinate resilience

    func test_extremeFiniteAndNonFiniteCoordinates_areFiniteDeterministicAndOverflowSafe() throws {
        // 1. Extreme finite coordinates (1e150) where unscaled squared distances (1e300+) would risk overflow.
        let extremeArea = CGRect(x: 0, y: 0, width: 1.44e150, height: 0.90e150)
        let size = CGSize(width: 166, height: 72)
        let nearBottomRight = StudioTheme.Widget(x: 0.90, y: 0.90)
        let bottomRightBlocker = CGRect(x: 0.96e150, y: 0.42e150, width: 0.48e150, height: 0.48e150)

        let extremeRelocated = try XCTUnwrap(
            StudioGeometry.widget(nearBottomRight, size: size, in: extremeArea, avoiding: [bottomRightBlocker])
        )
        XCTAssertTrue(extremeRelocated.origin.x.isFinite)
        XCTAssertTrue(extremeRelocated.origin.y.isFinite)
        XCTAssertTrue(extremeRelocated.size.width.isFinite)
        XCTAssertTrue(extremeRelocated.size.height.isFinite)

        let expectedExtremeTopRight = cornerRect(x: 1, y: 0, size: size, in: extremeArea)
        XCTAssertEqual(extremeRelocated.minX, expectedExtremeTopRight.minX)
        XCTAssertEqual(extremeRelocated.minY, expectedExtremeTopRight.minY)

        // Repeat call is deterministic.
        let extremeRelocatedAgain = try XCTUnwrap(
            StudioGeometry.widget(nearBottomRight, size: size, in: extremeArea, avoiding: [bottomRightBlocker])
        )
        XCTAssertEqual(extremeRelocated, extremeRelocatedAgain)

        // 2. Non-finite widget coordinates (.nan, .infinity, -.infinity) sanitize to (0.5, 0.5)
        //    and relocate deterministically via canonical tie-break order.
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let centerWheel = CGRect(x: 470, y: 200, width: 500, height: 500)
        let expectedTopLeft = cornerRect(x: 0, y: 0, size: size, in: area)
        let expectedTopRight = cornerRect(x: 1, y: 0, size: size, in: area)

        for badWidget in [
            StudioTheme.Widget(x: .nan, y: .nan),
            StudioTheme.Widget(x: .infinity, y: -.infinity),
            StudioTheme.Widget(x: -.infinity, y: .nan),
        ] {
            let first = try XCTUnwrap(
                StudioGeometry.widget(badWidget, size: size, in: area, avoiding: [centerWheel])
            )
            XCTAssertTrue(first.origin.x.isFinite && first.origin.y.isFinite)
            XCTAssertEqual(first.minX, expectedTopLeft.minX, accuracy: 1e-6)
            XCTAssertEqual(first.minY, expectedTopLeft.minY, accuracy: 1e-6)

            let second = try XCTUnwrap(
                StudioGeometry.widget(badWidget, size: size, in: area, avoiding: [centerWheel, first])
            )
            XCTAssertTrue(second.origin.x.isFinite && second.origin.y.isFinite)
            XCTAssertEqual(second.minX, expectedTopRight.minX, accuracy: 1e-6)
            XCTAssertEqual(second.minY, expectedTopRight.minY, accuracy: 1e-6)
        }
    }
}
