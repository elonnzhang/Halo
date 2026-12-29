import XCTest
import CoreGraphics
@testable import HaloUI

final class HoneycombBottomChromeClearanceTests: XCTestCase {
    // MARK: - viewportBottomSafeInset matrix

    func test_viewportBottomSafeInset_matrix() {
        let none = HoneycombGridView.viewportBottomSafeInset(
            hasSelectionBadge: false,
            hasZoomBadge: false
        )
        let zoomOnly = HoneycombGridView.viewportBottomSafeInset(
            hasSelectionBadge: false,
            hasZoomBadge: true
        )
        let selectionOnly = HoneycombGridView.viewportBottomSafeInset(
            hasSelectionBadge: true,
            hasZoomBadge: false
        )
        let both = HoneycombGridView.viewportBottomSafeInset(
            hasSelectionBadge: true,
            hasZoomBadge: true
        )

        XCTAssertEqual(none, 0, accuracy: 0.001)
        XCTAssertEqual(zoomOnly, 52, accuracy: 0.001)
        XCTAssertEqual(selectionOnly, 64, accuracy: 0.001)
        XCTAssertEqual(both, 94, accuracy: 0.001)

        // Monotonicity: each visible bottom capsule strictly raises the safe inset.
        XCTAssertGreaterThan(zoomOnly, none)
        XCTAssertGreaterThan(selectionOnly, none)
        XCTAssertGreaterThan(selectionOnly, zoomOnly)
        XCTAssertGreaterThan(both, selectionOnly)
        XCTAssertGreaterThan(both, zoomOnly)
    }

    // MARK: - microLabelRects bottom chrome clearance

