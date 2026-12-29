import XCTest
import CoreGraphics
@testable import HaloUI

final class ActionArcLabelEdgeClampTests: XCTestCase {
    private let defaultCanvasDiameter: CGFloat = 660
    private let edgeMargin: CGFloat = 8

    // MARK: - 1. Centered chip requires no horizontal shift

    func test_centeredChip_returnsZeroOffsetForShortAndWideLabels() {
        let fullVisible = CGRect(x: -330, y: -330, width: 660, height: 660)
        for labelWidth in [CGFloat(42), CGFloat(118)] {
            let dx = ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 0,
                labelWidth: labelWidth,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: fullVisible,
                edgeMargin: edgeMargin
            )
            XCTAssertEqual(dx, 0, accuracy: 1e-6, "labelWidth=\(labelWidth)")
        }
    }

    // MARK: - 2. Right-edge summon shifts wide caption pill inward

    func test_rightEdgeSummon_shiftsWideLabelInwardToExactEdgeMargin() {
        let visible = CGRect(x: -330, y: -330, width: 520, height: 660) // maxX == 190
        let chipCenterX: CGFloat = 161
        let labelWidth: CGFloat = 118

        let dx = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: labelWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )

        XCTAssertEqual(dx, -38, accuracy: 1e-6)
        let rightEdge = chipCenterX + dx + labelWidth / 2
        XCTAssertEqual(rightEdge, visible.maxX - edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(rightEdge, 182, accuracy: 1e-6)
    }

    // MARK: - 3. Left-edge summon shifts wide caption pill inward

    func test_leftEdgeSummon_shiftsWideLabelInwardToExactEdgeMargin() {
        let visible = CGRect(x: -190, y: -330, width: 520, height: 660) // minX == -190
        let chipCenterX: CGFloat = -160.38
        let labelWidth: CGFloat = 118

        let dx = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: labelWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )

        let leftEdge = chipCenterX + dx - labelWidth / 2
        XCTAssertEqual(leftEdge, visible.minX + edgeMargin, accuracy: 1e-6)
        XCTAssertEqual(leftEdge, -182, accuracy: 1e-6)
        XCTAssertGreaterThan(dx, 0)
    }

    // MARK: - 4. Built-in "Fullscreen" shifts while short "Quit" stays centered

    func test_rightEdgeBuiltins_fullscreenShiftsWhileQuitStaysCentered() {
        let visible = CGRect(x: -330, y: -330, width: 520, height: 660) // maxX == 190
        let chipCenterX: CGFloat = 161

        let fullscreenWidth: CGFloat = 72
        let fullscreenDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: fullscreenWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(fullscreenDX, -15, accuracy: 1e-6)
        XCTAssertEqual(chipCenterX + fullscreenDX + fullscreenWidth / 2, 182, accuracy: 1e-6)

        let quitWidth: CGFloat = 40
        let quitDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: quitWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(quitDX, 0, accuracy: 1e-6)
    }

    // MARK: - 5. nil visibleBounds clamps against canvas bounds

    func test_nilVisibleBounds_clampsAgainstCanvasBoundsWithEdgeMargin() {
        let canvasHalf = defaultCanvasDiameter / 2 // 330
        let labelWidth: CGFloat = 118

        // Chip near right canvas rim: centered pill would reach 300 + 59 = 359 > 322.
        let rightDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: 300,
            labelWidth: labelWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: nil,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(300 + rightDX + labelWidth / 2, canvasHalf - edgeMargin, accuracy: 1e-6)

        // Chip near left canvas rim: centered pill would reach -300 - 59 = -359 < -322.
        let leftDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: -300,
            labelWidth: labelWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: nil,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(-300 + leftDX - labelWidth / 2, -canvasHalf + edgeMargin, accuracy: 1e-6)

        // Chip well inside canvas needs zero shift.
        let interiorDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: 200,
            labelWidth: labelWidth,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: nil,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(interiorDX, 0, accuracy: 1e-6)
    }

    // MARK: - 6. Multi-ring canvas diameter (760pt)

    func test_multiRingCanvas_rightEdgeSummonClampsToVisibleMargin() {
        let canvasDiameter: CGFloat = 760
        let visible = CGRect(x: -380, y: -380, width: 660, height: 760) // maxX == 280
        let chipCenterX: CGFloat = 251
        let labelWidth: CGFloat = 118

        let dx = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: labelWidth,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible,
            edgeMargin: edgeMargin
        )

        XCTAssertEqual(dx, -38, accuracy: 1e-6)
        XCTAssertEqual(chipCenterX + dx + labelWidth / 2, 272, accuracy: 1e-6)
    }

    // MARK: - 7. Degenerate, non-finite, and ultra-narrow bounds safety

    func test_degenerateNonFiniteAndUltraNarrowInputs_returnFiniteSafeOffsets() {
        // Invalid scalar arguments return 0 cleanly.
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: .nan,
                labelWidth: 118,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 0,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: -20,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: .infinity,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 118,
                canvasDiameter: 0,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 118,
                canvasDiameter: .nan,
                visibleBounds: nil
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 118,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil,
                edgeMargin: -4
            ),
            0
        )
        XCTAssertEqual(
            ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 118,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: nil,
                edgeMargin: .nan
            ),
            0
        )

        // Ultra-narrow visibleBounds where rightBound <= leftBound centers on rawSpan midpoint.
        let ultraNarrow = CGRect(x: 100, y: -330, width: 10, height: 660) // rawSpan = 10, mid = 105
        let ultraNarrowDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: 161,
            labelWidth: 118,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: ultraNarrow,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(161 + ultraNarrowDX, 105, accuracy: 1e-6)

        // Label wider than available span centers on [leftBound, rightBound] midpoint.
        let tightSpan = CGRect(x: 50, y: -330, width: 80, height: 660) // left=58, right=122, span=64 < 118, mid=90
        let tightSpanDX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: 110,
            labelWidth: 118,
            canvasDiameter: defaultCanvasDiameter,
            visibleBounds: tightSpan,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(110 + tightSpanDX, 90, accuracy: 1e-6)

        // Disjoint and non-finite CGRect inputs stay finite.
        let degenerateBounds: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
            CGRect(x: 0, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: -100, y: -100, width: CGFloat.nan, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: -50),
            CGRect(x: 1000, y: -330, width: 200, height: 660), // disjoint from canvas [-330, +330]
        ]
        for bounds in degenerateBounds {
            let dx = ActionArcGeometry.clampedChipLabelOffsetX(
                chipCenterX: 161,
                labelWidth: 118,
                canvasDiameter: defaultCanvasDiameter,
                visibleBounds: bounds,
                edgeMargin: edgeMargin
            )
            XCTAssertTrue(dx.isFinite, "expected finite offset for bounds=\(bounds), got \(dx)")
        }
    }
}
