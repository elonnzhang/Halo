import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

final class LockedEdgeAnchorPlacementTests: XCTestCase {
    private let accuracy: CGFloat = 0.001

    private func discVerticalBounds(
        for panelFrame: CGRect,
        panelSize: CGFloat,
        discSize: CGFloat
    ) -> (minY: CGFloat, maxY: CGFloat) {
        let overhang = max(0, (panelSize - discSize) / 2)
        return (panelFrame.minY + overhang, panelFrame.maxY - overhang)
    }

    func test_lockedNoneAndBottom_1280x720_at150PercentSingleRing_neverClipsBottomDisc() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let scale: CGFloat = 1.5
        let discSize: CGFloat = 380 * scale      // 570
        let panelSize: CGFloat = 660 * scale     // 990 (overhang = 210)
        let stripClearance: CGFloat = 12 * scale // 18

        let base = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visibleFrame.midX, y: visibleFrame.midY),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )

        for locked: SummonEdgeAnchor in [.none, .bottom] {
            let clamped = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: base.frame,
                edgeAnchor: locked,
                in: visibleFrame,
                panelSize: panelSize,
                discSize: discSize,
                stripClearance: stripClearance
            )

            let disc = discVerticalBounds(for: clamped, panelSize: panelSize, discSize: discSize)
            XCTAssertEqual(clamped.origin.x, base.frame.origin.x, accuracy: accuracy)
            XCTAssertEqual(clamped.size, base.frame.size)
            XCTAssertGreaterThanOrEqual(
                disc.minY,
                visibleFrame.minY - accuracy,
                "locked=\(locked) must never clip 6 o'clock visible disc below visibleFrame.minY"
            )
            XCTAssertLessThanOrEqual(
                disc.maxY,
                visibleFrame.maxY + accuracy,
                "locked=\(locked) must never clip 12 o'clock visible disc above visibleFrame.maxY"
            )
            // Tight screen clamps the shift right onto the bottom disc boundary (origin.y = -210).
            XCTAssertEqual(disc.minY, visibleFrame.minY, accuracy: accuracy)
            XCTAssertEqual(disc.maxY, discSize, accuracy: accuracy)
        }
    }

    func test_lockedNone_1280x720_at125PercentThreeRing_neverClipsBottomDisc() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let scale: CGFloat = 1.25
        let discSize: CGFloat = 520 * scale      // 650
        let panelSize: CGFloat = 740 * scale     // 925 (overhang = 137.5)
        let stripClearance: CGFloat = 12 * scale // 15

        let base = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visibleFrame.midX, y: visibleFrame.midY),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )

        let clamped = RadialPanelFrame.clampedForLockedEdgeAnchor(
            frame: base.frame,
            edgeAnchor: .none,
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize,
            stripClearance: stripClearance
        )

        let disc = discVerticalBounds(for: clamped, panelSize: panelSize, discSize: discSize)
        XCTAssertEqual(clamped.origin.x, base.frame.origin.x, accuracy: accuracy)
        XCTAssertEqual(clamped.size, base.frame.size)
        XCTAssertEqual(disc.minY, visibleFrame.minY, accuracy: accuracy)
        XCTAssertEqual(disc.maxY, visibleFrame.minY + discSize, accuracy: accuracy)
        XCTAssertLessThanOrEqual(disc.maxY, visibleFrame.maxY + accuracy)
    }

    func test_lockedTop_1280x720_at150PercentSingleRing_neverClipsTopDisc() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let scale: CGFloat = 1.5
        let discSize: CGFloat = 380 * scale      // 570
        let panelSize: CGFloat = 660 * scale     // 990 (overhang = 210)
        let stripClearance: CGFloat = 12 * scale // 18

        let base = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visibleFrame.midX, y: visibleFrame.midY),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )

        let clamped = RadialPanelFrame.clampedForLockedEdgeAnchor(
            frame: base.frame,
            edgeAnchor: .top,
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize,
            stripClearance: stripClearance
        )

        let disc = discVerticalBounds(for: clamped, panelSize: panelSize, discSize: discSize)
        XCTAssertEqual(clamped.origin.x, base.frame.origin.x, accuracy: accuracy)
        XCTAssertEqual(clamped.size, base.frame.size)
        XCTAssertLessThanOrEqual(
            disc.maxY,
            visibleFrame.maxY + accuracy,
            "locked=.top must never push 12 o'clock visible disc above visibleFrame.maxY"
        )
        XCTAssertGreaterThanOrEqual(
            disc.minY,
            visibleFrame.minY - accuracy,
            "locked=.top must keep 6 o'clock visible disc inside visibleFrame"
        )
        // Tight screen clamps the upward shift right onto the top disc boundary (origin.y = -60).
        XCTAssertEqual(disc.maxY, visibleFrame.maxY, accuracy: accuracy)
        XCTAssertEqual(disc.minY, visibleFrame.maxY - discSize, accuracy: accuracy)
    }

    func test_shortViewportShorterThanDisc_preservesVerticalCentering() {
        let shortVisible = CGRect(x: 0, y: 40, width: 1280, height: 500)
        let scale: CGFloat = 1.5
        let discSize: CGFloat = 380 * scale  // 570 > 500
        let panelSize: CGFloat = 660 * scale // 990
        let stripClearance: CGFloat = 12 * scale

        let base = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: shortVisible.midX, y: shortVisible.midY),
            in: shortVisible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(base.frame.midY, shortVisible.midY, accuracy: accuracy)

        for locked: SummonEdgeAnchor in [.none, .bottom, .top] {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: base.frame,
                edgeAnchor: locked,
                in: shortVisible,
                panelSize: panelSize,
                discSize: discSize,
                stripClearance: stripClearance
            )
            XCTAssertEqual(
                result,
                base.frame,
                "When visibleFrame.height < discSize, locked=\(locked) must preserve vertical centering"
            )
        }
    }

    func test_roomyDisplay_preservesExistingStripClearanceBehavior() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let discSize: CGFloat = 380
        let panelSize: CGFloat = 660
        let stripClearance: CGFloat = 12

        // 1. Anchor near top with locked .none -> shifts down so frame.maxY == visibleFrame.maxY + stripClearance.
        let nearTop = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: 720, y: 660),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertGreaterThan(nearTop.frame.maxY, visibleFrame.maxY + stripClearance)
        let shiftedDown = RadialPanelFrame.clampedForLockedEdgeAnchor(
            frame: nearTop.frame,
            edgeAnchor: .none,
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize,
            stripClearance: stripClearance
        )
        XCTAssertEqual(shiftedDown.maxY, visibleFrame.maxY + stripClearance, accuracy: accuracy)
        let downDisc = discVerticalBounds(for: shiftedDown, panelSize: panelSize, discSize: discSize)
        XCTAssertGreaterThanOrEqual(downDisc.minY, visibleFrame.minY - accuracy)
        XCTAssertLessThanOrEqual(downDisc.maxY, visibleFrame.maxY + accuracy)

        // 2. Anchor near bottom with locked .top -> shifts up so frame.minY == visibleFrame.minY - stripClearance.
        let nearBottom = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: 720, y: 215),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertLessThan(nearBottom.frame.minY, visibleFrame.minY - stripClearance)
        let shiftedUp = RadialPanelFrame.clampedForLockedEdgeAnchor(
            frame: nearBottom.frame,
            edgeAnchor: .top,
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize,
            stripClearance: stripClearance
        )
        XCTAssertEqual(shiftedUp.minY, visibleFrame.minY - stripClearance, accuracy: accuracy)
        let upDisc = discVerticalBounds(for: shiftedUp, panelSize: panelSize, discSize: discSize)
        XCTAssertGreaterThanOrEqual(upDisc.minY, visibleFrame.minY - accuracy)
        XCTAssertLessThanOrEqual(upDisc.maxY, visibleFrame.maxY + accuracy)

        // 3. Centered panel already within clearance stays completely untouched.
        let centered = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: 720, y: 437.5),
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )
        for locked: SummonEdgeAnchor in [.none, .bottom, .top] {
            let unchanged = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: centered.frame,
                edgeAnchor: locked,
                in: visibleFrame,
                panelSize: panelSize,
                discSize: discSize,
                stripClearance: stripClearance
            )
            XCTAssertEqual(unchanged, centered.frame)
        }
    }

    func test_nonFiniteAndNegativeInputs_returnOriginalFrame() {
        let validFrame = CGRect(x: 100, y: -135, width: 990, height: 990)
        let validVisible = CGRect(x: 0, y: 0, width: 1280, height: 720)

        let badRects: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 660, height: 660),
            CGRect(x: 0, y: CGFloat.infinity, width: 660, height: 660),
            CGRect(x: 0, y: 0, width: -10, height: 660),
            CGRect(x: 0, y: 0, width: 660, height: 0),
        ]

        for badFrame in badRects {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: badFrame,
                edgeAnchor: .none,
                in: validVisible,
                panelSize: 990,
                discSize: 570,
                stripClearance: 18
            )
            if badFrame.isNull {
                XCTAssertTrue(result.isNull)
            } else if badFrame.origin.x.isNaN {
                XCTAssertTrue(result.origin.x.isNaN)
            } else {
                XCTAssertEqual(result, badFrame)
            }
        }

        for badVisible in badRects {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: validFrame,
                edgeAnchor: .none,
                in: badVisible,
                panelSize: 990,
                discSize: 570,
                stripClearance: 18
            )
            XCTAssertEqual(result, validFrame)
        }

        for badPanel: CGFloat in [0, -1, .nan, .infinity, -.infinity] {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: validFrame,
                edgeAnchor: .none,
                in: validVisible,
                panelSize: badPanel,
                discSize: 570,
                stripClearance: 18
            )
            XCTAssertEqual(result, validFrame)
        }

        for badDisc: CGFloat in [-1, .nan, .infinity, -.infinity] {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: validFrame,
                edgeAnchor: .none,
                in: validVisible,
                panelSize: 990,
                discSize: badDisc,
                stripClearance: 18
            )
            XCTAssertEqual(result, validFrame)
        }

        for badClearance: CGFloat in [-1, .nan, .infinity, -.infinity] {
            let result = RadialPanelFrame.clampedForLockedEdgeAnchor(
                frame: validFrame,
                edgeAnchor: .top,
                in: validVisible,
                panelSize: 990,
                discSize: 570,
                stripClearance: badClearance
            )
            XCTAssertEqual(result, validFrame)
        }
    }
}
