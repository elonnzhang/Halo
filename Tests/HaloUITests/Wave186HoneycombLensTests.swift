import Combine
import XCTest
@testable import HaloUI

@MainActor
final class Wave186HoneycombLensTests: XCTestCase {
    private let view = CGSize(width: 1440, height: 900)
    private var m: HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
    }

    // MARK: - Task 1: HoneycombLensModel.applyZoom isPanOverscrolled sync

    func testLiveMagnifyPushingAtOutsideBoundsSetsPanOverscrolledImmediately() {
        let ids = (0..<19).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain

        // 1. Zoom-in with positive X anchor pushes `at.x` past `bounds.maxX`.
        let stateX = GridState()
        let lensX = stateX.lens
        lensX.reduceMotionOverride = false
        lensX.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lensX.cells)

        // Position `at.x` near `bounds.maxX` but strictly inside bounds.
        lensX.scroll(by: CGSize(width: -(bounds.maxX - 5) / gain, height: 0), phase: .changed)
        XCTAssertLessThan(lensX.at.x, bounds.maxX)
        XCTAssertFalse(lensX.isPanOverscrolled)

        // Live pinch zoom-in with positive anchor shifts `at.x` outward past `bounds.maxX`.
        lensX.magnify(by: 0.4, phase: .began, anchorOffset: CGSize(width: 240, height: 0))
        XCTAssertGreaterThan(lensX.at.x, bounds.maxX)
        XCTAssertTrue(lensX.isPanOverscrolled)
        lensX.stop()

        // 2. Zoom-out with positive X anchor pushes `at.x` past `bounds.minX`.
        let stateNeg = GridState()
        let lensNeg = stateNeg.lens
        lensNeg.reduceMotionOverride = false
        lensNeg.sync(ids: ids, metrics: m)

        lensNeg.scroll(by: CGSize(width: -(bounds.minX + 5) / gain, height: 0), phase: .changed)
        XCTAssertGreaterThan(lensNeg.at.x, bounds.minX)
        XCTAssertFalse(lensNeg.isPanOverscrolled)

        lensNeg.magnify(by: -0.35, phase: .began, anchorOffset: CGSize(width: 240, height: 0))
        XCTAssertLessThan(lensNeg.at.x, bounds.minX)
        XCTAssertTrue(lensNeg.isPanOverscrolled)
        lensNeg.stop()
    }

    func testLiveMagnifyPullingOverscrolledPanBackInsideBoundsClearsPanOverscrolledImmediately() {
        let ids = (0..<19).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let rubber = HoneycombLensGeometry.rubber

        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)

        // Overscroll `at.x` to `bounds.maxX + 40`.
        lens.scroll(by: CGSize(width: -(bounds.maxX + 40 / rubber) / gain, height: 0), phase: .changed)
        XCTAssertEqual(lens.at.x, bounds.maxX + 40, accuracy: 0.01)
        XCTAssertTrue(lens.isPanOverscrolled)

        // Live pinch zoom-out with positive X anchor shifts `at.x` negatively back inside bounds.
        lens.magnify(by: -0.35, phase: .began, anchorOffset: CGSize(width: 240, height: 0))
        XCTAssertGreaterThanOrEqual(lens.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lens.at.x, bounds.maxX)
        XCTAssertFalse(lens.isPanOverscrolled)
        lens.stop()
    }

    func testAnimatedZoomBySyncsPanOverscrolledAcrossBoundaryWithZeroPublishedWritesInAdvance() {
        let ids = (0..<19).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let rubber = HoneycombLensGeometry.rubber

        // Part A: Crossing OUT of bounds during animated zoomBy flips `isPanOverscrolled` true,
        // then boundary snap-back clears it back to false, with 0 `@Published` writes inside `advance(dt:)`.
        let stateOut = GridState()
        let lensOut = stateOut.lens
        lensOut.reduceMotionOverride = false
        lensOut.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lensOut.cells)

        lensOut.scroll(by: CGSize(width: -(bounds.maxX - 10) / gain, height: 0), phase: .changed)
        XCTAssertFalse(lensOut.isPanOverscrolled)

        lensOut.zoomBy(factor: 1.5, anchorOffset: CGSize(width: 360, height: 0))
        XCTAssertNotNil(lensOut.zoomTarget)

        var publishedChangesOut = 0
        let cancellableOut = lensOut.objectWillChange.sink { _ in publishedChangesOut += 1 }
        let revBeforeOut = lensOut.inputRevision
        let tickBeforeOut = lensOut.needsDisplayTick
        let badgeBeforeOut = lensOut.zoomBadgePercent

        var sawOverscrollDuringZoomSpring = false
        for _ in 0..<360 {
            let stillActive = lensOut.advance(dt: 1.0 / 60.0)
            if lensOut.zoomTarget != nil && lensOut.at.x > bounds.maxX {
                XCTAssertTrue(lensOut.isPanOverscrolled)
                sawOverscrollDuringZoomSpring = true
            }
            if !stillActive { break }
        }
        cancellableOut.cancel()

        XCTAssertTrue(sawOverscrollDuringZoomSpring)
        XCTAssertGreaterThanOrEqual(lensOut.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lensOut.at.x, bounds.maxX)
        XCTAssertFalse(lensOut.isPanOverscrolled)
        XCTAssertEqual(publishedChangesOut, 0)
        XCTAssertEqual(lensOut.inputRevision, revBeforeOut)
        XCTAssertEqual(lensOut.needsDisplayTick, tickBeforeOut)
        XCTAssertEqual(lensOut.zoomBadgePercent, badgeBeforeOut)
        lensOut.stop()

        // Part B: Pulling BACK INSIDE bounds during animated zoomBy clears `isPanOverscrolled` immediately,
        // with 0 `@Published` writes inside `advance(dt:)`.
        let stateIn = GridState()
        let lensIn = stateIn.lens
        lensIn.reduceMotionOverride = false
        lensIn.sync(ids: ids, metrics: m)

        lensIn.scroll(by: CGSize(width: -(bounds.maxX + 45 / rubber) / gain, height: 0), phase: .changed)
        XCTAssertEqual(lensIn.at.x, bounds.maxX + 45, accuracy: 0.01)
        XCTAssertTrue(lensIn.isPanOverscrolled)

        lensIn.zoomBy(factor: 0.6, anchorOffset: CGSize(width: 240, height: 0))
        XCTAssertNotNil(lensIn.zoomTarget)

        var publishedChangesIn = 0
        let cancellableIn = lensIn.objectWillChange.sink { _ in publishedChangesIn += 1 }

        var sawClearedDuringZoomSpring = false
        for _ in 0..<360 {
            let stillActive = lensIn.advance(dt: 1.0 / 60.0)
            if lensIn.zoomTarget != nil && lensIn.at.x <= bounds.maxX && lensIn.at.x >= bounds.minX {
                XCTAssertFalse(lensIn.isPanOverscrolled)
                sawClearedDuringZoomSpring = true
            }
            if !stillActive { break }
        }
        cancellableIn.cancel()

        XCTAssertTrue(sawClearedDuringZoomSpring)
        XCTAssertGreaterThanOrEqual(lensIn.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lensIn.at.x, bounds.maxX)
        XCTAssertFalse(lensIn.isPanOverscrolled)
        XCTAssertEqual(publishedChangesIn, 0)
        lensIn.stop()
    }

    func testReduceMotionZoomByMagnifyEndAndSettleActiveMotionClampAndClearPanOverscroll() {
        let ids = (0..<19).map { "app.\($0)" }
        let gain = HoneycombLensModel.trackpadPanGain
        let rubber = HoneycombLensGeometry.rubber

        // 1. Reduce Motion `zoomBy` pushing past bounds clamps immediately with `isPanOverscrolled == false`.
        let stateZoomBy = GridState()
        let lensZoomBy = stateZoomBy.lens
        lensZoomBy.reduceMotionOverride = true
        lensZoomBy.sync(ids: ids, metrics: m)
        let bounds = HoneycombLensGeometry.bounds(of: lensZoomBy.cells)

        lensZoomBy.scroll(by: CGSize(width: -(bounds.maxX - 5) / gain, height: 0), phase: .changed)
        lensZoomBy.zoomBy(factor: 1.5, anchorOffset: CGSize(width: 400, height: 0))
        XCTAssertEqual(lensZoomBy.at.x, bounds.maxX, accuracy: 0.001)
        XCTAssertFalse(lensZoomBy.isPanOverscrolled)
        XCTAssertFalse(lensZoomBy.hasActiveAnimation)
        lensZoomBy.stop()

        // 2a. Reduce Motion `magnify` end (`abs(clamped - zoom) > 0.002`) where zoom clamp pulls overscrolled `at` back inside.
        let stateMagPull = GridState()
        let lensMagPull = stateMagPull.lens
        lensMagPull.reduceMotionOverride = true
        lensMagPull.sync(ids: ids, metrics: m)

        lensMagPull.scroll(by: CGSize(width: -(bounds.maxX + 12 / rubber) / gain, height: 0), phase: .changed)
        XCTAssertTrue(lensMagPull.isPanOverscrolled)
        lensMagPull.magnify(by: 1.5, phase: .began, anchorOffset: .zero)
        XCTAssertGreaterThan(lensMagPull.zoom, HoneycombLensGeometry.maxZoom + 0.002)
        // Release with positive X anchor: clamping zoom DOWN to maxZoom pulls `at.x` inside bounds (`clamped == at`).
        lensMagPull.magnify(by: 0, phase: .ended, anchorOffset: CGSize(width: 400, height: 0))
        XCTAssertEqual(lensMagPull.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(lensMagPull.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lensMagPull.at.x, bounds.maxX)
        XCTAssertFalse(lensMagPull.isPanOverscrolled)
        XCTAssertFalse(lensMagPull.hasActiveAnimation)
        lensMagPull.stop()

        // 2b. Reduce Motion `magnify` end (`abs(clamped - zoom) > 0.002`) where zoom clamp pushes `at` further outside.
        let stateMagPush = GridState()
        let lensMagPush = stateMagPush.lens
        lensMagPush.reduceMotionOverride = true
        lensMagPush.sync(ids: ids, metrics: m)

        lensMagPush.scroll(by: CGSize(width: -(bounds.maxX - 5) / gain, height: 0), phase: .changed)
        lensMagPush.magnify(by: 1.5, phase: .began, anchorOffset: .zero)
        XCTAssertGreaterThan(lensMagPush.zoom, HoneycombLensGeometry.maxZoom + 0.002)
        // Release with negative X anchor: clamping zoom DOWN pushes `at.x` past `bounds.maxX`, then RM clamps back.
        lensMagPush.magnify(by: 0, phase: .ended, anchorOffset: CGSize(width: -400, height: 0))
        XCTAssertEqual(lensMagPush.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lensMagPush.at.x, bounds.maxX, accuracy: 0.001)
        XCTAssertFalse(lensMagPush.isPanOverscrolled)
        XCTAssertFalse(lensMagPush.hasActiveAnimation)
        lensMagPush.stop()

        // 2c. Reduce Motion `magnify` end near-boundary clamp (`0.00001 < abs(clamped - zoom) <= 0.002`).
        let stateMagNear = GridState()
        let lensMagNear = stateMagNear.lens
        lensMagNear.reduceMotionOverride = true
        lensMagNear.sync(ids: ids, metrics: m)

        lensMagNear.scroll(by: CGSize(width: -(bounds.maxX - 1) / gain, height: 0), phase: .changed)
        let rawNearAboveMax = HoneycombLensGeometry.maxZoom + 0.001 / rubber
        lensMagNear.magnify(by: rawNearAboveMax - 1.0, phase: .began, anchorOffset: .zero)
        XCTAssertGreaterThan(lensMagNear.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertLessThan(lensMagNear.zoom - HoneycombLensGeometry.maxZoom, 0.002)
        lensMagNear.magnify(by: 0, phase: .ended, anchorOffset: CGSize(width: -1000, height: 0))
        XCTAssertEqual(lensMagNear.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.00001)
        XCTAssertGreaterThanOrEqual(lensMagNear.at.x, bounds.minX)
        XCTAssertLessThanOrEqual(lensMagNear.at.x, bounds.maxX)
        XCTAssertFalse(lensMagNear.isPanOverscrolled)
        XCTAssertFalse(lensMagNear.hasActiveAnimation)
        lensMagNear.stop()

        // 3. `settleActiveMotionForReduceMotion()` clamps `at` and clears `isPanOverscrolled` with 0 `@Published` writes.
        let stateSettle = GridState()
        let lensSettle = stateSettle.lens
        lensSettle.reduceMotionOverride = false
        lensSettle.sync(ids: ids, metrics: m)

        lensSettle.scroll(by: CGSize(width: -(bounds.maxX - 5) / gain, height: 0), phase: .changed)
        lensSettle.zoomBy(factor: 1.5, anchorOffset: CGSize(width: 400, height: 0))
        _ = lensSettle.advance(dt: 1.0 / 60.0)
        XCTAssertNotNil(lensSettle.zoomTarget)

        var publishedChanges = 0
        let cancellable = lensSettle.objectWillChange.sink { _ in publishedChanges += 1 }
        lensSettle.reduceMotionOverride = true
        XCTAssertFalse(lensSettle.advance(dt: 1.0 / 60.0))
        cancellable.cancel()

        XCTAssertEqual(lensSettle.zoom, 1.5, accuracy: 0.0001)
        XCTAssertEqual(lensSettle.at.x, bounds.maxX, accuracy: 0.001)
        XCTAssertFalse(lensSettle.isPanOverscrolled)
        XCTAssertEqual(publishedChanges, 0)
        lensSettle.stop()
    }

    // MARK: - Task 2: HoneycombLensGeometry.pan piecewise rubber-band continuity

    func testPanBoundaryRestingAppliesRubberOnStepOne() {
        let rubber = HoneycombLensGeometry.rubber
        let bounds = CGRect(x: -100, y: -80, width: 200, height: 160)

        let rightOut = HoneycombLensGeometry.pan(
            CGPoint(x: bounds.maxX, y: 0),
            by: CGSize(width: 40, height: 0),
            within: bounds
        )
        XCTAssertEqual(rightOut.x, bounds.maxX + 40 * rubber, accuracy: 1e-4)
        XCTAssertEqual(rightOut.y, 0, accuracy: 1e-4)

        let leftOut = HoneycombLensGeometry.pan(
            CGPoint(x: bounds.minX, y: 0),
            by: CGSize(width: -40, height: 0),
            within: bounds
        )
        XCTAssertEqual(leftOut.x, bounds.minX - 40 * rubber, accuracy: 1e-4)

        let topOut = HoneycombLensGeometry.pan(
            CGPoint(x: 0, y: bounds.maxY),
            by: CGSize(width: 0, height: 50),
            within: bounds
        )
        XCTAssertEqual(topOut.y, bounds.maxY + 50 * rubber, accuracy: 1e-4)

        let bottomOut = HoneycombLensGeometry.pan(
            CGPoint(x: 0, y: bounds.minY),
            by: CGSize(width: 0, height: -50),
            within: bounds
        )
        XCTAssertEqual(bottomOut.y, bounds.minY - 50 * rubber, accuracy: 1e-4)

        // Degenerate zero bounds apply rubber on step 1 in both ± directions on both axes.
        let degPos = HoneycombLensGeometry.pan(.zero, by: CGSize(width: 20, height: 30), within: .zero)
        XCTAssertEqual(degPos.x, 20 * rubber, accuracy: 1e-4)
        XCTAssertEqual(degPos.y, 30 * rubber, accuracy: 1e-4)

        let degNeg = HoneycombLensGeometry.pan(.zero, by: CGSize(width: -20, height: -30), within: .zero)
        XCTAssertEqual(degNeg.x, -20 * rubber, accuracy: 1e-4)
        XCTAssertEqual(degNeg.y, -30 * rubber, accuracy: 1e-4)
    }

    func testPanBoundaryCrossingExactResultAndAdditivity() {
        let bounds = CGRect(x: -100, y: -100, width: 200, height: 200)
        let start = CGPoint(x: 95, y: -95)

        // Single 100pt step crossing maxX (and minY simultaneously).
        let single = HoneycombLensGeometry.pan(start, by: CGSize(width: 100, height: -100), within: bounds)
        XCTAssertEqual(single.x, 133.25, accuracy: 1e-4)
        XCTAssertEqual(single.y, -133.25, accuracy: 1e-4)

        // 10 × 10pt steps.
        var tenSteps = start
        for _ in 0..<10 {
            tenSteps = HoneycombLensGeometry.pan(tenSteps, by: CGSize(width: 10, height: -10), within: bounds)
        }
        XCTAssertEqual(tenSteps.x, single.x, accuracy: 1e-4)
        XCTAssertEqual(tenSteps.y, single.y, accuracy: 1e-4)

        // Split right at the boundary: (5pt, 95pt).
        let atEdge = HoneycombLensGeometry.pan(start, by: CGSize(width: 5, height: -5), within: bounds)
        XCTAssertEqual(atEdge.x, 100, accuracy: 1e-4)
        XCTAssertEqual(atEdge.y, -100, accuracy: 1e-4)
        let twoStep = HoneycombLensGeometry.pan(atEdge, by: CGSize(width: 95, height: -95), within: bounds)
        XCTAssertEqual(twoStep.x, single.x, accuracy: 1e-4)
        XCTAssertEqual(twoStep.y, single.y, accuracy: 1e-4)

        // 100 × 1pt fine subdivision.
        var hundredSteps = start
        for _ in 0..<100 {
            hundredSteps = HoneycombLensGeometry.pan(hundredSteps, by: CGSize(width: 1, height: -1), within: bounds)
        }
        XCTAssertEqual(hundredSteps.x, single.x, accuracy: 1e-4)
        XCTAssertEqual(hundredSteps.y, single.y, accuracy: 1e-4)
    }

    func testPanOppositeEdgeOvershootOnNarrowAndDegenerateBounds() {
        // 1. Degenerate bounds [0, 0]: v = -20, d = +100 -> +28 (and symmetric negative -> -28).
        let degPos = HoneycombLensGeometry.pan(CGPoint(x: -20, y: -20), by: CGSize(width: 100, height: 100), within: .zero)
        XCTAssertEqual(degPos.x, 28, accuracy: 1e-4)
        XCTAssertEqual(degPos.y, 28, accuracy: 1e-4)

        var degPosFine = CGPoint(x: -20, y: -20)
        for _ in 0..<100 {
            degPosFine = HoneycombLensGeometry.pan(degPosFine, by: CGSize(width: 1, height: 1), within: .zero)
        }
        XCTAssertEqual(degPosFine.x, 28, accuracy: 1e-4)
        XCTAssertEqual(degPosFine.y, 28, accuracy: 1e-4)

        let degNeg = HoneycombLensGeometry.pan(CGPoint(x: 20, y: 20), by: CGSize(width: -100, height: -100), within: .zero)
        XCTAssertEqual(degNeg.x, -28, accuracy: 1e-4)
        XCTAssertEqual(degNeg.y, -28, accuracy: 1e-4)

        // 2. Narrow bounds [-20, 20]: v = -30, d = +100 -> 37.5 (and symmetric negative -> -37.5).
        let narrow = CGRect(x: -20, y: -20, width: 40, height: 40)
        let narrowPos = HoneycombLensGeometry.pan(CGPoint(x: -30, y: -30), by: CGSize(width: 100, height: 100), within: narrow)
        XCTAssertEqual(narrowPos.x, 37.5, accuracy: 1e-4)
        XCTAssertEqual(narrowPos.y, 37.5, accuracy: 1e-4)

        var narrowPosFine = CGPoint(x: -30, y: -30)
        for _ in 0..<100 {
            narrowPosFine = HoneycombLensGeometry.pan(narrowPosFine, by: CGSize(width: 1, height: 1), within: narrow)
        }
        XCTAssertEqual(narrowPosFine.x, 37.5, accuracy: 1e-4)
        XCTAssertEqual(narrowPosFine.y, 37.5, accuracy: 1e-4)

        let narrowNeg = HoneycombLensGeometry.pan(CGPoint(x: 30, y: 30), by: CGSize(width: -100, height: -100), within: narrow)
        XCTAssertEqual(narrowNeg.x, -37.5, accuracy: 1e-4)
        XCTAssertEqual(narrowNeg.y, -37.5, accuracy: 1e-4)
    }

    func testPanInteriorAlreadyPastInwardAndNonFiniteInputs() {
        let rubber = HoneycombLensGeometry.rubber
        let bounds = CGRect(x: -100, y: -100, width: 200, height: 200)

        // Interior move: unresisted.
        let interior = HoneycombLensGeometry.pan(CGPoint(x: 10, y: -20), by: CGSize(width: 40, height: -30), within: bounds)
        XCTAssertEqual(interior.x, 50, accuracy: 1e-4)
        XCTAssertEqual(interior.y, -50, accuracy: 1e-4)

        // Already-past move further outward: fully rubber-banded.
        let pastOut = HoneycombLensGeometry.pan(CGPoint(x: 120, y: -120), by: CGSize(width: 20, height: -20), within: bounds)
        XCTAssertEqual(pastOut.x, 120 + 20 * rubber, accuracy: 1e-4)
        XCTAssertEqual(pastOut.y, -120 - 20 * rubber, accuracy: 1e-4)

        // Inward move from overscroll back inside bounds: unresisted.
        let inward = HoneycombLensGeometry.pan(CGPoint(x: 120, y: -120), by: CGSize(width: -40, height: 40), within: bounds)
        XCTAssertEqual(inward.x, 80, accuracy: 1e-4)
        XCTAssertEqual(inward.y, -80, accuracy: 1e-4)

        // Zero delta: exact identity.
        let zeroDelta = HoneycombLensGeometry.pan(CGPoint(x: 115, y: -95), by: .zero, within: bounds)
        XCTAssertEqual(zeroDelta.x, 115, accuracy: 1e-4)
        XCTAssertEqual(zeroDelta.y, -95, accuracy: 1e-4)

        // Non-finite `at`, `delta`, `bounds`, and extreme finite magnitude stay finite.
        let nonFiniteAt = HoneycombLensGeometry.pan(
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
            by: CGSize(width: 10, height: -10),
            within: bounds
        )
        XCTAssertTrue(nonFiniteAt.x.isFinite && nonFiniteAt.y.isFinite)
        XCTAssertEqual(nonFiniteAt.x, 10, accuracy: 1e-4)
        XCTAssertEqual(nonFiniteAt.y, -10, accuracy: 1e-4)

        let nonFiniteDelta = HoneycombLensGeometry.pan(
            CGPoint(x: 25, y: -25),
            by: CGSize(width: CGFloat.nan, height: -CGFloat.infinity),
            within: bounds
        )
        XCTAssertEqual(nonFiniteDelta.x, 25, accuracy: 1e-4)
        XCTAssertEqual(nonFiniteDelta.y, -25, accuracy: 1e-4)

        let nonFiniteBounds = HoneycombLensGeometry.pan(
            CGPoint(x: 25, y: -25),
            by: CGSize(width: 10, height: 10),
            within: CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)
        )
        XCTAssertEqual(nonFiniteBounds.x, 25, accuracy: 1e-4)
        XCTAssertEqual(nonFiniteBounds.y, -25, accuracy: 1e-4)

        let hugeBounds = CGRect(
            x: -CGFloat.greatestFiniteMagnitude / 2,
            y: -CGFloat.greatestFiniteMagnitude / 2,
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        let extreme = HoneycombLensGeometry.pan(
            CGPoint(x: -CGFloat.greatestFiniteMagnitude / 2, y: CGFloat.greatestFiniteMagnitude / 2),
            by: CGSize(width: 10, height: -10),
            within: hugeBounds
        )
        XCTAssertTrue(extreme.x.isFinite && extreme.y.isFinite)
    }
}
