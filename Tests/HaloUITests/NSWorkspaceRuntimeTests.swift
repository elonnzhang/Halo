import XCTest
@testable import HaloUI

final class NSWorkspaceRuntimeTests: XCTestCase {
    // MARK: - resolvedBundleURL

    func testResolvedBundleURLPrefersExistingOnDiskRunningURLAndShortCircuitsWorkspaceLookup() {
        let runningURL = URL(fileURLWithPath: "/Applications/RelocatedApp.app")
        let fallbackURL = URL(fileURLWithPath: "/Applications/FallbackApp.app")
        var workspaceLookups = 0
        var checkedPaths: [String] = []

        let resolved = NSWorkspaceRuntime.resolvedBundleURL(
            runningURL: runningURL,
            workspaceURL: {
                workspaceLookups += 1
                return fallbackURL
            },
            fileExists: { path in
                checkedPaths.append(path)
                return true
            }
        )

        XCTAssertEqual(resolved, runningURL)
        XCTAssertEqual(workspaceLookups, 0, "Existing on-disk running URL must short-circuit workspace lookup")
        XCTAssertEqual(checkedPaths, [runningURL.path])
    }

    func testResolvedBundleURLFallsBackToWorkspaceWhenRunningURLMissingOnDisk() {
        let staleRunningURL = URL(fileURLWithPath: "/private/var/folders/tmp/OldVersion.app")
        let freshWorkspaceURL = URL(fileURLWithPath: "/Applications/UpdatedApp.app")
        var workspaceLookups = 0

        let resolved = NSWorkspaceRuntime.resolvedBundleURL(
            runningURL: staleRunningURL,
            workspaceURL: {
                workspaceLookups += 1
                return freshWorkspaceURL
            },
            fileExists: { _ in false }
        )

        XCTAssertEqual(resolved, freshWorkspaceURL)
        XCTAssertEqual(workspaceLookups, 1)
    }

    func testResolvedBundleURLFallsBackToWorkspaceWhenRunningURLIsNotFileURL() {
        let nonFileRunningURL = URL(string: "https://example.com/Fake.app")!
        let fallbackURL = URL(fileURLWithPath: "/Applications/RealApp.app")
        var workspaceLookups = 0
        var fileExistsChecks = 0

        let resolved = NSWorkspaceRuntime.resolvedBundleURL(
            runningURL: nonFileRunningURL,
            workspaceURL: {
                workspaceLookups += 1
                return fallbackURL
            },
            fileExists: { _ in
                fileExistsChecks += 1
                return true
            }
        )

        XCTAssertEqual(resolved, fallbackURL)
        XCTAssertEqual(workspaceLookups, 1)
        XCTAssertEqual(fileExistsChecks, 0)
    }

    func testResolvedBundleURLReturnsNilWhenRunningAndWorkspaceURLsAreNil() {
        var workspaceLookups = 0

        let resolved = NSWorkspaceRuntime.resolvedBundleURL(
            runningURL: nil,
            workspaceURL: {
                workspaceLookups += 1
                return nil
            },
            fileExists: { _ in true }
        )

        XCTAssertNil(resolved)
        XCTAssertEqual(workspaceLookups, 1)
    }

    func testOpenTimeoutDefaultIsPositiveAndFinite() {
        XCTAssertEqual(NSWorkspaceRuntime.openTimeout, 15.0, accuracy: 1e-9)
        XCTAssertTrue(NSWorkspaceRuntime.openTimeout.isFinite)
        XCTAssertGreaterThan(NSWorkspaceRuntime.openTimeout, 0)
    }

    func testOpenAndAwaitPassesThroughTrueAndFalseCallbacks() async {
        let asyncTrue = await NSWorkspaceRuntime.openAndAwait(timeout: 1.0) { finish in
            DispatchQueue.global(qos: .userInitiated).async {
                finish(true)
            }
        }
        XCTAssertTrue(asyncTrue)

        let asyncFalse = await NSWorkspaceRuntime.openAndAwait(timeout: 1.0) { finish in
            DispatchQueue.global(qos: .userInitiated).async {
                finish(false)
            }
        }
        XCTAssertFalse(asyncFalse)

        let syncTrue = await NSWorkspaceRuntime.openAndAwait(timeout: 1.0) { finish in
            finish(true)
        }
        XCTAssertTrue(syncTrue)

        let syncFalse = await NSWorkspaceRuntime.openAndAwait(timeout: 1.0) { finish in
            finish(false)
        }
        XCTAssertFalse(syncFalse)
    }

    func testOpenAndAwaitPreCancelledReturnsFalseWithoutInvokingOpen() async {
        let invoked = LockedFlag()
        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return await NSWorkspaceRuntime.openAndAwait(timeout: 2.0) { finish in
                invoked.setTrue()
                finish(true)
            }
        }
        task.cancel()
        let result = await task.value

        XCTAssertFalse(result)
        XCTAssertFalse(invoked.value, "Pre-cancelled openAndAwait must not invoke open")
    }

    func testOpenAndAwaitMidFlightCancellationWakesImmediatelyAndIgnoresLateCallback() async {
        let savedFinish = CallbackBox()
        let (startedStream, signalStarted) = makeSignalStream()

        let task = Task {
            await NSWorkspaceRuntime.openAndAwait(timeout: 5.0) { finish in
                savedFinish.store(finish)
                signalStarted.yield()
                signalStarted.finish()
            }
        }

        for await _ in startedStream { break }

        let start = ContinuousClock.now
        task.cancel()
        let result = await task.value
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))

        // Invoking the captured callback after cancellation must be a safe no-op
        // (no crash or double-resume).
        savedFinish.invoke(true)
        savedFinish.invoke(false)
    }

    func testOpenAndAwaitHungCallbackTimesOutAndIgnoresLateCallback() async {
        let savedFinish = CallbackBox()

        let start = ContinuousClock.now
        let result = await NSWorkspaceRuntime.openAndAwait(timeout: 0.05) { finish in
            savedFinish.store(finish)
            // Intentionally never invoke `finish` before the deadline.
        }
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))

        // Late callback after timeout must be safely ignored.
        savedFinish.invoke(true)
    }

    func testOpenAndAwaitRejectsNonPositiveAndNonFiniteTimeoutsWithoutInvokingOpen() async {
        let invoked = LockedFlag()
        let invalidTimeouts: [TimeInterval] = [0, -1.0, .nan, .infinity, -.infinity]

        for timeout in invalidTimeouts {
            let result = await NSWorkspaceRuntime.openAndAwait(timeout: timeout) { finish in
                invoked.setTrue()
                finish(true)
            }
            XCTAssertFalse(result, "Expected false for invalid timeout \(timeout)")
        }
        XCTAssertFalse(invoked.value, "Invalid timeouts must not invoke open")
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

private final class CallbackBox: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (@Sendable (Bool) -> Void)?

    func store(_ callback: @escaping @Sendable (Bool) -> Void) {
        lock.lock()
        self.callback = callback
        lock.unlock()
    }

    func invoke(_ value: Bool) {
        lock.lock()
        let fn = callback
        lock.unlock()
        fn?(value)
    }
}
