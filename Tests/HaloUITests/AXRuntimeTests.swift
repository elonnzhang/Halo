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

    // MARK: - FullScreenToggler.resolveTargetWindow

    func testFullScreenResolveTargetWindowPrefersFocusedAndShortCircuitsMain() {
        var mainCalled = false
        let result = FullScreenToggler.resolveTargetWindow(
            focused: { "focused-window" },
            main: {
                mainCalled = true
                return "main-window"
            }
        )
        XCTAssertEqual(result, "focused-window")
        XCTAssertFalse(mainCalled)
    }

    func testFullScreenResolveTargetWindowFallsBackToMainWhenFocusedIsNil() {
        var mainCallCount = 0
        let result = FullScreenToggler.resolveTargetWindow(
            focused: { Optional<String>.none },
            main: {
                mainCallCount += 1
                return "main-window"
            }
        )
        XCTAssertEqual(result, "main-window")
        XCTAssertEqual(mainCallCount, 1)
    }

    func testFullScreenResolveTargetWindowReturnsNilWhenBothMissing() {
        var mainCallCount = 0
        let result = FullScreenToggler.resolveTargetWindow(
            focused: { Optional<String>.none },
            main: {
                mainCallCount += 1
                return Optional<String>.none
            }
        )
        XCTAssertNil(result)
        XCTAssertEqual(mainCallCount, 1)
    }

    func testFullScreenAsyncReadTimeoutAccommodatesFallbackWithinTightCap() {
        XCTAssertEqual(
            FullScreenToggler.asyncReadTimeoutSeconds,
            Double(FullScreenToggler.messagingTimeoutSeconds) * 3,
            accuracy: 1e-9
        )
        XCTAssertGreaterThan(FullScreenToggler.asyncReadTimeoutSeconds, Double(FullScreenToggler.messagingTimeoutSeconds) * 2)
        XCTAssertLessThanOrEqual(FullScreenToggler.asyncReadTimeoutSeconds, 0.5)
    }

    // MARK: - NSWorkspaceActionRuntime.executeAppleScriptAsync

    func testExecuteAppleScriptAsyncRejectsEmptyAndWhitespaceSource() async {
        let empty = await NSWorkspaceActionRuntime.executeAppleScriptAsync("")
        let whitespace = await NSWorkspaceActionRuntime.executeAppleScriptAsync("   \n\t  ")
        XCTAssertFalse(empty)
        XCTAssertFalse(whitespace)
    }

    func testExecuteAppleScriptAsyncReturnsFalseWhenPreCancelled() async {
        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return await NSWorkspaceActionRuntime.executeAppleScriptAsync("return 1")
        }
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result)
    }

    func testExecuteAppleScriptAsyncEvaluatesPureScriptAndRejectsInvalidSyntax() async {
        let valid = await NSWorkspaceActionRuntime.executeAppleScriptAsync("return 1")
        XCTAssertTrue(valid)

        let invalidSyntax = await NSWorkspaceActionRuntime.executeAppleScriptAsync("this is not valid applescript (((")
        XCTAssertFalse(invalidSyntax)

        let runtimeError = await NSWorkspaceActionRuntime.executeAppleScriptAsync("error \"forced\" number 42")
        XCTAssertFalse(runtimeError)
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

    // MARK: - AXWindowRuntime.resolveAndRaiseHandle & performRaiseWindow

    func testResolveAndRaiseHandleReturnsHandleEvenWhenPreRaiseFails() {
        var preRaiseCalledWith: String?
        let handle = AXWindowRuntime.resolveAndRaiseHandle(
            resolve: { "window-handle-1" },
            preRaise: { resolved in
                preRaiseCalledWith = resolved
                return false
            }
        )
        XCTAssertEqual(handle, "window-handle-1")
        XCTAssertEqual(preRaiseCalledWith, "window-handle-1")

        var skippedPreRaise = false
        let missing = AXWindowRuntime.resolveAndRaiseHandle(
            resolve: { Optional<String>.none },
            preRaise: { _ in
                skippedPreRaise = true
                return true
            }
        )
        XCTAssertNil(missing)
        XCTAssertFalse(skippedPreRaise)
    }

    func testPerformRaiseWindowActivatesAndSucceedsWhenPreRaiseFailsButPostRaiseSucceeds() async {
        let trace = EventTrace()
        let result = await AXWindowRuntime.performRaiseWindow(
            timeout: 1.0,
            resolve: {
                trace.append("resolve")
                return "electron-window-42"
            },
            preRaise: { handle in
                trace.append("preRaise:\(handle)")
                return false
            },
            activateApp: {
                trace.append("activate")
                return true
            },
            postRaise: { handle in
                trace.append("postRaise:\(handle)")
                return true
            }
        )

        XCTAssertTrue(result)
        XCTAssertEqual(
            trace.events,
            ["resolve", "preRaise:electron-window-42", "activate", "postRaise:electron-window-42"]
        )
    }

    func testPerformRaiseWindowActivatesAndSucceedsWhenPreRaiseTimesOut() async {
        let trace = EventTrace()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }

        let result = await AXWindowRuntime.performRaiseWindow(
            timeout: 1.0,
            preRaiseTimeout: 0.04,
            resolve: {
                trace.append("resolve")
                return "appnap-window-99"
            },
            preRaise: { handle in
                trace.append("preRaise-start:\(handle)")
                _ = gate.wait(timeout: .now() + .seconds(2))
                return false
            },
            activateApp: {
                trace.append("activate")
                return true
            },
            postRaise: { handle in
                trace.append("postRaise:\(handle)")
                return true
            }
        )

        XCTAssertTrue(result)
        XCTAssertEqual(
            trace.events,
            ["resolve", "preRaise-start:appnap-window-99", "activate", "postRaise:appnap-window-99"]
        )
    }

    func testPerformRaiseWindowFailsWhenPostRaiseFailsAfterActivation() async {
        let trace = EventTrace()
        let result = await AXWindowRuntime.performRaiseWindow(
            timeout: 1.0,
            resolve: {
                trace.append("resolve")
                return "window-7"
            },
            preRaise: { handle in
                trace.append("preRaise:\(handle)")
                return false
            },
            activateApp: {
                trace.append("activate")
                return true
            },
            postRaise: { handle in
                trace.append("postRaise:\(handle)")
                return false
            }
        )

        XCTAssertFalse(result)
        XCTAssertEqual(
            trace.events,
            ["resolve", "preRaise:window-7", "activate", "postRaise:window-7"]
        )
    }

    func testPerformRaiseWindowStopsWhenResolveOrActivationFails() async {
        let resolveFailTrace = EventTrace()
        let resolveFailed = await AXWindowRuntime.performRaiseWindow(
            timeout: 1.0,
            resolve: {
                resolveFailTrace.append("resolve:nil")
                return Optional<String>.none
            },
            preRaise: { _ in
                resolveFailTrace.append("preRaise")
                return true
            },
            activateApp: {
                resolveFailTrace.append("activate")
                return true
            },
            postRaise: { _ in
                resolveFailTrace.append("postRaise")
                return true
            }
        )
        XCTAssertFalse(resolveFailed)
        XCTAssertEqual(resolveFailTrace.events, ["resolve:nil"])

        let activateFailTrace = EventTrace()
        let activateFailed = await AXWindowRuntime.performRaiseWindow(
            timeout: 1.0,
            resolve: {
                activateFailTrace.append("resolve")
                return "window-9"
            },
            preRaise: { _ in
                activateFailTrace.append("preRaise")
                return true
            },
            activateApp: {
                activateFailTrace.append("activate:false")
                return false
            },
            postRaise: { _ in
                activateFailTrace.append("postRaise")
                return true
            }
        )
        XCTAssertFalse(activateFailed)
        XCTAssertEqual(activateFailTrace.events, ["resolve", "preRaise", "activate:false"])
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

private final class EventTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ event: String) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
