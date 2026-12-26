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
}

private final class StubRuntime: AppRuntime, @unchecked Sendable {
    var running: [String] = []
    var activated: [String] = []
    var launched: [String] = []
    /// When nil, all bundle IDs launch successfully. When set, only IDs in the set launch.
    var launchSucceedsFor: Set<String>? = nil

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
}
