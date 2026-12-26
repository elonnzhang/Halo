import XCTest
import CoreGraphics
@testable import HaloUI

final class GridChromeInsetTests: XCTestCase {
    private let pillCounts = [0, 1, 2, 5]
    private let menuBarInsets: [CGFloat] = [0, 24, 38]

    func testViewportTopSafeInsetMatrixForPillCountAndMenuBarInset() {
        for pillCount in pillCounts {
            let expectedBase: CGFloat = pillCount > 1 ? 86 : 52
            for menuBarInset in menuBarInsets {
                let inset = GridState.viewportTopSafeInset(
                    profilePillCount: pillCount,
                    menuBarInset: menuBarInset
                )
                XCTAssertEqual(
                    inset,
                    expectedBase + menuBarInset,
                    accuracy: 0.001,
                    "pillCount=\(pillCount) menuBarInset=\(menuBarInset)"
                )
            }
        }
    }

    func testViewportTopSafeInsetClampsNegativeMenuBarInsetToZero() {
        for pillCount in pillCounts {
            let expectedBase: CGFloat = pillCount > 1 ? 86 : 52
            XCTAssertEqual(
                GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: -12),
                expectedBase,
                accuracy: 0.001,
                "pillCount=\(pillCount)"
            )
        }
    }

    func testCursorOffsetFromViewportCenterConsistentAcrossDisplaysAndChrome() {
        let frames = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1920, y: -200, width: 2560, height: 1440),
        ]

        for frame in frames {
            for pillCount in pillCounts {
                for menuBarInset in menuBarInsets {
                    let topSafeInset = GridState.viewportTopSafeInset(
                        profilePillCount: pillCount,
                        menuBarInset: menuBarInset
                    )
                    let centerYDown = topSafeInset + (frame.height - topSafeInset) / 2
                    let centerMouse = CGPoint(x: frame.midX, y: frame.maxY - centerYDown)

                    let atCenter = GridState.cursorOffsetFromViewportCenter(
                        mouse: centerMouse,
                        panelFrame: frame,
                        topSafeInset: topSafeInset
                    )
                    XCTAssertEqual(atCenter.width, 0, accuracy: 0.001)
                    XCTAssertEqual(atCenter.height, 0, accuracy: 0.001)

                    // Cocoa screen coordinates are y-up; SwiftUI view offsets are y-down.
                    let shiftedMouse = CGPoint(x: centerMouse.x + 75, y: centerMouse.y + 45)
                    let shifted = GridState.cursorOffsetFromViewportCenter(
                        mouse: shiftedMouse,
                        panelFrame: frame,
                        topSafeInset: topSafeInset
                    )
                    XCTAssertEqual(shifted.width, 75, accuracy: 0.001)
                    XCTAssertEqual(shifted.height, -45, accuracy: 0.001)

                    let outsideMouse = CGPoint(x: frame.minX - 1, y: frame.midY)
                    XCTAssertEqual(
                        GridState.cursorOffsetFromViewportCenter(
                            mouse: outsideMouse,
                            panelFrame: frame,
                            topSafeInset: topSafeInset
                        ),
                        .zero
                    )
                }
            }
        }
    }

    @MainActor
    func testViewportTopSafeInsetAlignsZoomCenterWithLensHitTestCenter() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let gridState = GridState()
        let lens = gridState.lens
        let ids = (0..<19).map { "com.example.app\($0)" }
        lens.sync(ids: ids, metrics: .scaled(1))

        for pillCount in pillCounts {
            for menuBarInset in menuBarInsets {
                let topSafeInset = GridState.viewportTopSafeInset(
                    profilePillCount: pillCount,
                    menuBarInset: menuBarInset
                )
                let centerYDown = topSafeInset + (frame.height - topSafeInset) / 2
                let viewCenter = CGPoint(x: frame.width / 2, y: centerYDown)
                let screenCenter = CGPoint(x: frame.minX + viewCenter.x, y: frame.maxY - viewCenter.y)

                let anchor = GridState.cursorOffsetFromViewportCenter(
                    mouse: screenCenter,
                    panelFrame: frame,
                    topSafeInset: topSafeInset
                )
                XCTAssertEqual(anchor.width, 0, accuracy: 0.001)
                XCTAssertEqual(anchor.height, 0, accuracy: 0.001)

                let hit = lens.hitTest(
                    viewPoint: viewCenter,
                    viewSize: frame.size,
                    topSafeInset: topSafeInset
                )
                XCTAssertEqual(
                    hit,
                    "com.example.app0",
                    "pillCount=\(pillCount) menuBarInset=\(menuBarInset)"
                )
            }
        }
    }

    @MainActor
    func testHitTestExcludesTopSafeInsetEvenWhenZoomedIconsIntrudeAboveChrome() throws {
        // Exercise both a standard 1440×900 viewport in flat-grid mode (maxTilt=0)
        // and default curved metrics on a compact viewport height at 1.65× zoom —
        // both produce visible icons whose hit circles genuinely intrude into y < topSafeInset.
        let topSafeInset = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: 38)
        let scenarios: [(label: String, viewSize: CGSize, metrics: HoneycombLensGeometry.Metrics, zoomAnchor: CGSize)] = [
            (
                "flat-1440x900",
                CGSize(width: 1440, height: 900),
                HoneycombLensGeometry.Metrics(
                    iconSize: HoneycombLensGeometry.baseIconSize,
                    spacing: HoneycombLensGeometry.baseSpacing,
                    maxTilt: 0,
                    topInset: topSafeInset
                ),
                CGSize(width: 0, height: 100)
            ),
            (
                "curved-compact",
                CGSize(width: 1280, height: 360),
                HoneycombLensGeometry.Metrics(
                    iconSize: HoneycombLensGeometry.baseIconSize,
                    spacing: HoneycombLensGeometry.baseSpacing,
                    maxTilt: HoneycombLensGeometry.maxTilt,
                    topInset: topSafeInset
                ),
                CGSize(width: 0, height: 100)
            ),
        ]

        let ids = (0..<61).map { "com.example.app\($0)" }

        for scenario in scenarios {
            let gridState = GridState()
            let lens = gridState.lens
            lens.reduceMotionOverride = true
            lens.sync(ids: ids, metrics: scenario.metrics)
            lens.zoomBy(factor: 1.65, anchorOffset: scenario.zoomAnchor)

            XCTAssertEqual(lens.zoom, 1.65, accuracy: 0.001, scenario.label)
            XCTAssertFalse(lens.isMoving, scenario.label)

            let viewSize = scenario.viewSize
            let effectiveHeight = max(1, viewSize.height - topSafeInset)
            let centre = CGPoint(x: viewSize.width / 2, y: topSafeInset + effectiveHeight / 2)
            var hitMetrics = lens.metrics
            hitMetrics.topInset = topSafeInset

            // Locate a visible icon at 1.65× zoom whose hit circle genuinely straddles
            // `topSafeInset` (extends above `topSafeInset` while also covering points
            // at or below `topSafeInset`).
            var intruding: (id: String, placement: HoneycombLensGeometry.Placement)?
            for i in lens.displayCells.indices {
                let p = HoneycombLensGeometry.place(
                    cell: lens.displayCells[i],
                    at: lens.at,
                    viewSize: viewSize,
                    metrics: hitMetrics,
                    zoom: lens.zoom,
                    centre: centre
                )
                let hitRadius = p.size * 0.54
                if p.opacity > 0.15,
                   p.center.y - hitRadius < topSafeInset - 1,
                   p.center.y + hitRadius >= topSafeInset + 1 {
                    intruding = (ids[i], p)
                    break
                }
            }

            let target = try XCTUnwrap(
                intruding,
                "\(scenario.label): expected at least one zoomed icon's hit circle to intrude above topSafeInset=\(topSafeInset)"
            )
            let hitRadius = target.placement.size * 0.54

            // Point inside the icon's hit circle, but above `topSafeInset` (inside top chrome).
            let aboveSafeInset = CGPoint(x: target.placement.center.x, y: topSafeInset - 1)
            XCTAssertLessThanOrEqual(
                hypot(aboveSafeInset.x - target.placement.center.x, aboveSafeInset.y - target.placement.center.y),
                hitRadius,
                "\(scenario.label): test point must lie strictly inside the icon's geometric hit circle"
            )
            XCTAssertNil(
                lens.hitTest(viewPoint: aboveSafeInset, viewSize: viewSize, topSafeInset: topSafeInset),
                "\(scenario.label): hitTest must ignore points above topSafeInset even when inside a zoomed icon's hit circle"
            )

            // Point at/below `topSafeInset` inside the same icon's hit circle still hits normally.
            let atSafeInset = CGPoint(x: target.placement.center.x, y: topSafeInset)
            let hitAtBoundary = lens.hitTest(viewPoint: atSafeInset, viewSize: viewSize, topSafeInset: topSafeInset)
            XCTAssertNotNil(hitAtBoundary, "\(scenario.label): hitTest must still hit icons at y == topSafeInset")

            let belowSafeInset = CGPoint(
                x: target.placement.center.x,
                y: max(topSafeInset + 1, target.placement.center.y)
            )
            let hitBelow = lens.hitTest(viewPoint: belowSafeInset, viewSize: viewSize, topSafeInset: topSafeInset)
            XCTAssertNotNil(hitBelow, "\(scenario.label): hitTest must still hit icons below topSafeInset")

            // GridState.hoverSelect engages hover below topSafeInset and clears it
            // immediately when the pointer moves into the top chrome band.
            gridState.hoverSelect(at: belowSafeInset, viewSize: viewSize, topSafeInset: topSafeInset)
            XCTAssertEqual(gridState.hoveredBundleID, hitBelow, scenario.label)

            gridState.hoverSelect(at: aboveSafeInset, viewSize: viewSize, topSafeInset: topSafeInset)
            XCTAssertNil(gridState.hoveredBundleID, scenario.label)
            XCTAssertEqual(gridState.selectedBundleID, lens.centredID, scenario.label)
        }
    }
}
