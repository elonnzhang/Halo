import Combine
import XCTest
@testable import HaloUI

@MainActor
final class Wave200HoneycombReduceMotionBadgeTests: XCTestCase {
    private let view = CGSize(width: 1440, height: 900)
    private var m: HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(1, viewSize: view)
    }

    private func makeLens(reduceMotion: Bool = false) -> (GridState, HoneycombLensModel) {
        let state = GridState()
        let lens = state.lens
        lens.reduceMotionOverride = reduceMotion
        let ids = (0..<19).map { "app.\($0)" }
        lens.sync(ids: ids, metrics: m)
        return (state, lens)
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval = 2.0,
        pollNanoseconds: UInt64 = 20_000_000,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: pollNanoseconds)
        }
        return condition()
    }

    func testOverscrolledPinchInterruptedByReduceMotionReconcilesBadgeAndAutoHides() async {
        let (state, lens) = makeLens(reduceMotion: false)
        _ = state
        defer { lens.stop() }

        // Overscrolled pinch (> maxZoom 1.65 -> badge > 165%).
        lens.magnify(by: 1.5, phase: .began, anchorOffset: CGSize(width: 160, height: -80))
        XCTAssertTrue(lens.isPinching)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        let stalePercent = try? XCTUnwrap(lens.zoomBadgePercent)
        XCTAssertNotNil(stalePercent)
        if let stalePercent {
            XCTAssertGreaterThan(stalePercent, 165)
        }

        // Toggle Reduce Motion mid-pinch and drive two consecutive VSync frames before yielding.
        lens.reduceMotionOverride = true
        var publishedWrites = 0
        let cancellable = lens.objectWillChange.sink { _ in
            publishedWrites += 1
        }
        let stillActive1 = lens.advance(dt: 1.0 / 60.0)
        let taskCountAfterFrame1 = lens._activeTasksForTests.count
        let stillActive2 = lens.advance(dt: 1.0 / 60.0)
        let taskCountAfterFrame2 = lens._activeTasksForTests.count
        cancellable.cancel()

        XCTAssertFalse(stillActive1)
        XCTAssertFalse(stillActive2)
        XCTAssertEqual(publishedWrites, 0, "settleActiveMotionForReduceMotion must perform zero @Published writes")
        XCTAssertFalse(lens.isPinching)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(taskCountAfterFrame1, 1)
        XCTAssertEqual(taskCountAfterFrame2, 1, "Second VSync frame must not cancel/recreate the pending deferred badge task")

        // Yield to MainActor turn so the deferred badge reconciliation runs.
        let reconciled = await waitUntil(timeoutSeconds: 0.5, pollNanoseconds: 5_000_000) {
            lens.zoomBadgePercent == 165
        }
        XCTAssertTrue(reconciled, "Expected zoomBadgePercent to reconcile to 165, got \(String(describing: lens.zoomBadgePercent))")

        // Trailing .ended event after Reduce Motion already settled the pinch must keep state clean.
        lens.magnify(by: 0, phase: .ended)
        XCTAssertFalse(lens.isPinching)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.zoomBadgePercent, 165)

        // Wait past the 850ms auto-hide delay and assert the badge clears instead of sticking forever.
        let hidden = await waitUntil(timeoutSeconds: 2.0, pollNanoseconds: 25_000_000) {
            lens.zoomBadgePercent == nil
        }
        XCTAssertTrue(hidden, "Expected zoomBadgePercent to auto-hide to nil after 850ms")
        XCTAssertTrue(lens._activeTasksForTests.isEmpty)
    }

    func testInRangePinchInterruptedByReduceMotionAutoHidesBadgeWithZeroSyncWrites() async {
        let (state, lens) = makeLens(reduceMotion: false)
        _ = state
        defer { lens.stop() }

        // In-range pinch (~125%).
        lens.magnify(by: 0.25, phase: .began)
        XCTAssertTrue(lens.isPinching)
        XCTAssertEqual(lens.zoom, 1.25, accuracy: 0.0001)
        XCTAssertEqual(lens.zoomBadgePercent, 125)

        lens.reduceMotionOverride = true
        var publishedWrites = 0
        let cancellable = lens.objectWillChange.sink { _ in
            publishedWrites += 1
        }
        let stillActive = lens.advance(dt: 1.0 / 60.0)
        cancellable.cancel()

        XCTAssertFalse(stillActive)
        XCTAssertEqual(publishedWrites, 0, "settleActiveMotionForReduceMotion must perform zero @Published writes")
        XCTAssertFalse(lens.isPinching)
        XCTAssertEqual(lens.zoom, 1.25, accuracy: 0.0001)

        // Yield once so deferred bumpZoomBadge schedules the 850ms hide timer while keeping 125%.
        await Task.yield()
        XCTAssertEqual(lens.zoomBadgePercent, 125)

        // Wait past 850ms auto-hide delay.
        let hidden = await waitUntil(timeoutSeconds: 2.0, pollNanoseconds: 25_000_000) {
            lens.zoomBadgePercent == nil
        }
        XCTAssertTrue(hidden, "Expected in-range pinch badge to auto-hide to nil after Reduce Motion settle")
        XCTAssertTrue(lens._activeTasksForTests.isEmpty)
    }

    func testInterruptedPinchFollowedImmediatelyByStopCancelsDeferredBadgeTask() async {
        let (state, lens) = makeLens(reduceMotion: false)
        _ = state

        lens.magnify(by: 1.5, phase: .began)
        XCTAssertTrue(lens.isPinching)
        XCTAssertNotNil(lens.zoomBadgePercent)

        lens.reduceMotionOverride = true
        var publishedWrites = 0
        let cancellable = lens.objectWillChange.sink { _ in
            publishedWrites += 1
        }
        let stillActive = lens.advance(dt: 1.0 / 60.0)
        cancellable.cancel()

        XCTAssertFalse(stillActive)
        XCTAssertEqual(publishedWrites, 0)
        let pendingTasks = lens._activeTasksForTests
        XCTAssertEqual(pendingTasks.count, 1)

        // Immediately stop before the deferred task has a chance to run.
        lens.stop()
        XCTAssertNil(lens.zoomBadgePercent)
        XCTAssertTrue(lens._activeTasksForTests.isEmpty)
        for task in pendingTasks {
            XCTAssertTrue(task.isCancelled, "stop() must cancel the deferred zoomBadgeTask")
        }

        // Yield and sleep briefly to ensure the cancelled task cannot resurrect zoomBadgePercent or leak tasks.
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(lens.zoomBadgePercent)
        XCTAssertTrue(lens._activeTasksForTests.isEmpty)
    }
}
