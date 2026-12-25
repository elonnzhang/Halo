import XCTest
@testable import HaloUI

@MainActor
final class HoneycombLensGeometryTests: XCTestCase {
    private let view = CGSize(width: 1440, height: 900)
    private var m: HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
    }

    // MARK: - Central plateau & curved watchOS bezel

    func testCentralPlateauIconsStayLargeAndOpaque() {
        let metrics = m
        let center = HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: view, metrics: metrics)
        let ring1 = HoneycombLensGeometry.place(
            cell: CGPoint(x: metrics.spacing, y: 0), at: .zero, viewSize: view, metrics: metrics
        )
        let ring2 = HoneycombLensGeometry.place(
            cell: CGPoint(x: metrics.spacing * 2, y: 0), at: .zero, viewSize: view, metrics: metrics
        )

        XCTAssertEqual(center.center, CGPoint(x: 720, y: 450))
        XCTAssertEqual(center.opacity, 1, accuracy: 0.0001)
        XCTAssertEqual(center.edgeProgress, 0, accuracy: 0.0001)
        // Ring 1 & Ring 2 remain comfortably inside the central plateau at full watchOS scale.
        XCTAssertGreaterThanOrEqual(ring1.size, metrics.iconSize)
        XCTAssertGreaterThanOrEqual(ring2.size, metrics.iconSize)
        XCTAssertEqual(ring1.opacity, 1, accuracy: 0.0001)
        XCTAssertEqual(ring2.opacity, 1, accuracy: 0.0001)
    }

    func testBezelShrinksAndTucksMonotonicallyWithoutOverlap() {
        let metrics = m
        var prevX: CGFloat = 720
        var prevSize = CGFloat.infinity
        for step in 1...10 {
            let p = HoneycombLensGeometry.place(
                cell: CGPoint(x: CGFloat(step) * metrics.spacing, y: 0),
                at: .zero,
                viewSize: view,
                metrics: metrics
            )
            // Monotonic outward position guarantees outer icons never cross inner neighbors.
            XCTAssertGreaterThan(p.center.x, prevX)
            XCTAssertLessThanOrEqual(p.size, prevSize + 0.001)
            prevX = p.center.x
            prevSize = p.size
        }
        // Far outside the viewport dissolves completely and is not clickable.
        let far = HoneycombLensGeometry.place(
            cell: CGPoint(x: 2000, y: 0), at: .zero, viewSize: view, metrics: metrics
        )
        XCTAssertEqual(far.opacity, 0, accuracy: 0.0001)
        XCTAssertNil(HoneycombLensGeometry.hit([(0, far)], at: far.center))
    }

    func testFlatModePreservesNominalSizeAcrossViewport() {
        let flat = HoneycombLensGeometry.Metrics.scaled(1, viewSize: view, maxTilt: 0)
        let inner = HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: view, metrics: flat)
        let outer = HoneycombLensGeometry.place(
            cell: CGPoint(x: 500, y: 0), at: .zero, viewSize: view, metrics: flat
        )
        XCTAssertEqual(inner.size, flat.iconSize, accuracy: 0.001)
        XCTAssertEqual(outer.size, flat.iconSize, accuracy: 0.001)
    }

    func testStretchFollowsScreenAspectAndSupportsCircularWatchFace() {
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view), CGSize(width: 1.6, height: 1))
        XCTAssertEqual(
            HoneycombLensGeometry.stretch(for: CGSize(width: 900, height: 1440)),
            CGSize(width: 1, height: 1.6)
        )
        XCTAssertEqual(
            HoneycombLensGeometry.stretch(for: CGSize(width: 5120, height: 1000)).width,
            HoneycombLensGeometry.maxStretch
        )

        // Manual 1:1 ratio produces a symmetric circular watch-face bezel.
        let watch = HoneycombLensGeometry.Metrics.scaled(1, viewSize: view, ratio: 1.0)
        let h = HoneycombLensGeometry.place(cell: CGPoint(x: 340, y: 0), at: .zero, viewSize: view, metrics: watch)
        let v = HoneycombLensGeometry.place(cell: CGPoint(x: 0, y: 340), at: .zero, viewSize: view, metrics: watch)
        XCTAssertEqual(h.size, v.size, accuracy: 0.01)
        XCTAssertEqual(h.opacity, v.opacity, accuracy: 0.01)

        // Widescreen stretch extends the plateau farther along X than Y.
        let wide = HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
        let hWide = HoneycombLensGeometry.place(cell: CGPoint(x: 360, y: 0), at: .zero, viewSize: view, metrics: wide)
        let vWide = HoneycombLensGeometry.place(cell: CGPoint(x: 0, y: 360), at: .zero, viewSize: view, metrics: wide)
        XCTAssertGreaterThan(hWide.size, vWide.size)
    }

    func testCellsFillAnEllipseOfTheViewportProportions() {
        let stretch = HoneycombLensGeometry.stretch(for: view)
        let cells = HoneycombLensGeometry.cells(count: 224, spacing: 100, stretch: stretch)
        XCTAssertEqual(cells.count, 224)
        XCTAssertEqual(Set(cells.map { "\($0.x),\($0.y)" }).count, 224)
        XCTAssertEqual(cells[0], .zero)
        let b = HoneycombLensGeometry.bounds(of: cells)
        XCTAssertEqual(b.width / b.height, stretch.width, accuracy: 0.25)
    }

    // MARK: - Micro-interactions & watchOS transitions

    func testHoverRepulsionPushesImmediateNeighborsOutwardOnly() {
        let hover = CGPoint(x: 720, y: 450)
        let neighbor = CGPoint(x: 820, y: 450)
        let far = CGPoint(x: 1100, y: 450)

        let selfPush = HoneycombLensGeometry.repulsionOffset(for: hover, from: hover, pitch: 100)
        let nearPush = HoneycombLensGeometry.repulsionOffset(for: neighbor, from: hover, pitch: 100)
        let farPush = HoneycombLensGeometry.repulsionOffset(for: far, from: hover, pitch: 100)

        XCTAssertEqual(selfPush, .zero)
        XCTAssertGreaterThan(nearPush.width, 0)
        XCTAssertEqual(nearPush.height, 0, accuracy: 0.001)
        XCTAssertEqual(farPush, .zero)
    }

    func testEntryBloomExpandsFromCenterToFinalPlacement() {
        let centre = CGPoint(x: 720, y: 450)
        let placement = HoneycombLensGeometry.place(
            cell: CGPoint(x: 200, y: 0), at: .zero, viewSize: view, metrics: m
        )
        let start = HoneycombLensGeometry.entryTransform(
            for: placement, centre: centre, progress: 0, maxRadius: 800
        )
        let end = HoneycombLensGeometry.entryTransform(
            for: placement, centre: centre, progress: 1, maxRadius: 800
        )
        XCTAssertLessThan(start.center.x, placement.center.x)
        XCTAssertLessThan(start.scale, 1)
        XCTAssertEqual(start.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(end.center.x, placement.center.x, accuracy: 0.001)
        XCTAssertEqual(end.scale, 1, accuracy: 0.001)
        XCTAssertEqual(end.opacity, 1, accuracy: 0.001)
    }

    func testCommitTransformZoomsTargetAndScattersNeighbors() {
        let anchor = CGPoint(x: 720, y: 450)
        let target = HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: view, metrics: m)
        let other = HoneycombLensGeometry.place(
            cell: CGPoint(x: 100, y: 0), at: .zero, viewSize: view, metrics: m
        )

        let tRes = HoneycombLensGeometry.commitTransform(
            for: target, anchor: anchor, isTarget: true, progress: 1
        )
        let oRes = HoneycombLensGeometry.commitTransform(
            for: other, anchor: anchor, isTarget: false, progress: 1
        )
        XCTAssertGreaterThan(tRes.scale, 1.2)
        XCTAssertEqual(tRes.opacity, 1, accuracy: 0.001)
        XCTAssertGreaterThan(oRes.offset.width, 20)
        XCTAssertLessThan(oRes.opacity, 0.15)
    }

    // MARK: - Free inertia, rubber-band, and Digital Crown zoom

    func testRubberBandSlowsTravelPastBounds() {
        let bounds = CGRect(x: -100, y: -100, width: 200, height: 200)
        let inside = HoneycombLensGeometry.pan(.zero, by: CGSize(width: 10, height: 0), within: bounds)
        XCTAssertEqual(inside.x, 10)
        let past = HoneycombLensGeometry.pan(
            CGPoint(x: 120, y: 0), by: CGSize(width: 10, height: 0), within: bounds
        )
        XCTAssertEqual(past.x, 120 + 10 * HoneycombLensGeometry.rubber, accuracy: 0.0001)
        let back = HoneycombLensGeometry.pan(
            CGPoint(x: 120, y: 0), by: CGSize(width: -10, height: 0), within: bounds
        )
        XCTAssertEqual(back.x, 110)
    }

    func testZoomAnchorKeepsCursorWorldPointStationary() {
        let anchor = CGSize(width: 180, height: -90)
        let oldAt = CGPoint(x: 40, y: 20)
        let oldZoom: CGFloat = 1.0
        let newZoom: CGFloat = 1.4

        let worldBefore = CGPoint(x: oldAt.x + anchor.width / oldZoom, y: oldAt.y + anchor.height / oldZoom)
        let newAt = HoneycombLensGeometry.zoomAnchorPan(
            at: oldAt, oldZoom: oldZoom, newZoom: newZoom, anchorOffset: anchor
        )
        let worldAfter = CGPoint(x: newAt.x + anchor.width / newZoom, y: newAt.y + anchor.height / newZoom)

        XCTAssertEqual(worldAfter.x, worldBefore.x, accuracy: 0.0001)
        XCTAssertEqual(worldAfter.y, worldBefore.y, accuracy: 0.0001)
    }

    func testFreePanDoesNotForceSnapToCellInsideBounds() {
        let state = GridState()
        let lens = state.lens
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Pan smoothly halfway between cells inside bounds, then finish momentum.
        lens.scroll(by: CGSize(width: -42, height: -17), phase: .changed)
        lens.scroll(by: .zero, momentumPhase: .ended)

        // Advance simulation — must NOT snap back to (0, 0) or a nearby cell.
        for _ in 0..<60 { _ = lens.advance(dt: 1.0 / 60.0) }
        let g = HoneycombLensModel.trackpadPanGain
        XCTAssertEqual(lens.at.x, 42 * g, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, 17 * g, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)
    }

    func testTwoFingerMayBeginZeroDeltaKeepsHoverAndMomentumFlowsAfterPhaseEnded() async throws {
        let state = GridState()
        let lens = state.lens
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        state.hoveredBundleID = "app.0"

        // Resting two fingers on trackpad sends zero-delta `.mayBegin`.
        lens.scroll(by: .zero, phase: .mayBegin)
        XCTAssertEqual(state.hoveredBundleID, "app.0")
        XCTAssertFalse(lens.isMoving)

        // Sliding two fingers pans 2D and transitions cleanly into momentum.
        lens.scroll(by: CGSize(width: -30, height: -20), phase: .began)
        lens.scroll(by: CGSize(width: -20, height: -15), phase: .changed)
        lens.scroll(by: .zero, phase: .ended)
        lens.scroll(by: CGSize(width: -15, height: -10), momentumPhase: .began)
        lens.scroll(by: CGSize(width: -10, height: -5), momentumPhase: .changed)
        lens.scroll(by: .zero, momentumPhase: .ended)

        let g = HoneycombLensModel.trackpadPanGain
        XCTAssertEqual(lens.at.x, 75 * g, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, 50 * g, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)

        // Lifting fingers with no momentum settles cleanly after the brief grace window.
        lens.scroll(by: CGSize(width: -10, height: 0), phase: .changed)
        lens.scroll(by: .zero, phase: .ended)
        try await Task.sleep(nanoseconds: 90_000_000)
        XCTAssertFalse(lens.isMoving)
    }

    func testDirectHitTestAndAnimatedSearchReflow() {
        let state = GridState()
        let lens = state.lens
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Center of the viewport hits app.0 with zero frame-dictionary dependency.
        let centerPt = CGPoint(x: view.width / 2, y: 52 + (view.height - 52) / 2)
        XCTAssertEqual(lens.hitTest(viewPoint: centerPt, viewSize: view, topSafeInset: 52), "app.0")

        // Filtering down smoothly interpolates displayCells from old positions toward new slots.
        lens.sync(ids: ["app.8", "app.12"], metrics: m, animated: true)
        XCTAssertEqual(lens.displayCells.count, 2)
        XCTAssertNotEqual(lens.displayCells[0], .zero)
        for _ in 0..<120 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.displayCells[0].x, lens.cells[0].x, accuracy: 0.5)
        XCTAssertEqual(lens.displayCells[0].y, lens.cells[0].y, accuracy: 0.5)
    }

    func testOverscrollSpringsBackIntoBounds() {
        let state = GridState()
        let lens = state.lens
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // Scroll far past the right bound.
        lens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)

        lens.scroll(by: .zero, momentumPhase: .ended)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, bounds.maxX, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)
    }

    func testDigitalCrownPinchAndSpringZoomRespectBoundsAndReset() {
        let state = GridState()
        let lens = state.lens
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Pinch past maxZoom → soft-clamps during gesture, springs back to maxZoom on end.
        lens.magnify(by: 0.9, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertLessThanOrEqual(lens.zoom, HoneycombLensGeometry.softMaxZoom)

        lens.magnify(by: 0, phase: .ended)
        for _ in 0..<120 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)

        // Spring zoom downward & reset.
        lens.zoomBy(factor: 0.5)
        for _ in 0..<120 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertLessThan(lens.zoom, 1.0)

        lens.resetZoom()
        for _ in 0..<120 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertEqual(lens.at, .zero)
        lens.stop()
    }

    func testShortPressIsClick() {
        let state = GridState()
        state.lens.sync(ids: ["a", "b"], metrics: m)
        state.lens.drag(to: CGPoint(x: 10, y: 10))
        state.lens.drag(to: CGPoint(x: 11, y: 10))
        XCTAssertTrue(state.lens.endDrag())
    }

    func testHitPicksNearestVisibleIcon() {
        let a = HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: view, metrics: m)
        let b = HoneycombLensGeometry.place(
            cell: CGPoint(x: m.spacing, y: 0), at: .zero, viewSize: view, metrics: m
        )
        XCTAssertEqual(HoneycombLensGeometry.hit([(0, a), (1, b)], at: a.center), 0)
        XCTAssertEqual(HoneycombLensGeometry.hit([(0, a), (1, b)], at: b.center), 1)
        XCTAssertNil(HoneycombLensGeometry.hit([(0, a)], at: CGPoint(x: 0, y: 0)))
    }

    func testHoverSelectSeparatesHoveredAndSelectedFallback() {
        let state = GridState()
        state.apps = ["a", "b"].map {
            GridState.GridApp(bundleID: $0, name: $0, url: URL(fileURLWithPath: "/\($0).app"))
        }
        state.lens.sync(ids: ["a", "b"], metrics: m)
        state.cellFrames = [
            "a": CGRect(x: 0, y: 0, width: 60, height: 60),
            "b": CGRect(x: 100, y: 0, width: 60, height: 60),
        ]
        state.hoverSelect(at: CGPoint(x: 130, y: 30), iconSize: 76)
        XCTAssertEqual(state.hoveredBundleID, "b")
        XCTAssertEqual(state.selectedBundleID, "b")

        // Moving into empty space clears hoveredBundleID while keeping centered app selected.
        state.hoverSelect(at: CGPoint(x: 600, y: 600), iconSize: 76)
        XCTAssertNil(state.hoveredBundleID)
        XCTAssertEqual(state.selectedBundleID, "a")
    }

    func testResetClearsPanAndZoom() {
        let state = GridState()
        state.lens.sync(ids: ["a", "b", "c"], metrics: m)
        state.lens.scroll(by: CGSize(width: 40, height: 0), phase: .changed)
        state.lens.zoomBy(factor: 1.3)
        state.resetViewport()
        XCTAssertEqual(state.lens.at, .zero)
        XCTAssertEqual(state.lens.zoom, 1.0)
        XCTAssertTrue(state.lens.cells.isEmpty)
    }

    // MARK: - Large dataset (200 apps) stress & regression

    func testLargeDataset200AppsProjectionZoomClampAndCenterHitTest() {
        let count = 200
        let metrics = m
        let ids = (0..<count).map { String(format: "com.stress.app.%03d", $0) }
        let start = ProcessInfo.processInfo.systemUptime

        let cells = HoneycombLensGeometry.cells(
            count: count,
            spacing: metrics.spacing,
            stretch: metrics.stretch
        )
        XCTAssertEqual(cells.count, count)
        XCTAssertEqual(cells[0], .zero)
        for cell in cells {
            XCTAssertTrue(cell.x.isFinite && cell.y.isFinite)
        }

        let bounds = HoneycombLensGeometry.bounds(of: cells)
        XCTAssertTrue(bounds.minX.isFinite && bounds.maxX.isFinite)
        XCTAssertTrue(bounds.minY.isFinite && bounds.maxY.isFinite)
        XCTAssertGreaterThan(bounds.width, 0)
        XCTAssertGreaterThan(bounds.height, 0)

        // Pan boundary clamping keeps arbitrary far coordinates strictly inside bounds.
        let extremePoints: [CGPoint] = [
            CGPoint(x: -100_000, y: -100_000),
            CGPoint(x: 100_000, y: -100_000),
            CGPoint(x: -100_000, y: 100_000),
            CGPoint(x: 100_000, y: 100_000),
        ]
        for pt in extremePoints {
            let clamped = HoneycombLensGeometry.clamp(pt, to: bounds)
            XCTAssertTrue(clamped.x.isFinite && clamped.y.isFinite)
            XCTAssertGreaterThanOrEqual(clamped.x, bounds.minX)
            XCTAssertLessThanOrEqual(clamped.x, bounds.maxX)
            XCTAssertGreaterThanOrEqual(clamped.y, bounds.minY)
            XCTAssertLessThanOrEqual(clamped.y, bounds.maxY)

            let overscrolled = HoneycombLensGeometry.pan(
                clamped,
                by: CGSize(width: pt.x > 0 ? 500 : -500, height: pt.y > 0 ? 500 : -500),
                within: bounds
            )
            XCTAssertTrue(overscrolled.x.isFinite && overscrolled.y.isFinite)
            let snapped = HoneycombLensGeometry.clamp(overscrolled, to: bounds)
            XCTAssertEqual(snapped.x, clamped.x, accuracy: 0.001)
            XCTAssertEqual(snapped.y, clamped.y, accuracy: 0.001)
        }

        let zoomLevels: [CGFloat] = [
            HoneycombLensGeometry.minZoom, // 0.45×
            1.0,
            HoneycombLensGeometry.maxZoom, // 1.65×
        ]
        let panAnchors: [CGPoint] = [
            .zero,
            CGPoint(x: bounds.minX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.maxY),
            CGPoint(x: bounds.midX + bounds.width * 0.25, y: bounds.midY - bounds.height * 0.25),
        ]
        let viewCenter = CGPoint(x: view.width / 2, y: view.height / 2)

        for zoom in zoomLevels {
            for panAt in panAnchors {
                let placements: [(index: Int, placement: HoneycombLensGeometry.Placement)] = cells
                    .enumerated()
                    .map { idx, cell in
                        let p = HoneycombLensGeometry.place(
                            cell: cell,
                            at: panAt,
                            viewSize: view,
                            metrics: metrics,
                            zoom: zoom
                        )
                        return (idx, p)
                    }

                // Determinism check against a second pass at the same pan/zoom.
                for (idx, p) in placements {
                    XCTAssertTrue(p.center.x.isFinite && p.center.y.isFinite)
                    XCTAssertTrue(p.size.isFinite && p.size >= 0)
                    XCTAssertTrue(p.opacity.isFinite && p.opacity >= 0 && p.opacity <= 1)
                    XCTAssertTrue(p.scale.isFinite && p.scale > 0)
                    XCTAssertTrue(p.edgeProgress.isFinite && p.edgeProgress >= 0 && p.edgeProgress <= 1)
                    XCTAssertTrue(p.distance.isFinite && p.distance >= 0)

                    let repeatP = HoneycombLensGeometry.place(
                        cell: cells[idx],
                        at: panAt,
                        viewSize: view,
                        metrics: metrics,
                        zoom: zoom
                    )
                    XCTAssertEqual(p, repeatP)
                }

                // Accurate hit testing around the viewport center when centered at origin.
                if panAt == .zero {
                    XCTAssertEqual(HoneycombLensGeometry.hit(placements, at: viewCenter), 0)
                    let centerSize = placements[0].placement.size
                    let probeRadius = centerSize * 0.22
                    let offsets: [CGPoint] = [
                        CGPoint(x: probeRadius, y: 0),
                        CGPoint(x: -probeRadius, y: 0),
                        CGPoint(x: 0, y: probeRadius),
                        CGPoint(x: 0, y: -probeRadius),
                    ]
                    for offset in offsets {
                        let probe = CGPoint(x: viewCenter.x + offset.x, y: viewCenter.y + offset.y)
                        XCTAssertEqual(
                            HoneycombLensGeometry.hit(placements, at: probe),
                            0,
                            "Near-center probe should hit app 0 at zoom \(zoom)"
                        )
                    }

                    // First-ring neighbors around center must also hit accurately.
                    for neighborIdx in 1...6 {
                        let neighborCenter = placements[neighborIdx].placement.center
                        XCTAssertEqual(
                            HoneycombLensGeometry.hit(placements, at: neighborCenter),
                            neighborIdx,
                            "Ring-1 neighbor \(neighborIdx) should hit accurately at zoom \(zoom)"
                        )
                    }
                }
            }
        }

        // End-to-end HoneycombLensModel stress with 200 apps: overscroll spring-back
        // and direct allocation-free hitTest at 0.45× / 1.0× / 1.65×.
        let state = GridState()
        let lens = state.lens
        lens.sync(ids: ids, metrics: metrics)

        lens.scroll(by: CGSize(width: -12_000, height: -8_000), phase: .changed)
        lens.scroll(by: .zero, momentumPhase: .ended)
        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertTrue(lens.at.x.isFinite && lens.at.y.isFinite)
        XCTAssertLessThanOrEqual(lens.at.x, bounds.maxX + 0.5)
        XCTAssertLessThanOrEqual(lens.at.y, bounds.maxY + 0.5)

        let topInset: CGFloat = 52
        let hitCenter = CGPoint(x: view.width / 2, y: topInset + (view.height - topInset) / 2)

        for targetZoom in zoomLevels {
            lens.resetZoom()
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            if abs(targetZoom - 1.0) > 0.001 {
                lens.zoomBy(factor: targetZoom)
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            XCTAssertEqual(lens.zoom, targetZoom, accuracy: 0.01)
            XCTAssertEqual(
                lens.hitTest(viewPoint: hitCenter, viewSize: view, topSafeInset: topInset),
                ids[0],
                "Direct model hitTest at center must resolve app 0 at zoom \(targetZoom)"
            )
        }
        lens.stop()

        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, 1.0, "200-app honeycomb projection + hit-test stress exceeded 1.0s (\(elapsed)s)")
    }
}
