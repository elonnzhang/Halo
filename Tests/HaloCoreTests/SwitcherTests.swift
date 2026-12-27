import XCTest
@testable import HaloCore

final class SwitcherTests: XCTestCase {
    func test_switchTo_activatesRunningApp_whenPresent() {
        let runtime = StubRuntime()
        runtime.running = ["com.apple.Safari"]
        let switcher = Switcher(runtime: runtime)

        let outcome = switcher.switchTo(bundleID: "com.apple.Safari")

        XCTAssertEqual(outcome, .activated)
        XCTAssertEqual(runtime.activated, ["com.apple.Safari"])
        XCTAssertEqual(runtime.launched, [])
    }

    func test_switchTo_launchesApp_whenNotRunning() {
        let runtime = StubRuntime()
        runtime.running = []
        let switcher = Switcher(runtime: runtime)

        let outcome = switcher.switchTo(bundleID: "com.apple.Notes")

        XCTAssertEqual(outcome, .launched)
        XCTAssertEqual(runtime.activated, [])
        XCTAssertEqual(runtime.launched, ["com.apple.Notes"])
    }

    func test_switchTo_returnsFailed_whenLaunchUnavailable() {
        let runtime = StubRuntime()
        runtime.running = []
        runtime.launchSucceedsFor = []
        let switcher = Switcher(runtime: runtime)

        let outcome = switcher.switchTo(bundleID: "com.nonexistent.app")

        XCTAssertEqual(outcome, .failed)
    }

    func test_launchScene_dedupesSkipsRunningAndReportsLaunchedAndFailed() async {
        let runtime = StubRuntime()
        runtime.running = ["com.apple.Safari", "com.apple.Mail"]
        runtime.launchSucceedsFor = ["com.apple.Terminal", "com.microsoft.VSCode"]
        let switcher = Switcher(runtime: runtime)

        let summary = await switcher.launchScene(bundleIDs: [
            "",
            "   ",
            "com.apple.Safari",
            "com.apple.Terminal",
            "com.apple.Safari",
            "com.missing.Broken",
            "com.microsoft.VSCode",
            "com.apple.Terminal",
            "com.apple.Mail",
            "com.missing.Broken",
        ])

        XCTAssertEqual(
            summary,
            SceneLaunchSummary(
                launched: ["com.apple.Terminal", "com.microsoft.VSCode"],
                alreadyRunning: ["com.apple.Safari", "com.apple.Mail"],
                failed: ["com.missing.Broken"]
            )
        )
        // Running apps are never activated or relaunched.
        XCTAssertEqual(runtime.activated, [])
        XCTAssertEqual(runtime.launched, ["com.apple.Terminal", "com.microsoft.VSCode"])
    }

    func test_launchScene_emptyOrWhitespaceOnly_isNoOp() async {
        let runtime = StubRuntime()
        let switcher = Switcher(runtime: runtime)

        let summary = await switcher.launchScene(bundleIDs: ["", "  \n\t "])

        XCTAssertEqual(summary, SceneLaunchSummary())
        XCTAssertEqual(runtime.activated, [])
        XCTAssertEqual(runtime.launched, [])
    }

    func test_switchToAndSwitchToAsync_trimBundleIDAndRejectBlank() async {
        let runtime = StubRuntime()
        runtime.running = ["com.apple.Safari"]
        let switcher = Switcher(runtime: runtime)

        // Blank bundle IDs fail immediately without calling runtime.
        for blank in ["", "   ", "\n\t "] {
            XCTAssertEqual(switcher.switchTo(bundleID: blank), .failed)
            let asyncOutcome = await switcher.switchToAsync(bundleID: blank)
            XCTAssertEqual(asyncOutcome, .failed)
        }
        XCTAssertTrue(runtime.activated.isEmpty)
        XCTAssertTrue(runtime.launched.isEmpty)

        // Untrimmed bundle IDs are trimmed before activation/launch.
        XCTAssertEqual(switcher.switchTo(bundleID: "  com.apple.Safari\n"), .activated)
        XCTAssertEqual(runtime.activated, ["com.apple.Safari"])

        let asyncLaunch = await switcher.switchToAsync(bundleID: " \tcom.apple.Notes  ")
        XCTAssertEqual(asyncLaunch, .launched)
        XCTAssertEqual(runtime.launched, ["com.apple.Notes"])
    }

