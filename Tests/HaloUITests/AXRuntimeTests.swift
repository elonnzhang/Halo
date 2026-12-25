import XCTest
@testable import HaloUI

final class AXRuntimeTests: XCTestCase {
    // MARK: - FullScreenToggler PID guards

    func testFullScreenTogglerRejectsNonPositivePIDsSafely() async {
        XCTAssertFalse(FullScreenToggler.isFullscreen(forPID: 0))
        XCTAssertFalse(FullScreenToggler.isFullscreen(forPID: -1))
        XCTAssertFalse(FullScreenToggler.toggle(forPID: 0))
        XCTAssertFalse(FullScreenToggler.toggle(forPID: -1))

        let zeroAsync = await FullScreenToggler.isFullscreenAsync(forPID: 0)
        let negativeAsync = await FullScreenToggler.isFullscreenAsync(forPID: -1)
        XCTAssertFalse(zeroAsync)
        XCTAssertFalse(negativeAsync)
    }

    // MARK: - FullScreenToggler.runWithTimeout

    func testFullScreenRunWithTimeoutReturnsFastResult() async {
        let trueResult = await FullScreenToggler.runWithTimeout(timeout: 1.0) {
            true
        }
        let falseResult = await FullScreenToggler.runWithTimeout(timeout: 1.0) {
            false
        }
        XCTAssertTrue(trueResult)
        XCTAssertFalse(falseResult)
    }

    func testFullScreenRunWithTimeoutReturnsFalseOnSlowWork() async {
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }

        let start = ContinuousClock.now
        let result = await FullScreenToggler.runWithTimeout(timeout: 0.05) {
            _ = blocker.wait(timeout: .now() + 5.0)
            return true
        }
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }

    func testFullScreenRunWithTimeoutRejectsInvalidTimeoutsWithoutRunningWork() async {
        let executed = LockedFlag()
        let invalidTimeouts: [TimeInterval] = [0, -0.1, .nan, .infinity, -.infinity]
        for timeout in invalidTimeouts {
            let result = await FullScreenToggler.runWithTimeout(timeout: timeout) {
                executed.setTrue()
                return true
            }
            XCTAssertFalse(result, "Expected false for invalid timeout \(timeout)")
        }
        XCTAssertFalse(executed.value)
    }

    func testFullScreenRunWithTimeoutWakesImmediatelyOnCancellation() async {
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }

        let (startedStream, signalStarted) = makeSignalStream()
        let task = Task {
            await FullScreenToggler.runWithTimeout(timeout: 2.0) {
                signalStarted.yield()
                signalStarted.finish()
                _ = blocker.wait(timeout: .now() + 5.0)
                return true
            }
        }

        for await _ in startedStream { break }

        let start = ContinuousClock.now
        task.cancel()
        let result = await task.value
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }

    func testFullScreenRunWithTimeoutPreCancelledSkipsWork() async {
        let executed = LockedFlag()
        let task = Task {
            // Yield until cancelled, or cancel immediately before invoking helper.
            while !Task.isCancelled {
                await Task.yield()
            }
            return await FullScreenToggler.runWithTimeout(timeout: 2.0) {
                executed.setTrue()
                return true
            }
        }
        task.cancel()
        let result = await task.value

        XCTAssertFalse(result)
        XCTAssertFalse(executed.value)
    }

    // MARK: - AXWindowRuntime.withHardTimeout

    func testAXWindowRuntimeWithHardTimeoutReturnsFastValue() async {
        let value = await AXWindowRuntime.withHardTimeout(1.0, fallback: "fallback") {
            "completed"
        }
        XCTAssertEqual(value, "completed")
    }

    func testAXWindowRuntimeWithHardTimeoutReturnsFallbackOnSlowWork() async {
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }

        let start = ContinuousClock.now
        let value = await AXWindowRuntime.withHardTimeout(0.05, fallback: -1) {
            _ = blocker.wait(timeout: .now() + 5.0)
            return 42
        }
        let elapsed = start.duration(to: .now)

        XCTAssertEqual(value, -1)
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }

    func testAXWindowRuntimeWithHardTimeoutRejectsNonPositiveAndNonFiniteTimeouts() async {
        let executed = LockedFlag()
        let invalidTimeouts: [TimeInterval] = [0, -1.0, .nan, .infinity, -.infinity]
        for timeout in invalidTimeouts {
            let value = await AXWindowRuntime.withHardTimeout(timeout, fallback: "fallback") {
                executed.setTrue()
                return "unexpected"
            }
            XCTAssertEqual(value, "fallback", "Expected fallback for invalid timeout \(timeout)")
        }
        XCTAssertFalse(executed.value)
    }

    func testAXWindowRuntimeWithHardTimeoutWakesImmediatelyOnCancellation() async {
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }

        let (startedStream, signalStarted) = makeSignalStream()
        let task = Task {
            await AXWindowRuntime.withHardTimeout(2.0, fallback: [String]()) {
                signalStarted.yield()
                signalStarted.finish()
                _ = blocker.wait(timeout: .now() + 5.0)
                return ["Window 1"]
            }
        }

        for await _ in startedStream { break }

        let start = ContinuousClock.now
        task.cancel()
        let result = await task.value
        let elapsed = start.duration(to: .now)

        XCTAssertEqual(result, [])
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }

    func testAXWindowRuntimeWithHardTimeoutPreCancelledSkipsWork() async {
        let executed = LockedFlag()
        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return await AXWindowRuntime.withHardTimeout(2.0, fallback: "fallback") {
                executed.setTrue()
                return "unexpected"
            }
        }
        task.cancel()
        let result = await task.value

        XCTAssertEqual(result, "fallback")
        XCTAssertFalse(executed.value)
    }

    func testAXWindowRuntimeWithHardTimeoutSupportsNestedOptionalValues() async {
        // Fast value returning Optional<Int>.some
        let found = await AXWindowRuntime.withHardTimeout(1.0, fallback: Optional<Int>.none) {
            Optional(42)
        }
        XCTAssertEqual(found, 42)

        // Timeout returning Optional<Int>.none
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }
        let timedOut = await AXWindowRuntime.withHardTimeout(0.05, fallback: Optional<Int>.none) {
            _ = blocker.wait(timeout: .now() + 2.0)
            return Optional(99)
        }
        XCTAssertNil(timedOut)

        // Cancellation returning Optional<Int>.none immediately
        let cancelBlocker = DispatchSemaphore(value: 0)
        defer { cancelBlocker.signal() }
        let (startedStream, signalStarted) = makeSignalStream()
        let task = Task {
            await AXWindowRuntime.withHardTimeout(2.0, fallback: Optional<Int>.none) {
                signalStarted.yield()
                signalStarted.finish()
                _ = cancelBlocker.wait(timeout: .now() + 5.0)
                return Optional(7)
            }
        }
        for await _ in startedStream { break }
        let start = ContinuousClock.now
        task.cancel()
        let cancelled = await task.value
        let elapsed = start.duration(to: .now)
        XCTAssertNil(cancelled)
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }

    // MARK: - ContinuationTimeoutGate

    func testContinuationTimeoutGateHandlesEarlyResumeAndCancelsTimeout() async {
        let gate = ContinuationTimeoutGate<String>()
        XCTAssertFalse(gate.isResolved)

        // Early resume before `install` buffers the value and marks resolved.
        gate.resume(returning: "first")
        XCTAssertTrue(gate.isResolved)
        gate.resume(returning: "second")

        // Installing a timeout item after resolution immediately cancels it.
        let lateTimeout = DispatchWorkItem {}
        XCTAssertFalse(gate.setTimeoutItem(lateTimeout))
        XCTAssertTrue(lateTimeout.isCancelled)

        let value = await withCheckedContinuation { continuation in
            XCTAssertFalse(gate.install(continuation))
        }
        XCTAssertEqual(value, "first")
    }

    func testContinuationTimeoutGateHandlesNestedOptionalEarlyNilResume() async {
        let gate = ContinuationTimeoutGate<Int?>()
        gate.resume(returning: nil)
        XCTAssertTrue(gate.isResolved)
        // A later non-nil resume must not overwrite the buffered `.some(.none)`.
        gate.resume(returning: 99)

        let value = await withCheckedContinuation { continuation in
            XCTAssertFalse(gate.install(continuation))
        }
        XCTAssertNil(value)
    }

    // MARK: - Helpers

    private func makeSignalStream() -> (AsyncStream<Void>, AsyncStream<Void>.Continuation) {
        var continuation: AsyncStream<Void>.Continuation!
        let stream = AsyncStream<Void> { continuation = $0 }
        return (stream, continuation)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func setTrue() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}
