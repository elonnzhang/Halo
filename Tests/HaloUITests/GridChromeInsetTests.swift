import XCTest
import CoreGraphics
@testable import HaloUI

final class GridChromeInsetTests: XCTestCase {
    private let pillCounts = [0, 1, 2, 5]
    private let menuBarInsets: [CGFloat] = [0, 4, 8, 24, 38]

    func testViewportTopSafeInsetMatrixForPillCountAndMenuBarInset() {
        let expectedTopPadding: [CGFloat: CGFloat] = [
            0: 18,
            4: 18,
            8: 18,
            24: 34,
            38: 48,
        ]
        for pillCount in pillCounts {
            let expectedContentHeight: CGFloat = pillCount > 1 ? 78 : 42
            for menuBarInset in menuBarInsets {
                let topPadding = GridState.topChromeTopPadding(menuBarInset: menuBarInset)
                XCTAssertEqual(
                    topPadding,
                    expectedTopPadding[menuBarInset] ?? max(18, menuBarInset + 10),
                    accuracy: 0.001,
                    "menuBarInset=\(menuBarInset)"
                )
                let inset = GridState.viewportTopSafeInset(
                    profilePillCount: pillCount,
                    menuBarInset: menuBarInset
                )
                XCTAssertEqual(
                    inset,
                    topPadding + expectedContentHeight,
                    accuracy: 0.001,
                    "pillCount=\(pillCount) menuBarInset=\(menuBarInset)"
                )
            }
        }
        // Spot-check exact contract values for auto-hidden, standard, and notched menu bars.
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 2, menuBarInset: 0), 96, accuracy: 0.001)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 0), 60, accuracy: 0.001)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 2, menuBarInset: 24), 112, accuracy: 0.001)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 24), 76, accuracy: 0.001)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 2, menuBarInset: 38), 126, accuracy: 0.001)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 38), 90, accuracy: 0.001)
    }

    func testViewportTopSafeInsetClampsNegativeAndNonFiniteMenuBarInsetToZero() {
        let invalidInsets: [CGFloat] = [-12, -0.5, .nan, .infinity, -.infinity]
        for badInset in invalidInsets {
            XCTAssertEqual(
                GridState.topChromeTopPadding(menuBarInset: badInset),
                18,
                accuracy: 0.001,
                "badInset=\(badInset)"
            )
            for pillCount in pillCounts {
                let expected: CGFloat = pillCount > 1 ? 96 : 60
                XCTAssertEqual(
                    GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: badInset),
                    expected,
                    accuracy: 0.001,
                    "pillCount=\(pillCount) badInset=\(badInset)"
                )
            }
        }
    }

    @MainActor
    func testViewportTopSafeInsetStrictlyClearsRenderedTopChromeAcrossAutoHideAndNotch() throws {
        // Rendered topChrome height below topPadding:
        // - multi-profile: scaled ProfileTabBar + 10pt spacing + active searchPill ≈ 75pt
        // - single-profile: active searchPill ≈ 32pt
        let allInsets: [CGFloat] = [0, 1, 4, 8, 12, 24, 38, 44]
        for menuBarInset in allInsets {
            let topPadding = GridState.topChromeTopPadding(menuBarInset: menuBarInset)
            let multiInset = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset)
            let singleInset = GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: menuBarInset)

            XCTAssertGreaterThanOrEqual(
                multiInset,
                topPadding + 75,
                "multi-profile safe inset must clear rendered topChrome at menuBarInset=\(menuBarInset)"
            )
            XCTAssertGreaterThanOrEqual(
                singleInset,
                topPadding + 32,
                "single-profile safe inset must clear rendered topChrome at menuBarInset=\(menuBarInset)"
            )
        }

        // Regression check for auto-hidden menu bar / fullscreen Space (`menuBarInset == 0`):
        // even when zoomed icons extend underneath the search pill's bottom edge,
        // `lens.hitTest` must return `nil` along the bottom edge of `searchPill`.
        let viewSize = CGSize(width: 1280, height: 360)
        let ids = (0..<61).map { "com.example.app\($0)" }
        let autoHidePadding = GridState.topChromeTopPadding(menuBarInset: 0) // 18pt

        for (label, pillCount, renderedChromeHeight) in [
            ("multi-profile-autohide", 3, CGFloat(75)),
            ("single-profile-autohide", 1, CGFloat(32)),
        ] {
            let topSafeInset = GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: 0)
            let searchPillBottomY = autoHidePadding + renderedChromeHeight
            XCTAssertLessThan(searchPillBottomY, topSafeInset, label)

            let gridState = GridState()
            let lens = gridState.lens
            lens.reduceMotionOverride = true
            let metrics = HoneycombLensGeometry.Metrics(
                iconSize: HoneycombLensGeometry.baseIconSize,
                spacing: HoneycombLensGeometry.baseSpacing,
                maxTilt: 0,
                topInset: topSafeInset
            )
            let effectiveHeight = max(1, viewSize.height - topSafeInset)
            let centre = CGPoint(x: viewSize.width / 2, y: topSafeInset + effectiveHeight / 2)
            let availHalfH = max(1, effectiveHeight / 2 - 16)
            let bezelBand = min(56, availHalfH * 0.25)
            let innerHalfH = max(1, availHalfH - bezelBand)
            let zoomFactor: CGFloat = 1.65
            let anchorY = (innerHalfH + 8) / (zoomFactor - 1)
            lens.sync(ids: ids, metrics: metrics)
            lens.zoomBy(factor: zoomFactor, anchorOffset: CGSize(width: 0, height: anchorY))

            // Find an icon whose geometric hit circle genuinely covers `y == searchPillBottomY`.
            var covering: HoneycombLensGeometry.Placement?
            for cell in lens.displayCells {
                let p = HoneycombLensGeometry.place(
                    cell: cell,
                    at: lens.at,
                    viewSize: viewSize,
                    metrics: metrics,
                    zoom: lens.zoom,
                    centre: centre
                )
                let hitRadius = p.size * 0.54
                if p.opacity > 0.15,
                   abs(searchPillBottomY - p.center.y) <= hitRadius {
                    covering = p
                    break
                }
            }

            let target = try XCTUnwrap(
                covering,
                "\(label): expected at least one zoomed icon to reach searchPill bottom edge y=\(searchPillBottomY)"
            )
            let pointOnSearchPillBottom = CGPoint(x: target.center.x, y: searchPillBottomY)
            XCTAssertNil(
                lens.hitTest(viewPoint: pointOnSearchPillBottom, viewSize: viewSize, topSafeInset: topSafeInset),
                "\(label): lens.hitTest must return nil along searchPill bottom edge y=\(searchPillBottomY) when menuBarInset == 0"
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

    // MARK: - Panel-scale aware ProfileTabBar safe inset

    func testViewportTopSafeInsetSubUnitUnitAndNonFinitePanelScaleMatchBaseline() {
        let baselineScales: [CGFloat] = [0.5, 0.8, 1.0, .nan, .infinity, -.infinity]
        let expectedCases: [(pillCount: Int, menuBarInset: CGFloat, expected: CGFloat)] = [
            (2, 0, 96),
            (1, 0, 60),
            (2, 24, 112),
            (1, 24, 76),
            (2, 38, 126),
            (1, 38, 90),
        ]

        for scale in baselineScales {
            for item in expectedCases {
                let inset = GridState.viewportTopSafeInset(
                    profilePillCount: item.pillCount,
                    menuBarInset: item.menuBarInset,
                    panelScale: scale
                )
                XCTAssertEqual(
                    inset,
                    item.expected,
                    accuracy: 0.001,
                    "pillCount=\(item.pillCount) menuBarInset=\(item.menuBarInset) panelScale=\(scale)"
                )
            }
        }
    }

    func testViewportTopSafeInsetSuperUnitPanelScaleGrowsMonotonicallyCapsAt86AndSparesSingleProfile() {
        let scales: [CGFloat] = [1.0, 1.05, 1.15, 1.35, 1.50]

        for menuBarInset in menuBarInsets {
            let topPadding = GridState.topChromeTopPadding(menuBarInset: menuBarInset)
            var previousMulti: CGFloat = 0

            for scale in scales {
                let multiInset = GridState.viewportTopSafeInset(
                    profilePillCount: 3,
                    menuBarInset: menuBarInset,
                    panelScale: scale
                )
                let singleInset = GridState.viewportTopSafeInset(
                    profilePillCount: 1,
                    menuBarInset: menuBarInset,
                    panelScale: scale
                )

                XCTAssertGreaterThanOrEqual(
                    multiInset,
                    previousMulti,
                    "multi-profile inset must grow monotonically with panelScale=\(scale)"
                )
                previousMulti = multiInset

                // Single-profile has no ProfileTabBar and stays strictly unaffected.
                XCTAssertEqual(
                    singleInset,
                    topPadding + 42,
                    accuracy: 0.001,
                    "single-profile inset must not vary with panelScale=\(scale)"
                )

                // Must strictly clear scaled ProfileTabBar (~34pt * min(scale, 1.15)) + 10pt spacing + 32pt searchPill.
                let effectiveScale = min(max(scale, 0.5), 1.15)
                let renderedTopChromeHeight = 34 * effectiveScale + 10 + 32
                XCTAssertGreaterThan(
                    multiInset,
                    topPadding + renderedTopChromeHeight,
                    "multi-profile inset must strictly clear scaled topChrome at scale=\(scale) menuBarInset=\(menuBarInset)"
                )
            }

            // Monotonic growth at 1.05 (> 1.0) and exact cap at topPadding + 86 for scale >= 1.15.
            let at100 = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset, panelScale: 1.0)
            let at105 = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset, panelScale: 1.05)
            let at115 = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset, panelScale: 1.15)
            let at135 = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset, panelScale: 1.35)
            let at150 = GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: menuBarInset, panelScale: 1.50)

            XCTAssertGreaterThan(at105, at100)
            XCTAssertGreaterThan(at115, at105)
            XCTAssertEqual(at115, topPadding + 86, accuracy: 0.001)
            XCTAssertEqual(at135, topPadding + 86, accuracy: 0.001)
            XCTAssertEqual(at150, topPadding + 86, accuracy: 0.001)
        }
    }

    @MainActor
    func testScaledProfileTabBarHitTestClearsSearchBarBottomEdgeAndAlignsZoomCenter() throws {
        let viewSize = CGSize(width: 1280, height: 360)
        let panelFrame = CGRect(origin: .zero, size: viewSize)
        let topPadding = GridState.topChromeTopPadding(menuBarInset: 0) // 18pt
        let topSafeInset = GridState.viewportTopSafeInset(
            profilePillCount: 3,
            menuBarInset: 0,
            panelScale: 1.50
        )
        XCTAssertEqual(topSafeInset, topPadding + 86, accuracy: 0.001)

        let searchBarBottomY = topPadding + 85 // 103pt < 104pt
        let ids = (0..<61).map { "com.example.app\($0)" }

        let gridState = GridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = true
        let metrics = HoneycombLensGeometry.Metrics(
            iconSize: HoneycombLensGeometry.baseIconSize,
            spacing: HoneycombLensGeometry.baseSpacing,
            maxTilt: 0,
            topInset: topSafeInset
        )
        let effectiveHeight = max(1, viewSize.height - topSafeInset)
        let centre = CGPoint(x: viewSize.width / 2, y: topSafeInset + effectiveHeight / 2)
        let availHalfH = max(1, effectiveHeight / 2 - 16)
        let bezelBand = min(56, availHalfH * 0.25)
        let innerHalfH = max(1, availHalfH - bezelBand)
        let zoomFactor: CGFloat = 1.65
        let anchorY = (innerHalfH + 8) / (zoomFactor - 1)
        lens.sync(ids: ids, metrics: metrics)
        lens.zoomBy(factor: zoomFactor, anchorOffset: CGSize(width: 0, height: anchorY))

        var covering: HoneycombLensGeometry.Placement?
        for cell in lens.displayCells {
            let p = HoneycombLensGeometry.place(
                cell: cell,
                at: lens.at,
                viewSize: viewSize,
                metrics: metrics,
                zoom: lens.zoom,
                centre: centre
            )
            let hitRadius = p.size * 0.54
            if p.opacity > 0.15,
               abs(searchBarBottomY - p.center.y) <= hitRadius {
                covering = p
                break
            }
        }

        let target = try XCTUnwrap(
            covering,
            "expected at least one zoomed icon to reach scaled search bar bottom edge y=\(searchBarBottomY)"
        )
        XCTAssertNil(
            lens.hitTest(
                viewPoint: CGPoint(x: target.center.x, y: searchBarBottomY),
                viewSize: viewSize,
                topSafeInset: topSafeInset
            ),
            "lens.hitTest must return nil at y=\(searchBarBottomY) when panelScale=1.50 and menuBarInset=0"
        )

        // Verify cursorOffsetFromViewportCenter aligns with lens.hitTest viewport center at panelScale = 1.50.
        let unzoomedLens = GridState().lens
        unzoomedLens.sync(ids: ids, metrics: .scaled(1))
        let screenCenter = CGPoint(
            x: panelFrame.minX + centre.x,
            y: panelFrame.maxY - centre.y
        )
        let anchorOffset = GridState.cursorOffsetFromViewportCenter(
            mouse: screenCenter,
            panelFrame: panelFrame,
            topSafeInset: topSafeInset
        )
        XCTAssertEqual(anchorOffset.width, 0, accuracy: 0.001)
        XCTAssertEqual(anchorOffset.height, 0, accuracy: 0.001)
        XCTAssertEqual(
            unzoomedLens.hitTest(viewPoint: centre, viewSize: viewSize, topSafeInset: topSafeInset),
            "com.example.app0"
        )
    }
}