    @MainActor
    func test_microLabelRects_clearsSelectionBadgeAndZoomBadge() {
        let viewport = CGSize(width: 400, height: 300)
        let topSafeInset: CGFloat = 52
        let edgeMargin: CGFloat = 8
        let textSize = CGSize(width: 100, height: 14) // pillW = 114, pillH = 19

        // Default `bottomSafeInset` matches explicit `0`.
        let defaultBottom = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 270),
            labelY: 310,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        let explicitZero = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 270),
            labelY: 310,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            bottomSafeInset: 0,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(defaultBottom.pillRect, explicitZero.pillRect)
        XCTAssertEqual(defaultBottom.textRect, explicitZero.textRect)

        // Interior label comfortably above even the tallest bottom chrome stack is unaffected.
        let interior = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 120),
            labelY: 140,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            bottomSafeInset: 94,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(interior.pillRect.midY, 140, accuracy: 0.001)
        XCTAssertTrue(interior.pillRect.contains(interior.textRect))

        // Verify all four bottom-chrome inset tiers clear the bottom chrome band with edgeMargin.
        let insets: [CGFloat] = [0, 52, 64, 94]
        var previousMaxY = CGFloat.greatestFiniteMagnitude
        for bottomInset in insets {
            let (pillRect, textRect) = HoneycombLensView.microLabelRects(
                textSize: textSize,
                center: CGPoint(x: 200, y: 265),
                labelY: 295,
                viewportSize: viewport,
                topSafeInset: topSafeInset,
                bottomSafeInset: bottomInset,
                edgeMargin: edgeMargin
            )

            let expectedMaxY = viewport.height - bottomInset - edgeMargin
            XCTAssertEqual(
                pillRect.maxY,
                expectedMaxY,
                accuracy: 0.001,
                "Expected pillRect.maxY == H - bottomSafeInset - edgeMargin for bottomInset=\(bottomInset)"
            )
            XCTAssertLessThanOrEqual(pillRect.maxY, expectedMaxY + 0.001)
            XCTAssertGreaterThanOrEqual(pillRect.minY, topSafeInset + edgeMargin - 0.001)
            XCTAssertLessThan(pillRect.maxY, previousMaxY)
            previousMaxY = pillRect.maxY

            // Zero overlap with the reserved bottom capsule zone.
            if bottomInset > 0 {
                let bottomChromeBand = CGRect(
                    x: 0,
                    y: viewport.height - bottomInset,
                    width: viewport.width,
                    height: bottomInset
                )
                XCTAssertFalse(
                    pillRect.intersects(bottomChromeBand),
                    "Micro-label pill \(pillRect) must not overlap bottom chrome band \(bottomChromeBand)"
                )
            }

            XCTAssertEqual(textRect.midX, pillRect.midX, accuracy: 0.001)
            XCTAssertEqual(textRect.midY, pillRect.midY, accuracy: 0.001)
            XCTAssertTrue(pillRect.contains(textRect))
        }
    }

    // MARK: - Tight viewports & non-finite bottomSafeInset resilience

    @MainActor
    func test_microLabelRects_bottomSafeInset_tightViewportAndNonFiniteInputsStayBounded() {
        let textSize = CGSize(width: 100, height: 14) // pillW = 114, pillH = 19
        let edgeMargin: CGFloat = 8

        // 1. Tight viewport where safeTop + safeBottom + 2 * edgeMargin + pillH > height
        //    (52 + 94 + 16 + 19 = 181 > 140): collapses cleanly to minY without inversion or NaN.
        let tightViewport = CGSize(width: 400, height: 140)
        let tight = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 110),
            labelY: 130,
            viewportSize: tightViewport,
            topSafeInset: 52,
            bottomSafeInset: 94,
            edgeMargin: edgeMargin
        )
        XCTAssertTrue(tight.pillRect.origin.x.isFinite && tight.pillRect.origin.y.isFinite)
        XCTAssertTrue(tight.pillRect.width.isFinite && tight.pillRect.height.isFinite)
        XCTAssertEqual(tight.pillRect.minY, 60, accuracy: 0.001) // min(52 + 8, 140 - 19)
        XCTAssertLessThanOrEqual(tight.pillRect.maxY, tightViewport.height + 0.001)
        XCTAssertGreaterThanOrEqual(tight.pillRect.minY, 0)
        XCTAssertTrue(tight.pillRect.contains(tight.textRect))

        // 2. Very short viewport where safeTop + edgeMargin > height - pillH as well.
        let shortViewport = CGSize(width: 400, height: 64)
        let short = HoneycombLensView.microLabelRects(
            textSize: textSize, // pillH = 19 -> height - pillH = 45 < 60
            center: CGPoint(x: 200, y: 40),
            labelY: 60,
            viewportSize: shortViewport,
            topSafeInset: 52,
            bottomSafeInset: 94,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(short.pillRect.minY, shortViewport.height - short.pillRect.height, accuracy: 0.001)
        XCTAssertEqual(short.pillRect.maxY, shortViewport.height, accuracy: 0.001)
        XCTAssertTrue(short.pillRect.contains(short.textRect))

        // 3. Ultra-short viewport shorter than pillH (height = 12 < 19).
        let ultraShortViewport = CGSize(width: 400, height: 12)
        let ultraShort = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 8),
            labelY: 10,
            viewportSize: ultraShortViewport,
            topSafeInset: 52,
            bottomSafeInset: 94,
            edgeMargin: edgeMargin
        )
        XCTAssertTrue(ultraShort.pillRect.origin.y.isFinite)
        XCTAssertEqual(ultraShort.pillRect.minY, 0, accuracy: 0.001)
        XCTAssertTrue(ultraShort.pillRect.contains(ultraShort.textRect))

        // 4. Non-finite, negative, and huge finite bottomSafeInset inputs never yield NaN or overflow.
        let standardViewport = CGSize(width: 400, height: 300)
        let baselineZero = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 270),
            labelY: 310,
            viewportSize: standardViewport,
            topSafeInset: 52,
            bottomSafeInset: 0,
            edgeMargin: edgeMargin
        )

        for invalidInset: CGFloat in [.nan, .infinity, -.infinity, -1, -94] {
            let result = HoneycombLensView.microLabelRects(
                textSize: textSize,
                center: CGPoint(x: 200, y: 270),
                labelY: 310,
                viewportSize: standardViewport,
                topSafeInset: 52,
                bottomSafeInset: invalidInset,
                edgeMargin: edgeMargin
            )
            XCTAssertEqual(
                result.pillRect,
                baselineZero.pillRect,
                "Invalid bottomSafeInset \(invalidInset) must sanitize to 0"
            )
            XCTAssertEqual(result.textRect, baselineZero.textRect)
            XCTAssertTrue(result.pillRect.contains(result.textRect))
        }

        let hugeInset = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 270),
            labelY: 310,
            viewportSize: standardViewport,
            topSafeInset: 52,
            bottomSafeInset: .greatestFiniteMagnitude,
            edgeMargin: edgeMargin
        )
        XCTAssertTrue(hugeInset.pillRect.origin.x.isFinite && hugeInset.pillRect.origin.y.isFinite)
        XCTAssertTrue(hugeInset.pillRect.maxX.isFinite && hugeInset.pillRect.maxY.isFinite)
        XCTAssertEqual(hugeInset.pillRect.minY, 60, accuracy: 0.001)
        XCTAssertLessThanOrEqual(hugeInset.pillRect.maxY, standardViewport.height + 0.001)
        XCTAssertTrue(hugeInset.pillRect.contains(hugeInset.textRect))
    }
}