    func test_switchToAsync_returnsFailedWhenAsyncRuntimeFails_despiteOptimisticSyncSuccess() async {
        let runtime = StubRuntime()
        runtime.running = ["com.apple.Safari"]
        // Synchronous activate/launch optimistically succeed (like NSWorkspaceRuntime.openOptimistic),
        // while async activateAsync/launchAsync fail (corrupt/quarantined/exited mid-commit).
        runtime.asyncActivateSucceedsFor = []
        runtime.asyncLaunchSucceedsFor = []
        let switcher = Switcher(runtime: runtime)

        XCTAssertEqual(switcher.switchTo(bundleID: "com.apple.Safari"), .activated)
        XCTAssertEqual(switcher.switchTo(bundleID: "com.apple.Notes"), .launched)

        let asyncActivate = await switcher.switchToAsync(bundleID: "com.apple.Safari")
        XCTAssertEqual(asyncActivate, .failed)
        XCTAssertEqual(runtime.asyncActivated, [])

        let asyncLaunch = await switcher.switchToAsync(bundleID: "com.apple.Notes")
        XCTAssertEqual(asyncLaunch, .failed)
        XCTAssertEqual(runtime.asyncLaunched, [])

        // When async succeeds, switchToAsync reports .activated / .launched.
        runtime.asyncActivateSucceedsFor = ["com.apple.Safari"]
        runtime.asyncLaunchSucceedsFor = ["com.apple.Notes"]

        let asyncActivateOK = await switcher.switchToAsync(bundleID: "com.apple.Safari")
        XCTAssertEqual(asyncActivateOK, .activated)
        XCTAssertEqual(runtime.asyncActivated, ["com.apple.Safari"])

        let asyncLaunchOK = await switcher.switchToAsync(bundleID: "com.apple.Notes")
        XCTAssertEqual(asyncLaunchOK, .launched)
        XCTAssertEqual(runtime.asyncLaunched, ["com.apple.Notes"])
    }

    func test_sceneLaunchSummary_shouldRestorePreviousFront() async {
        // Pure summary invariant: restore focus iff zero apps were newly launched.
        XCTAssertTrue(SceneLaunchSummary().shouldRestorePreviousFront)
        XCTAssertTrue(SceneLaunchSummary(alreadyRunning: ["com.apple.Safari"]).shouldRestorePreviousFront)
        XCTAssertTrue(SceneLaunchSummary(failed: ["com.missing.App"]).shouldRestorePreviousFront)
        XCTAssertTrue(SceneLaunchSummary(alreadyRunning: ["com.apple.Safari"], failed: ["com.missing.App"]).shouldRestorePreviousFront)
        XCTAssertFalse(SceneLaunchSummary(launched: ["com.apple.Notes"]).shouldRestorePreviousFront)
        XCTAssertFalse(SceneLaunchSummary(launched: ["com.apple.Notes"], alreadyRunning: ["com.apple.Safari"], failed: ["com.missing.App"]).shouldRestorePreviousFront)

        // End-to-end via launchScene: all already running → restore focus.
        let runtime = StubRuntime()
        runtime.running = ["com.apple.Safari", "com.apple.Mail"]
        runtime.launchSucceedsFor = ["com.apple.Notes"]
        let switcher = Switcher(runtime: runtime)

        let allRunning = await switcher.launchScene(bundleIDs: ["com.apple.Safari", "com.apple.Mail"])
        XCTAssertTrue(allRunning.shouldRestorePreviousFront)

        let allFailed = await switcher.launchScene(bundleIDs: ["com.missing.Broken"])
        XCTAssertTrue(allFailed.shouldRestorePreviousFront)

        let oneLaunched = await switcher.launchScene(bundleIDs: ["com.apple.Safari", "com.apple.Notes"])
        XCTAssertFalse(oneLaunched.shouldRestorePreviousFront)
    }

    func test_launchScene_preCancelledTask_doesNotQueryOrLaunch() async {
        let runtime = SuspendableLaunchRuntime(firstLaunchResult: true)
        let switcher = Switcher(runtime: runtime)
        let startGate = AsyncSignal()

        let task = Task {
            await startGate.wait()
            return await switcher.launchScene(bundleIDs: [
                "com.apple.Safari",
                "com.apple.Notes",
                "com.apple.Terminal",
            ])
        }

        task.cancel()
        await startGate.signal()

        let summary = await task.value
        XCTAssertEqual(summary, SceneLaunchSummary())
        XCTAssertEqual(runtime.recordedIsRunningCalls, [])
        XCTAssertEqual(runtime.recordedLaunchAsyncCalls, [])
    }

