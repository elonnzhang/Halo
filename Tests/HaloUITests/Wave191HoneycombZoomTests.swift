import XCTest
@testable import HaloUI

@MainActor
final class Wave191HoneycombZoomTests: XCTestCase {
    private let view = CGSize(width: 1440, height: 900)
    private var metrics: HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
    }

    // MARK: - Geometry: rawSoftMinZoom / rawSoftMaxZoom & inverseSoftClampZoom

    func testInverseSoftClampZoomIsExactInverseAcrossSoftRangeAndHandlesNonFiniteInputs() {
        let minZ = HoneycombLensGeometry.minZoom
        let maxZ = HoneycombLensGeometry.maxZoom
        let softMin = HoneycombLensGeometry.softMinZoom
        let softMax = HoneycombLensGeometry.softMaxZoom
        let rawSoftMin = HoneycombLensGeometry.rawSoftMinZoom
        let rawSoftMax = HoneycombLensGeometry.rawSoftMaxZoom

        XCTAssertGreaterThan(rawSoftMin, 0)
        XCTAssertLessThan(rawSoftMin, minZ)
        XCTAssertGreaterThan(rawSoftMax, maxZ)

        // Exact saturation endpoints.
        XCTAssertEqual(HoneycombLensGeometry.softClampZoom(rawSoftMin), softMin, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.softClampZoom(rawSoftMax), softMax, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(softMin), rawSoftMin, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(softMax), rawSoftMax, accuracy: 1e-12)

        // softClampZoom(inverseSoftClampZoom(z)) == z across [softMinZoom, softMaxZoom].
        let clampedSamples: [CGFloat] = [
            softMin,
            0.345,
            0.36,
            0.38,
            0.42,
            minZ - 0.0005,
            minZ,
            0.60,
            1.0,
            1.40,
            maxZ,
            maxZ + 0.0005,
            1.72,
            1.80,
            1.88,
            softMax
        ]
        for z in clampedSamples {
            let raw = HoneycombLensGeometry.inverseSoftClampZoom(z)
            XCTAssertGreaterThanOrEqual(raw, rawSoftMin)
            XCTAssertLessThanOrEqual(raw, rawSoftMax)
            XCTAssertEqual(
                HoneycombLensGeometry.softClampZoom(raw),
                z,
                accuracy: 1e-12,
                "softClampZoom(inverseSoftClampZoom(\(z))) must round-trip"
            )
            if z >= minZ && z <= maxZ {
                XCTAssertEqual(raw, z, accuracy: 1e-12)
            }
        }

        // inverseSoftClampZoom(softClampZoom(r)) == r across [rawSoftMinZoom, rawSoftMaxZoom].
        let rawSamples: [CGFloat] = [
            rawSoftMin,
            (rawSoftMin + minZ) * 0.5,
            minZ - 0.01,
            minZ,
            1.0,
            maxZ,
            maxZ + 0.01,
            (maxZ + rawSoftMax) * 0.5,
            rawSoftMax
        ]
        for r in rawSamples {
            let clamped = HoneycombLensGeometry.softClampZoom(r)
            XCTAssertEqual(
                HoneycombLensGeometry.inverseSoftClampZoom(clamped),
                r,
                accuracy: 1e-12,
                "inverseSoftClampZoom(softClampZoom(\(r))) must round-trip"
            )
        }

        // Non-finite and out-of-range inputs.
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(.nan), 1.0)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(-.infinity), rawSoftMin)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(.infinity), rawSoftMax)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(softMin - 0.05), rawSoftMin, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(-10.0), rawSoftMin, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(softMax + 0.5), rawSoftMax, accuracy: 1e-12)
        XCTAssertEqual(HoneycombLensGeometry.inverseSoftClampZoom(50.0), rawSoftMax, accuracy: 1e-12)
    }

    // MARK: - Model: Re-grabbing overscrolled zoom-in & zoom-out without snap

    func testRegrabbingOverscrolledZoomInIncreasesMonotonicallyWithoutBackwardSnap() {
        let ids = (0..<19).map { "app.\($0)" }
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: metrics)

        // Drive zoom into upper rubber-band overscroll around ~1.80.
        let targetRaw = HoneycombLensGeometry.inverseSoftClampZoom(1.80)
        lens.magnify(by: targetRaw - 1.0, phase: .began)
        XCTAssertEqual(lens.zoom, 1.80, accuracy: 0.001)
        XCTAssertTrue(lens.isZoomOverscrolled)

        // End pinch (starts spring back toward maxZoom) and step a brief frame so zoom stays ~1.79–1.80.
        lens.magnify(by: 0, phase: .ended)
        XCTAssertFalse(lens.isPinching)
        XCTAssertNotNil(lens.zoomTarget)
        lens.advance(dt: 1.0 / 120.0)
        let zoomBeforeRegrab = lens.zoom
        XCTAssertGreaterThan(zoomBeforeRegrab, HoneycombLensGeometry.maxZoom + 0.1)
        XCTAssertLessThan(zoomBeforeRegrab, HoneycombLensGeometry.softMaxZoom)

        // Re-grab with .began (delta 0) then tiny .changed(+0.01): zero backward snap, monotonic increase.
        lens.magnify(by: 0, phase: .began)
        XCTAssertEqual(lens.zoom, zoomBeforeRegrab, accuracy: 1e-6)
        XCTAssertEqual(
            lens.rawPinchZoom,
            HoneycombLensGeometry.inverseSoftClampZoom(zoomBeforeRegrab),
            accuracy: 1e-9
        )

        lens.magnify(by: 0.01, phase: .changed)
        XCTAssertGreaterThan(lens.zoom, zoomBeforeRegrab)

        // Re-grabbing directly with a non-zero positive delta on .began also increases monotonically.
        lens.magnify(by: 0, phase: .ended)
        let zoomBeforeDirectRegrab = lens.zoom
        XCTAssertGreaterThan(zoomBeforeDirectRegrab, HoneycombLensGeometry.maxZoom)
        lens.magnify(by: 0.01, phase: .began)
        XCTAssertGreaterThan(lens.zoom, zoomBeforeDirectRegrab)
        lens.stop()
    }

    func testRegrabbingOverscrolledZoomOutDecreasesMonotonicallyWithoutUpwardSnap() {
        let ids = (0..<19).map { "app.\($0)" }
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: metrics)

        // Drive zoom into lower rubber-band overscroll around ~0.38.
        let targetRaw = HoneycombLensGeometry.inverseSoftClampZoom(0.38)
        lens.magnify(by: targetRaw - 1.0, phase: .began)
        XCTAssertEqual(lens.zoom, 0.38, accuracy: 0.001)
        XCTAssertTrue(lens.isZoomOverscrolled)

        // End pinch and step a brief frame while still overscrolled near ~0.38.
        lens.magnify(by: 0, phase: .ended)
        XCTAssertFalse(lens.isPinching)
        XCTAssertNotNil(lens.zoomTarget)
        lens.advance(dt: 1.0 / 120.0)
        let zoomBeforeRegrab = lens.zoom
        XCTAssertLessThan(zoomBeforeRegrab, HoneycombLensGeometry.minZoom - 0.05)
        XCTAssertGreaterThan(zoomBeforeRegrab, HoneycombLensGeometry.softMinZoom)

        // Re-grab with .began (delta 0) then tiny .changed(-0.01): zero upward snap, monotonic decrease.
        lens.magnify(by: 0, phase: .began)
        XCTAssertEqual(lens.zoom, zoomBeforeRegrab, accuracy: 1e-6)
        XCTAssertEqual(
            lens.rawPinchZoom,
            HoneycombLensGeometry.inverseSoftClampZoom(zoomBeforeRegrab),
            accuracy: 1e-9
        )

        lens.magnify(by: -0.01, phase: .changed)
        XCTAssertLessThan(lens.zoom, zoomBeforeRegrab)

        // Re-grabbing directly with a non-zero negative delta on .began also decreases monotonically.
        lens.magnify(by: 0, phase: .ended)
        let zoomBeforeDirectRegrab = lens.zoom
        XCTAssertLessThan(zoomBeforeDirectRegrab, HoneycombLensGeometry.minZoom)
        lens.magnify(by: -0.01, phase: .began)
        XCTAssertLessThan(lens.zoom, zoomBeforeDirectRegrab)
        lens.stop()
    }

    // MARK: - Model: Zero deadzone reversal & exact softMinZoom floor

    func testImmediateReversalFromSaturatedSoftMaxZoomHasZeroDeadzone() {
        let ids = (0..<19).map { "app.\($0)" }
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: metrics)

        // Push well past softMaxZoom saturation with multiple positive pinch deltas.
        lens.magnify(by: 0.8, phase: .began)
        for _ in 0..<6 {
            lens.magnify(by: 0.4, phase: .changed)
        }
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.softMaxZoom, accuracy: 1e-12)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.rawSoftMaxZoom, accuracy: 1e-12)

        // The very first negative reversal event (-0.02) must immediately decrease zoom below softMaxZoom.
        lens.magnify(by: -0.02, phase: .changed)
        XCTAssertLessThan(lens.zoom, HoneycombLensGeometry.softMaxZoom)
        XCTAssertLessThan(lens.rawPinchZoom, HoneycombLensGeometry.rawSoftMaxZoom)
        lens.stop()
    }

    func testContinuousZoomOutReachesExactSoftMinZoomAndReversesImmediately() {
        let ids = (0..<19).map { "app.\($0)" }
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = false
        lens.sync(ids: ids, metrics: metrics)

        // Repeatedly pinch out until saturated.
        lens.magnify(by: -0.3, phase: .began)
        for _ in 0..<15 {
            lens.magnify(by: -0.25, phase: .changed)
        }

        // Must reach exact softMinZoom (0.34), no longer stuck at 0.345.
        XCTAssertLessThan(lens.zoom, 0.345)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.softMinZoom, accuracy: 1e-12)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.rawSoftMinZoom, accuracy: 1e-12)

        // The very first positive reversal event (+0.02) must immediately increase zoom above softMinZoom.
        lens.magnify(by: 0.02, phase: .changed)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.softMinZoom)
        XCTAssertGreaterThan(lens.rawPinchZoom, HoneycombLensGeometry.rawSoftMinZoom)
        lens.stop()
    }
}
