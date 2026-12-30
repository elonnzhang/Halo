import CoreGraphics
import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

final class Wave171LauncherGeometryTests: XCTestCase {
    private static func rectsOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.intersects(b) && !a.intersection(b).isEmpty
    }

    private static func clearsDisc(
        _ rect: CGRect,
        discRadius: CGFloat,
        clearance: CGFloat = ArcWindowShelfLayout.discClearance
    ) -> Bool {
        guard discRadius > 0 else { return true }
        let nx = min(max(0, rect.minX), rect.maxX)
        let ny = min(max(0, rect.minY), rect.maxY)
        return hypot(nx, ny) > discRadius + clearance
    }

    /// Converts a desired y-up `safe` rect (already inset by `edgeMargin`) into
    /// SwiftUI y-down `visibleBounds` for `ArcWindowShelfLayout.resolve`.
    private static func visibleBounds(forSafeRect safe: CGRect) -> CGRect {
        let visibleUp = safe.insetBy(
            dx: -ArcWindowShelfLayout.edgeMargin,
            dy: -ArcWindowShelfLayout.edgeMargin
        )
        return CGRect(
            x: visibleUp.minX,
            y: -visibleUp.maxY,
            width: visibleUp.width,
            height: visibleUp.height
        )
    }

    // MARK: - 1. ProfileTabBar pre-scale clamping & post-scale layout metrics

    func test_profileTabBarLayoutMetrics_preservesPreScaleWidthUnderSubUnitScaleAndScalesHeight() {
        let scales: [CGFloat] = [0.80, 0.90, 1.0, 1.15]
        let viewports: [CGFloat] = [640, 1280]
        let naturalHeight: CGFloat = 34

        for viewportWidth in viewports {
            let outerLimit = viewportWidth - 32
            for scale in scales {
                let expectedPreScaleMax = outerLimit / scale

                // Within pre-scale cap: width is preserved (never truncated at viewportWidth)
                // and height scales proportionally.
                let midNaturalWidth = expectedPreScaleMax * 0.90
                let midMetrics = HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: midNaturalWidth,
                    naturalHeight: naturalHeight,
                    viewportWidth: viewportWidth,
                    scale: scale
                )
                XCTAssertEqual(midMetrics.proposedPreScaleWidth, expectedPreScaleMax, accuracy: 0.001)
                XCTAssertEqual(midMetrics.placedPreScaleWidth, midNaturalWidth, accuracy: 0.001)
                XCTAssertEqual(midMetrics.scaledSize.width, midNaturalWidth * scale, accuracy: 0.001)
                XCTAssertLessThanOrEqual(midMetrics.scaledSize.width, outerLimit + 0.001)
                XCTAssertEqual(midMetrics.scaledSize.height, naturalHeight * scale, accuracy: 0.001)

                // Exceeding pre-scale cap: clamps cleanly to preScaleMaxWidth and outerLimit.
                let overflowMetrics = HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: expectedPreScaleMax + 500,
                    naturalHeight: naturalHeight,
                    viewportWidth: viewportWidth,
                    scale: scale
                )
                XCTAssertEqual(overflowMetrics.placedPreScaleWidth, expectedPreScaleMax, accuracy: 0.001)
                XCTAssertEqual(overflowMetrics.scaledSize.width, outerLimit, accuracy: 0.001)
                XCTAssertEqual(overflowMetrics.scaledSize.height, naturalHeight * scale, accuracy: 0.001)
            }
        }

        // Exact sub-unit scale regression: panelScale == 0.80, viewportWidth == 1280,
        // naturalWidth == 1400 (> viewportWidth, <= 1560).
        let subUnit = HoneycombGridView.profileTabBarLayoutMetrics(
            naturalWidth: 1400,
            naturalHeight: 34,
            viewportWidth: 1280,
            scale: 0.80
        )
        XCTAssertEqual(subUnit.proposedPreScaleWidth, 1560, accuracy: 0.001)
        XCTAssertEqual(subUnit.placedPreScaleWidth, 1400, accuracy: 0.001)
        XCTAssertEqual(subUnit.scaledSize.width, 1120, accuracy: 0.001)
        XCTAssertLessThanOrEqual(subUnit.scaledSize.width, 1248)
        XCTAssertEqual(subUnit.scaledSize.height, 34 * 0.80, accuracy: 0.001)

        // Exact overflow regression at panelScale == 0.80, viewportWidth == 1280, naturalWidth == 2000.
        let overflow = HoneycombGridView.profileTabBarLayoutMetrics(
            naturalWidth: 2000,
            naturalHeight: 34,
            viewportWidth: 1280,
            scale: 0.80
        )
        XCTAssertEqual(overflow.placedPreScaleWidth, 1560, accuracy: 0.001)
        XCTAssertEqual(overflow.scaledSize.width, 1248, accuracy: 0.001)
        XCTAssertEqual(overflow.scaledSize.height, 34 * 0.80, accuracy: 0.001)

        // Super-unit scale reserves expanded height so scaled-up bar clears searchBarRow.
        let superUnit = HoneycombGridView.profileTabBarLayoutMetrics(
            naturalWidth: 1400,
            naturalHeight: 34,
            viewportWidth: 1280,
            scale: 1.15
        )
        XCTAssertEqual(superUnit.proposedPreScaleWidth, 1248 / 1.15, accuracy: 0.001)
        XCTAssertEqual(superUnit.placedPreScaleWidth, 1248 / 1.15, accuracy: 0.001)
        XCTAssertEqual(superUnit.scaledSize.width, 1248, accuracy: 0.001)
        XCTAssertEqual(superUnit.scaledSize.height, 34 * 1.15, accuracy: 0.001)

        // Non-finite, zero, and negative inputs never produce NaN or negative dimensions.
        let badValues: [CGFloat] = [.nan, .infinity, -.infinity, 0, -40]
        for bad in badValues {
            let cases = [
                HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: bad,
                    naturalHeight: 34,
                    viewportWidth: 1280,
                    scale: 0.80
                ),
                HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: 600,
                    naturalHeight: bad,
                    viewportWidth: 1280,
                    scale: 0.80
                ),
                HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: 600,
                    naturalHeight: 34,
                    viewportWidth: bad,
                    scale: 0.80
                ),
                HoneycombGridView.profileTabBarLayoutMetrics(
                    naturalWidth: 600,
                    naturalHeight: 34,
                    viewportWidth: 1280,
                    scale: bad
                ),
            ]
            for m in cases {
                XCTAssertTrue(m.proposedPreScaleWidth.isFinite && m.proposedPreScaleWidth >= 0)
                XCTAssertTrue(m.placedPreScaleWidth.isFinite && m.placedPreScaleWidth >= 0)
                XCTAssertTrue(m.scaledSize.width.isFinite && m.scaledSize.width >= 0)
                XCTAssertTrue(m.scaledSize.height.isFinite && m.scaledSize.height >= 0)
            }
        }
    }

    // MARK: - 2. ImageRenderer smoke test for ScaledWidthLayout wrapping ProfileTabBar

    @MainActor
    func test_scaledWidthLayout_imageRenderer_rendersMultiProfileTabBarWithoutPreScaleClip() throws {
        let viewportWidth: CGFloat = 640
        let scale: CGFloat = 0.80
        let preScaleMaxWidth = HoneycombGridView.profileTabBarMaxWidth(
            viewportWidth: viewportWidth,
            scale: scale
        )
        XCTAssertEqual(preScaleMaxWidth, 760, accuracy: 0.001)

        let activeID = UUID()
        let pills: [ProfilePill] = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: activeID, name: "Engineering", tint: nil),
            ProfilePill(id: UUID(), name: "Design Systems", tint: nil),
            ProfilePill(id: UUID(), name: "Communication", tint: nil),
            ProfilePill(id: UUID(), name: "Media Studio", tint: nil),
            ProfilePill(id: UUID(), name: "Utilities & Ops", tint: nil),
            ProfilePill(id: UUID(), name: "Research Notes", tint: nil),
        ]

        let naturalBar = ProfileTabBar(
            pills: pills,
            activeID: activeID,
            onSwitch: { _ in },
            maxWidth: preScaleMaxWidth,
            reduceTransparencyOverride: true
        )
        .environment(\.colorScheme, .dark)

        let naturalRenderer = ImageRenderer(content: naturalBar)
        naturalRenderer.scale = 1.0
        let naturalImage = try XCTUnwrap(
            naturalRenderer.cgImage,
            "Expected unscaled ProfileTabBar CGImage from ImageRenderer"
        )
        let naturalWidth = CGFloat(naturalImage.width)
        let naturalHeight = CGFloat(naturalImage.height)
        XCTAssertGreaterThan(
            naturalWidth,
            viewportWidth,
            "Multi-profile natural width (\(naturalWidth)) should exceed viewportWidth (\(viewportWidth)) to exercise pre-scale recovery"
        )
        XCTAssertLessThanOrEqual(naturalWidth, preScaleMaxWidth + 2)
        XCTAssertGreaterThan(naturalHeight, 0)

        let scaledView = ScaledWidthLayout(
            preScaleMaxWidth: preScaleMaxWidth,
            scale: scale,
            viewportWidth: viewportWidth
        ) {
            ProfileTabBar(
                pills: pills,
                activeID: activeID,
                onSwitch: { _ in },
                maxWidth: preScaleMaxWidth,
                reduceTransparencyOverride: true
            )
            .scaleEffect(scale)
        }
        .environment(\.colorScheme, .dark)

        let scaledRenderer = ImageRenderer(content: scaledView)
        scaledRenderer.scale = 1.0
        let scaledImage = try XCTUnwrap(
            scaledRenderer.cgImage,
            "Expected ScaledWidthLayout-wrapped ProfileTabBar CGImage from ImageRenderer"
        )
        let renderedWidth = CGFloat(scaledImage.width)
        let renderedHeight = CGFloat(scaledImage.height)
        let expectedMetrics = HoneycombGridView.profileTabBarLayoutMetrics(
            naturalWidth: naturalWidth,
            naturalHeight: naturalHeight,
            viewportWidth: viewportWidth,
            scale: scale
        )

        XCTAssertGreaterThan(
            renderedWidth,
            viewportWidth * scale,
            "Rendered width (\(renderedWidth)) must recover width past legacy viewportWidth * scale clip (\(viewportWidth * scale))"
        )
        XCTAssertLessThanOrEqual(
            renderedWidth,
            viewportWidth - 32 + 1,
            "Rendered scaled ProfileTabBar width (\(renderedWidth)) must stay within viewportWidth - 32 (\(viewportWidth - 32))"
        )
        XCTAssertEqual(
            renderedWidth,
            expectedMetrics.scaledSize.width,
            accuracy: 2.0,
            "Rendered width (\(renderedWidth)) should match post-scale metrics (\(expectedMetrics.scaledSize.width))"
        )
        XCTAssertEqual(
            renderedHeight,
            expectedMetrics.scaledSize.height,
            accuracy: 2.0,
            "Rendered height (\(renderedHeight)) should match scaled natural height (\(expectedMetrics.scaledSize.height))"
        )
    }

    // MARK: - 3. ArcWindowShelfLayout Step 2 terminal maxY edge with sub-step remainder

    func test_arcWindowShelfLayout_step2_samplesTerminalMaxYEdgeWithSubStepRemainder() {
        let canvasDiameter: CGFloat = 700
        let windowCount = 1
        let height = ArcWindowShelfLayout.stackHeight(windowCount: windowCount) // 24pt

        // Case A (width == 200): safe.maxY - height - safe.minY == 3pt (remainder 3pt mod 4pt).
        // All 4pt-aligned y positions (y == 100) overlap the wheel disc (R + 8 == 138), while
        // ONLY y == safe.maxY - height == 103 at x == 94 clears the disc and chip exclusion rects.
        let safe200 = CGRect(x: 90, y: 100, width: 204, height: height + 3)
        XCTAssertEqual(
            (safe200.maxY - height - safe200.minY).truncatingRemainder(dividingBy: ArcWindowShelfLayout.slideStep),
            3,
            accuracy: 1e-6
        )
        let visible200 = Self.visibleBounds(forSafeRect: safe200)
        let discRadius200: CGFloat = 130 // clearance boundary = 138
        let chipCenters200: [CGPoint] = [CGPoint(x: 30, y: 100)] // exclusion stays left of x == 94
        let exclusionRects200 = chipCenters200.flatMap {
            ArcWindowShelfLayout.chipExclusionRects(
                center: $0,
                canvasDiameter: canvasDiameter,
                visibleBounds: visible200
            )
        }

        let shelf200 = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi * 0.75,
            windowCount: windowCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible200,
            discRadius: discRadius200,
            chipCenters: chipCenters200
        )
        XCTAssertEqual(shelf200.size.width, 200, accuracy: 0.001)
        XCTAssertLessThanOrEqual(shelf200.frame.maxY, safe200.maxY + 0.01)
        XCTAssertEqual(shelf200.frame.minY, safe200.maxY - height, accuracy: 0.01)
        XCTAssertTrue(Self.clearsDisc(shelf200.frame, discRadius: discRadius200))
        for rect in exclusionRects200 {
            XCTAssertFalse(Self.rectsOverlap(shelf200.frame, rect))
        }

        // Case B (Step-2-exclusive, width == 180): safe.width == 183 (< 200 so Step 1 cannot match).
        // Both (safe.maxY - height - safe.minY) == 3pt and (safe.maxX - 180 - safe.minX) == 3pt
        // (remainder 3pt mod 4pt). Every 4pt-aligned Step-2 candidate collides with disc (R + 8 == 144),
        // and ONLY the terminal maxY edge (103, 103) clears. Without terminal edge sampling, resolve
        // would shrink to 160pt or fall through to Step 3.
        let safe180 = CGRect(x: 100, y: 100, width: 183, height: height + 3)
        XCTAssertEqual(
            (safe180.maxY - height - safe180.minY).truncatingRemainder(dividingBy: ArcWindowShelfLayout.slideStep),
            3,
            accuracy: 1e-6
        )
        let visible180 = Self.visibleBounds(forSafeRect: safe180)
        let discRadius180: CGFloat = 136 // clearance boundary = 144
        let shelf180 = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi * 0.75,
            windowCount: windowCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible180,
            discRadius: discRadius180,
            chipCenters: []
        )
        XCTAssertEqual(shelf180.size.width, 180, accuracy: 0.001)
        XCTAssertEqual(shelf180.frame.minY, safe180.maxY - height, accuracy: 0.01)
        XCTAssertLessThanOrEqual(shelf180.frame.maxY, safe180.maxY + 0.01)
        XCTAssertTrue(Self.clearsDisc(shelf180.frame, discRadius: discRadius180))
    }

    // MARK: - 4. ArcWindowShelfLayout Step 2 terminal maxX edge with sub-step remainder

    func test_arcWindowShelfLayout_step2_samplesTerminalMaxXEdgeWithSubStepRemainder() {
        let canvasDiameter: CGFloat = 700
        let windowCount = 1
        let height = ArcWindowShelfLayout.stackHeight(windowCount: windowCount) // 24pt

        // Case A (width == 200): safe.maxX - 200 - safe.minX == 3pt (remainder 3pt mod 4pt).
        // All 4pt-aligned x positions (x == 100) overlap the wheel disc (R + 8 == 138), while
        // ONLY x == safe.maxX - 200 == 103 at y == 94 clears the disc and chip exclusion rects.
        let safe200 = CGRect(x: 100, y: 90, width: 203, height: height + 4)
        XCTAssertEqual(
            (safe200.maxX - 200 - safe200.minX).truncatingRemainder(dividingBy: ArcWindowShelfLayout.slideStep),
            3,
            accuracy: 1e-6
        )
        let visible200 = Self.visibleBounds(forSafeRect: safe200)
        let discRadius200: CGFloat = 130 // clearance boundary = 138
        let chipCenters200: [CGPoint] = [CGPoint(x: 100, y: 30)] // exclusion stays below y == 94
        let exclusionRects200 = chipCenters200.flatMap {
            ArcWindowShelfLayout.chipExclusionRects(
                center: $0,
                canvasDiameter: canvasDiameter,
                visibleBounds: visible200
            )
        }

        let shelf200 = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi * 0.75,
            windowCount: windowCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible200,
            discRadius: discRadius200,
            chipCenters: chipCenters200
        )
        XCTAssertEqual(shelf200.size.width, 200, accuracy: 0.001)
        XCTAssertLessThanOrEqual(shelf200.frame.maxX, safe200.maxX + 0.01)
        XCTAssertEqual(shelf200.frame.minX, safe200.maxX - 200, accuracy: 0.01)
        XCTAssertTrue(Self.clearsDisc(shelf200.frame, discRadius: discRadius200))
        for rect in exclusionRects200 {
            XCTAssertFalse(Self.rectsOverlap(shelf200.frame, rect))
        }

        // Case B (Step-2-exclusive, width == 180): safe.width == 207, so Step 1 runs at width == 200
        // and rejects every corner (max hypot 148.5 <= 162). Step 2 at width == 180 has
        // (safe.maxX - 180 - safe.minX) == 27pt (6*4 + 3, remainder 3pt mod 4pt) and
        // (safe.maxY - height - safe.minY) == 3pt (remainder 3pt mod 4pt). Every 4pt-aligned
        // x <= 124 and y == 100 candidate collides with disc (R + 8 == 162), while ONLY the
        // terminal maxX edge (127, 103) clears (hypot 163.52 > 162).
        let safe180 = CGRect(x: 100, y: 100, width: 207, height: height + 3)
        XCTAssertEqual(
            (safe180.maxX - 180 - safe180.minX).truncatingRemainder(dividingBy: ArcWindowShelfLayout.slideStep),
            3,
            accuracy: 1e-6
        )
        let visible180 = Self.visibleBounds(forSafeRect: safe180)
        let discRadius180: CGFloat = 154 // clearance boundary = 162
        let shelf180 = ArcWindowShelfLayout.resolve(
            slotAngle: -.pi * 0.75,
            windowCount: windowCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visible180,
            discRadius: discRadius180,
            chipCenters: []
        )
        XCTAssertEqual(shelf180.size.width, 180, accuracy: 0.001)
        XCTAssertEqual(shelf180.frame.minX, safe180.maxX - 180, accuracy: 0.01)
        XCTAssertLessThanOrEqual(shelf180.frame.maxX, safe180.maxX + 0.01)
        XCTAssertTrue(Self.clearsDisc(shelf180.frame, discRadius: discRadius180))
    }
}