    func test_launchScene_midFlightCancellation_stopsBeforeSubsequentAppsWithoutRecordingFailure() async {
        // Case 1: app #1's launchAsync returns false when cancelled mid-flight.
        do {
            let runtime = SuspendableLaunchRuntime(firstLaunchResult: false)
            let switcher = Switcher(runtime: runtime)

            let task = Task {
                await switcher.launchScene(bundleIDs: [
                    "com.test.App1",
                    "com.test.App2",
                    "com.test.App3",
                ])
            }

            await runtime.enteredFirstLaunch.wait()
            task.cancel()
            await runtime.releaseFirstLaunch.signal()

            let summary = await task.value
            XCTAssertEqual(summary, SceneLaunchSummary())
            XCTAssertTrue(summary.failed.isEmpty)
            XCTAssertEqual(runtime.recordedIsRunningCalls, ["com.test.App1"])
            XCTAssertEqual(runtime.recordedLaunchAsyncCalls, ["com.test.App1"])
        }

        // Case 2: app #1's launchAsync returns true right as cancellation hits.
        do {
            let runtime = SuspendableLaunchRuntime(firstLaunchResult: true)
            let switcher = Switcher(runtime: runtime)

            let task = Task {
                await switcher.launchScene(bundleIDs: [
                    "com.test.App1",
                    "com.test.App2",
                    "com.test.App3",
                ])
            }

            await runtime.enteredFirstLaunch.wait()
            task.cancel()
            await runtime.releaseFirstLaunch.signal()

            let summary = await task.value
            XCTAssertEqual(
                summary,
                SceneLaunchSummary(
                    launched: ["com.test.App1"],
                    alreadyRunning: [],
                    failed: []
                )
            )
            XCTAssertTrue(summary.failed.isEmpty)
            XCTAssertEqual(runtime.recordedIsRunningCalls, ["com.test.App1"])
            XCTAssertEqual(runtime.recordedLaunchAsyncCalls, ["com.test.App1"])
        }
    }
}

private actor AsyncSignal {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func signal() {
        signaled = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

private final class SuspendableLaunchRuntime: AppRuntime, @unchecked Sendable {
    private let lock = NSLock()
    private let firstLaunchResult: Bool
    private var _isRunningCalls: [String] = []
    private var _launchAsyncCalls: [String] = []

    let enteredFirstLaunch = AsyncSignal()
    let releaseFirstLaunch = AsyncSignal()

    init(firstLaunchResult: Bool) {
        self.firstLaunchResult = firstLaunchResult
    }

    var recordedIsRunningCalls: [String] {
        lock.withLock { _isRunningCalls }
    }

    var recordedLaunchAsyncCalls: [String] {
        lock.withLock { _launchAsyncCalls }
    }

    func isRunning(bundleID: String) -> Bool {
        lock.withLock { _isRunningCalls.append(bundleID) }
        return false
    }

    func activate(bundleID: String) -> Bool { true }
    func launch(bundleID: String) -> Bool { firstLaunchResult }

    func launchAsync(bundleID: String) async -> Bool {
        let isFirst = lock.withLock {
            _launchAsyncCalls.append(bundleID)
            return _launchAsyncCalls.count == 1
        }
        if isFirst {
            await enteredFirstLaunch.signal()
            await releaseFirstLaunch.wait()
            return firstLaunchResult
        }
        return true
    }
}

private final class StubRuntime: AppRuntime, @unchecked Sendable {
    var running: [String] = []
    var activated: [String] = []
    var launched: [String] = []
    var asyncActivated: [String] = []
    var asyncLaunched: [String] = []
    /// When nil, all bundle IDs launch successfully. When set, only IDs in the set launch.
    var launchSucceedsFor: Set<String>? = nil
    /// When set, overrides async activate success independently of sync `activate`.
    var asyncActivateSucceedsFor: Set<String>? = nil
    /// When set, overrides async launch success independently of sync `launch`.
    var asyncLaunchSucceedsFor: Set<String>? = nil

    func isRunning(bundleID: String) -> Bool { running.contains(bundleID) }

    func activate(bundleID: String) -> Bool {
        activated.append(bundleID)
        return true
    }

    func launch(bundleID: String) -> Bool {
        if let allowed = launchSucceedsFor, !allowed.contains(bundleID) { return false }
        launched.append(bundleID)
        return true
    }

    func activateAsync(bundleID: String) async -> Bool {
        if let allowed = asyncActivateSucceedsFor {
            guard allowed.contains(bundleID) else { return false }
            asyncActivated.append(bundleID)
            return true
        }
        return activate(bundleID: bundleID)
    }

    func launchAsync(bundleID: String) async -> Bool {
        if let allowed = asyncLaunchSucceedsFor {
            guard allowed.contains(bundleID) else { return false }
            asyncLaunched.append(bundleID)
            return true
        }
        return launch(bundleID: bundleID)
    }
}
