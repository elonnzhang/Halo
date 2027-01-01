import XCTest
@testable import HaloUI

@MainActor
final class HoneycombLensGeometryTests: XCTestCase {
    private let view = CGSize(width: 1440, height: 900)
    private var m: HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
    }

    private func waitUntil(
        timeoutSeconds: Double = 1.0,
        pollMs: UInt64 = 10,
        _ condition: () -> Bool
    ) async throws -> Bool {
        if condition() { return true }
        let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(pollMs))
            if condition() { return true }
        }
        return condition()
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
        let settled = try await waitUntil { !lens.isMoving }
        XCTAssertTrue(settled, "scroll grace window should settle isMoving before timeout")
        XCTAssertFalse(lens.isMoving)
    }

    func testDirectHitTestAndAnimatedSearchReflow() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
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

    // MARK: - HoneycombLensModel Reduce Motion, lifecycle & edge cases

    func testReduceMotionSyncCentreZoomAndTransitionsSnapWithoutDisplayTick() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = true
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // sync(animated: true) snaps displayCells and pan immediately with no tick.
        lens.sync(ids: ["app.8", "app.12", "app.15"], metrics: m, animated: true)
        XCTAssertEqual(lens.displayCells, lens.cells)
        XCTAssertEqual(lens.at, lens.cells[0])
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        // centre(on:) jumps immediately to target cell without gliding.
        lens.centre(on: "app.15")
        XCTAssertEqual(lens.at, lens.cells[2])
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        // zoomBy / resetZoom snap immediately and clamp to zoom bounds.
        lens.zoomBy(factor: 1.4)
        XCTAssertEqual(lens.zoom, 1.4, accuracy: 0.0001)
        XCTAssertEqual(lens.zoomBadgePercent, 140)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        lens.resetZoom()
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.at, lens.cells[0])
        XCTAssertEqual(lens.zoomBadgePercent, 100)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        // magnify release past maxZoom snaps back without spring animation.
        lens.magnify(by: 0.9, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        lens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        // Entry bloom & commit animation respect reduceMotionOverride even when
        // the caller passes reduceMotion: false.
        lens.startEntryBloom(reduceMotion: false)
        XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)
        XCTAssertEqual(lens.commitProgress, 0, accuracy: 0.0001)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        lens.startCommitAnimation(reduceMotion: false)
        XCTAssertEqual(lens.commitProgress, 1, accuracy: 0.0001)
        XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        // Hover blend snaps instantaneously and clears lastHoveredID on exit.
        state.hoveredBundleID = "app.8"
        lens.notifyHoverChanged()
        XCTAssertEqual(lens.hoverBlend, 1, accuracy: 0.0001)
        XCTAssertEqual(lens.lastHoveredID, "app.8")
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        state.hoveredBundleID = nil
        lens.notifyHoverChanged()
        XCTAssertEqual(lens.hoverBlend, 0, accuracy: 0.0001)
        XCTAssertNil(lens.lastHoveredID)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)

        lens.stop()
    }

    func testReduceMotionDragEndSkipsInertiaAndClampsBounds() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = true
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // Rapid drag well past bounds; release must clamp immediately without coasting.
        lens.drag(to: CGPoint(x: 700, y: 450))
        lens.drag(to: CGPoint(x: -4000, y: 450))
        XCTAssertTrue(lens.isDragging)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)

        let wasClick = lens.endDrag()
        XCTAssertFalse(wasClick)
        XCTAssertFalse(lens.isDragging)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertEqual(lens.at.x, bounds.maxX, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, 0, accuracy: 0.001)
    }

    func testReduceMotionToggledMidFlightSettlesInAdvance() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        lens.zoomBy(factor: 1.35)
        lens.centre(on: "app.10")
        lens.startEntryBloom(reduceMotion: false)
        XCTAssertTrue(lens.hasActiveAnimation)
        XCTAssertTrue(lens.needsDisplayTick)

        lens.reduceMotionOverride = true
        lens.stepDisplay(at: Date(timeIntervalSinceReferenceDate: 100.0))
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertEqual(lens.zoom, 1.35, accuracy: 0.001)
        XCTAssertEqual(lens.at, lens.cells[10])
        XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)

        // Allow pauseTask to turn off needsDisplayTick on the next main-actor turn.
        let paused = try await waitUntil { !lens.needsDisplayTick }
        XCTAssertTrue(paused, "pauseTask should clear needsDisplayTick before timeout")
        XCTAssertFalse(lens.needsDisplayTick)
        lens.stop()
    }

    func testStopCancelsActiveMotionAndTasksCleanly() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Activate every motion & task source: reflow, glide, zoom+badge,
        // entry bloom, scroll idle task, and hover transition.
        lens.sync(ids: ["app.5", "app.9", "app.14"], metrics: m, animated: true)
        lens.centre(on: "app.14")
        lens.zoomBy(factor: 1.35)
        lens.startEntryBloom(reduceMotion: false)
        lens.scroll(by: CGSize(width: -40, height: -20), phase: .changed)
        state.hoveredBundleID = "app.5"
        lens.notifyHoverChanged()

        XCTAssertTrue(lens.needsDisplayTick)
        XCTAssertTrue(lens.hasActiveAnimation)
        XCTAssertTrue(lens.isMoving)
        XCTAssertNotNil(lens.zoomBadgePercent)
        XCTAssertTrue(lens.showZoomBadge)

        lens.stop()

        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.isDragging)
        XCTAssertNil(lens.zoomBadgePercent)
        XCTAssertFalse(lens.showZoomBadge)
        XCTAssertEqual(lens.displayCells, lens.cells)
        XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)
        XCTAssertEqual(lens.hoverBlend, 0, accuracy: 0.0001)
        XCTAssertNil(state.hoveredBundleID)

        // SwiftUI's onChange(of: hoveredBundleID) fires notifyHoverChanged() after
        // stop() clears hoveredBundleID; this must NOT re-wake needsDisplayTick.
        lens.notifyHoverChanged()
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(lens.hasActiveAnimation)

        // Mid-drag interrupted by stop() also clears dragging state cleanly.
        lens.drag(to: CGPoint(x: 100, y: 100))
        XCTAssertTrue(lens.isDragging)
        lens.stop()
        XCTAssertFalse(lens.isDragging)
        XCTAssertFalse(lens.isMoving)

        // Wait past the cancelled scrollIdleTask grace window and verify no
        // stale callback re-wakes display or mutates badge state.
        try await Task.sleep(nanoseconds: 170_000_000)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertNil(lens.zoomBadgePercent)
    }

    func testHitTestEdgeCasesEmptyZeroSizeCenterAndOffBezel() {
        let state = GridState()
        let lens = state.lens
        let topInset: CGFloat = 52
        let centerPt = CGPoint(x: view.width / 2, y: topInset + (view.height - topInset) / 2)

        // Empty list returns nil.
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: view, topSafeInset: topInset))

        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Zero, negative, and non-finite viewport sizes return nil.
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: .zero, topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: CGSize(width: 0, height: 900), topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: CGSize(width: -100, height: 900), topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: CGSize(width: CGFloat.nan, height: 900), topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: CGSize(width: CGFloat.infinity, height: 900), topSafeInset: topInset))

        // Non-finite pointer / inset inputs return nil.
        XCTAssertNil(lens.hitTest(viewPoint: CGPoint(x: CGFloat.nan, y: 100), viewSize: view, topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: CGPoint(x: CGFloat.infinity, y: 100), viewSize: view, topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: centerPt, viewSize: view, topSafeInset: .nan))

        // Center icon hits app.0.
        XCTAssertEqual(lens.hitTest(viewPoint: centerPt, viewSize: view, topSafeInset: topInset), "app.0")

        // Off-bezel / far outside coordinates miss cleanly.
        XCTAssertNil(lens.hitTest(viewPoint: CGPoint(x: -500, y: -500), viewSize: view, topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: CGPoint(x: 2, y: 2), viewSize: view, topSafeInset: topInset))
        XCTAssertNil(lens.hitTest(viewPoint: CGPoint(x: view.width - 2, y: view.height - 2), viewSize: view, topSafeInset: topInset))
    }

    func testStepDisplayAndAdvanceClampNegativeHugeAndNonFiniteDt() {
        let ids = (0..<19).map { "app.\($0)" }

        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: m)
        lens.zoomBy(factor: 1.45)
        lens.centre(on: "app.12")

        let t0 = Date(timeIntervalSinceReferenceDate: 1_000.0)
        lens.stepDisplay(at: t0)
        lens.stepDisplay(at: t0.addingTimeInterval(1.0 / 120.0))

        let atAfterInit = lens.at
        let zoomAfterInit = lens.zoom
        XCTAssertTrue(atAfterInit.x.isFinite && atAfterInit.y.isFinite)
        XCTAssertTrue(zoomAfterInit.isFinite)

        // Negative, duplicate, and non-finite timestamps must NOT advance
        // physics backwards or corrupt simulation state.
        lens.stepDisplay(at: t0.addingTimeInterval(-5.0))
        XCTAssertEqual(lens.at, atAfterInit)
        XCTAssertEqual(lens.zoom, zoomAfterInit)

        lens.stepDisplay(at: t0.addingTimeInterval(-5.0))
        XCTAssertEqual(lens.at, atAfterInit)
        XCTAssertEqual(lens.zoom, zoomAfterInit)

        lens.stepDisplay(at: Date(timeIntervalSinceReferenceDate: .nan))
        lens.stepDisplay(at: Date(timeIntervalSinceReferenceDate: .infinity))
        XCTAssertEqual(lens.at, atAfterInit)
        XCTAssertEqual(lens.zoom, zoomAfterInit)

        // Direct advance(dt:) rejects <= 0 and non-finite deltas cleanly.
        XCTAssertTrue(lens.advance(dt: -0.5))
        XCTAssertTrue(lens.advance(dt: 0))
        XCTAssertTrue(lens.advance(dt: .nan))
        XCTAssertTrue(lens.advance(dt: .infinity))
        XCTAssertEqual(lens.at, atAfterInit)
        XCTAssertEqual(lens.zoom, zoomAfterInit)

        // Reference model stepped identically up to this point, then advanced
        // by the 1/24s max clamp, must match a huge +100s display jump.
        let refState = GridState()
        let refLens = refState.lens
        refLens.reduceMotionOverride = false
        refLens.sync(ids: ids, metrics: m)
        refLens.zoomBy(factor: 1.45)
        refLens.centre(on: "app.12")
        refLens.stepDisplay(at: t0)
        refLens.stepDisplay(at: t0.addingTimeInterval(1.0 / 120.0))
        _ = refLens.advance(dt: 1.0 / 24.0)

        lens.stepDisplay(at: t0.addingTimeInterval(100.0))
        XCTAssertTrue(lens.at.x.isFinite && lens.at.y.isFinite)
        XCTAssertTrue(lens.zoom.isFinite)
        XCTAssertEqual(lens.at.x, refLens.at.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, refLens.at.y, accuracy: 0.001)
        XCTAssertEqual(lens.zoom, refLens.zoom, accuracy: 0.0001)

        // Huge finite dt passed directly to advance(dt:) also clamps to 1/24s.
        _ = refLens.advance(dt: 1.0 / 24.0)
        _ = lens.advance(dt: 50.0)
        XCTAssertEqual(lens.at.x, refLens.at.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, refLens.at.y, accuracy: 0.001)
        XCTAssertEqual(lens.zoom, refLens.zoom, accuracy: 0.0001)

        lens.stop()
        refLens.stop()
    }

    func testNonFiniteInputsAndEmptySyncAreHandledSafely() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = true

        // Sync with empty list and non-finite metrics must not crash.
        let badMetrics = HoneycombLensGeometry.Metrics(
            iconSize: .nan,
            spacing: .infinity,
            stretch: CGSize(width: CGFloat.nan, height: CGFloat.infinity),
            maxTilt: .nan,
            rimFade: .infinity,
            topInset: .nan
        )
        lens.sync(ids: [], metrics: badMetrics)
        XCTAssertTrue(lens.cells.isEmpty)
        XCTAssertEqual(lens.at, .zero)
        XCTAssertNil(lens.centredID)

        // Drag/scroll/magnify/zoom on empty list are no-ops.
        lens.drag(to: CGPoint(x: 10, y: 10))
        XCTAssertFalse(lens.isDragging)
        lens.scroll(by: CGSize(width: 20, height: 20), phase: .changed)
        lens.zoomBy(factor: 1.5)
        XCTAssertEqual(lens.at, .zero)
        XCTAssertEqual(lens.zoom, 1.0)

        // Non-finite metrics with real IDs sanitize cleanly instead of trapping.
        lens.sync(ids: ["a", "b", "c"], metrics: badMetrics)
        XCTAssertEqual(lens.cells.count, 3)
        XCTAssertTrue(lens.cells.allSatisfy { $0.x.isFinite && $0.y.isFinite })

        // Non-finite gesture inputs never poison at or zoom.
        lens.drag(to: CGPoint(x: CGFloat.nan, y: 10))
        lens.drag(to: CGPoint(x: CGFloat.infinity, y: 10))
        XCTAssertFalse(lens.isDragging)
        lens.scroll(by: CGSize(width: CGFloat.nan, height: 0), phase: .changed)
        lens.scroll(by: CGSize(width: CGFloat.infinity, height: -CGFloat.infinity), phase: .changed)
        lens.magnify(by: .nan, phase: .began)
        lens.magnify(by: .infinity, phase: .changed)
        lens.magnify(by: 0.2, phase: .changed, anchorOffset: CGSize(width: CGFloat.nan, height: 0))
        lens.zoomBy(factor: .nan)
        lens.zoomBy(factor: .infinity)
        lens.zoomBy(factor: 0)
        lens.zoomBy(factor: -1.5)
        lens.zoomBy(factor: 1.2, anchorOffset: CGSize(width: CGFloat.infinity, height: 0))

        XCTAssertTrue(lens.at.x.isFinite && lens.at.y.isFinite)
        XCTAssertTrue(lens.zoom.isFinite)
        XCTAssertEqual(lens.at, .zero)
        XCTAssertEqual(lens.zoom, 1.0)
        lens.stop()
    }

    func testCommitAnimationAdvancesViaStepDisplayAndSettlesNeedsDisplayTick() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: (0..<12).map { "app.\($0)" }, metrics: m)

        lens.startCommitAnimation(reduceMotion: false)
        XCTAssertEqual(lens.commitProgress, 0, accuracy: 0.0001)
        XCTAssertTrue(lens.hasActiveAnimation)
        XCTAssertTrue(lens.needsDisplayTick)

        // First display tick after a brief interval advances commitProgress off 0.
        try await Task.sleep(nanoseconds: 30_000_000)
        lens.stepDisplay(at: Date())
        XCTAssertGreaterThan(lens.commitProgress, 0)

        // Continue stepping until the 0.22s scatter animation reaches 1.
        let deadline = Date().addingTimeInterval(1.0)
        while lens.commitProgress < 1 && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
            lens.stepDisplay(at: Date())
        }

        XCTAssertEqual(lens.commitProgress, 1.0, accuracy: 0.0001)
        XCTAssertFalse(lens.hasActiveAnimation)

        // Allow stepDisplay's pauseTask to settle needsDisplayTick cleanly.
        let paused = try await waitUntil { !lens.needsDisplayTick }
        XCTAssertTrue(paused, "stepDisplay pauseTask should clear needsDisplayTick before timeout")
        XCTAssertFalse(lens.needsDisplayTick)
        lens.stop()
    }

    func testGridWindowAnimatedDismissInterruptedByImmediateDismissRestoresAlpha() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = false
        state.gridState.committingBundleID = "com.apple.Finder"
        state.gridState.hoveredBundleID = "com.apple.Finder"
        state.gridState.isContextMenuOpen = true
        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }

        gridWindow.panel.alphaValue = 1.0
        gridWindow.dismiss(animated: true)
        gridWindow.dismiss(animated: false)

        XCTAssertEqual(gridWindow.panel.alphaValue, 1.0, accuracy: 0.001)
        XCTAssertFalse(gridWindow.panel.isVisible)
        XCTAssertNil(state.gridState.committingBundleID)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertFalse(state.gridState.isContextMenuOpen)

        // Wait past the 0.16s fade duration to verify the invalidated
        // completion handler cannot bleed alpha onto the panel.
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(gridWindow.panel.alphaValue, 1.0, accuracy: 0.001)
    }

    // MARK: - Hardening: non-finite, negative/zero, null/infinite & extreme inputs

    func testMetricsInitScaledAndDistanceSanitizeInvalidInputs() {
        let bad = HoneycombLensGeometry.Metrics(
            iconSize: .nan,
            spacing: -10,
            stretch: CGSize(width: CGFloat.infinity, height: -2),
            maxTilt: .nan,
            rimFade: .infinity,
            topInset: -.infinity
        )
        XCTAssertEqual(bad.iconSize, HoneycombLensGeometry.baseIconSize)
        XCTAssertEqual(bad.spacing, HoneycombLensGeometry.baseSpacing)
        XCTAssertEqual(bad.stretch, CGSize(width: 1, height: 1))
        XCTAssertEqual(bad.maxTilt, HoneycombLensGeometry.maxTilt)
        XCTAssertEqual(bad.rimFade, HoneycombGeometry.rimDepthDefault)
        XCTAssertEqual(bad.topInset, 0)

        let clamped = HoneycombLensGeometry.Metrics(
            iconSize: 0.5,
            spacing: 0,
            stretch: CGSize(width: 0.0001, height: 99),
            maxTilt: 120,
            rimFade: 5,
            topInset: -40
        )
        XCTAssertEqual(clamped.iconSize, HoneycombLensGeometry.baseIconSize)
        XCTAssertEqual(clamped.spacing, HoneycombLensGeometry.baseSpacing)
        XCTAssertEqual(clamped.stretch.width, 0.01, accuracy: 0.0001)
        XCTAssertEqual(clamped.stretch.height, HoneycombLensGeometry.maxStretch, accuracy: 0.0001)
        XCTAssertEqual(clamped.maxTilt, 60)
        XCTAssertEqual(clamped.rimFade, 0.95)
        XCTAssertEqual(clamped.topInset, 0)

        // Metrics.scaled sanitizes non-finite and out-of-range scales.
        let nanScaled = HoneycombLensGeometry.Metrics.scaled(.nan)
        XCTAssertEqual(nanScaled.iconSize, HoneycombLensGeometry.baseIconSize)
        XCTAssertEqual(nanScaled.spacing, HoneycombLensGeometry.baseSpacing)

        let infScaled = HoneycombLensGeometry.Metrics.scaled(.infinity)
        XCTAssertEqual(infScaled.iconSize, HoneycombLensGeometry.baseIconSize)

        let negInfScaled = HoneycombLensGeometry.Metrics.scaled(-.infinity)
        XCTAssertEqual(negInfScaled.iconSize, HoneycombLensGeometry.baseIconSize)

        let lowScaled = HoneycombLensGeometry.Metrics.scaled(-5)
        XCTAssertEqual(lowScaled.iconSize, HoneycombLensGeometry.baseIconSize * 0.25, accuracy: 0.001)

        let highScaled = HoneycombLensGeometry.Metrics.scaled(500)
        XCTAssertEqual(highScaled.iconSize, HoneycombLensGeometry.baseIconSize * 10, accuracy: 0.001)

        // Mutated stretch/maxTilt and non-finite distance inputs stay finite.
        var mutated = HoneycombLensGeometry.Metrics.scaled(1)
        mutated.stretch = CGSize(width: CGFloat.nan, height: 0)
        mutated.maxTilt = .nan
        XCTAssertTrue(mutated.curveNorm.isFinite)
        XCTAssertTrue(mutated.watchFactor.isFinite)
        XCTAssertEqual(mutated.distance(.nan, 10), 0)
        XCTAssertEqual(mutated.distance(10, .infinity), 0)
        XCTAssertEqual(mutated.distance(3, 4), 5, accuracy: 0.0001)
        XCTAssertTrue(mutated.distance(.greatestFiniteMagnitude, .greatestFiniteMagnitude).isFinite)
    }

    func testStretchGuardsNonFiniteZeroNegativeAndExtremeAspectRatios() {
        let unit = CGSize(width: 1, height: 1)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: .zero), unit)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: CGSize(width: -100, height: 900)), unit)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: CGSize(width: CGFloat.nan, height: 900)), unit)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: CGSize(width: CGFloat.infinity, height: 900)), unit)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: CGSize(width: 900, height: -CGFloat.infinity)), unit)

        // Extreme aspect ratios that overflow width / height clamp to maxStretch cleanly.
        let extremeWide = HoneycombLensGeometry.stretch(for: CGSize(width: 1e308, height: 1e-308))
        XCTAssertEqual(extremeWide, CGSize(width: HoneycombLensGeometry.maxStretch, height: 1))
        let extremeTall = HoneycombLensGeometry.stretch(for: CGSize(width: 1e-308, height: 1e308))
        XCTAssertEqual(extremeTall, CGSize(width: 1, height: HoneycombLensGeometry.maxStretch))

        // Invalid ratios fall back to viewport aspect.
        let expected = CGSize(width: 1.6, height: 1)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view, ratio: .nan), expected)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view, ratio: .infinity), expected)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view, ratio: -.infinity), expected)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view, ratio: 0), expected)
        XCTAssertEqual(HoneycombLensGeometry.stretch(for: view, ratio: -2), expected)
    }

    func testCellsGuardsInvalidCountSpacingStretchAndExtremeCount() {
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 0, spacing: 100).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: -5, spacing: 100).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 10, spacing: 0).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 10, spacing: -50).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 10, spacing: .nan).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 10, spacing: .infinity).isEmpty)
        XCTAssertTrue(HoneycombLensGeometry.cells(count: Int.max, spacing: 100).isEmpty)
        // Large count hitting the 2_000_000 candidate capacity cap returns [] cleanly.
        XCTAssertTrue(HoneycombLensGeometry.cells(count: 1_000_000, spacing: 100).isEmpty)

        // Tiny positive spacing still preserves radial center-out ordering with strict weak order.
        let tinyCells = HoneycombLensGeometry.cells(count: 19, spacing: 1e-5)
        XCTAssertEqual(tinyCells.count, 19)
        XCTAssertEqual(tinyCells[0], .zero)
        let ring1Dist = hypot(tinyCells[1].x, tinyCells[1].y)
        let ring2Dist = hypot(tinyCells[7].x, tinyCells[7].y)
        XCTAssertLessThan(ring1Dist, ring2Dist)

        // Non-finite or zero/negative stretch sanitizes cleanly and yields finite cells.
        let cells = HoneycombLensGeometry.cells(
            count: 19,
            spacing: 100,
            stretch: CGSize(width: CGFloat.nan, height: -CGFloat.infinity)
        )
        XCTAssertEqual(cells.count, 19)
        XCTAssertTrue(cells.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testBoundsNearestClampPanZoomAnchorAndSoftClampZoomHardening() {
        // bounds(of:) skips non-finite points and guards width/height overflow.
        XCTAssertEqual(HoneycombLensGeometry.bounds(of: []), .zero)
        XCTAssertEqual(
            HoneycombLensGeometry.bounds(of: [
                CGPoint(x: CGFloat.nan, y: 0),
                CGPoint(x: 10, y: CGFloat.infinity),
            ]),
            .zero
        )
        let mixedBounds = HoneycombLensGeometry.bounds(of: [
            CGPoint(x: CGFloat.nan, y: 10),
            CGPoint(x: -5, y: 2),
            CGPoint(x: 15, y: 8),
            CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity),
        ])
        XCTAssertEqual(mixedBounds, CGRect(x: -5, y: 2, width: 20, height: 6))

        let hugeBounds = HoneycombLensGeometry.bounds(of: [
            CGPoint(x: -1e308, y: -1e308),
            CGPoint(x: 1e308, y: 1e308),
        ])
        XCTAssertTrue(hugeBounds.width.isFinite && hugeBounds.height.isFinite)

        // nearest(in:to:) ignores non-finite cells/targets and handles huge finite spans.
        XCTAssertNil(HoneycombLensGeometry.nearest(in: [.zero], to: CGPoint(x: CGFloat.nan, y: 0)))
        XCTAssertNil(HoneycombLensGeometry.nearest(in: [.zero], to: CGPoint(x: 0, y: CGFloat.infinity)))
        XCTAssertNil(HoneycombLensGeometry.nearest(in: [CGPoint(x: CGFloat.nan, y: 0)], to: .zero))
        XCTAssertEqual(
            HoneycombLensGeometry.nearest(
                in: [CGPoint(x: CGFloat.nan, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: CGFloat.infinity, y: 0)],
                to: CGPoint(x: 8, y: 0)
            ),
            1
        )
        XCTAssertEqual(
            HoneycombLensGeometry.nearest(
                in: [CGPoint(x: -1e308, y: 0), CGPoint(x: 1e308, y: 0)],
                to: CGPoint(x: 9e307, y: 0)
            ),
            1
        )

        // clamp & pan handle .null, .infinite, non-finite rects, points, and deltas.
        let validRect = CGRect(x: -100, y: -100, width: 200, height: 200)
        XCTAssertEqual(HoneycombLensGeometry.clamp(CGPoint(x: 50, y: -20), to: .null), CGPoint(x: 50, y: -20))
        XCTAssertEqual(HoneycombLensGeometry.clamp(CGPoint(x: 50, y: -20), to: .infinite), CGPoint(x: 50, y: -20))
        XCTAssertEqual(
            HoneycombLensGeometry.clamp(CGPoint(x: CGFloat.nan, y: CGFloat.infinity), to: validRect),
            .zero
        )
        XCTAssertEqual(
            HoneycombLensGeometry.pan(CGPoint(x: 20, y: 30), by: CGSize(width: 10, height: 10), within: .null),
            CGPoint(x: 20, y: 30)
        )
        XCTAssertEqual(
            HoneycombLensGeometry.pan(CGPoint(x: 20, y: 30), by: CGSize(width: 10, height: 10), within: .infinite),
            CGPoint(x: 20, y: 30)
        )
        XCTAssertEqual(
            HoneycombLensGeometry.pan(
                CGPoint(x: CGFloat.nan, y: 10),
                by: CGSize(width: CGFloat.infinity, height: CGFloat.nan),
                within: validRect
            ),
            CGPoint(x: 0, y: 10)
        )

        // zoomAnchorPan guards non-finite and <= 0.001 zooms and result overflow.
        let baseAt = CGPoint(x: 12, y: -8)
        XCTAssertEqual(
            HoneycombLensGeometry.zoomAnchorPan(at: baseAt, oldZoom: .nan, newZoom: 1.2, anchorOffset: CGSize(width: 10, height: 10)),
            baseAt
        )
        XCTAssertEqual(
            HoneycombLensGeometry.zoomAnchorPan(at: baseAt, oldZoom: 1.0, newZoom: .infinity, anchorOffset: CGSize(width: 10, height: 10)),
            baseAt
        )
        XCTAssertEqual(
            HoneycombLensGeometry.zoomAnchorPan(at: baseAt, oldZoom: 1.0, newZoom: 1.2, anchorOffset: CGSize(width: CGFloat.nan, height: 10)),
            baseAt
        )
        XCTAssertEqual(
            HoneycombLensGeometry.zoomAnchorPan(at: CGPoint(x: CGFloat.nan, y: 0), oldZoom: 1.0, newZoom: 1.2, anchorOffset: .zero),
            .zero
        )
        XCTAssertEqual(
            HoneycombLensGeometry.zoomAnchorPan(at: baseAt, oldZoom: 0.002, newZoom: 1.0, anchorOffset: CGSize(width: 1e308, height: 0)),
            baseAt
        )

        // softClampZoom handles NaN and ±infinity cleanly.
        XCTAssertEqual(HoneycombLensGeometry.softClampZoom(.nan), 1.0)
        XCTAssertEqual(HoneycombLensGeometry.softClampZoom(-.infinity), HoneycombLensGeometry.softMinZoom)
        XCTAssertEqual(HoneycombLensGeometry.softClampZoom(.infinity), HoneycombLensGeometry.softMaxZoom)
    }

    func testPlaceTransformsHitCurvesAndSpringStepHardening() {
        let validPlacement = HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: view, metrics: m)

        // place with non-finite cell, pan, viewSize, zoom, or centre always returns finite values.
        let badPlacements = [
            HoneycombLensGeometry.place(cell: CGPoint(x: CGFloat.nan, y: 0), at: .zero, viewSize: view, metrics: m),
            HoneycombLensGeometry.place(cell: .zero, at: CGPoint(x: CGFloat.infinity, y: 0), viewSize: view, metrics: m),
            HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: .zero, metrics: m),
            HoneycombLensGeometry.place(cell: .zero, at: .zero, viewSize: CGSize(width: CGFloat.nan, height: 900), metrics: m),
            HoneycombLensGeometry.place(cell: CGPoint(x: 1e308, y: 1e308), at: CGPoint(x: -1e308, y: -1e308), viewSize: view, metrics: m),
        ]
        for p in badPlacements {
            XCTAssertTrue(p.center.x.isFinite && p.center.y.isFinite)
            XCTAssertTrue(p.size.isFinite && p.size >= 0)
            XCTAssertTrue(p.opacity.isFinite && p.opacity == 0)
            XCTAssertTrue(p.scale.isFinite && p.scale >= 0)
            XCTAssertTrue(p.edgeProgress.isFinite)
            XCTAssertTrue(p.distance.isFinite)
        }

        // Non-finite zoom and centre fall back gracefully for valid cell/viewSize.
        let fallbackZoom = HoneycombLensGeometry.place(
            cell: .zero,
            at: .zero,
            viewSize: view,
            metrics: m,
            zoom: .nan,
            centre: CGPoint(x: CGFloat.infinity, y: CGFloat.nan)
        )
        XCTAssertEqual(fallbackZoom.center, validPlacement.center)
        XCTAssertEqual(fallbackZoom.size, validPlacement.size, accuracy: 0.001)

        // repulsionOffset guards non-finite inputs.
        XCTAssertEqual(
            HoneycombLensGeometry.repulsionOffset(for: CGPoint(x: CGFloat.nan, y: 0), from: .zero, pitch: 100),
            .zero
        )
        XCTAssertEqual(
            HoneycombLensGeometry.repulsionOffset(for: CGPoint(x: 50, y: 0), from: .zero, pitch: .infinity),
            .zero
        )
        XCTAssertEqual(
            HoneycombLensGeometry.repulsionOffset(for: CGPoint(x: 50, y: 0), from: .zero, pitch: 100, maxShift: .nan),
            .zero
        )

        // entryTransform & commitTransform guard non-finite inputs.
        let badEntry = HoneycombLensGeometry.entryTransform(
            for: validPlacement,
            centre: CGPoint(x: CGFloat.nan, y: 0),
            progress: .nan,
            maxRadius: .infinity
        )
        XCTAssertEqual(badEntry.center, validPlacement.center)
        XCTAssertEqual(badEntry.scale, 1)
        XCTAssertEqual(badEntry.opacity, 1)

        let badCommit = HoneycombLensGeometry.commitTransform(
            for: validPlacement,
            anchor: CGPoint(x: CGFloat.infinity, y: 0),
            isTarget: false,
            progress: .nan
        )
        XCTAssertEqual(badCommit.offset, .zero)
        XCTAssertEqual(badCommit.scale, 1)
        XCTAssertEqual(badCommit.opacity, 1)

        // hit rejects non-finite query point and skips non-finite placements.
        let nanPlacement = HoneycombLensGeometry.Placement(
            center: CGPoint(x: CGFloat.nan, y: 0),
            size: 76,
            opacity: 1,
            scale: 1,
            edgeProgress: 0,
            distance: 0
        )
        XCTAssertNil(HoneycombLensGeometry.hit([(0, validPlacement)], at: CGPoint(x: CGFloat.nan, y: 0)))
        XCTAssertNil(HoneycombLensGeometry.hit([(0, nanPlacement)], at: validPlacement.center))
        XCTAssertEqual(
            HoneycombLensGeometry.hit([(0, nanPlacement), (1, validPlacement)], at: validPlacement.center),
            1
        )

        // Curve helpers map NaN -> 0, -inf -> 0, +inf -> 1.
        XCTAssertEqual(HoneycombLensGeometry.smoothstep(.nan), 0)
        XCTAssertEqual(HoneycombLensGeometry.smoothstep(-.infinity), 0)
        XCTAssertEqual(HoneycombLensGeometry.smoothstep(.infinity), 1)
        XCTAssertEqual(HoneycombLensGeometry.easeInOut(.nan), 0)
        XCTAssertEqual(HoneycombLensGeometry.easeInOut(-.infinity), 0)
        XCTAssertEqual(HoneycombLensGeometry.easeInOut(.infinity), 1)
        XCTAssertEqual(HoneycombLensGeometry.easeOutCubic(.nan), 0)
        XCTAssertEqual(HoneycombLensGeometry.easeOutCubic(-.infinity), 0)
        XCTAssertEqual(HoneycombLensGeometry.easeOutCubic(.infinity), 1)
        XCTAssertEqual(HoneycombLensGeometry.ramp(.nan, from: 0, to: 1), 0)
        XCTAssertEqual(HoneycombLensGeometry.ramp(-.infinity, from: 0, to: 1), 0)
        XCTAssertEqual(HoneycombLensGeometry.ramp(.infinity, from: 0, to: 1), 1)
        XCTAssertEqual(HoneycombLensGeometry.ramp(0.5, from: .nan, to: 1), 0)
        // Descending ramp handles ±infinity and overflowing finite spans cleanly.
        XCTAssertEqual(HoneycombLensGeometry.ramp(-.infinity, from: 1, to: 0), 1)
        XCTAssertEqual(HoneycombLensGeometry.ramp(.infinity, from: 1, to: 0), 0)
        XCTAssertEqual(HoneycombLensGeometry.ramp(1e308, from: 1e308, to: -1e308), 0, accuracy: 0.0001)
        XCTAssertEqual(HoneycombLensGeometry.ramp(-1e308, from: 1e308, to: -1e308), 1, accuracy: 0.0001)
        XCTAssertEqual(HoneycombLensGeometry.ramp(0, from: 1e308, to: -1e308), 0.5, accuracy: 0.0001)

        // Huge finite viewSize / iconSize / topInset stay finite in place().
        let hugeMetrics = HoneycombLensGeometry.Metrics(
            iconSize: 1e300,
            spacing: 1e300,
            stretch: CGSize(width: 1, height: 1),
            topInset: 1e300
        )
        let hugeViewPlacement = HoneycombLensGeometry.place(
            cell: CGPoint(x: 100, y: 100),
            at: .zero,
            viewSize: CGSize(width: 1e300, height: 1e300),
            metrics: hugeMetrics
        )
        XCTAssertTrue(hugeViewPlacement.center.x.isFinite && hugeViewPlacement.center.y.isFinite)
        XCTAssertTrue(hugeViewPlacement.size.isFinite && hugeViewPlacement.opacity.isFinite)

        // springStep guards negative/zero dt, negative/zero omega, huge omega*dt, and non-finite args.
        let negDt = HoneycombLensGeometry.springStep(value: 10, velocity: 2, target: 50, omega: 15, dt: -0.1)
        XCTAssertEqual(negDt.value, 10)
        XCTAssertEqual(negDt.velocity, 2)

        let zeroDt = HoneycombLensGeometry.springStep(value: 10, velocity: 2, target: 50, omega: 15, dt: 0)
        XCTAssertEqual(zeroDt.value, 10)
        XCTAssertEqual(zeroDt.velocity, 2)

        let negOmega = HoneycombLensGeometry.springStep(value: 10, velocity: 2, target: 50, omega: -15, dt: 0.5)
        XCTAssertEqual(negOmega.value, 10)
        XCTAssertEqual(negOmega.velocity, 2)

        let hugeStep = HoneycombLensGeometry.springStep(value: 10, velocity: 2, target: 50, omega: 1e10, dt: 10)
        XCTAssertEqual(hugeStep.value, 50)
        XCTAssertEqual(hugeStep.velocity, 0)

        let nanStep = HoneycombLensGeometry.springStep(value: .nan, velocity: .infinity, target: .nan, omega: .nan, dt: .nan)
        XCTAssertTrue(nanStep.value.isFinite && nanStep.velocity.isFinite)
        XCTAssertEqual(nanStep.value, 0)
        XCTAssertEqual(nanStep.velocity, 0)

        // Extreme omega/dt pairs where omega*dt == 1 but intermediate c2 or c2*dt overflows stay finite.
        let overflowC2 = HoneycombLensGeometry.springStep(value: 10, velocity: 0, target: 0, omega: 1e308, dt: 1e-308)
        XCTAssertTrue(overflowC2.value.isFinite && overflowC2.velocity.isFinite)
        let overflowDt = HoneycombLensGeometry.springStep(value: 10, velocity: 1e200, target: 0, omega: 1e-308, dt: 1e308)
        XCTAssertTrue(overflowDt.value.isFinite && overflowDt.velocity.isFinite)
    }

    func testDeinitCancelsActiveTasksAndDeallocatesWithoutCallingStop() async {
        weak var weakState: GridState?
        weak var weakLens: HoneycombLensModel?
        var capturedTasks: [Task<Void, Never>] = []

        do {
            let state = GridState()
            let lens = state.lens
            weakState = state
            weakLens = lens
            lens.reduceMotionOverride = false
            let ids = (0..<19).map { "app.\($0)" }
            lens.sync(ids: ids, metrics: m)

            // Spawn all three tasks (`zoomBadgeTask`, `scrollIdleTask`, and `pauseTask`)
            // and deliberately drop the model without calling `stop()`.
            lens.zoomBy(factor: 1.35)
            lens.scroll(by: CGSize(width: -30, height: -15), phase: .changed)
            lens.reduceMotionOverride = true
            lens.stepDisplay(at: Date(timeIntervalSinceReferenceDate: 100.0))

            capturedTasks = lens._activeTasksForTests
            XCTAssertEqual(capturedTasks.count, 3, "Expected scrollIdleTask, zoomBadgeTask, and pauseTask to be live")
            XCTAssertTrue(capturedTasks.allSatisfy { !$0.isCancelled })
            XCTAssertNotNil(weakState)
            XCTAssertNotNil(weakLens)
        }

        XCTAssertNil(weakLens, "HoneycombLensModel must deallocate cleanly with active tasks")
        XCTAssertNil(weakState, "GridState must deallocate cleanly alongside HoneycombLensModel")
        XCTAssertTrue(
            capturedTasks.allSatisfy(\.isCancelled),
            "HoneycombLensModel.deinit must cancel pauseTask, scrollIdleTask, and zoomBadgeTask"
        )

        for task in capturedTasks {
            await task.value
        }
    }

    // MARK: - Inline micro-label geometry & VoiceOver value

    func testMicroLabelRects_clampsLongWidthAndKeepsTextStrictlyInsidePill() {
        let short = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 48, height: 14),
            center: CGPoint(x: 320, y: 200),
            labelY: 250
        )
        XCTAssertEqual(short.pillRect.midX, 320, accuracy: 0.001)
        XCTAssertEqual(short.pillRect.midY, 250, accuracy: 0.001)
        XCTAssertEqual(short.pillRect.width, 62, accuracy: 0.001)
        XCTAssertEqual(short.pillRect.height, 19, accuracy: 0.001)
        XCTAssertEqual(short.textRect.midX, 320, accuracy: 0.001)
        XCTAssertEqual(short.textRect.midY, 250, accuracy: 0.001)
        XCTAssertEqual(short.textRect.width, 48, accuracy: 0.001)
        XCTAssertEqual(short.textRect.height, 14, accuracy: 0.001)
        XCTAssertTrue(short.pillRect.contains(short.textRect))

        // Fractional CoreText measurements round up with ceil() and never lose
        // ULP width (which could trigger false tail ellipsis on short names).
        let fractional = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 48.3, height: 13.4),
            center: CGPoint(x: 320.7, y: 200),
            labelY: 250.3
        )
        XCTAssertGreaterThanOrEqual(fractional.textRect.width, 48.3)
        XCTAssertEqual(fractional.textRect.width, 49, accuracy: 0.0001)
        XCTAssertEqual(fractional.textRect.height, 14, accuracy: 0.0001)
        XCTAssertEqual(fractional.pillRect.width, 63, accuracy: 0.0001)
        XCTAssertEqual(fractional.pillRect.height, 19, accuracy: 0.0001)
        XCTAssertEqual(fractional.textRect.midX, fractional.pillRect.midX, accuracy: 0.0001)
        XCTAssertEqual(fractional.textRect.midY, fractional.pillRect.midY, accuracy: 0.0001)
        XCTAssertTrue(fractional.pillRect.contains(fractional.textRect))

        // Long app names (e.g. "Visual Studio Code - Insiders") must clamp to maxTextWidth.
        let long = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 280, height: 14),
            center: CGPoint(x: 500, y: 300),
            labelY: 360
        )
        XCTAssertEqual(long.textRect.width, 136, accuracy: 0.001)
        XCTAssertEqual(long.pillRect.width, 150, accuracy: 0.001)
        XCTAssertEqual(long.pillRect.height, 19, accuracy: 0.001)
        XCTAssertTrue(long.pillRect.contains(long.textRect))

        // Tiny text heights keep the 16pt pill floor while vertically centering textRect.
        let tiny = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 20, height: 4),
            center: CGPoint(x: 100, y: 100),
            labelY: 140
        )
        XCTAssertEqual(tiny.pillRect.height, 16, accuracy: 0.001)
        XCTAssertEqual(tiny.textRect.height, 4, accuracy: 0.001)
        XCTAssertEqual(tiny.textRect.midY, 140, accuracy: 0.001)
        XCTAssertEqual(tiny.textRect.midY, tiny.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(tiny.pillRect.contains(tiny.textRect))

        // Custom maxTextWidth is respected.
        let custom = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 220, height: 14),
            center: CGPoint(x: 400, y: 200),
            labelY: 260,
            maxTextWidth: 96
        )
        XCTAssertEqual(custom.textRect.width, 96, accuracy: 0.001)
        XCTAssertEqual(custom.pillRect.width, 110, accuracy: 0.001)
        XCTAssertTrue(custom.pillRect.contains(custom.textRect))
    }

    func testMicroLabelRects_sanitizesNonFiniteAndNegativeInputs() {
        let cases: [(CGSize, CGPoint, CGFloat, CGFloat)] = [
            (CGSize(width: CGFloat.nan, height: CGFloat.nan), CGPoint(x: CGFloat.nan, y: CGFloat.nan), .nan, 136),
            (CGSize(width: CGFloat.infinity, height: CGFloat.infinity), CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity), .infinity, .infinity),
            (CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity), CGPoint(x: -CGFloat.infinity, y: 0), -.infinity, -.infinity),
            (CGSize(width: -40, height: -12), CGPoint(x: 200, y: 100), 150, -20),
            (CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude), CGPoint(x: 100, y: 100), 150, .nan),
            (CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), CGPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude), .greatestFiniteMagnitude, .greatestFiniteMagnitude),
            (CGSize(width: 60, height: 14), CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: 0), -CGFloat.greatestFiniteMagnitude, 136),
        ]

        for (size, center, labelY, maxWidth) in cases {
            let (pillRect, textRect) = HoneycombLensView.microLabelRects(
                textSize: size,
                center: center,
                labelY: labelY,
                maxTextWidth: maxWidth
            )
            XCTAssertTrue(pillRect.origin.x.isFinite && pillRect.origin.y.isFinite)
            XCTAssertTrue(pillRect.width.isFinite && pillRect.height.isFinite)
            XCTAssertTrue(pillRect.maxX.isFinite && pillRect.maxY.isFinite)
            XCTAssertTrue(textRect.origin.x.isFinite && textRect.origin.y.isFinite)
            XCTAssertTrue(textRect.width.isFinite && textRect.height.isFinite)
            XCTAssertTrue(textRect.maxX.isFinite && textRect.maxY.isFinite)
            XCTAssertGreaterThanOrEqual(pillRect.width, 14)
            XCTAssertGreaterThanOrEqual(pillRect.height, 16)
            XCTAssertGreaterThanOrEqual(textRect.width, 0)
            XCTAssertGreaterThanOrEqual(textRect.height, 0)
            let expectedMaxWidth = maxWidth.isFinite ? max(0, maxWidth) : 136
            XCTAssertLessThanOrEqual(textRect.width, expectedMaxWidth)
            XCTAssertTrue(pillRect.contains(textRect))
        }
    }

    func testCanvasAccessibilityValue_announcesRunningAndPinned() {
        let running = NSLocalizedString("Running", comment: "")
        let pinned = NSLocalizedString("Pinned", comment: "")

        XCTAssertEqual(
            HoneycombLensView.canvasAccessibilityValue(appName: "Safari", isRunning: false, isPinned: false),
            "Safari"
        )
        XCTAssertEqual(
            HoneycombLensView.canvasAccessibilityValue(appName: "Safari", isRunning: true, isPinned: false),
            "Safari, \(running)"
        )
        XCTAssertEqual(
            HoneycombLensView.canvasAccessibilityValue(appName: "Safari", isRunning: false, isPinned: true),
            "Safari, \(pinned)"
        )
        XCTAssertEqual(
            HoneycombLensView.canvasAccessibilityValue(appName: "Safari", isRunning: true, isPinned: true),
            "Safari, \(running), \(pinned)"
        )
    }

    func testIconLiftScale_respectsReduceMotionAndSanitizesHoverStrength() {
        // Reduce Motion ON: always returns 1.0 (no abrupt 12% hover or 5% selection pop).
        for hovered in [false, true] {
            for selected in [false, true] {
                for strength in [CGFloat(0), 0.5, 1.0, .nan, .infinity, -.infinity, -2, 3] {
                    XCTAssertEqual(
                        HoneycombLensView.iconLiftScale(
                            isHovered: hovered,
                            isSelected: selected,
                            hoverStrength: strength,
                            reduceMotion: true
                        ),
                        1.0,
                        accuracy: 0.0001,
                        "hovered=\(hovered) selected=\(selected) strength=\(strength)"
                    )
                }
            }
        }

        // Reduce Motion OFF: preserves 1.12 hover lift, 1.05 keyboard selection lift, and 1.0 idle.
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: true, isSelected: false, hoverStrength: 1.0, reduceMotion: false),
            1.12,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: true, isSelected: true, hoverStrength: 1.0, reduceMotion: false),
            1.12,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: true, isSelected: false, hoverStrength: 0.5, reduceMotion: false),
            1.06,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: false, isSelected: true, hoverStrength: 1.0, reduceMotion: false),
            1.05,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: false, isSelected: false, hoverStrength: 1.0, reduceMotion: false),
            1.0,
            accuracy: 0.0001
        )

        // Non-finite or out-of-range hoverStrength stays finite and clamped to [1.0, 1.12].
        for badStrength in [CGFloat.nan, .infinity, -.infinity, -0.5] {
            XCTAssertEqual(
                HoneycombLensView.iconLiftScale(isHovered: true, isSelected: false, hoverStrength: badStrength, reduceMotion: false),
                1.0,
                accuracy: 0.0001
            )
        }
        XCTAssertEqual(
            HoneycombLensView.iconLiftScale(isHovered: true, isSelected: false, hoverStrength: 2.5, reduceMotion: false),
            1.12,
            accuracy: 0.0001
        )
    }

    func testHaloGridWindowLocksDarkAquaAppearance() {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
        let previousAppAppearance = app.appearance
        app.appearance = NSAppearance(named: .aqua)
        defer { app.appearance = previousAppAppearance }

        let window = HaloGridWindow(state: HaloState())
        defer { window.dismiss(animated: false) }

        XCTAssertEqual(
            window.panel.appearance?.bestMatch(from: [.darkAqua, .aqua]),
            .darkAqua
        )
        XCTAssertEqual(
            window.panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]),
            .darkAqua
        )
        XCTAssertEqual(
            window.panel.contentView?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]),
            .darkAqua
        )
    }

    // MARK: - Batch 139: Pinch / zoomBy cancels active scroll & pan motion

    func testMagnifyCancelsActiveCoastingAndPanTargetAndKeepsAnchorStable() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // 1. Start inertial coasting via a fast drag release.
        lens.drag(to: CGPoint(x: 720, y: 450))
        try await Task.sleep(for: .milliseconds(16))
        lens.drag(to: CGPoint(x: 620, y: 410))
        let wasClick = lens.endDrag()
        XCTAssertFalse(wasClick)
        XCTAssertTrue(lens.isMoving)
        XCTAssertTrue(lens.hasActiveAnimation)

        // Start a pinch around an off-center cursor anchor while coasting.
        let anchor = CGSize(width: 140, height: -70)
        let worldBeforePinch = CGPoint(
            x: lens.at.x + anchor.width / lens.zoom,
            y: lens.at.y + anchor.height / lens.zoom
        )
        lens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        let atAfterBegan = lens.at
        let zoomAfterBegan = lens.zoom

        let worldAfterBegan = CGPoint(
            x: atAfterBegan.x + anchor.width / zoomAfterBegan,
            y: atAfterBegan.y + anchor.height / zoomAfterBegan
        )
        XCTAssertEqual(worldAfterBegan.x, worldBeforePinch.x, accuracy: 0.01)
        XCTAssertEqual(worldAfterBegan.y, worldBeforePinch.y, accuracy: 0.01)

        // Stepping physics while pinching must NOT drift `at` from old coasting velocity.
        for _ in 0..<30 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, atAfterBegan.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, atAfterBegan.y, accuracy: 0.001)

        lens.magnify(by: 0, phase: .ended, anchorOffset: anchor)
        lens.stop()

        // 2. Start a programmatic glide (`panTarget != nil`) and verify an orphaned
        // `.ended` / `.cancelled` does NOT cancel it, whereas `.began` does.
        lens.centre(on: "app.20")
        XCTAssertTrue(lens.isMoving)
        lens.magnify(by: 0, phase: .ended, anchorOffset: anchor)
        lens.magnify(by: 0, phase: .cancelled, anchorOffset: anchor)
        XCTAssertTrue(lens.isMoving, "orphaned magnify end/cancel must not kill active pan glide")
        _ = lens.advance(dt: 1.0 / 60.0)
        let atAfterOneStep = lens.at
        XCTAssertNotEqual(atAfterOneStep, atAfterBegan)

        let worldBeforeSecondPinch = CGPoint(
            x: lens.at.x + anchor.width / lens.zoom,
            y: lens.at.y + anchor.height / lens.zoom
        )
        lens.magnify(by: 0.15, phase: .began, anchorOffset: anchor)
        let atDuringSecondPinch = lens.at
        let worldDuringSecondPinch = CGPoint(
            x: atDuringSecondPinch.x + anchor.width / lens.zoom,
            y: atDuringSecondPinch.y + anchor.height / lens.zoom
        )
        XCTAssertEqual(worldDuringSecondPinch.x, worldBeforeSecondPinch.x, accuracy: 0.01)
        XCTAssertEqual(worldDuringSecondPinch.y, worldBeforeSecondPinch.y, accuracy: 0.01)

        // Old `panTarget` toward app.20 must be cancelled so physics stays locked on anchor.
        for _ in 0..<45 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, atDuringSecondPinch.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, atDuringSecondPinch.y, accuracy: 0.001)
        lens.stop()
    }

    func testMagnifyCancelsPendingScrollIdleSnapBackDuringPinch() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // Overscroll past bounds and end finger phase so `scrollIdleTask` (55ms) is armed.
        lens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        lens.scroll(by: .zero, phase: .ended)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)

        // Enter pinch before the scroll idle grace window fires.
        let anchor = CGSize(width: 80, height: 40)
        lens.magnify(by: 0.15, phase: .began, anchorOffset: anchor)
        let atDuringPinch = lens.at
        XCTAssertGreaterThan(atDuringPinch.x, bounds.maxX)

        // Wait past the 55ms scrollIdleTask grace window; snap-back must NOT fire mid-pinch.
        try await Task.sleep(for: .milliseconds(95))
        for _ in 0..<30 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, atDuringPinch.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, atDuringPinch.y, accuracy: 0.001)

        // Once the pinch ends, overscroll snaps cleanly back into bounds.
        lens.magnify(by: 0, phase: .ended, anchorOffset: anchor)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, bounds.maxX, accuracy: 0.5)
        lens.stop()
    }

    func testZoomByCancelsActivePanTargetAndCoastingAndConvergesOnZoomedAnchor() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // 1. Cancel active programmatic panTarget before converging on zoomed anchor.
        lens.centre(on: "app.25")
        XCTAssertTrue(lens.isMoving)
        let anchor = CGSize(width: 120, height: -60)
        let expectedAtAfterZoom = HoneycombLensGeometry.zoomAnchorPan(
            at: lens.at,
            oldZoom: lens.zoom,
            newZoom: 1.35,
            anchorOffset: anchor
        )
        lens.zoomBy(factor: 1.35, anchorOffset: anchor)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }

        XCTAssertEqual(lens.zoom, 1.35, accuracy: 0.005)
        XCTAssertEqual(lens.at.x, expectedAtAfterZoom.x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, expectedAtAfterZoom.y, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)

        // 2. Cancel active inertial coasting on zoomBy.
        lens.drag(to: CGPoint(x: 720, y: 450))
        try await Task.sleep(for: .milliseconds(16))
        lens.drag(to: CGPoint(x: 640, y: 420))
        _ = lens.endDrag()
        XCTAssertTrue(lens.isMoving)

        let anchor2 = CGSize(width: -90, height: 50)
        let expectedAtAfterCoastZoom = HoneycombLensGeometry.zoomAnchorPan(
            at: lens.at,
            oldZoom: lens.zoom,
            newZoom: min(lens.zoom * 1.15, HoneycombLensGeometry.maxZoom),
            anchorOffset: anchor2
        )
        let targetZoom2 = min(lens.zoom * 1.15, HoneycombLensGeometry.maxZoom)
        lens.zoomBy(factor: 1.15, anchorOffset: anchor2)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }

        XCTAssertEqual(lens.zoom, targetZoom2, accuracy: 0.005)
        XCTAssertEqual(lens.at.x, expectedAtAfterCoastZoom.x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, expectedAtAfterCoastZoom.y, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)
        lens.stop()
    }

    // MARK: - Batch 142: Keyboard zoom cancels scroll/pinch/drag/pan gestures

    func testResetZoomCancelsOutOfBoundsScrollIdleTaskAndSettlesOnFirstCell() async throws {
        let ids = (0..<19).map { "app.\($0)" }

        // 1. Animated mode: out-of-bounds scroll + resetZoom() must cancel scrollIdleTask
        // so snapBackIfOutOfBounds() does not overwrite panTarget after 55–140ms.
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        lens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)
        XCTAssertTrue(lens.isMoving)

        lens.resetZoom()
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertFalse(lens.isMoving)

        // Wait well past the 140ms scrollIdleTask window and step again.
        try await Task.sleep(for: .milliseconds(175))
        for _ in 0..<60 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving)
        lens.stop()

        // 2. Reduce Motion mode: resetZoom() immediately cancels scrollIdleTask and clears isMoving.
        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: ids, metrics: m)

        rmLens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        rmLens.scroll(by: .zero, phase: .ended)
        XCTAssertGreaterThan(rmLens.at.x, bounds.maxX)
        XCTAssertTrue(rmLens.isMoving)

        rmLens.resetZoom()
        XCTAssertEqual(rmLens.at, rmLens.cells[0])
        XCTAssertEqual(rmLens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertFalse(rmLens.isMoving)

        try await Task.sleep(for: .milliseconds(175))
        XCTAssertEqual(rmLens.at, rmLens.cells[0])
        XCTAssertFalse(rmLens.isMoving)
        rmLens.stop()
    }

    func testKeyboardZoomCancelsActivePinchAndDragClearsIsMovingAndAutoHidesZoomBadge() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // 1. Active pinch + hover interrupted by resetZoom().
        lens.magnify(by: 0.3, phase: .began)
        state.hoveredBundleID = "app.0"
        XCTAssertTrue(lens.isMoving)
        XCTAssertNotNil(lens.zoomBadgePercent)

        lens.resetZoom()
        XCTAssertNil(state.hoveredBundleID)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)
        XCTAssertFalse(lens.isMoving, "resetZoom must clear isPinching so isMoving settles")

        let resetBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { lens.zoomBadgePercent == nil }
        XCTAssertTrue(resetBadgeHid, "zoom badge must auto-hide after resetZoom interrupts an active pinch")

        // 2. Active pinch + active drag interrupted by zoomBy(_:).
        lens.magnify(by: 0.2, phase: .began)
        lens.drag(to: CGPoint(x: 400, y: 400))
        state.hoveredBundleID = "app.1"
        XCTAssertTrue(lens.isDragging)
        XCTAssertTrue(lens.isMoving)

        let expectedZoom = min(lens.zoom * 1.15, HoneycombLensGeometry.maxZoom)
        lens.zoomBy(factor: 1.15)
        XCTAssertFalse(lens.isDragging, "zoomBy must clear active drag state")
        XCTAssertNil(state.hoveredBundleID)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, expectedZoom, accuracy: 0.005)
        XCTAssertFalse(lens.isMoving, "zoomBy must clear isPinching so isMoving settles")

        let zoomByBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { lens.zoomBadgePercent == nil }
        XCTAssertTrue(zoomByBadgeHid, "zoom badge must auto-hide after zoomBy interrupts an active pinch")
        lens.stop()
    }

    func testResetZoomCancelsActiveInertialPanVelocityAndSettlesOnFirstCell() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Fling left (negative screen dx -> positive world dx and strong positive-X panVelocity).
        lens.drag(to: CGPoint(x: 800, y: 450))
        try await Task.sleep(for: .milliseconds(16))
        lens.drag(to: CGPoint(x: 560, y: 450))
        let wasClick = lens.endDrag()
        XCTAssertFalse(wasClick)
        XCTAssertTrue(lens.isMoving)
        XCTAssertGreaterThan(lens.at.x, 100)

        let atBeforeReset = lens.at
        lens.resetZoom()

        // First physics step must move monotonically back toward cells[0] (0, 0),
        // proving residual positive-X inertial panVelocity was zeroed.
        _ = lens.advance(dt: 1.0 / 60.0)
        XCTAssertLessThan(lens.at.x, atBeforeReset.x, "residual panVelocity must not kick spring away from cells.first")

        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
        XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertFalse(lens.isMoving)
        lens.stop()
    }

    // MARK: - Batch 151: stop() converges overscrolled zoom/pan & resets haptic latches

    func testStopClampsOverscrolledZoomAndPanAndResetsHapticLatches() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // 1. Overscrolled pan + overscrolled pinch zoom (> maxZoom) interrupted by stop().
        lens.scroll(by: CGSize(width: -3000, height: -2000), phase: .changed)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)
        XCTAssertGreaterThan(lens.at.y, bounds.maxY)
        XCTAssertTrue(lens.isPanOverscrolled)

        lens.magnify(by: 0.9, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertGreaterThan(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom)
        XCTAssertTrue(lens.isZoomOverscrolled)

        let revBeforeMaxStop = lens.inputRevision
        lens.stop()

        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.at.x, bounds.maxX, accuracy: 0.0001)
        XCTAssertEqual(lens.at.y, bounds.maxY, accuracy: 0.0001)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.isZoomOverscrolled)
        XCTAssertGreaterThan(lens.inputRevision, revBeforeMaxStop)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.isMoving)

        // Calling stop() again when already clamped must not needlessly bump inputRevision.
        let revAtRest = lens.inputRevision
        lens.stop()
        XCTAssertEqual(lens.inputRevision, revAtRest)

        // 2. Underscrolled pinch zoom (< minZoom) + negative-edge overscrolled pan interrupted by stop().
        lens.scroll(by: CGSize(width: 6000, height: 4000), phase: .changed)
        XCTAssertLessThan(lens.at.x, bounds.minX)
        XCTAssertLessThan(lens.at.y, bounds.minY)
        XCTAssertTrue(lens.isPanOverscrolled)

        lens.magnify(by: -0.9, phase: .began)
        XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.minZoom)
        XCTAssertLessThan(lens.rawPinchZoom, HoneycombLensGeometry.minZoom)
        XCTAssertTrue(lens.isZoomOverscrolled)

        let revBeforeMinStop = lens.inputRevision
        lens.stop()

        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.at.x, bounds.minX, accuracy: 0.0001)
        XCTAssertEqual(lens.at.y, bounds.minY, accuracy: 0.0001)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.isZoomOverscrolled)
        XCTAssertGreaterThan(lens.inputRevision, revBeforeMinStop)
    }

    func testEmptySearchSyncClampsOverscrolledZoomSoRestoringItemsStaysInBounds() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // 1. Pinch above maxZoom, then clear list via empty search (`sync(ids: [])`).
        lens.magnify(by: 0.9, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertGreaterThan(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom)
        XCTAssertTrue(lens.isZoomOverscrolled)

        lens.sync(ids: [], metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.at, .zero)
        XCTAssertFalse(lens.isZoomOverscrolled)
        XCTAssertFalse(lens.isPanOverscrolled)

        // Restoring items must keep zoom cleanly within bounds.
        lens.sync(ids: ids, metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertFalse(lens.isZoomOverscrolled)

        // 2. Pinch below minZoom, then empty search, then restore items.
        lens.magnify(by: -0.9, phase: .began)
        XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.minZoom)
        XCTAssertLessThan(lens.rawPinchZoom, HoneycombLensGeometry.minZoom)
        XCTAssertTrue(lens.isZoomOverscrolled)

        lens.sync(ids: [], metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertFalse(lens.isZoomOverscrolled)

        lens.sync(ids: ids, metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertFalse(lens.isZoomOverscrolled)
        lens.stop()
    }

    // MARK: - Batch 179: Empty sync settles pending zoomTarget cleanly

    func testEmptySyncPreservesPendingResetZoomAndZoomByTargetsAcrossRestore() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // 1. Zoom to 1.5x, settle, then call resetZoom() (pending zoomTarget == 1.0)
        //    and immediately filter to empty before the spring finishes.
        lens.zoomBy(factor: 1.5)
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, 1.5, accuracy: 0.005)
        XCTAssertNil(lens.zoomTarget)

        lens.resetZoom()
        XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertGreaterThan(lens.zoom, 1.4, "spring has not stepped yet")

        lens.sync(ids: [], metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
        XCTAssertNil(lens.zoomTarget)
        XCTAssertFalse(lens.isZoomOverscrolled)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(lens.hasActiveAnimation)

        // Restoring non-empty items stays at 1.0 instead of snapping back to 1.5x.
        lens.sync(ids: ids, metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)

        // 2. Pending zoomBy(factor:) target before empty sync settles to that target.
        lens.zoomBy(factor: 1.4)
        XCTAssertEqual(lens.zoomTarget ?? 0, 1.4, accuracy: 0.0001)

        lens.sync(ids: [], metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, 1.4, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.4, accuracy: 0.0001)
        XCTAssertNil(lens.zoomTarget)
        XCTAssertFalse(lens.isZoomOverscrolled)

        lens.sync(ids: ids, metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, 1.4, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.4, accuracy: 0.0001)

        // 3. Overscrolled magnify with NO zoomTarget still clamps cleanly to [minZoom, maxZoom].
        lens.magnify(by: 0.9, phase: .began)
        XCTAssertNil(lens.zoomTarget)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)

        lens.sync(ids: [], metrics: m, animated: true)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertFalse(lens.isZoomOverscrolled)
        lens.stop()
    }

    func testEmptySyncSanitizesNonFiniteAndOutOfRangePendingZoomTargets() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }

        // Non-finite pending zoom targets must be ignored in favor of stop()'s clamped zoom.
        for badTarget: CGFloat in [.nan, .infinity, -.infinity] {
            lens.sync(ids: ids, metrics: m)
            lens.zoomBy(factor: 1.25)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            let expectedClamped = lens.zoom

            lens._setZoomTargetForTests(badTarget)
            lens.sync(ids: [], metrics: m, animated: true)

            XCTAssertTrue(lens.zoom.isFinite)
            XCTAssertTrue(lens.rawPinchZoom.isFinite)
            XCTAssertEqual(lens.zoom, expectedClamped, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, expectedClamped, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.isZoomOverscrolled)
            lens.reset()
        }

        // Out-of-range finite pending zoom targets must clamp to [minZoom, maxZoom].
        let outOfRangeCases: [(injected: CGFloat, expected: CGFloat)] = [
            (10.0, HoneycombLensGeometry.maxZoom),
            (HoneycombLensGeometry.maxZoom + 0.5, HoneycombLensGeometry.maxZoom),
            (0.05, HoneycombLensGeometry.minZoom),
            (-2.0, HoneycombLensGeometry.minZoom),
        ]
        for c in outOfRangeCases {
            lens.sync(ids: ids, metrics: m)
            lens._setZoomTargetForTests(c.injected)
            lens.sync(ids: [], metrics: m, animated: true)

            XCTAssertEqual(lens.zoom, c.expected, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, c.expected, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.isZoomOverscrolled)

            lens.sync(ids: ids, metrics: m, animated: true)
            XCTAssertEqual(lens.zoom, c.expected, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, c.expected, accuracy: 0.0001)
            lens.reset()
        }
    }

    // MARK: - Batch 183: Rubber-band pinch release badge target

    func testRubberBandPinchReleaseSetsZoomBadgeToClampedTargetImmediately() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())
        let expectedMinPercent = Int((HoneycombLensGeometry.minZoom * 100).rounded())

        // 1. Over-max pinch release (.ended) updates badge immediately to clamped maxZoom (165%)
        //    while the spring animates back from the overscrolled live zoom.
        lens.magnify(by: 0.9, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertGreaterThan(lens.zoomBadgePercent ?? 0, expectedMaxPercent)

        lens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(lens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom, "spring has not stepped yet")
        XCTAssertEqual(
            lens.zoomBadgePercent,
            expectedMaxPercent,
            "releasing an over-max pinch must display clamped maxZoom percentage immediately"
        )
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)

        // 2. Under-min pinch release (.ended) updates badge immediately to clamped minZoom (45%)
        //    while the spring animates back from the overscrolled live zoom.
        lens.magnify(by: -0.9, phase: .began)
        XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.minZoom)
        XCTAssertLessThan(lens.zoomBadgePercent ?? 100, expectedMinPercent)

        lens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(lens.zoomTarget ?? 0, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.minZoom, "spring has not stepped yet")
        XCTAssertEqual(
            lens.zoomBadgePercent,
            expectedMinPercent,
            "releasing an under-min pinch must display clamped minZoom percentage immediately"
        )
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.005)

        // 3. Cancelled over-max pinch also clamps the badge immediately.
        lens.magnify(by: 3.5, phase: .began)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        lens.magnify(by: 0, phase: .cancelled)
        XCTAssertEqual(lens.zoomBadgePercent, expectedMaxPercent)
        lens.stop()
    }

    // MARK: - Batch 188: Pan & zoom overscroll deadzone vs haptic latch

    func testSubDeadzonePinchReleaseSnapsZoomToBoundsAndClearsOverscrollLatch() {
        let ids = (0..<37).map { "app.\($0)" }
        let rubber = HoneycombLensGeometry.rubber

        for endPhase in [NSEvent.Phase.ended, NSEvent.Phase.cancelled] {
            // 1. Pinch ending inside the deadzone above maxZoom (`maxZoom + 0.0012`:
            //    > 0.0005 haptic threshold, <= 0.002 spring threshold).
            let maxState = GridState()
            let maxLens = maxState.lens
            maxLens.reduceMotionOverride = false
            maxLens.sync(ids: ids, metrics: m)

            let rawAboveMax = HoneycombLensGeometry.maxZoom + 0.0012 / rubber
            let deltaAboveMax = rawAboveMax - 1.0
            let anchor = CGSize(width: 90, height: -45)
            maxLens.magnify(by: deltaAboveMax, phase: .began, anchorOffset: anchor)
            XCTAssertEqual(maxLens.zoom, HoneycombLensGeometry.maxZoom + 0.0012, accuracy: 0.00005)
            XCTAssertTrue(maxLens.isZoomOverscrolled, "phase=\(endPhase)")

            let revBeforeMaxEnd = maxLens.inputRevision
            maxLens.magnify(by: 0, phase: endPhase, anchorOffset: anchor)
            XCTAssertEqual(maxLens.zoom, HoneycombLensGeometry.maxZoom, "phase=\(endPhase)")
            XCTAssertEqual(maxLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, "phase=\(endPhase)")
            XCTAssertFalse(maxLens.isZoomOverscrolled, "phase=\(endPhase)")
            XCTAssertNil(maxLens.zoomTarget, "phase=\(endPhase)")
            XCTAssertFalse(maxLens.isMoving, "phase=\(endPhase)")
            XCTAssertFalse(maxLens.hasActiveAnimation, "phase=\(endPhase)")
            XCTAssertGreaterThan(maxLens.inputRevision, revBeforeMaxEnd, "phase=\(endPhase)")
            maxLens.stop()

            // 2. Pinch ending inside the deadzone below minZoom (`minZoom - 0.0012`).
            let minState = GridState()
            let minLens = minState.lens
            minLens.reduceMotionOverride = false
            minLens.sync(ids: ids, metrics: m)

            let rawBelowMin = HoneycombLensGeometry.minZoom - 0.0012 / rubber
            let deltaBelowMin = rawBelowMin - 1.0
            minLens.magnify(by: deltaBelowMin, phase: .began, anchorOffset: anchor)
            XCTAssertEqual(minLens.zoom, HoneycombLensGeometry.minZoom - 0.0012, accuracy: 0.00005)
            XCTAssertTrue(minLens.isZoomOverscrolled, "phase=\(endPhase)")

            let revBeforeMinEnd = minLens.inputRevision
            minLens.magnify(by: 0, phase: endPhase, anchorOffset: anchor)
            XCTAssertEqual(minLens.zoom, HoneycombLensGeometry.minZoom, "phase=\(endPhase)")
            XCTAssertEqual(minLens.rawPinchZoom, HoneycombLensGeometry.minZoom, "phase=\(endPhase)")
            XCTAssertFalse(minLens.isZoomOverscrolled, "phase=\(endPhase)")
            XCTAssertNil(minLens.zoomTarget, "phase=\(endPhase)")
            XCTAssertFalse(minLens.isMoving, "phase=\(endPhase)")
            XCTAssertFalse(minLens.hasActiveAnimation, "phase=\(endPhase)")
            XCTAssertGreaterThan(minLens.inputRevision, revBeforeMinEnd, "phase=\(endPhase)")
            minLens.stop()
        }

        // 3. Ultra-tiny overshoot (`<= 0.00001`, below applyZoom's early-return epsilon)
        //    still snaps zoom and rawPinchZoom cleanly to maxZoom.
        let tinyState = GridState()
        let tinyLens = tinyState.lens
        tinyLens.reduceMotionOverride = false
        tinyLens.sync(ids: ids, metrics: m)

        let rawTinyAboveMax = HoneycombLensGeometry.maxZoom + 0.000005 / rubber
        tinyLens.magnify(by: rawTinyAboveMax - 1.0, phase: .began)
        XCTAssertGreaterThan(tinyLens.zoom, HoneycombLensGeometry.maxZoom)
        tinyLens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(tinyLens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertEqual(tinyLens.rawPinchZoom, HoneycombLensGeometry.maxZoom)
        XCTAssertFalse(tinyLens.isZoomOverscrolled)
        tinyLens.stop()
    }

    func testSubDeadzonePanOverscrollSnapsBackViaSnapBackAndZoomSettleAndClearsLatch() {
        let ids = (0..<19).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let rubber = HoneycombLensGeometry.rubber

        // 1. Sub-deadzone pan past `bounds.maxX + 0.15` settled via `snapBackIfOutOfBounds()`
        //    (scroll momentum ended).
        let stateX = GridState()
        let lensX = stateX.lens
        lensX.reduceMotionOverride = false
        lensX.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lensX.cells)

        lensX.scroll(by: CGSize(width: -(bounds.maxX + 0.15 / rubber) / gain, height: 0), phase: .changed)
        XCTAssertEqual(lensX.at.x, bounds.maxX + 0.15, accuracy: 0.001)
        XCTAssertTrue(lensX.isPanOverscrolled)

        let revBeforeSnapX = lensX.inputRevision
        lensX.scroll(by: .zero, momentumPhase: .ended)
        XCTAssertEqual(lensX.at.x, bounds.maxX)
        XCTAssertGreaterThanOrEqual(lensX.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lensX.at.x, bounds.maxX)
        XCTAssertFalse(lensX.isPanOverscrolled)
        XCTAssertFalse(lensX.isMoving)
        XCTAssertFalse(lensX.hasActiveAnimation)
        XCTAssertGreaterThan(lensX.inputRevision, revBeforeSnapX)
        lensX.stop()

        // 2. Sub-deadzone pan past `bounds.minY - 0.15` settled via `snapBackIfOutOfBounds()`.
        let stateY = GridState()
        let lensY = stateY.lens
        lensY.reduceMotionOverride = false
        lensY.sync(ids: ids, metrics: m)

        lensY.scroll(by: CGSize(width: 0, height: -(bounds.minY - 0.15 / rubber) / gain), phase: .changed)
        XCTAssertEqual(lensY.at.y, bounds.minY - 0.15, accuracy: 0.001)
        XCTAssertTrue(lensY.isPanOverscrolled)

        let revBeforeSnapY = lensY.inputRevision
        lensY.scroll(by: .zero, momentumPhase: .ended)
        XCTAssertEqual(lensY.at.y, bounds.minY)
        XCTAssertGreaterThanOrEqual(lensY.at.y, bounds.minY)
        XCTAssertLessThanOrEqual(lensY.at.y, bounds.maxY)
        XCTAssertFalse(lensY.isPanOverscrolled)
        XCTAssertFalse(lensY.isMoving)
        XCTAssertFalse(lensY.hasActiveAnimation)
        XCTAssertGreaterThan(lensY.inputRevision, revBeforeSnapY)
        lensY.stop()

        // 3. Sub-deadzone pan past `bounds.maxX + 0.15` when zoom spring settles inside `advance(dt:)`.
        let zoomStateX = GridState()
        let zoomLensX = zoomStateX.lens
        zoomLensX.reduceMotionOverride = false
        zoomLensX.sync(ids: ids, metrics: m)

        // Start slightly overscrolled (+0.05) so `isPanOverscrolled` is latched, then
        // zoom 1.0 -> 1.2 with an anchor that shifts `at.x` by an additional +0.10 to +0.15.
        zoomLensX.scroll(by: CGSize(width: -(bounds.maxX + 0.05 / rubber) / gain, height: 0), phase: .changed)
        XCTAssertEqual(zoomLensX.at.x, bounds.maxX + 0.05, accuracy: 0.001)
        XCTAssertTrue(zoomLensX.isPanOverscrolled)

        let anchorShiftX = CGSize(width: 0.10 / (1.0 - 1.0 / 1.2), height: 0)
        zoomLensX.zoomBy(factor: 1.2, anchorOffset: anchorShiftX)
        for _ in 0..<240 { _ = zoomLensX.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(zoomLensX.zoom, 1.2, accuracy: 0.001)
        XCTAssertEqual(zoomLensX.at.x, bounds.maxX)
        XCTAssertFalse(zoomLensX.isPanOverscrolled)
        XCTAssertFalse(zoomLensX.hasActiveAnimation)
        zoomLensX.stop()

        // 4. Sub-deadzone pan past `bounds.minY - 0.15` when zoom spring settles inside `advance(dt:)`.
        let zoomStateY = GridState()
        let zoomLensY = zoomStateY.lens
        zoomLensY.reduceMotionOverride = false
        zoomLensY.sync(ids: ids, metrics: m)

        zoomLensY.scroll(by: CGSize(width: 0, height: -(bounds.minY - 0.05 / rubber) / gain), phase: .changed)
        XCTAssertEqual(zoomLensY.at.y, bounds.minY - 0.05, accuracy: 0.001)
        XCTAssertTrue(zoomLensY.isPanOverscrolled)

        let anchorShiftY = CGSize(width: 0, height: -0.10 / (1.0 - 1.0 / 1.2))
        zoomLensY.zoomBy(factor: 1.2, anchorOffset: anchorShiftY)
        for _ in 0..<240 { _ = zoomLensY.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(zoomLensY.zoom, 1.2, accuracy: 0.001)
        XCTAssertEqual(zoomLensY.at.y, bounds.minY)
        XCTAssertFalse(zoomLensY.isPanOverscrolled)
        XCTAssertFalse(zoomLensY.hasActiveAnimation)
        zoomLensY.stop()
    }

    // MARK: - Batch 190: Sync panTarget clamping & live drag cancellation

    func testSyncMetricsShrinkClampsInFlightPanTargetAndSettlesWithinBounds() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false

        let ids = (0..<37).map { "app.\($0)" }
        let largeMetrics = HoneycombLensGeometry.Metrics.scaled(1.25)
        let smallMetrics = HoneycombLensGeometry.Metrics.scaled(0.55)

        lens.sync(ids: ids, metrics: largeMetrics)
        let largeBounds = HoneycombLensGeometry.bounds(of: lens.cells)
        let outerIndex = try XCTUnwrap(
            lens.cells.indices.max(by: { hypot(lens.cells[$0].x, lens.cells[$0].y) < hypot(lens.cells[$1].x, lens.cells[$1].y) })
        )
        let outerID = ids[outerIndex]
        let outerCell = lens.cells[outerIndex]

        // Start a glide to the outer cell, then advance a few frames so it is mid-flight.
        lens.centre(on: outerID)
        XCTAssertNotNil(lens.panTarget)
        XCTAssertTrue(lens.needsDisplayTick)
        for _ in 0..<4 {
            _ = lens.advance(dt: 1.0 / 60.0)
        }
        XCTAssertNotNil(lens.panTarget)

        // Shrink metrics mid-flight while keeping the same IDs.
        lens.sync(ids: ids, metrics: smallMetrics, animated: false)
        let smallBounds = HoneycombLensGeometry.bounds(of: lens.cells)
        XCTAssertLessThan(smallBounds.maxX, largeBounds.maxX)
        XCTAssertTrue(
            outerCell.x < smallBounds.minX || outerCell.x > smallBounds.maxX
                || outerCell.y < smallBounds.minY || outerCell.y > smallBounds.maxY,
            "original glide target must lie outside the shrunk bounds"
        )
        let clampedTarget = HoneycombLensGeometry.clamp(outerCell, to: smallBounds)
        let activeTarget = try XCTUnwrap(lens.panTarget, "mid-flight glide should remain active with clamped target")
        XCTAssertEqual(activeTarget.x, clampedTarget.x, accuracy: 0.001)
        XCTAssertEqual(activeTarget.y, clampedTarget.y, accuracy: 0.001)

        // Step advance(dt:) to rest, then let stepDisplay schedule its idle pause.
        for _ in 0..<240 {
            if !lens.advance(dt: 1.0 / 60.0) { break }
        }
        XCTAssertGreaterThanOrEqual(lens.at.x, smallBounds.minX)
        XCTAssertLessThanOrEqual(lens.at.x, smallBounds.maxX)
        XCTAssertGreaterThanOrEqual(lens.at.y, smallBounds.minY)
        XCTAssertLessThanOrEqual(lens.at.y, smallBounds.maxY)
        XCTAssertEqual(lens.at.x, clampedTarget.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, clampedTarget.y, accuracy: 0.001)
        XCTAssertNil(lens.panTarget)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.hasActiveAnimation)

        lens.stepDisplay(at: Date())
        let paused = try await waitUntil { !lens.needsDisplayTick }
        XCTAssertTrue(paused, "display tick must pause cleanly once clamped glide settles")
        XCTAssertFalse(lens.needsDisplayTick)
        lens.stop()
    }

    func testSyncMetricsShrinkImmediatelySettlesPanTargetWhenAlreadyAtClampedBoundary() throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false

        let ids = (0..<61).map { "app.\($0)" }
        let largeMetrics = HoneycombLensGeometry.Metrics.scaled(1.4)
        let smallMetrics = HoneycombLensGeometry.Metrics.scaled(0.4)

        lens.sync(ids: ids, metrics: largeMetrics)
        let smallCells = HoneycombLensGeometry.cells(
            count: ids.count,
            spacing: smallMetrics.spacing,
            stretch: smallMetrics.stretch
        )
        let smallBounds = HoneycombLensGeometry.bounds(of: smallCells)

        // Pick two horizontal-axis cells (y == 0) that both lie strictly past `smallBounds.maxX`.
        let axisCells = lens.cells.enumerated()
            .filter { abs($0.element.y) < 0.01 && $0.element.x > smallBounds.maxX + 10 }
            .sorted { $0.element.x < $1.element.x }
        XCTAssertGreaterThanOrEqual(axisCells.count, 2)
        let innerBeyondSmall = axisCells[0]
        let outerBeyondSmall = axisCells[axisCells.count - 1]

        // Move `at` to rest at `innerBeyondSmall` (zero panVelocity).
        lens.centre(on: ids[innerBeyondSmall.offset])
        for _ in 0..<240 {
            if !lens.advance(dt: 1.0 / 60.0) { break }
        }
        XCTAssertNil(lens.panTarget)
        XCTAssertEqual(lens.at.x, innerBeyondSmall.element.x, accuracy: 0.001)

        // Start a glide to `outerBeyondSmall` with zero velocity so `panTarget != nil` and `needsDisplayTick == true`.
        lens.centre(on: ids[outerBeyondSmall.offset])
        XCTAssertNotNil(lens.panTarget)
        XCTAssertTrue(lens.needsDisplayTick)

        // Shrinking metrics clamps both `at` and `panTarget` to `(smallBounds.maxX, 0)` with zero velocity,
        // triggering immediate settle and pausing the display loop synchronously.
        lens.sync(ids: ids, metrics: smallMetrics, animated: false)
        XCTAssertEqual(lens.at.x, smallBounds.maxX, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, 0, accuracy: 0.001)
        XCTAssertNil(lens.panTarget)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)
        lens.stop()
    }

    func testSyncIDsChangedCancelsLiveDragAndPreventsFightingPanTargetOrStaleFling() async throws {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false

        let ids = (0..<37).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)

        // Start a live, fast drag so `isDragging == true` and `dragVelocity` is very high,
        // while keeping `at` inside the post-filter bounds so later tap-release checks
        // isolate stale fling velocity rather than boundary snap-back.
        lens.drag(to: CGPoint(x: 500, y: 400))
        try await Task.sleep(nanoseconds: 5_000_000)
        lens.drag(to: CGPoint(x: 440, y: 385))
        try await Task.sleep(nanoseconds: 5_000_000)
        lens.drag(to: CGPoint(x: 380, y: 370))
        XCTAssertTrue(lens.isDragging)
        XCTAssertGreaterThan(hypot(lens.at.x, lens.at.y), 50)

        // Change IDs with `animated: true` while dragging: active drag must be cancelled
        // before gliding to the new target cell.
        let filteredIDs = Array(ids.prefix(19))
        lens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertFalse(lens.isDragging, "idsChanged sync must clear live drag state")
        XCTAssertNotNil(lens.panTarget, "animated idsChanged sync should glide toward target cell")

        // Calling endDrag() immediately after sync must be a no-op (no stale fling).
        let staleEndWasTap = lens.endDrag()
        XCTAssertFalse(staleEndWasTap)
        XCTAssertFalse(lens.isDragging)
        XCTAssertNotNil(lens.panTarget, "no-op endDrag must not disturb the sync glide")

        // A subsequent drag(to:) starts cleanly from dragLast == nil: it cancels panTarget
        // without applying a bogus delta from the pre-sync dragLast, and ending immediately
        // produces no stale fling velocity.
        let atBeforeFreshDrag = lens.at
        lens.drag(to: CGPoint(x: 200, y: 200))
        XCTAssertTrue(lens.isDragging)
        XCTAssertNil(lens.panTarget, "fresh drag(to:) must cancel panTarget cleanly")
        XCTAssertEqual(lens.at.x, atBeforeFreshDrag.x, accuracy: 0.001, "must not jump by delta from stale dragLast")
        XCTAssertEqual(lens.at.y, atBeforeFreshDrag.y, accuracy: 0.001)

        let freshEndWasTap = lens.endDrag()
        XCTAssertTrue(freshEndWasTap, "fresh zero-travel drag should classify as tap, not stale fling")
        XCTAssertFalse(lens.isDragging)
        XCTAssertNil(lens.panTarget)
        XCTAssertFalse(lens.isMoving)

        // Step physics to verify zero residual inertial coasting from pre-sync drag velocity.
        for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, atBeforeFreshDrag.x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, atBeforeFreshDrag.y, accuracy: 0.001)
        XCTAssertFalse(lens.isMoving)

        // Also verify non-animated idsChanged sync during a live drag clears drag state cleanly.
        lens.drag(to: CGPoint(x: 500, y: 400))
        try await Task.sleep(nanoseconds: 5_000_000)
        lens.drag(to: CGPoint(x: 420, y: 400))
        XCTAssertTrue(lens.isDragging)

        lens.sync(ids: Array(ids.prefix(15)), metrics: m, animated: false)
        XCTAssertFalse(lens.isDragging)
        XCTAssertNil(lens.panTarget)
        XCTAssertEqual(lens.at.x, 0, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, 0, accuracy: 0.001)
        XCTAssertFalse(lens.endDrag())
        XCTAssertFalse(lens.isMoving)
        lens.stop()
    }

    // MARK: - Batch 195: Overscrolled pinch release defers pan snap-back until zoom settles

    func testOverscrolledPinchReleaseWithAnchorDoesNotArmStalePanTargetAndConvergesToPostZoomBounds() {
        let ids = (0..<37).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let anchor = CGSize(width: 160, height: -80)
        let pinchCases: [(label: String, delta: CGFloat, expectedZoom: CGFloat)] = [
            ("overMax", 2.0, HoneycombLensGeometry.maxZoom),
            ("underMin", -0.85, HoneycombLensGeometry.minZoom),
        ]

        for endPhase in [NSEvent.Phase.ended, NSEvent.Phase.cancelled] {
            for pinch in pinchCases {
                let state = GridState()
                let lens = state.lens
                lens.reduceMotionOverride = false
                lens.sync(ids: ids, metrics: m)
                let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

                // Push `at` well past `bounds.maxX` so it stays out of bounds throughout the pinch.
                lens.scroll(by: CGSize(width: -(bounds.maxX + 600 / HoneycombLensGeometry.rubber) / gain, height: 0), phase: .changed)
                XCTAssertGreaterThan(lens.at.x, bounds.maxX)
                XCTAssertTrue(lens.isPanOverscrolled, "\(pinch.label) phase=\(endPhase)")

                lens.magnify(by: pinch.delta, phase: .began, anchorOffset: anchor)
                XCTAssertTrue(lens.isZoomOverscrolled, "\(pinch.label) phase=\(endPhase)")
                XCTAssertGreaterThan(
                    lens.at.x,
                    bounds.maxX,
                    "precondition: `at` must remain out of bounds at pinch release (\(pinch.label))"
                )

                let atAtRelease = lens.at
                let zoomAtRelease = lens.zoom
                let expectedPostZoomAt = HoneycombLensGeometry.zoomAnchorPan(
                    at: atAtRelease,
                    oldZoom: zoomAtRelease,
                    newZoom: pinch.expectedZoom,
                    anchorOffset: anchor
                )
                let expectedSettledAt = HoneycombLensGeometry.clamp(expectedPostZoomAt, to: bounds)
                let stalePreZoomClamped = HoneycombLensGeometry.clamp(atAtRelease, to: bounds)
                XCTAssertGreaterThan(
                    hypot(expectedSettledAt.x - stalePreZoomClamped.x, expectedSettledAt.y - stalePreZoomClamped.y),
                    2.0,
                    "test precondition: post-zoom clamped `at` must differ from stale pre-zoom clamp (\(pinch.label))"
                )

                // Release overscrolled pinch: arms zoomTarget only, NOT a stale pre-zoom panTarget.
                lens.magnify(by: 0, phase: endPhase, anchorOffset: anchor)
                XCTAssertEqual(lens.zoomTarget ?? 0, pinch.expectedZoom, accuracy: 0.0001, "\(pinch.label) phase=\(endPhase)")
                XCTAssertNil(lens.panTarget, "must not arm stale pre-zoom panTarget while zoomTarget is active (\(pinch.label) phase=\(endPhase))")

                // Step advance(dt:) to rest and verify clean post-zoom convergence strictly inside bounds.
                for _ in 0..<360 {
                    if !lens.advance(dt: 1.0 / 60.0) { break }
                }
                XCTAssertEqual(lens.zoom, pinch.expectedZoom, accuracy: 0.001, "\(pinch.label) phase=\(endPhase)")
                XCTAssertGreaterThanOrEqual(lens.at.x, bounds.minX, "\(pinch.label) phase=\(endPhase)")
                XCTAssertLessThanOrEqual(lens.at.x, bounds.maxX, "\(pinch.label) phase=\(endPhase)")
                XCTAssertGreaterThanOrEqual(lens.at.y, bounds.minY, "\(pinch.label) phase=\(endPhase)")
                XCTAssertLessThanOrEqual(lens.at.y, bounds.maxY, "\(pinch.label) phase=\(endPhase)")
                XCTAssertEqual(lens.at.x, expectedSettledAt.x, accuracy: 0.5, "\(pinch.label) phase=\(endPhase)")
                XCTAssertEqual(lens.at.y, expectedSettledAt.y, accuracy: 0.5, "\(pinch.label) phase=\(endPhase)")
                XCTAssertNil(lens.zoomTarget, "\(pinch.label) phase=\(endPhase)")
                XCTAssertNil(lens.panTarget, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.isPanOverscrolled, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.isZoomOverscrolled, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.hasActiveAnimation, "\(pinch.label) phase=\(endPhase)")
                lens.stop()
            }
        }

        // Control: when pinch release does NOT arm zoomTarget (in-range zoom), pan snap-back still arms immediately.
        let controlState = GridState()
        let controlLens = controlState.lens
        controlLens.reduceMotionOverride = false
        controlLens.sync(ids: ids, metrics: m)
        let controlBounds = HoneycombLensGeometry.bounds(of: controlLens.cells)
        controlLens.scroll(by: CGSize(width: -(controlBounds.maxX + 600 / HoneycombLensGeometry.rubber) / gain, height: 0), phase: .changed)
        controlLens.magnify(by: 0.15, phase: .began, anchorOffset: anchor)
        XCTAssertFalse(controlLens.isZoomOverscrolled)
        controlLens.magnify(by: 0, phase: .ended, anchorOffset: anchor)
        XCTAssertNil(controlLens.zoomTarget)
        XCTAssertNotNil(controlLens.panTarget, "in-range pinch release with out-of-bounds pan must still arm panTarget immediately")
        controlLens.stop()
    }

    func testReduceMotionToggledMidOverscrolledPinchSpringClampsPostZoomAtNotStalePreZoomAt() {
        let ids = (0..<37).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let anchor = CGSize(width: 160, height: -80)
        let pinchCases: [(label: String, delta: CGFloat, expectedZoom: CGFloat)] = [
            ("overMax", 2.0, HoneycombLensGeometry.maxZoom),
            ("underMin", -0.85, HoneycombLensGeometry.minZoom),
        ]

        for endPhase in [NSEvent.Phase.ended, NSEvent.Phase.cancelled] {
            for pinch in pinchCases {
                let state = GridState()
                let lens = state.lens
                lens.reduceMotionOverride = false
                lens.sync(ids: ids, metrics: m)
                let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

                lens.scroll(by: CGSize(width: -(bounds.maxX + 600 / HoneycombLensGeometry.rubber) / gain, height: 0), phase: .changed)
                lens.magnify(by: pinch.delta, phase: .began, anchorOffset: anchor)
                XCTAssertTrue(lens.isZoomOverscrolled)
                XCTAssertGreaterThan(lens.at.x, bounds.maxX)

                let atAtRelease = lens.at
                let zoomAtRelease = lens.zoom
                let expectedPostZoomAt = HoneycombLensGeometry.zoomAnchorPan(
                    at: atAtRelease,
                    oldZoom: zoomAtRelease,
                    newZoom: pinch.expectedZoom,
                    anchorOffset: anchor
                )
                let expectedSettledAt = HoneycombLensGeometry.clamp(expectedPostZoomAt, to: bounds)
                let stalePreZoomClamped = HoneycombLensGeometry.clamp(atAtRelease, to: bounds)
                XCTAssertGreaterThan(
                    hypot(expectedSettledAt.x - stalePreZoomClamped.x, expectedSettledAt.y - stalePreZoomClamped.y),
                    2.0
                )

                lens.magnify(by: 0, phase: endPhase, anchorOffset: anchor)
                XCTAssertNotNil(lens.zoomTarget)
                XCTAssertNil(lens.panTarget)

                // Step a few frames so the zoom spring is mid-flight, then enable Reduce Motion.
                for _ in 0..<3 {
                    _ = lens.advance(dt: 1.0 / 60.0)
                }
                XCTAssertNotNil(lens.zoomTarget, "spring must still be mid-flight before Reduce Motion toggle")
                XCTAssertNil(lens.panTarget)

                lens.reduceMotionOverride = true
                XCTAssertFalse(lens.advance(dt: 1.0 / 60.0))

                XCTAssertEqual(lens.zoom, pinch.expectedZoom, accuracy: 0.0001, "\(pinch.label) phase=\(endPhase)")
                XCTAssertEqual(lens.at.x, expectedSettledAt.x, accuracy: 0.01, "\(pinch.label) phase=\(endPhase)")
                XCTAssertEqual(lens.at.y, expectedSettledAt.y, accuracy: 0.01, "\(pinch.label) phase=\(endPhase)")
                XCTAssertNil(lens.zoomTarget, "\(pinch.label) phase=\(endPhase)")
                XCTAssertNil(lens.panTarget, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.isPanOverscrolled, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.isZoomOverscrolled, "\(pinch.label) phase=\(endPhase)")
                XCTAssertFalse(lens.hasActiveAnimation, "\(pinch.label) phase=\(endPhase)")
                lens.stop()
            }
        }
    }

    // MARK: - Batch 206: Sync, drag, and scroll clear stale zoom anchor, sticky pinch, and scroll idle state

    func testSyncIDsChangedClearsStaleZoomAnchorOffsetSoActiveZoomSpringDoesNotDriftCenteredResults() {
        let ids = (0..<37).map { "app.\($0)" }
        let filteredIDs = Array(ids.prefix(12))
        let anchor = CGSize(width: 240, height: -120)

        // 1. Non-animated idsChanged sync during active anchored zoomBy spring:
        //    zoomAnchorOffset resets to .zero so zoomTarget converges without drifting `at`.
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: m)

        lens.zoomBy(factor: 1.5, anchorOffset: anchor)
        XCTAssertEqual(lens.zoomTarget ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(lens.zoomAnchorOffset, anchor)

        lens.sync(ids: filteredIDs, metrics: m, animated: false)
        XCTAssertEqual(lens.zoomAnchorOffset, .zero)
        XCTAssertEqual(lens.zoomTarget ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(lens.at, lens.cells[0])

        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, 1.5, accuracy: 0.005)
        XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.001)
        XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.001)
        XCTAssertNil(lens.zoomTarget)
        XCTAssertFalse(lens.isMoving)
        lens.stop()

        // 2. Animated idsChanged sync after panning off-center while anchored zoomBy is active:
        //    zoom spring must not fight panTarget or drift newly centered results.
        let animState = GridState()
        let animLens = animState.lens
        animLens.reduceMotionOverride = false
        animLens.sync(ids: ids, metrics: m)
        animLens.scroll(by: CGSize(width: -180, height: -90), phase: .changed)
        animLens.scroll(by: .zero, momentumPhase: .ended)
        animLens.zoomBy(factor: 1.45, anchorOffset: anchor)
        XCTAssertEqual(animLens.zoomAnchorOffset, anchor)

        animLens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertEqual(animLens.zoomAnchorOffset, .zero)
        XCTAssertNotNil(animLens.panTarget)
        XCTAssertEqual(animLens.zoomTarget ?? 0, 1.45, accuracy: 0.0001)

        for _ in 0..<240 { _ = animLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(animLens.zoom, 1.45, accuracy: 0.005)
        XCTAssertEqual(animLens.at.x, animLens.cells[0].x, accuracy: 0.01)
        XCTAssertEqual(animLens.at.y, animLens.cells[0].y, accuracy: 0.01)
        XCTAssertFalse(animLens.isMoving)
        animLens.stop()

        // 3. Reduce Motion enabled mid-flight before idsChanged sync settles zoomTarget around .zero synchronously.
        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = false
        rmLens.sync(ids: ids, metrics: m)
        rmLens.zoomBy(factor: 1.4, anchorOffset: anchor)
        XCTAssertEqual(rmLens.zoomAnchorOffset, anchor)
        XCTAssertNotNil(rmLens.zoomTarget)

        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertEqual(rmLens.zoomAnchorOffset, .zero)
        XCTAssertNil(rmLens.zoomTarget)
        XCTAssertEqual(rmLens.zoom, 1.4, accuracy: 0.0001)
        XCTAssertEqual(rmLens.at, rmLens.cells[0])
        XCTAssertFalse(rmLens.isMoving)
        XCTAssertFalse(rmLens.hasActiveAnimation)
        XCTAssertFalse(rmLens.needsDisplayTick)
        rmLens.stop()
    }

    func testSyncIDsChangedMidPinchSettlesPinchRestoresHoverAndAutoHidesZoomBadge() async throws {
        let ids = (0..<37).map { "app.\($0)" }
        let filteredIDs = Array(ids.prefix(12))
        let anchor = CGSize(width: 160, height: -80)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())

        // 1. In-bounds pinch interrupted by non-animated idsChanged sync.
        let inBoundsState = GridState()
        let inBoundsLens = inBoundsState.lens
        inBoundsLens.reduceMotionOverride = false
        inBoundsLens.sync(ids: ids, metrics: m)
        inBoundsLens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(inBoundsLens.isPinching)
        XCTAssertTrue(inBoundsLens.isMoving)
        XCTAssertEqual(inBoundsLens.zoomBadgePercent, 125)
        let badgeTasksBeforeSync = inBoundsLens._activeTasksForTests
        XCTAssertEqual(badgeTasksBeforeSync.count, 1)
        XCTAssertFalse(badgeTasksBeforeSync[0].isCancelled)

        inBoundsLens.sync(ids: filteredIDs, metrics: m, animated: false)
        XCTAssertFalse(inBoundsLens.isPinching)
        XCTAssertEqual(inBoundsLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(inBoundsLens.zoom, 1.25, accuracy: 0.0001)
        XCTAssertEqual(inBoundsLens.rawPinchZoom, 1.25, accuracy: 0.0001)
        XCTAssertNil(inBoundsLens.zoomTarget)
        XCTAssertFalse(inBoundsLens.isMoving, "clearing sticky pinch must restore hover availability")
        XCTAssertEqual(inBoundsLens.zoomBadgePercent, 125)
        XCTAssertTrue(badgeTasksBeforeSync[0].isCancelled, "settlePinchIfNeeded must cancel prior zoomBadgeTask")
        let badgeTasksAfterSync = inBoundsLens._activeTasksForTests
        XCTAssertEqual(badgeTasksAfterSync.count, 1)
        XCTAssertFalse(badgeTasksAfterSync[0].isCancelled, "settlePinchIfNeeded must arm a fresh zoomBadgeTask")

        let inBoundsBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { inBoundsLens.zoomBadgePercent == nil }
        XCTAssertTrue(inBoundsBadgeHid, "zoom badge must auto-hide after idsChanged sync interrupts pinch")
        inBoundsLens.stop()

        // 2. Rubber-banded pinch (over maxZoom) interrupted by animated idsChanged sync.
        let rubberState = GridState()
        let rubberLens = rubberState.lens
        rubberLens.reduceMotionOverride = false
        rubberLens.sync(ids: ids, metrics: m)
        rubberLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rubberLens.isPinching)
        XCTAssertTrue(rubberLens.isZoomOverscrolled)
        XCTAssertGreaterThan(rubberLens.zoom, HoneycombLensGeometry.maxZoom)

        rubberLens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertFalse(rubberLens.isPinching)
        XCTAssertEqual(rubberLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rubberLens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.zoomBadgePercent, expectedMaxPercent)
        XCTAssertTrue(rubberLens.needsDisplayTick)

        for _ in 0..<240 { _ = rubberLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(rubberLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)
        XCTAssertEqual(rubberLens.at.x, rubberLens.cells[0].x, accuracy: 0.01)
        XCTAssertEqual(rubberLens.at.y, rubberLens.cells[0].y, accuracy: 0.01)
        XCTAssertFalse(rubberLens.isZoomOverscrolled)
        XCTAssertFalse(rubberLens.isMoving)

        let rubberBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { rubberLens.zoomBadgePercent == nil }
        XCTAssertTrue(rubberBadgeHid, "zoom badge must auto-hide after rubber-band pinch settles via sync")
        rubberLens.stop()

        // 3. Rubber-banded pinch interrupted by idsChanged sync under Reduce Motion snaps synchronously.
        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: ids, metrics: m)
        rmLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rmLens.isPinching)
        XCTAssertTrue(rmLens.isZoomOverscrolled)

        rmLens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertFalse(rmLens.isPinching)
        XCTAssertEqual(rmLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rmLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rmLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertNil(rmLens.zoomTarget)
        XCTAssertFalse(rmLens.isZoomOverscrolled)
        XCTAssertFalse(rmLens.isMoving)
        XCTAssertFalse(rmLens.hasActiveAnimation)
        XCTAssertFalse(rmLens.needsDisplayTick)
        XCTAssertEqual(rmLens.zoomBadgePercent, expectedMaxPercent)

        let rmBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { rmLens.zoomBadgePercent == nil }
        XCTAssertTrue(rmBadgeHid, "zoom badge must auto-hide under Reduce Motion after sync interrupts pinch")
        rmLens.stop()
    }

    func testSyncIDsChangedNonAnimatedAndReduceMotionMidScrollCancelsScrollIdleTaskAndClearsIsMoving() async throws {
        let ids = (0..<19).map { "app.\($0)" }
        let filteredIDs = Array(ids.prefix(8))

        // 1. Non-animated idsChanged sync mid-scroll (reduceMotionOverride = false).
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        lens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        lens.scroll(by: .zero, phase: .ended)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)
        XCTAssertTrue(lens.isScrollingActive)
        XCTAssertTrue(lens.isMoving)

        lens.sync(ids: filteredIDs, metrics: m, animated: false)
        XCTAssertFalse(lens.isScrollingActive)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertEqual(lens.at, lens.cells[0])
        XCTAssertNil(lens.panTarget)

        // Wait well past the 55–140ms scrollIdleTask grace window and confirm no stale callback fires.
        try await Task.sleep(for: .milliseconds(175))
        XCTAssertFalse(lens.isScrollingActive)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertEqual(lens.at, lens.cells[0])
        lens.stop()

        // 2. Animated idsChanged sync mid-scroll under Reduce Motion.
        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: ids, metrics: m)

        rmLens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        XCTAssertTrue(rmLens.isScrollingActive)
        XCTAssertTrue(rmLens.isMoving)

        rmLens.sync(ids: filteredIDs, metrics: m, animated: true)
        XCTAssertFalse(rmLens.isScrollingActive)
        XCTAssertFalse(rmLens.isMoving)
        XCTAssertFalse(rmLens.isPanOverscrolled)
        XCTAssertFalse(rmLens.needsDisplayTick)
        XCTAssertEqual(rmLens.at, rmLens.cells[0])

        try await Task.sleep(for: .milliseconds(175))
        XCTAssertFalse(rmLens.isScrollingActive)
        XCTAssertFalse(rmLens.isMoving)
        XCTAssertFalse(rmLens.needsDisplayTick)
        XCTAssertEqual(rmLens.at, rmLens.cells[0])
        rmLens.stop()
    }

    func testDragInitialPressClearsStaleZoomAnchorOffsetAndSettlesStickyPinch() async throws {
        let ids = (0..<37).map { "app.\($0)" }
        let anchor = CGSize(width: 240, height: -120)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())

        // 1. Active anchored zoomBy spring interrupted by drag:
        //    zoomAnchorOffset resets to .zero while zoomTarget continues smoothly around .zero.
        let zoomState = GridState()
        let zoomLens = zoomState.lens
        zoomLens.reduceMotionOverride = false
        zoomLens.sync(ids: ids, metrics: m)

        zoomLens.zoomBy(factor: 1.5, anchorOffset: anchor)
        XCTAssertEqual(zoomLens.zoomAnchorOffset, anchor)
        XCTAssertEqual(zoomLens.zoomTarget ?? 0, 1.5, accuracy: 0.0001)

        zoomLens.drag(to: CGPoint(x: 500, y: 400))
        XCTAssertEqual(zoomLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(zoomLens.zoomTarget ?? 0, 1.5, accuracy: 0.0001, "drag must keep in-bounds zoom spring alive around .zero")

        zoomLens.drag(to: CGPoint(x: 460, y: 380))
        let atDuringDrag = zoomLens.at
        for _ in 0..<30 { _ = zoomLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(zoomLens.at.x, atDuringDrag.x, accuracy: 0.001, "zoom spring must not fight live drag pan")
        XCTAssertEqual(zoomLens.at.y, atDuringDrag.y, accuracy: 0.001)
        XCTAssertGreaterThan(zoomLens.zoom, 1.05)

        // Wait past drag velocity staleness so endDrag() does not coast, then let zoom finish.
        try await Task.sleep(for: .milliseconds(95))
        _ = zoomLens.endDrag()
        for _ in 0..<240 { _ = zoomLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(zoomLens.zoom, 1.5, accuracy: 0.005)
        XCTAssertEqual(zoomLens.at.x, atDuringDrag.x, accuracy: 0.001)
        XCTAssertEqual(zoomLens.at.y, atDuringDrag.y, accuracy: 0.001)
        XCTAssertFalse(zoomLens.isMoving)
        zoomLens.stop()

        // 2. Sticky in-bounds pinch (dropped .ended) settled by drag initial press.
        let pinchState = GridState()
        let pinchLens = pinchState.lens
        pinchLens.reduceMotionOverride = false
        pinchLens.sync(ids: ids, metrics: m)

        pinchLens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(pinchLens.isPinching)
        let badgeTasksBeforeDrag = pinchLens._activeTasksForTests
        XCTAssertEqual(badgeTasksBeforeDrag.count, 1)
        XCTAssertFalse(badgeTasksBeforeDrag[0].isCancelled)

        pinchLens.drag(to: CGPoint(x: 500, y: 400))
        XCTAssertFalse(pinchLens.isPinching)
        XCTAssertEqual(pinchLens.zoomAnchorOffset, .zero)
        XCTAssertTrue(pinchLens.isDragging)
        XCTAssertTrue(badgeTasksBeforeDrag[0].isCancelled, "drag settling sticky pinch must cancel prior zoomBadgeTask")
        let badgeTasksAfterDrag = pinchLens._activeTasksForTests
        XCTAssertEqual(badgeTasksAfterDrag.count, 1)
        XCTAssertFalse(badgeTasksAfterDrag[0].isCancelled, "drag settling sticky pinch must arm a fresh zoomBadgeTask")

        let wasTap = pinchLens.endDrag()
        XCTAssertTrue(wasTap)
        XCTAssertFalse(pinchLens.isMoving)

        let pinchBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { pinchLens.zoomBadgePercent == nil }
        XCTAssertTrue(pinchBadgeHid, "zoom badge must auto-hide after drag settles sticky pinch")
        pinchLens.stop()

        // 3. Sticky rubber-banded pinch settled by drag (animated & Reduce Motion).
        let rubberState = GridState()
        let rubberLens = rubberState.lens
        rubberLens.reduceMotionOverride = false
        rubberLens.sync(ids: ids, metrics: m)

        rubberLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rubberLens.isPinching)
        XCTAssertTrue(rubberLens.isZoomOverscrolled)

        rubberLens.drag(to: CGPoint(x: 500, y: 400))
        XCTAssertFalse(rubberLens.isPinching)
        XCTAssertEqual(rubberLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rubberLens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.zoomBadgePercent, expectedMaxPercent)

        let atAfterRubberDragPress = rubberLens.at
        for _ in 0..<240 { _ = rubberLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(rubberLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)
        XCTAssertEqual(rubberLens.at.x, atAfterRubberDragPress.x, accuracy: 0.001)
        XCTAssertEqual(rubberLens.at.y, atAfterRubberDragPress.y, accuracy: 0.001)
        XCTAssertFalse(rubberLens.isZoomOverscrolled)
        _ = rubberLens.endDrag()
        XCTAssertFalse(rubberLens.isMoving)
        rubberLens.stop()

        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: ids, metrics: m)

        rmLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rmLens.isPinching)
        XCTAssertTrue(rmLens.isZoomOverscrolled)

        rmLens.drag(to: CGPoint(x: 500, y: 400))
        XCTAssertFalse(rmLens.isPinching)
        XCTAssertEqual(rmLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rmLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rmLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertNil(rmLens.zoomTarget)
        XCTAssertFalse(rmLens.isZoomOverscrolled)
        XCTAssertEqual(rmLens.zoomBadgePercent, expectedMaxPercent)
        _ = rmLens.endDrag()
        XCTAssertFalse(rmLens.isMoving)
        rmLens.stop()
    }

    func testScrollClearsStaleZoomAnchorOffsetAndSettlesStickyPinchWhileMayBeginZeroDeltaIsNoOp() async throws {
        let ids = (0..<37).map { "app.\($0)" }
        let anchor = CGSize(width: 240, height: -120)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())

        // 1. `.mayBegin` and pre-scroll `.cancelled` with zero delta must NOT spuriously
        //    clear zoomAnchorOffset or clobber an active pinch started after `.mayBegin`.
        let guardState = GridState()
        let guardLens = guardState.lens
        guardLens.reduceMotionOverride = false
        guardLens.sync(ids: ids, metrics: m)

        guardLens.zoomBy(factor: 1.4, anchorOffset: anchor)
        guardLens.scroll(by: .zero, phase: .mayBegin)
        XCTAssertEqual(guardLens.zoomAnchorOffset, anchor)
        XCTAssertEqual(guardLens.zoomTarget ?? 0, 1.4, accuracy: 0.0001)
        guardLens.scroll(by: .zero, phase: .cancelled)
        XCTAssertEqual(guardLens.zoomAnchorOffset, anchor)
        XCTAssertEqual(guardLens.zoomTarget ?? 0, 1.4, accuracy: 0.0001)
        XCTAssertFalse(guardLens.isScrollingActive)

        // AppKit sequence: resting two fingers (`.mayBegin`), transitioning into a pinch
        // (`magnify(.began)`), then receiving scroll `.cancelled` with zero delta.
        guardLens.scroll(by: .zero, phase: .mayBegin)
        guardLens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(guardLens.isPinching)
        XCTAssertEqual(guardLens.zoomAnchorOffset, anchor)
        guardLens.scroll(by: .zero, phase: .cancelled)
        XCTAssertTrue(guardLens.isPinching, "zero-delta scroll .cancelled after .mayBegin must not clobber active pinch")
        XCTAssertEqual(guardLens.zoomAnchorOffset, anchor, "zero-delta scroll .cancelled must preserve zoomAnchorOffset")
        XCTAssertFalse(guardLens.isScrollingActive)
        XCTAssertTrue(guardLens.isMoving)
        guardLens.stop()

        // 2. Real scroll clears stale zoomAnchorOffset while keeping zoomTarget smoothly zooming around .zero.
        let zoomState = GridState()
        let zoomLens = zoomState.lens
        zoomLens.reduceMotionOverride = false
        zoomLens.sync(ids: ids, metrics: m)

        zoomLens.zoomBy(factor: 1.4, anchorOffset: anchor)
        XCTAssertEqual(zoomLens.zoomAnchorOffset, anchor)

        zoomLens.scroll(by: CGSize(width: -40, height: -20), phase: .changed)
        XCTAssertEqual(zoomLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(zoomLens.zoomTarget ?? 0, 1.4, accuracy: 0.0001)
        zoomLens.scroll(by: .zero, momentumPhase: .ended)
        let atAfterScroll = zoomLens.at

        for _ in 0..<240 { _ = zoomLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(zoomLens.zoom, 1.4, accuracy: 0.005)
        XCTAssertEqual(zoomLens.at.x, atAfterScroll.x, accuracy: 0.001, "zoom spring must not drift scroll pan")
        XCTAssertEqual(zoomLens.at.y, atAfterScroll.y, accuracy: 0.001)
        XCTAssertFalse(zoomLens.isMoving)
        zoomLens.stop()

        // 3. Sticky rubber-banded pinch settled by scroll (animated mode).
        let rubberState = GridState()
        let rubberLens = rubberState.lens
        rubberLens.reduceMotionOverride = false
        rubberLens.sync(ids: ids, metrics: m)

        rubberLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rubberLens.isPinching)
        XCTAssertTrue(rubberLens.isZoomOverscrolled)

        rubberLens.scroll(by: CGSize(width: -30, height: -15), phase: .changed)
        XCTAssertFalse(rubberLens.isPinching)
        XCTAssertEqual(rubberLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rubberLens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rubberLens.zoomBadgePercent, expectedMaxPercent)

        rubberLens.scroll(by: .zero, momentumPhase: .ended)
        let atAfterRubberScroll = rubberLens.at
        for _ in 0..<240 { _ = rubberLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(rubberLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)
        XCTAssertEqual(rubberLens.at.x, atAfterRubberScroll.x, accuracy: 0.001)
        XCTAssertEqual(rubberLens.at.y, atAfterRubberScroll.y, accuracy: 0.001)
        XCTAssertFalse(rubberLens.isZoomOverscrolled)
        XCTAssertFalse(rubberLens.isMoving)

        let rubberBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { rubberLens.zoomBadgePercent == nil }
        XCTAssertTrue(rubberBadgeHid, "zoom badge must auto-hide after scroll settles sticky pinch")
        rubberLens.stop()

        // 4. Sticky rubber-banded pinch settled by scroll under Reduce Motion snaps synchronously.
        let rmState = GridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        rmLens.sync(ids: ids, metrics: m)

        rmLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(rmLens.isPinching)
        XCTAssertTrue(rmLens.isZoomOverscrolled)

        rmLens.scroll(by: CGSize(width: -30, height: -15), phase: .changed)
        XCTAssertFalse(rmLens.isPinching)
        XCTAssertEqual(rmLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(rmLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(rmLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertNil(rmLens.zoomTarget)
        XCTAssertFalse(rmLens.isZoomOverscrolled)
        XCTAssertEqual(rmLens.zoomBadgePercent, expectedMaxPercent)

        rmLens.scroll(by: .zero, momentumPhase: .ended)
        XCTAssertFalse(rmLens.isMoving)
        XCTAssertFalse(rmLens.hasActiveAnimation)
        XCTAssertFalse(rmLens.needsDisplayTick)
        rmLens.stop()
    }

    func testConvergingZoomTargetDoesNotArmPanSnapBackWhileScrollIsActive() {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // Start a zoom spring, then enter an active overscrolling trackpad scroll.
        lens.zoomBy(factor: 1.35, anchorOffset: CGSize(width: 120, height: -60))
        lens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        XCTAssertTrue(lens.isScrollingActive)
        XCTAssertGreaterThan(lens.at.x, bounds.maxX)
        XCTAssertNotNil(lens.zoomTarget)
        XCTAssertNil(lens.panTarget)

        let overscrolledAt = lens.at

        // Advance until zoomTarget converges while scrolling is still active.
        for _ in 0..<240 {
            _ = lens.advance(dt: 1.0 / 60.0)
            if lens.zoomTarget == nil { break }
        }
        XCTAssertNil(lens.zoomTarget)
        XCTAssertEqual(lens.zoom, 1.35, accuracy: 0.005)
        XCTAssertTrue(lens.isScrollingActive)
        XCTAssertNil(lens.panTarget, "zoomTarget completion must not arm panTarget while scroll is active")
        XCTAssertEqual(lens.at.x, overscrolledAt.x, accuracy: 0.001, "zoomTarget completion must not prematurely pull overscrolled pan back")
        XCTAssertEqual(lens.at.y, overscrolledAt.y, accuracy: 0.001)
        XCTAssertTrue(lens.isPanOverscrolled)

        // Ending scroll momentum now snaps `at` cleanly back inside bounds.
        lens.scroll(by: .zero, momentumPhase: .ended)
        XCTAssertFalse(lens.isScrollingActive)
        XCTAssertNotNil(lens.panTarget)
        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, bounds.maxX, accuracy: 0.5)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.isMoving)
        lens.stop()
    }

    // MARK: - Batch 347 / Wave-159: resetZoom rawPinchZoom sync, recenterCamera & empty-to-nonempty animation

    func test_resetZoom_immediateSnapBranches_resetsRawPinchZoomToOne() {
        let ids = (0..<19).map { "app.\($0)" }

        // 1. Reduce Motion ON (recenterCamera: true and recenterCamera: false) after overscrolled pinch.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = true
            lens.sync(ids: ids, metrics: m)

            lens.centre(on: ids[10])
            let cell10 = lens.cells[10]
            XCTAssertEqual(lens.at, cell10)

            // Active overscrolled pinch leaves rawPinchZoom well above maxZoom.
            lens.magnify(by: 1.2, phase: .began)
            XCTAssertTrue(lens.isPinching)
            XCTAssertTrue(lens.isZoomOverscrolled)
            XCTAssertGreaterThan(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom)

            // Default resetZoom(recenterCamera: true): snaps zoom, rawPinchZoom, and camera to cells[0].
            lens.resetZoom()
            XCTAssertFalse(lens.isPinching)
            XCTAssertFalse(lens.isZoomOverscrolled)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertNil(lens.panTarget)
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.at, lens.cells[0])
            XCTAssertFalse(lens.needsDisplayTick)

            // Pinch again while centered on cell10, then resetZoom(recenterCamera: false):
            // resets zoom & rawPinchZoom to 1.0 without jumping camera away from cell10.
            lens.centre(on: ids[10])
            lens.magnify(by: 0.5, phase: .began)
            lens.magnify(by: 0, phase: .ended)
            XCTAssertGreaterThan(lens.zoom, 1.2)
            XCTAssertGreaterThan(lens.rawPinchZoom, 1.2)

            lens.resetZoom(centeringOn: ids[0], recenterCamera: false)
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertNil(lens.panTarget)
            XCTAssertEqual(lens.at, cell10, "recenterCamera: false must preserve camera position")
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }

        // 2. Empty cells with Reduce Motion OFF and allowAnimationWhenCurrentlyEmpty: false (default):
        //    snaps immediately and resets rawPinchZoom to 1.0.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)

            lens.magnify(by: 0.5, phase: .began)
            lens.magnify(by: 0, phase: .ended)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.5, accuracy: 0.005)
            XCTAssertEqual(lens.rawPinchZoom, 1.5, accuracy: 0.005)

            lens.sync(ids: [], metrics: m, animated: true)
            XCTAssertTrue(lens.cells.isEmpty)
            XCTAssertEqual(lens.zoom, 1.5, accuracy: 0.005)
            XCTAssertEqual(lens.rawPinchZoom, 1.5, accuracy: 0.005)

            lens.resetZoom()
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertEqual(lens.at, .zero)
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }

        // 3. Empty cells with Reduce Motion OFF and allowAnimationWhenCurrentlyEmpty: true:
        //    queues spring zoomTarget == 1.0 and keeps needsDisplayTick alive across subsequent sync.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)

            lens.zoomBy(factor: 1.45)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            lens.sync(ids: [], metrics: m, animated: true)
            XCTAssertTrue(lens.cells.isEmpty)
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)

            lens.resetZoom(
                centeringOn: ids[0],
                recenterCamera: false,
                allowAnimationWhenCurrentlyEmpty: true
            )
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.panTarget)
            XCTAssertTrue(lens.hasActiveAnimation)
            XCTAssertTrue(lens.needsDisplayTick)

            lens.sync(ids: ids, metrics: m, animated: true)
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
            XCTAssertTrue(lens.hasActiveAnimation)
            XCTAssertTrue(lens.needsDisplayTick)

            for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.hasActiveAnimation)
            lens.stop()
        }
    }

    // MARK: - Batch 358 / Wave-164: Reduce Motion resetZoom(recenterCamera: false) clamps overscroll

    func test_resetZoom_reduceMotionWithoutRecenter_clampsOverscrolledCameraToBounds() {
        let ids = (0..<19).map { "app.\($0)" }
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = true
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // 1. Zoom in and scroll past positive bounds, then resetZoom(recenterCamera: false):
        //    camera clamps onto bounds, overscroll latch clears, and display stays idle.
        lens.magnify(by: 0.4, phase: .began)
        lens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(lens.zoom, 1.4, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.4, accuracy: 0.0001)

        lens.scroll(by: CGSize(width: -3000, height: -2000), phase: .changed)
        XCTAssertTrue(lens.isPanOverscrolled)
        let overscrolledAt = lens.at
        XCTAssertGreaterThan(overscrolledAt.x, bounds.maxX)
        XCTAssertGreaterThan(overscrolledAt.y, bounds.maxY)

        lens.resetZoom(centeringOn: ids[0], recenterCamera: false)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(overscrolledAt, to: bounds))
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.isScrollingActive)
        XCTAssertFalse(lens.needsDisplayTick)

        // 2. Also verify overscroll from an active drag past negative bounds clamps cleanly.
        lens.magnify(by: 0.35, phase: .began)
        lens.magnify(by: 0, phase: .ended)
        lens.drag(to: CGPoint(x: 0, y: 0))
        lens.drag(to: CGPoint(x: 4000, y: 3000))
        XCTAssertTrue(lens.isDragging)
        XCTAssertTrue(lens.isPanOverscrolled)
        let dragOverscrolledAt = lens.at
        XCTAssertLessThan(dragOverscrolledAt.x, bounds.minX)
        XCTAssertLessThan(dragOverscrolledAt.y, bounds.minY)

        lens.resetZoom(centeringOn: ids[0], recenterCamera: false)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(dragOverscrolledAt, to: bounds))
        XCTAssertFalse(lens.isDragging)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.needsDisplayTick)

        // 3. When `at` is already strictly inside bounds, resetZoom(recenterCamera: false)
        //    preserves `at` unchanged.
        lens.centre(on: ids[10])
        let inBoundsAt = lens.at
        XCTAssertNotEqual(inBoundsAt, lens.cells[0])
        XCTAssertEqual(inBoundsAt, HoneycombLensGeometry.clamp(inBoundsAt, to: bounds))
        XCTAssertFalse(lens.isPanOverscrolled)

        lens.magnify(by: 0.35, phase: .began)
        lens.magnify(by: 0, phase: .ended)
        XCTAssertEqual(lens.zoom, 1.35, accuracy: 0.0001)

        lens.resetZoom(centeringOn: ids[0], recenterCamera: false)
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.at, inBoundsAt)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.needsDisplayTick)
        lens.stop()
    }

    // MARK: - Batch 396 / Wave-183: Mid-flight Reduce Motion settlement in advance(dt:)

    func testReduceMotionToggledMidFlightSettlesOverscrolledPinchAndSyncsZoomState() {
        let ids = (0..<19).map { "app.\($0)" }

        // 1. Overscrolled (> maxZoom) pinch + active entry bloom, then Reduce Motion enabled mid-flight.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)
            let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

            lens.magnify(by: 1.5, phase: .began, anchorOffset: CGSize(width: 180, height: -90))
            lens.startEntryBloom(reduceMotion: false)
            XCTAssertTrue(lens.isPinching)
            XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
            XCTAssertGreaterThan(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom)
            XCTAssertTrue(lens.isZoomOverscrolled)
            XCTAssertTrue(lens.hasActiveAnimation)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }
            defer { cancellable.cancel() }

            lens.reduceMotionOverride = true
            let stillActive = lens.advance(dt: 1.0 / 60.0)
            XCTAssertFalse(stillActive)
            XCTAssertEqual(publishedWrites, 0, "settleActiveMotionForReduceMotion must perform zero @Published writes")
            XCTAssertFalse(lens.isPinching)
            XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertEqual(lens.zoomAnchorOffset, .zero)
            XCTAssertFalse(lens.isZoomOverscrolled)
            XCTAssertFalse(lens.isPanOverscrolled)
            XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(lens.at, to: bounds))
            XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            // Subsequent pinch must start cleanly from settled maxZoom with zero jump.
            lens.magnify(by: -0.1, phase: .began)
            let expectedNext = HoneycombLensGeometry.maxZoom * 0.9
            XCTAssertEqual(lens.zoom, expectedNext, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, expectedNext, accuracy: 0.0001)
            XCTAssertFalse(lens.isZoomOverscrolled)
            lens.magnify(by: 0, phase: .ended)
            lens.stop()
        }

        // 2. Underscrolled (< minZoom) pinch + active entry bloom, then Reduce Motion enabled mid-flight.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)
            let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

            lens.magnify(by: -0.9, phase: .began, anchorOffset: CGSize(width: -180, height: 90))
            lens.startEntryBloom(reduceMotion: false)
            XCTAssertTrue(lens.isPinching)
            XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.minZoom)
            XCTAssertLessThan(lens.rawPinchZoom, HoneycombLensGeometry.minZoom)
            XCTAssertTrue(lens.isZoomOverscrolled)
            XCTAssertTrue(lens.hasActiveAnimation)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }
            defer { cancellable.cancel() }

            lens.reduceMotionOverride = true
            let stillActive = lens.advance(dt: 1.0 / 60.0)
            XCTAssertFalse(stillActive)
            XCTAssertEqual(publishedWrites, 0, "settleActiveMotionForReduceMotion must perform zero @Published writes")
            XCTAssertFalse(lens.isPinching)
            XCTAssertEqual(lens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertEqual(lens.zoomAnchorOffset, .zero)
            XCTAssertFalse(lens.isZoomOverscrolled)
            XCTAssertFalse(lens.isPanOverscrolled)
            XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(lens.at, to: bounds))
            XCTAssertEqual(lens.entryProgress, 1, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            // Subsequent pinch starts cleanly from settled minZoom without jumping.
            lens.magnify(by: 0.2, phase: .began)
            let expectedNext = HoneycombLensGeometry.minZoom * 1.2
            XCTAssertEqual(lens.zoom, expectedNext, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, expectedNext, accuracy: 0.0001)
            XCTAssertFalse(lens.isZoomOverscrolled)
            lens.magnify(by: 0, phase: .ended)
            lens.stop()
        }
    }

    func testReduceMotionToggledMidFlightClampsOutOfRangeAndNonFiniteZoomTargets() {
        let ids = (0..<19).map { "app.\($0)" }
        let anchor = CGSize(width: 220, height: -140)

        // 1. Finite out-of-range zoom targets clamp to [minZoom, maxZoom].
        let outOfRangeCases: [(injected: CGFloat, expected: CGFloat)] = [
            (5.0, HoneycombLensGeometry.maxZoom),
            (0.1, HoneycombLensGeometry.minZoom),
        ]
        for c in outOfRangeCases {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)
            let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

            lens.zoomBy(factor: 1.2, anchorOffset: anchor)
            XCTAssertEqual(lens.zoomAnchorOffset, anchor)
            lens._setZoomTargetForTests(c.injected)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }

            lens.reduceMotionOverride = true
            let stillActive = lens.advance(dt: 1.0 / 60.0)
            cancellable.cancel()

            XCTAssertFalse(stillActive)
            XCTAssertEqual(publishedWrites, 0)
            XCTAssertTrue(lens.zoom.isFinite)
            XCTAssertTrue(lens.rawPinchZoom.isFinite)
            XCTAssertEqual(lens.zoom, c.expected, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, c.expected, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertEqual(lens.zoomAnchorOffset, .zero)
            XCTAssertFalse(lens.isZoomOverscrolled)
            XCTAssertFalse(lens.isPanOverscrolled)
            XCTAssertTrue(lens.at.x.isFinite && lens.at.y.isFinite)
            XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(lens.at, to: bounds))
            lens.stop()
        }

        // 2. Non-finite zoom targets (.nan, +.infinity, -.infinity) fall back safely
        //    to finite clamped zoom while clearing zoomTarget and zoomAnchorOffset.
        for badTarget: CGFloat in [.nan, .infinity, -.infinity] {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)
            let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

            // Reach a finite in-bounds zoom (1.25), then arm a non-zero zoomAnchorOffset
            // and inject the non-finite zoomTarget.
            lens.zoomBy(factor: 1.25)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            let settledBefore = lens.zoom
            XCTAssertEqual(settledBefore, 1.25, accuracy: 0.005)

            lens.zoomBy(factor: 1.1, anchorOffset: anchor)
            XCTAssertEqual(lens.zoomAnchorOffset, anchor)
            lens._setZoomTargetForTests(badTarget)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }

            lens.reduceMotionOverride = true
            let stillActive = lens.advance(dt: 1.0 / 60.0)
            cancellable.cancel()

            XCTAssertFalse(stillActive)
            XCTAssertEqual(publishedWrites, 0)
            XCTAssertTrue(lens.zoom.isFinite)
            XCTAssertTrue(lens.rawPinchZoom.isFinite)
            XCTAssertEqual(lens.zoom, settledBefore, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, settledBefore, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertEqual(lens.zoomAnchorOffset, .zero)
            XCTAssertFalse(lens.isZoomOverscrolled)
            XCTAssertFalse(lens.isPanOverscrolled)
            XCTAssertTrue(lens.at.x.isFinite && lens.at.y.isFinite)
            XCTAssertEqual(lens.at, HoneycombLensGeometry.clamp(lens.at, to: bounds))
            lens.stop()
        }
    }

    // MARK: - Batch 398 / Wave-184: Deterministic clamped-dt timers for entry bloom & commit scatter

    func testEntryAndCommitAnimationsAdvanceDeterministicallyWithClampedDt() {
        let ids = (0..<12).map { "app.\($0)" }
        let maxStepDt: CGFloat = 1.0 / 24.0

        // 1. Entry bloom: exact progression without sleeping, hitch clamping, settlement, and zero @Published writes.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)

            lens.startEntryBloom(reduceMotion: false)
            XCTAssertEqual(lens.entryProgress, 0, accuracy: 0.0001)
            XCTAssertTrue(lens.hasActiveAnimation)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }

            // 2 × 0.017s = 0.034s -> exact 0.1 of 0.34s entryDuration.
            XCTAssertTrue(lens.advance(dt: 0.017))
            XCTAssertEqual(lens.entryProgress, 0.05, accuracy: 0.0001)
            XCTAssertTrue(lens.advance(dt: 0.017))
            XCTAssertEqual(lens.entryProgress, 0.10, accuracy: 0.0001)

            // Huge 1.0s hitch must clamp to maxStepDt (1/24 s) instead of jumping to 1.0.
            XCTAssertTrue(lens.advance(dt: 1.0))
            let expectedAfterHitch = (0.034 + Double(maxStepDt)) / HoneycombLensModel.entryDuration
            XCTAssertLessThan(lens.entryProgress, 1.0)
            XCTAssertEqual(Double(lens.entryProgress), expectedAfterHitch, accuracy: 0.0001)

            // Subsequent clamped steps settle cleanly to 1.0 with hasActiveAnimation == false.
            var steps = 0
            while lens.hasActiveAnimation && steps < 20 {
                _ = lens.advance(dt: maxStepDt)
                steps += 1
            }
            XCTAssertEqual(lens.entryProgress, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)
            XCTAssertEqual(publishedWrites, 0, "advance(dt:) must perform zero @Published writes during entry bloom")
            cancellable.cancel()

            // Verify stop() and reset() clear virtual entry timer cleanly so a restarted bloom starts at 0.
            lens.startEntryBloom(reduceMotion: false)
            _ = lens.advance(dt: maxStepDt)
            XCTAssertGreaterThan(lens.entryProgress, 0)
            lens.stop()
            XCTAssertEqual(lens.entryProgress, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            lens.startEntryBloom(reduceMotion: false)
            XCTAssertTrue(lens.advance(dt: 0.017))
            XCTAssertEqual(lens.entryProgress, 0.05, accuracy: 0.0001)
            lens.reset()
            XCTAssertEqual(lens.entryProgress, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            lens.sync(ids: ids, metrics: m)
            lens.startEntryBloom(reduceMotion: false)
            XCTAssertTrue(lens.advance(dt: 0.017))
            XCTAssertEqual(lens.entryProgress, 0.05, accuracy: 0.0001)
            lens.stop()
        }

        // 2. Commit scatter: deterministic 0.22s progression, 1.0s hitch clamping, completion, stop/reset, and zero @Published writes.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            lens.sync(ids: ids, metrics: m)

            lens.startCommitAnimation(reduceMotion: false)
            XCTAssertEqual(lens.commitProgress, 0, accuracy: 0.0001)
            XCTAssertTrue(lens.hasActiveAnimation)

            var publishedWrites = 0
            let cancellable = lens.objectWillChange.sink { _ in
                publishedWrites += 1
            }

            // Single-frame 1.0s hitch must clamp to maxStepDt (1/24 s), staying < 1.0.
            XCTAssertTrue(lens.advance(dt: 1.0))
            let expectedFirst = Double(maxStepDt) / HoneycombLensModel.commitDuration
            XCTAssertLessThan(lens.commitProgress, 1.0)
            XCTAssertEqual(Double(lens.commitProgress), expectedFirst, accuracy: 0.0001)

            // Exact deterministic delta accumulation on subsequent steps.
            XCTAssertTrue(lens.advance(dt: 0.022))
            let expectedSecond = (Double(maxStepDt) + 0.022) / HoneycombLensModel.commitDuration
            XCTAssertEqual(Double(lens.commitProgress), expectedSecond, accuracy: 0.0001)

            // Non-positive and non-finite dt must not mutate commitProgress.
            let beforeBadDt = lens.commitProgress
            XCTAssertTrue(lens.advance(dt: 0))
            XCTAssertTrue(lens.advance(dt: -0.1))
            XCTAssertTrue(lens.advance(dt: .nan))
            XCTAssertTrue(lens.advance(dt: .infinity))
            XCTAssertEqual(lens.commitProgress, beforeBadDt, accuracy: 0.0001)

            // Step to completion at 1.0.
            var steps = 0
            while lens.hasActiveAnimation && steps < 20 {
                _ = lens.advance(dt: maxStepDt)
                steps += 1
            }
            XCTAssertEqual(lens.commitProgress, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)
            XCTAssertEqual(publishedWrites, 0, "advance(dt:) must perform zero @Published writes during commit scatter")
            cancellable.cancel()

            // stop() mid-commit resets progress and elapsed timer cleanly.
            lens.startCommitAnimation(reduceMotion: false)
            _ = lens.advance(dt: maxStepDt)
            XCTAssertGreaterThan(lens.commitProgress, 0)
            lens.stop()
            XCTAssertEqual(lens.commitProgress, 0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            lens.startCommitAnimation(reduceMotion: false)
            XCTAssertTrue(lens.advance(dt: 0.022))
            XCTAssertEqual(lens.commitProgress, 0.10, accuracy: 0.0001)

            // reset() mid-commit also clears progress and elapsed timer cleanly.
            lens.reset()
            XCTAssertEqual(lens.commitProgress, 0, accuracy: 0.0001)
            XCTAssertFalse(lens.hasActiveAnimation)

            lens.sync(ids: ids, metrics: m)
            lens.startCommitAnimation(reduceMotion: false)
            XCTAssertTrue(lens.advance(dt: 0.022))
            XCTAssertEqual(lens.commitProgress, 0.10, accuracy: 0.0001)
            lens.stop()
        }
    }
}
