import AppKit
@preconcurrency import ApplicationServices
import XCTest
import HaloCore
@testable import HaloUI

final class AXRuntimeTests: XCTestCase {
    // MARK: - FullScreenToggler PID guards

    func testFullScreenTogglerRejectsNonPositivePIDsSafely() async {
        XCTAssertFalse(FullScreenToggler.isFullscreen(forPID: 0))
        XCTAssertFalse(FullScreenToggler.isFullscreen(forPID: -1))
        XCTAssertFalse(FullScreenToggler.toggle(forPID: 0))
        XCTAssertFalse(FullScreenToggler.toggle(forPID: -1))
        FullScreenToggler.toggleAsync(forPID: 0)
        FullScreenToggler.toggleAsync(forPID: -1)

        let zeroAsync = await FullScreenToggler.isFullscreenAsync(forPID: 0)
        let negativeAsync = await FullScreenToggler.isFullscreenAsync(forPID: -1)
        XCTAssertFalse(zeroAsync)
        XCTAssertFalse(negativeAsync)
    }

    func testFullScreenTogglerRejectsSelfPIDAndAllowsExternalPositivePIDs() async {
        let selfPID = ProcessInfo.processInfo.processIdentifier

        // Pure helper matrix: non-positive and self PIDs rejected; external positive PIDs allowed.
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(0, selfPID: 4242))
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(-1, selfPID: 4242))
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(4242, selfPID: 4242))
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(selfPID))
        XCTAssertTrue(FullScreenToggler.isAllowedTargetPID(4243, selfPID: 4242))
        XCTAssertTrue(FullScreenToggler.isAllowedTargetPID(1, selfPID: 0))
        XCTAssertTrue(FullScreenToggler.isAllowedTargetPID(1, selfPID: -1))
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(0, selfPID: 0))
        XCTAssertFalse(FullScreenToggler.isAllowedTargetPID(-1, selfPID: -1))

        // Live entry points immediately reject Halo's own PID without touching AX.
        XCTAssertFalse(FullScreenToggler.isFullscreen(forPID: selfPID))
        XCTAssertFalse(FullScreenToggler.toggle(forPID: selfPID))
        let selfAsync = await FullScreenToggler.isFullscreenAsync(forPID: selfPID)
        XCTAssertFalse(selfAsync)
        FullScreenToggler.toggleAsync(forPID: selfPID)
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

    // MARK: - FullScreenToggler.resolveWithFallback

    func testFullScreenResolveWithFallbackShortCircuitsMainWhenFocusedSucceeds() {
        var mainCalled = false
        var attempted: [String] = []
        let result: Bool? = FullScreenToggler.resolveWithFallback(
            focused: { "focused-window" },
            main: {
                mainCalled = true
                return "main-window"
            },
            isSameWindow: ==,
            attempt: { window in
                attempted.append(window)
                return false
            }
        )
        XCTAssertEqual(result, false)
        XCTAssertFalse(mainCalled)
        XCTAssertEqual(attempted, ["focused-window"])
    }

    func testFullScreenResolveWithFallbackFallsBackToMainWhenFocusedIsUnsupported() {
        var mainCallCount = 0
        var attempted: [String] = []
        let result: Bool? = FullScreenToggler.resolveWithFallback(
            focused: { "inspector-panel" },
            main: {
                mainCallCount += 1
                return "main-window"
            },
            isSameWindow: ==,
            attempt: { window in
                attempted.append(window)
                return window == "main-window" ? true : nil
            }
        )
        XCTAssertEqual(result, true)
        XCTAssertEqual(mainCallCount, 1)
        XCTAssertEqual(attempted, ["inspector-panel", "main-window"])
    }

    func testFullScreenResolveWithFallbackFallsBackToMainWhenFocusedIsNil() {
        var mainCallCount = 0
        var attempted: [String] = []
        let result: Bool? = FullScreenToggler.resolveWithFallback(
            focused: { Optional<String>.none },
            main: {
                mainCallCount += 1
                return "main-window"
            },
            isSameWindow: ==,
            attempt: { window in
                attempted.append(window)
                return true
            }
        )
        XCTAssertEqual(result, true)
        XCTAssertEqual(mainCallCount, 1)
        XCTAssertEqual(attempted, ["main-window"])
    }

    func testFullScreenResolveWithFallbackDoesNotRetrySameWindowTwice() {
        var mainCallCount = 0
        var attempted: [String] = []
        let result: Bool? = FullScreenToggler.resolveWithFallback(
            focused: { "same-window" },
            main: {
                mainCallCount += 1
                return "same-window"
            },
            isSameWindow: ==,
            attempt: { window in
                attempted.append(window)
                return nil
            }
        )
        XCTAssertNil(result)
        XCTAssertEqual(mainCallCount, 1)
        XCTAssertEqual(attempted, ["same-window"])
    }

    func testFullScreenResolveWithFallbackReturnsNilWhenBothWindowsUnsupported() {
        var mainCallCount = 0
        var attempted: [String] = []
        let result: Bool? = FullScreenToggler.resolveWithFallback(
            focused: { "sheet-window" },
            main: {
                mainCallCount += 1
                return "main-window"
            },
            isSameWindow: ==,
            attempt: { window in
                attempted.append(window)
                return nil
            }
        )
        XCTAssertNil(result)
        XCTAssertEqual(mainCallCount, 1)
        XCTAssertEqual(attempted, ["sheet-window", "main-window"])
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

    // MARK: - NSWorkspaceActionRuntime.isPlainDirectory & openFolder

    func testIsPlainDirectoryAcceptsPlainDirAndSymlinkAndRejectsBundlesFilesMissingAndNonFileURLs() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent(
            "halo-openfolder-test-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // (a) Real plain directory -> true
        let plainDir = tempRoot.appendingPathComponent("PlainFolder", isDirectory: true)
        try fm.createDirectory(at: plainDir, withIntermediateDirectories: true)
        XCTAssertTrue(NSWorkspaceActionRuntime.isPlainDirectory(at: plainDir))

        // (b) Symlink to plain directory -> true
        let dirSymlink = tempRoot.appendingPathComponent("LinkToPlainFolder")
        try fm.createSymbolicLink(at: dirSymlink, withDestinationURL: plainDir)
        XCTAssertTrue(NSWorkspaceActionRuntime.isPlainDirectory(at: dirSymlink))

        // (c) Regular file & .command executable file (plus symlink to file) -> false
        let regularFile = tempRoot.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: regularFile)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: regularFile))

        let commandScript = tempRoot.appendingPathComponent("run.command")
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: commandScript)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: commandScript.path)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: commandScript))

        let fileSymlink = tempRoot.appendingPathComponent("LinkToCommand")
        try fm.createSymbolicLink(at: fileSymlink, withDestinationURL: commandScript)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: fileSymlink))

        // (d) .app bundle directory (real system app & synthetic .app bundle + symlink) -> false
        let syntheticApp = tempRoot.appendingPathComponent("FakeTool.app", isDirectory: true)
        try fm.createDirectory(at: syntheticApp, withIntermediateDirectories: true)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: syntheticApp))

        let appSymlink = tempRoot.appendingPathComponent("LinkToApp")
        try fm.createSymbolicLink(at: appSymlink, withDestinationURL: syntheticApp)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: appSymlink))

        let calculatorURL = URL(fileURLWithPath: "/System/Applications/Calculator.app", isDirectory: true)
        if fm.fileExists(atPath: calculatorURL.path) {
            XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: calculatorURL))
        }

        // (e) Non-.app macOS package bundles (.rtfd, .workflow) -> false
        let rtfdBundle = tempRoot.appendingPathComponent("Sample.rtfd", isDirectory: true)
        try fm.createDirectory(at: rtfdBundle, withIntermediateDirectories: true)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: rtfdBundle))

        let workflowBundle = tempRoot.appendingPathComponent("Sample.workflow", isDirectory: true)
        try fm.createDirectory(at: workflowBundle, withIntermediateDirectories: true)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: workflowBundle))

        // (f) Symlink loop (loopA -> loopB -> loopA) -> false
        let loopA = tempRoot.appendingPathComponent("loopA")
        let loopB = tempRoot.appendingPathComponent("loopB")
        try fm.createSymbolicLink(at: loopA, withDestinationURL: loopB)
        try fm.createSymbolicLink(at: loopB, withDestinationURL: loopA)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: loopA))

        // (g) End-to-end ActionExecutor.folderURL with `..` traversal into a .app bundle -> false
        let traversalPayload = "\(plainDir.path)/../FakeTool.app"
        let traversalURL = try XCTUnwrap(ActionExecutor.folderURL(from: traversalPayload))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: traversalURL))

        // (h) Nonexistent path & broken symlink -> false
        let missing = tempRoot.appendingPathComponent("DoesNotExist", isDirectory: true)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: missing))

        let brokenSymlink = tempRoot.appendingPathComponent("BrokenLink")
        try fm.createSymbolicLink(at: brokenSymlink, withDestinationURL: missing)
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: brokenSymlink))

        // (i) Non-file URL -> false
        let webURL = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(at: webURL))

        // Live runtime `openFolder` blocks non-plain-directory targets before NSWorkspace.open.
        let runtime = NSWorkspaceActionRuntime()
        XCTAssertFalse(runtime.openFolder(commandScript))
        XCTAssertFalse(runtime.openFolder(syntheticApp))
        XCTAssertFalse(runtime.openFolder(rtfdBundle))
        XCTAssertFalse(runtime.openFolder(workflowBundle))
        XCTAssertFalse(runtime.openFolder(loopA))
        XCTAssertFalse(runtime.openFolder(traversalURL))
        XCTAssertFalse(runtime.openFolder(missing))
        XCTAssertFalse(runtime.openFolder(webURL))
    }

    func testConfigDoctorWithNSWorkspacePlainDirectoryFlagsFilesPackagesDanglingAndMissing() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent(
            "halo-doctor-plaindir-test-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let plainDir = tempRoot.appendingPathComponent("Projects", isDirectory: true)
        try fm.createDirectory(at: plainDir, withIntermediateDirectories: true)

        // Direct `isPlainDirectory(atPath:)` guardrails: require absolute path without control chars.
        XCTAssertTrue(NSWorkspaceActionRuntime.isPlainDirectory(atPath: plainDir.path))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: ""))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: "   "))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: "."))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: "~/"))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: "\(plainDir.path)\0ignored"))
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: "\(plainDir.path)\n"))
        let relativeExistingDir: String = {
            let entries = (try? fm.contentsOfDirectory(atPath: fm.currentDirectoryPath)) ?? []
            if let dirName = entries.first(where: { entry in
                var isDir: ObjCBool = false
                let fullPath = (fm.currentDirectoryPath as NSString).appendingPathComponent(entry)
                return fm.fileExists(atPath: fullPath, isDirectory: &isDir) && isDir.boolValue
            }) {
                return dirName
            }
            return "../\(URL(fileURLWithPath: fm.currentDirectoryPath).lastPathComponent)"
        }()
        XCTAssertFalse(NSWorkspaceActionRuntime.isPlainDirectory(atPath: relativeExistingDir))

        let dirSymlink = tempRoot.appendingPathComponent("ProjectsLink")
        try fm.createSymbolicLink(at: dirSymlink, withDestinationURL: plainDir)

        let regularFile = tempRoot.appendingPathComponent("readme.txt")
        try Data("hi".utf8).write(to: regularFile)

        let appBundle = tempRoot.appendingPathComponent("Sample.app", isDirectory: true)
        try fm.createDirectory(at: appBundle, withIntermediateDirectories: true)

        let appSymlink = tempRoot.appendingPathComponent("SampleAppLink")
        try fm.createSymbolicLink(at: appSymlink, withDestinationURL: appBundle)

        let missingPath = tempRoot.appendingPathComponent("MissingFolder", isDirectory: true)
        let danglingSymlink = tempRoot.appendingPathComponent("DanglingLink")
        try fm.createSymbolicLink(at: danglingSymlink, withDestinationURL: missingPath)

        let bundleID = "com.example.finder"
        let healthyActions = [
            HaloAction(label: "Plain Dir", kind: .openFolder, payload: plainDir.path, sfSymbol: "folder.fill"),
            HaloAction(label: "Dir Symlink", kind: .openFolder, payload: dirSymlink.path, sfSymbol: "folder.fill"),
        ]

        let healthyReport = ConfigDoctor.diagnose(
            profiles: [],
            actions: [bundleID: healthyActions],
            whitelist: [],
            isAppInstalled: { $0 == bundleID },
            doesPathExist: { NSWorkspaceActionRuntime.isPlainDirectory(atPath: $0) }
        )
        XCTAssertTrue(healthyReport.findings.isEmpty, "Plain directory and symlink to plain directory should be healthy")

        let fileAction = HaloAction(label: "Regular File", kind: .openFolder, payload: regularFile.path, sfSymbol: "folder.fill")
        let appAction = HaloAction(label: "App Bundle", kind: .openFolder, payload: appBundle.path, sfSymbol: "folder.fill")
        let appLinkAction = HaloAction(label: "App Symlink", kind: .openFolder, payload: appSymlink.path, sfSymbol: "folder.fill")
        let danglingAction = HaloAction(label: "Dangling Symlink", kind: .openFolder, payload: danglingSymlink.path, sfSymbol: "folder.fill")
        let missingAction = HaloAction(label: "Missing Path", kind: .openFolder, payload: missingPath.path, sfSymbol: "folder.fill")
        let brokenActions = [fileAction, appAction, appLinkAction, danglingAction, missingAction]

        let brokenReport = ConfigDoctor.diagnose(
            profiles: [],
            actions: [bundleID: healthyActions + brokenActions],
            whitelist: [],
            isAppInstalled: { $0 == bundleID },
            doesPathExist: { NSWorkspaceActionRuntime.isPlainDirectory(atPath: $0) }
        )

        let expectedFindings = brokenActions.map { action in
            ConfigDoctorFinding.brokenActionPayload(
                bundleID: bundleID,
                actionID: action.id,
                actionLabel: action.label,
                kind: .openFolder
            )
        }
        XCTAssertEqual(brokenReport.findings, expectedFindings)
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

    func testExecuteAppleScriptAsyncDefaultTimeoutIsPositiveAndFinite() {
        XCTAssertEqual(NSWorkspaceActionRuntime.appleScriptTimeout, 15.0, accuracy: 1e-9)
        XCTAssertTrue(NSWorkspaceActionRuntime.appleScriptTimeout.isFinite)
        XCTAssertGreaterThan(NSWorkspaceActionRuntime.appleScriptTimeout, 0)
    }

    func testExecuteAppleScriptAsyncTimesOutOnBlockingWorkAndIgnoresLateReturn() async {
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }

        let start = ContinuousClock.now
        let result = await NSWorkspaceActionRuntime.executeAppleScriptAsync(
            "delay 60",
            timeout: 0.05
        ) { _ in
            _ = blocker.wait(timeout: .now() + 5.0)
            return true
        }
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))

        // Unblock and drain the serial AppleScript queue with a sentinel so any
        // late `gate.resume(returning: true)` completes safely before teardown
        // without risking a hang if the 50 ms timeout won the scheduling race.
        blocker.signal()
        let drained = await NSWorkspaceActionRuntime.executeAppleScriptAsync(
            "return 1",
            timeout: 2.0
        ) { _ in true }
        XCTAssertTrue(drained)
    }

    func testExecuteAppleScriptAsyncMidFlightCancellationReturnsPromptlyAndSkipsQueuedWork() async {
        let blocker = DispatchSemaphore(value: 0)
        let (startedStream, signalStarted) = makeSignalStream()
        let (finishedStream, signalFinished) = makeSignalStream()
        let queuedExecuted = LockedFlag()
        defer { blocker.signal() }

        let runningTask = Task {
            await NSWorkspaceActionRuntime.executeAppleScriptAsync(
                "return 1",
                timeout: 5.0
            ) { _ in
                signalStarted.yield()
                signalStarted.finish()
                _ = blocker.wait(timeout: .now() + 5.0)
                signalFinished.yield()
                signalFinished.finish()
                return true
            }
        }

        // Wait until `runningTask` is actively occupying the serial AppleScript queue.
        for await _ in startedStream { break }

        // Enqueue a second task behind `runningTask` on the serial queue.
        let queuedTask = Task {
            await NSWorkspaceActionRuntime.executeAppleScriptAsync(
                "return 2",
                timeout: 5.0
            ) { _ in
                queuedExecuted.setTrue()
                return true
            }
        }

        // Give `queuedTask` a brief moment to enqueue onto the serial queue.
        try? await Task.sleep(for: .milliseconds(30))

        let cancelQueuedStart = ContinuousClock.now
        queuedTask.cancel()
        let queuedResult = await queuedTask.value
        let cancelQueuedElapsed = cancelQueuedStart.duration(to: .now)
        XCTAssertFalse(queuedResult)
        XCTAssertLessThan(cancelQueuedElapsed, .milliseconds(500))

        let cancelRunningStart = ContinuousClock.now
        runningTask.cancel()
        let runningResult = await runningTask.value
        let cancelRunningElapsed = cancelRunningStart.duration(to: .now)
        XCTAssertFalse(runningResult)
        XCTAssertLessThan(cancelRunningElapsed, .milliseconds(500))

        // Unblock the running worker and drain the serial queue with a sentinel
        // so `queuedTask`'s skipped block has definitely run its guard check.
        blocker.signal()
        for await _ in finishedStream { break }
        let drained = await NSWorkspaceActionRuntime.executeAppleScriptAsync(
            "return 3",
            timeout: 2.0
        ) { _ in true }
        XCTAssertTrue(drained)
        XCTAssertFalse(queuedExecuted.value, "Cancelled queued AppleScript work must be skipped")
    }

    func testExecuteAppleScriptAsyncRejectsInvalidTimeoutsWithoutExecuting() async {
        let executed = LockedFlag()
        let invalidTimeouts: [TimeInterval] = [0, -1.0, .nan, .infinity, -.infinity]

        for timeout in invalidTimeouts {
            let result = await NSWorkspaceActionRuntime.executeAppleScriptAsync(
                "return 1",
                timeout: timeout
            ) { _ in
                executed.setTrue()
                return true
            }
            XCTAssertFalse(result, "Expected false for invalid timeout \(timeout)")
        }
        XCTAssertFalse(executed.value, "Invalid timeouts must not invoke execute")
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

    func testPerformRaiseWindowSkipsActivationAndPostRaiseWhenCancelledDuringPreRaise() async {
        let trace = EventTrace()
        let blocker = DispatchSemaphore(value: 0)
        defer { blocker.signal() }
        let (startedStream, signalStarted) = makeSignalStream()

        let task = Task {
            await AXWindowRuntime.performRaiseWindow(
                timeout: 2.0,
                preRaiseTimeout: 2.0,
                resolve: {
                    trace.append("resolve")
                    return "window-cancel-pre"
                },
                preRaise: { handle in
                    trace.append("preRaise-start:\(handle)")
                    signalStarted.yield()
                    signalStarted.finish()
                    _ = blocker.wait(timeout: .now() + .seconds(5))
                    return true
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
        }

        for await _ in startedStream { break }

        let start = ContinuousClock.now
        task.cancel()
        let result = await task.value
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))
        XCTAssertEqual(trace.events, ["resolve", "preRaise-start:window-cancel-pre"])
    }

    func testPerformRaiseWindowSkipsPostRaiseWhenCancelledDuringActivation() async {
        let trace = EventTrace()
        let (activatedStream, signalActivated) = makeSignalStream()
        let (resumeStream, signalResume) = makeSignalStream()

        let task = Task {
            await AXWindowRuntime.performRaiseWindow(
                timeout: 2.0,
                resolve: {
                    trace.append("resolve")
                    return "window-cancel-activate"
                },
                preRaise: { handle in
                    trace.append("preRaise:\(handle)")
                    return true
                },
                activateApp: {
                    trace.append("activate-start")
                    signalActivated.yield()
                    signalActivated.finish()
                    for await _ in resumeStream { break }
                    return true
                },
                postRaise: { handle in
                    trace.append("postRaise:\(handle)")
                    return true
                }
            )
        }

        for await _ in activatedStream { break }
        task.cancel()
        signalResume.yield()
        signalResume.finish()

        let result = await task.value
        XCTAssertFalse(result)
        XCTAssertEqual(trace.events, ["resolve", "preRaise:window-cancel-activate", "activate-start"])
    }

    func testPerformRaiseWindowPropagatesCancellationDuringResolve() async {
        let trace = EventTrace()
        let resolveObservedCancel = LockedFlag()
        let resolveDone = DispatchSemaphore(value: 0)
        let (startedStream, signalStarted) = makeSignalStream()

        let task = Task {
            await AXWindowRuntime.performRaiseWindow(
                timeout: 2.0,
                resolve: { isCancelled in
                    trace.append("resolve-start")
                    signalStarted.yield()
                    signalStarted.finish()
                    let deadline = Date().addingTimeInterval(1.0)
                    while !isCancelled() && Date() < deadline {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                    if isCancelled() {
                        resolveObservedCancel.setTrue()
                    }
                    resolveDone.signal()
                    return "late-window-handle"
                },
                preRaise: { handle in
                    trace.append("preRaise:\(handle)")
                    return true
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
        }

        for await _ in startedStream { break }
        let start = ContinuousClock.now
        task.cancel()
        let result = await task.value
        let elapsed = start.duration(to: .now)

        XCTAssertFalse(result)
        XCTAssertLessThan(elapsed, .milliseconds(500))
        XCTAssertEqual(resolveDone.wait(timeout: .now() + 1.0), .success)
        XCTAssertTrue(resolveObservedCancel.value)
        XCTAssertEqual(trace.events, ["resolve-start"])
    }

    // MARK: - AXWindowRuntime.isStandardWindowSubrole & resolveMatchingWindowIndex

    func testIsStandardWindowSubroleAcceptsStandardAndEmptyAndRejectsNonStandard() {
        XCTAssertTrue(AXWindowRuntime.isStandardWindowSubrole(""))
        XCTAssertTrue(AXWindowRuntime.isStandardWindowSubrole(kAXStandardWindowSubrole as String))
        XCTAssertFalse(AXWindowRuntime.isStandardWindowSubrole(kAXDialogSubrole as String))
        XCTAssertFalse(AXWindowRuntime.isStandardWindowSubrole("AXSheet"))
        XCTAssertFalse(AXWindowRuntime.isStandardWindowSubrole("AXFloatingWindow"))
    }

    func testResolveMatchingWindowIndexCoversFastPathFallbackNonStandardClosedAndBounds() {
        // 1. Exact match at preferred index (with expected title and with nil/blank title).
        let standard = [
            (title: "Alpha", isStandard: true),
            (title: "Beta", isStandard: true),
            (title: "Gamma", isStandard: true),
        ]
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 1,
                expectedTitle: "Beta",
                candidates: standard
            ),
            1
        )
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 1,
                expectedTitle: nil,
                candidates: standard
            ),
            1
        )
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 1,
                expectedTitle: "  \n\t ",
                candidates: standard
            ),
            1
        )

        // 2. Shifted index after sheet insert or sibling window close recovered by title.
        let shiftedAfterSheet = [
            (title: "Save Sheet", isStandard: false),
            (title: "Alpha", isStandard: true),
            (title: "Beta", isStandard: true),
        ]
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 1,
                expectedTitle: "Beta",
                candidates: shiftedAfterSheet
            ),
            2
        )

        // 3. Non-standard subrole at preferred index is rejected:
        //    - with expectedTitle: skips preferred even if title matches, falls back to standard window
        //    - with expectedTitle == nil: returns nil (fail closed)
        let sheetAtPreferred = [
            (title: "Beta", isStandard: false),
            (title: "Alpha", isStandard: true),
            (title: "Beta", isStandard: true),
        ]
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: "Beta",
                candidates: sheetAtPreferred
            ),
            2
        )
        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: nil,
                candidates: sheetAtPreferred
            )
        )

        // 4. Closed expected window returns nil (fail closed; never raise wrong window or sheet).
        let closedTarget = [
            (title: "Alpha", isStandard: true),
            (title: "Closed Doc", isStandard: false),
            (title: "Gamma", isStandard: true),
        ]
        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: "Closed Doc",
                candidates: closedTarget
            )
        )
        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 2,
                expectedTitle: "Gone Forever",
                candidates: closedTarget
            )
        )

        // 5. Whitespace-trimmed title matching (both preferred fast-path and fallback scan).
        let paddedTitles = [
            (title: "  Alpha \n", isStandard: true),
            (title: "\t Beta  ", isStandard: true),
        ]
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: "\tAlpha  ",
                candidates: paddedTitles
            ),
            0
        )
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: "  Beta\n",
                candidates: paddedTitles
            ),
            1
        )

        // 6. Out-of-bounds preferred index recovered by title, nil when expectedTitle is nil.
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 5,
                expectedTitle: "Gamma",
                candidates: standard
            ),
            2
        )
        XCTAssertEqual(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: -1,
                expectedTitle: "Alpha",
                candidates: standard
            ),
            0
        )
        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 5,
                expectedTitle: nil,
                candidates: standard
            )
        )
        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: -1,
                expectedTitle: nil,
                candidates: standard
            )
        )
    }

    func testResolveMatchingWindowIndexBidirectionalProximityTieBreakBoundsAndCancellation() {
        // 1. Closed-window out-of-bounds left shift: picks index 1 and short-circuits
        //    lazily without probing index 0.
        var closedProbed: [Int] = []
        let duplicateTwo = ["Untitled", "Untitled"]
        let closedMatch = AXWindowRuntime.resolveMatchingWindowIndex(
            count: duplicateTwo.count,
            preferredIndex: 2,
            expectedTitle: "Untitled",
            isStandard: { _ in true },
            titleAt: { idx in
                closedProbed.append(idx)
                return duplicateTwo[idx]
            }
        )
        XCTAssertEqual(closedMatch, 1)
        XCTAssertEqual(closedProbed, [1])

        // 2. Prepended-window right shift: probes 3 (preferred), 2 (lower), 4 (upper)
        //    and returns 4 without ever touching earlier duplicate at index 1.
        var prependedProbed: [Int] = []
        let prependedTitles = ["New", "Untitled", "Notes", "Docs", "Untitled"]
        let prependedMatch = AXWindowRuntime.resolveMatchingWindowIndex(
            count: prependedTitles.count,
            preferredIndex: 3,
            expectedTitle: "Untitled",
            isStandard: { _ in true },
            titleAt: { idx in
                prependedProbed.append(idx)
                return prependedTitles[idx]
            }
        )
        XCTAssertEqual(prependedMatch, 4)
        XCTAssertEqual(prependedProbed, [3, 2, 4])

        // 3. Symmetric equal-distance tie-break prefers the smaller index (1 over 3).
        var tieProbed: [Int] = []
        let tieTitles = ["A", "Untitled", "Other", "Untitled", "B"]
        let tieMatch = AXWindowRuntime.resolveMatchingWindowIndex(
            count: tieTitles.count,
            preferredIndex: 2,
            expectedTitle: "Untitled",
            isStandard: { _ in true },
            titleAt: { idx in
                tieProbed.append(idx)
                return tieTitles[idx]
            }
        )
        XCTAssertEqual(tieMatch, 1)
        XCTAssertEqual(tieProbed, [2, 1])

        // 4. Extreme Int.min / Int.max bounds scan ascending / descending without overflow,
        //    and single-element mismatch returns nil cleanly.
        var minProbed: [Int] = []
        let dupThree = ["Untitled", "Other", "Untitled"]
        let minMatch = AXWindowRuntime.resolveMatchingWindowIndex(
            count: dupThree.count,
            preferredIndex: Int.min,
            expectedTitle: "Untitled",
            isStandard: { _ in true },
            titleAt: { idx in
                minProbed.append(idx)
                return dupThree[idx]
            }
        )
        XCTAssertEqual(minMatch, 0)
        XCTAssertEqual(minProbed, [0])

        var maxProbed: [Int] = []
        let maxMatch = AXWindowRuntime.resolveMatchingWindowIndex(
            count: dupThree.count,
            preferredIndex: Int.max,
            expectedTitle: "Untitled",
            isStandard: { _ in true },
            titleAt: { idx in
                maxProbed.append(idx)
                return dupThree[idx]
            }
        )
        XCTAssertEqual(maxMatch, 2)
        XCTAssertEqual(maxProbed, [2])

        XCTAssertNil(
            AXWindowRuntime.resolveMatchingWindowIndex(
                preferredIndex: 0,
                expectedTitle: "Missing",
                candidates: [(title: "Only", isStandard: true)]
            )
        )

        // 5. Mid-loop cancellation halts bidirectional, descending, and ascending scans immediately.
        var bidirCancelled = false
        var bidirProbed: [Int] = []
        let bidirCancelResult = AXWindowRuntime.resolveMatchingWindowIndex(
            count: 5,
            preferredIndex: 2,
            expectedTitle: "Target",
            isCancelled: { bidirCancelled },
            isStandard: { _ in true },
            titleAt: { idx in
                bidirProbed.append(idx)
                if idx == 1 {
                    bidirCancelled = true
                }
                return idx == 3 ? "Target" : "Other"
            }
        )
        XCTAssertNil(bidirCancelResult)
        XCTAssertEqual(bidirProbed, [2, 1])

        var descCancelled = false
        var descProbed: [Int] = []
        let descCancelResult = AXWindowRuntime.resolveMatchingWindowIndex(
            count: 4,
            preferredIndex: 10,
            expectedTitle: "Target",
            isCancelled: { descCancelled },
            isStandard: { _ in true },
            titleAt: { idx in
                descProbed.append(idx)
                if idx == 3 {
                    descCancelled = true
                }
                return idx == 0 ? "Target" : "Other"
            }
        )
        XCTAssertNil(descCancelResult)
        XCTAssertEqual(descProbed, [3])

        var ascCancelled = false
        var ascProbed: [Int] = []
        let ascCancelResult = AXWindowRuntime.resolveMatchingWindowIndex(
            count: 4,
            preferredIndex: -5,
            expectedTitle: "Target",
            isCancelled: { ascCancelled },
            isStandard: { _ in true },
            titleAt: { idx in
                ascProbed.append(idx)
                if idx == 0 {
                    ascCancelled = true
                }
                return idx == 3 ? "Target" : "Other"
            }
        )
        XCTAssertNil(ascCancelResult)
        XCTAssertEqual(ascProbed, [0])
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

    // MARK: - AXWindowRuntime.collectWindowSummaries & cancellation propagation

    func testCollectWindowSummariesStopsImmediatelyWhenCancelledMidLoop() {
        var visited: [Int] = []
        var cancelled = false
        let summaries = AXWindowRuntime.collectWindowSummaries(
            count: 20,
            limit: 10,
            isCancelled: { cancelled },
            readWindow: { index in
                visited.append(index)
                if index == 2 {
                    cancelled = true
                }
                return AppWindowSummary(id: index, title: "Window \(index)", isMinimized: false)
            }
        )

        XCTAssertEqual(visited, [0, 1, 2])
        XCTAssertEqual(summaries.map(\.id), [0, 1, 2])
    }

    func testCollectWindowSummariesPreCancelledAndBoundsRespectLimitAndNilSkips() {
        var preCancelledCalls = 0
        let preCancelled = AXWindowRuntime.collectWindowSummaries(
            count: 5,
            limit: 5,
            isCancelled: { true },
            readWindow: { _ in
                preCancelledCalls += 1
                return AppWindowSummary(id: 0, title: "Unexpected", isMinimized: false)
            }
        )
        XCTAssertTrue(preCancelled.isEmpty)
        XCTAssertEqual(preCancelledCalls, 0)

        var zeroCalls = 0
        XCTAssertTrue(
            AXWindowRuntime.collectWindowSummaries(
                count: 0,
                limit: 4,
                isCancelled: { false },
                readWindow: { _ in
                    zeroCalls += 1
                    return nil
                }
            ).isEmpty
        )
        XCTAssertTrue(
            AXWindowRuntime.collectWindowSummaries(
                count: 4,
                limit: 0,
                isCancelled: { false },
                readWindow: { _ in
                    zeroCalls += 1
                    return nil
                }
            ).isEmpty
        )
        XCTAssertTrue(
            AXWindowRuntime.collectWindowSummaries(
                count: -1,
                limit: 4,
                isCancelled: { false },
                readWindow: { _ in
                    zeroCalls += 1
                    return nil
                }
            ).isEmpty
        )
        XCTAssertTrue(
            AXWindowRuntime.collectWindowSummaries(
                count: 4,
                limit: -1,
                isCancelled: { false },
                readWindow: { _ in
                    zeroCalls += 1
                    return nil
                }
            ).isEmpty
        )
        XCTAssertEqual(zeroCalls, 0)

        var visited: [Int] = []
        let limited = AXWindowRuntime.collectWindowSummaries(
            count: 8,
            limit: 2,
            isCancelled: { false },
            readWindow: { index in
                visited.append(index)
                // Skip odd indices (e.g. untitled/non-standard windows)
                guard index.isMultiple(of: 2) else { return nil }
                return AppWindowSummary(id: index, title: "Window \(index)", isMinimized: index == 2)
            }
        )
        XCTAssertEqual(visited, [0, 1, 2])
        XCTAssertEqual(limited.map(\.id), [0, 2])
    }

    func testAXWindowRuntimeWithHardTimeoutPropagatesCancellationOnTimeoutAndTaskCancel() async {
        // 1. Timeout expiry flips `isCancelled()` to true for in-flight work.
        let timeoutObservedCancel = LockedFlag()
        let timeoutDone = DispatchSemaphore(value: 0)
        let timedOutValue = await AXWindowRuntime.withHardTimeout(0.04, fallback: -1) { isCancelled in
            let deadline = Date().addingTimeInterval(1.0)
            while !isCancelled() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            if isCancelled() {
                timeoutObservedCancel.setTrue()
            }
            timeoutDone.signal()
            return 42
        }
        XCTAssertEqual(timedOutValue, -1)
        XCTAssertEqual(timeoutDone.wait(timeout: .now() + 1.0), .success)
        XCTAssertTrue(timeoutObservedCancel.value, "Timeout expiry must flip isCancelled() to true")

        // 2. Swift Task cancellation flips `isCancelled()` to true for in-flight work.
        let taskObservedCancel = LockedFlag()
        let taskDone = DispatchSemaphore(value: 0)
        let (startedStream, signalStarted) = makeSignalStream()
        let task = Task {
            await AXWindowRuntime.withHardTimeout(2.0, fallback: -2) { isCancelled in
                signalStarted.yield()
                signalStarted.finish()
                let deadline = Date().addingTimeInterval(1.0)
                while !isCancelled() && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.005)
                }
                if isCancelled() {
                    taskObservedCancel.setTrue()
                }
                taskDone.signal()
                return 99
            }
        }
        for await _ in startedStream { break }
        task.cancel()
        let cancelledValue = await task.value
        XCTAssertEqual(cancelledValue, -2)
        XCTAssertEqual(taskDone.wait(timeout: .now() + 1.0), .success)
        XCTAssertTrue(taskObservedCancel.value, "Task cancellation must flip isCancelled() to true")
    }

    // MARK: - NSWorkspaceActionRuntime.isAllowedKeystrokeTarget & scheduleKeystrokeIfFrontmost

    func testIsAllowedKeystrokeTargetRejectsEmptyWhitespaceAndSelfAndAllowsExternal() {
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "",
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "   \n\t ",
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.halo.launcher",
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "COM.HALO.LAUNCHER",
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "  Com.Halo.Launcher\n",
                selfBundleID: "  com.halo.launcher  "
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: "   "
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "  com.apple.Safari  ",
                selfBundleID: "com.halo.launcher"
            )
        )
    }

    func testKeystrokeEventSourceStateIDUsesPrivateState() {
        XCTAssertEqual(NSWorkspaceActionRuntime.keystrokeEventSourceStateID, .privateState)
    }

    @MainActor
    func testTransientOverlayPanelsDisableCanHide() {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)

        XCTAssertFalse(wheel.panel.canHide, "HaloWindow.panel must opt out of NSApp.hide(nil)")
        XCTAssertFalse(wheel.ripplePanel.canHide, "HaloWindow.ripplePanel must opt out of NSApp.hide(nil)")
        XCTAssertFalse(grid.panel.canHide, "HaloGridWindow.panel must opt out of NSApp.hide(nil)")

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let backdrop = StudioBackdropPanel()
            backdrop.reduceMotionOverride = true
            var theme = StudioTheme()
            theme.backdrop = .pond
            state.artwork = StudioArtwork(theme: theme)
            backdrop.present(behind: wheel.panel, on: screen, state: state)
            XCTAssertEqual(backdrop.panelCanHide, false, "StudioBackdropPanel must opt out of NSApp.hide(nil)")
            backdrop.hide(animated: false)
        }
    }

    func testScheduleKeystrokeIfFrontmostPostsOnceOnImmediateMatch() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)
        let scheduler = DeterministicScheduler()
        let posted = PostedShortcuts()

        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: scheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { "com.example.target" },
            post: { posted.append($0) }
        )

        XCTAssertEqual(scheduler.delays, [NSWorkspaceActionRuntime.keystrokeInitialDelay])
        XCTAssertEqual(posted.items, [shortcut])
    }

    func testScheduleKeystrokeIfFrontmostRetriesOnceForSlowSpaceTransition() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)
        let scheduler = DeterministicScheduler()
        let posted = PostedShortcuts()
        let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])

        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: scheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { frontmostChecks.next() },
            post: { posted.append($0) }
        )

        XCTAssertEqual(
            scheduler.delays,
            [
                NSWorkspaceActionRuntime.keystrokeInitialDelay,
                NSWorkspaceActionRuntime.keystrokeRetryDelay,
            ]
        )
        XCTAssertEqual(posted.items, [shortcut])
    }

    func testScheduleKeystrokeIfFrontmostAbortsWhenWrongAppOnBothChecks() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)
        let scheduler = DeterministicScheduler()
        let posted = PostedShortcuts()
        let frontmostChecks = FrontmostSequence([nil, "com.example.wrong"])

        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: scheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { frontmostChecks.next() },
            post: { posted.append($0) }
        )

        XCTAssertEqual(
            scheduler.delays,
            [
                NSWorkspaceActionRuntime.keystrokeInitialDelay,
                NSWorkspaceActionRuntime.keystrokeRetryDelay,
            ]
        )
        XCTAssertTrue(posted.items.isEmpty)
    }

    func testScheduleKeystrokeIfFrontmostAbortsImmediatelyWhenAXUntrusted() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)
        let scheduler = DeterministicScheduler()
        let posted = PostedShortcuts()
        let frontmostCalled = LockedFlag()

        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: scheduler.schedule,
            isAXTrusted: { false },
            frontmostBundleID: {
                frontmostCalled.setTrue()
                return "com.example.target"
            },
            post: { posted.append($0) }
        )

        XCTAssertTrue(scheduler.delays.isEmpty, "Untrusted AX must abort without scheduling any timer")
        XCTAssertFalse(frontmostCalled.value)
        XCTAssertTrue(posted.items.isEmpty)
    }

    func testScheduleKeystrokeIfFrontmostMatchesCaseInsensitiveAndAbortsIfAXRevokedMidRetry() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)

        // 1. Case-insensitive & trimmed bundleID match succeeds.
        let ciScheduler = DeterministicScheduler()
        let ciPosted = PostedShortcuts()
        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "  com.apple.safari  ",
            scheduleAfter: ciScheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { "com.apple.Safari" },
            post: { ciPosted.append($0) }
        )
        XCTAssertEqual(ciPosted.items, [shortcut])

        // 2. Blank target aborts immediately without scheduling.
        let blankScheduler = DeterministicScheduler()
        let blankPosted = PostedShortcuts()
        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "   ",
            scheduleAfter: blankScheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { "com.apple.Safari" },
            post: { blankPosted.append($0) }
        )
        XCTAssertTrue(blankScheduler.delays.isEmpty)
        XCTAssertTrue(blankPosted.items.isEmpty)

        // 3. AX revoked after initial miss (before retry check) aborts without posting.
        let revokeScheduler = DeterministicScheduler()
        let revokePosted = PostedShortcuts()
        let trustChecks = LockedCounter()
        let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])
        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: revokeScheduler.schedule,
            isAXTrusted: {
                // Checks 1 (pre-schedule) and 2 (initial timer) are trusted;
                // check 3 (retry timer) sees revoked permission.
                trustChecks.increment() <= 2
            },
            frontmostBundleID: { frontmostChecks.next() },
            post: { revokePosted.append($0) }
        )
        XCTAssertEqual(revokeScheduler.delays.count, 2)
        XCTAssertTrue(revokePosted.items.isEmpty, "Revoked AX before retry must abort keystroke")
    }

    func testShouldYieldHaloActivationOnKeystrokeAbortFullMatrix() {
        let bools = [false, true]
        for haloIsActive in bools {
            for hasVisibleSecondaryWindow in bools {
                // Default 2-argument form (hasVisibleLauncherWindow defaults to false).
                XCTAssertEqual(
                    NSWorkspaceActionRuntime.shouldYieldHaloActivationOnKeystrokeAbort(
                        haloIsActive: haloIsActive,
                        hasVisibleSecondaryWindow: hasVisibleSecondaryWindow
                    ),
                    haloIsActive && !hasVisibleSecondaryWindow,
                    "active=\(haloIsActive) secondary=\(hasVisibleSecondaryWindow)"
                )

                for hasVisibleLauncherWindow in bools {
                    let expected = haloIsActive
                        && !hasVisibleSecondaryWindow
                        && !hasVisibleLauncherWindow
                    XCTAssertEqual(
                        NSWorkspaceActionRuntime.shouldYieldHaloActivationOnKeystrokeAbort(
                            haloIsActive: haloIsActive,
                            hasVisibleSecondaryWindow: hasVisibleSecondaryWindow,
                            hasVisibleLauncherWindow: hasVisibleLauncherWindow
                        ),
                        expected,
                        "active=\(haloIsActive) secondary=\(hasVisibleSecondaryWindow) launcher=\(hasVisibleLauncherWindow)"
                    )
                }
            }
        }
    }

    @MainActor
    func testHasVisibleLauncherWindowDistinguishesInteractiveFromFadingAndNonLauncherWindows() {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)
        let titled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        defer {
            wheel.panel.orderOut(nil)
            wheel.ripplePanel.orderOut(nil)
            grid.panel.orderOut(nil)
            titled.orderOut(nil)
        }

        // Empty and hidden launcher panels -> false.
        XCTAssertFalse(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: []))
        XCTAssertFalse(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [wheel.panel, grid.panel]))

        // Non-launcher windows (titled window, ripplePanel) -> false even when visible.
        titled.orderBack(nil)
        wheel.ripplePanel.orderBack(nil)
        XCTAssertFalse(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [titled, wheel.ripplePanel]))

        // Interactive visible Wheel overlay -> true.
        wheel.panel.ignoresMouseEvents = false
        wheel.panel.orderBack(nil)
        XCTAssertTrue(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [titled, wheel.panel]))

        // Dismissing fade-out Wheel sets `ignoresMouseEvents = true` while still visible -> false.
        wheel.panel.ignoresMouseEvents = true
        XCTAssertFalse(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [titled, wheel.panel]))
        wheel.panel.orderOut(nil)

        // Interactive visible ALL grid overlay -> true; dismissing fade-out -> false.
        grid.panel.ignoresMouseEvents = false
        grid.panel.orderBack(nil)
        XCTAssertTrue(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [titled, grid.panel]))
        grid.panel.ignoresMouseEvents = true
        XCTAssertFalse(NSWorkspaceActionRuntime.hasVisibleLauncherWindow(in: [titled, grid.panel]))
    }

    func testScheduleKeystrokeIfFrontmostInvokesOnAbortExactlyOnceOnEveryAbortPathAndNeverOnSuccess() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)

        // (a) Initial AX untrusted (pre-schedule): onAbort fires once, no timers, no post.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { false },
                frontmostBundleID: { "com.example.target" },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertTrue(scheduler.delays.isEmpty)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }

        // (a2) Initial timer AX revoked (trusted pre-schedule, untrusted at 80ms): onAbort fires once.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let trustChecks = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { trustChecks.increment() == 1 },
                frontmostBundleID: { "com.example.target" },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays.count, 1)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }

        // (b) Retry AX revoked (trusted pre-schedule and at 80ms miss, untrusted at 160ms retry): onAbort fires once.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let trustChecks = LockedCounter()
            let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { trustChecks.increment() <= 2 },
                frontmostBundleID: { frontmostChecks.next() },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays.count, 2)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }

        // (c) Retry frontmost mismatch: onAbort fires once.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.wrong"])
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { frontmostChecks.next() },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays.count, 2)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }

        // (c2) Blank target bundleID: onAbort fires once, no timers, no post.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "   \n ",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertTrue(scheduler.delays.isEmpty)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }

        // (d) Immediate frontmost match: onAbort fires zero times, post runs once.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays.count, 1)
            XCTAssertEqual(posted.items, [shortcut])
            XCTAssertEqual(aborts.value, 0)
        }

        // (e) Retry frontmost match: onAbort fires zero times, post runs once.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { frontmostChecks.next() },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays.count, 2)
            XCTAssertEqual(posted.items, [shortcut])
            XCTAssertEqual(aborts.value, 0)
        }
    }

    func testScheduleKeystrokeIfFrontmostSkipsSilentlyWhenCancelled() {
        let shortcut = KeyboardShortcut(keyCode: 13, modifierMask: 0x100000)

        // (a) Already cancelled before scheduling: no timer, no post, no onAbort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { false },
                frontmostBundleID: { "com.example.target" },
                isCancelled: { true },
                isLauncherVisible: { false },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertTrue(scheduler.delays.isEmpty)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 0)
        }

        // (b) Cancelled before initial timer fires: no post, no retry, no onAbort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let cancelChecks = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                isCancelled: { cancelChecks.increment() >= 2 },
                isLauncherVisible: { false },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays, [NSWorkspaceActionRuntime.keystrokeInitialDelay])
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 0)
        }
    }

    func testScheduleKeystrokeIfFrontmostSkipsSilentlyWhenLauncherVisible() {
        let shortcut = KeyboardShortcut(keyCode: 13, modifierMask: 0x100000)

        // (a) Launcher already visible before scheduling: no timer, no post, no onAbort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                isCancelled: { false },
                isLauncherVisible: { true },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertTrue(scheduler.delays.isEmpty)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 0)
        }

        // (b) Launcher re-summoned before initial fire (frontmost is still target app):
        //     skips post AND skips onAbort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let visibilityChecks = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                isCancelled: { false },
                isLauncherVisible: { visibilityChecks.increment() >= 2 },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(scheduler.delays, [NSWorkspaceActionRuntime.keystrokeInitialDelay])
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 0)
        }

        // (c) Launcher re-summoned mid-retry (initial miss -> visible at retry):
        //     skips post AND skips onAbort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let visibilityChecks = LockedCounter()
            let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { frontmostChecks.next() },
                isCancelled: { false },
                isLauncherVisible: { visibilityChecks.increment() >= 3 },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(
                scheduler.delays,
                [
                    NSWorkspaceActionRuntime.keystrokeInitialDelay,
                    NSWorkspaceActionRuntime.keystrokeRetryDelay,
                ]
            )
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 0)
        }
    }

    func testScheduleKeystrokeIfFrontmostSkipsSilentlyOnMidRetryCancellation() {
        let shortcut = KeyboardShortcut(keyCode: 13, modifierMask: 0x100000)
        let scheduler = DeferredScheduler()
        let posted = PostedShortcuts()
        let aborts = LockedCounter()
        let frontmostChecks = FrontmostSequence(["com.example.other", "com.example.target"])
        let generation = NSWorkspaceActionRuntime.nextKeystrokeGeneration()

        NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
            shortcut,
            targetBundleID: "com.example.target",
            scheduleAfter: scheduler.schedule,
            isAXTrusted: { true },
            frontmostBundleID: { frontmostChecks.next() },
            isCancelled: { !NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(generation) },
            isLauncherVisible: { false },
            post: { posted.append($0) },
            onAbort: { _ = aborts.increment() }
        )

        XCTAssertEqual(scheduler.delays, [NSWorkspaceActionRuntime.keystrokeInitialDelay])
        XCTAssertTrue(scheduler.runNext())

        // Initial check missed frontmost and queued the retry timer.
        XCTAssertEqual(
            scheduler.delays,
            [
                NSWorkspaceActionRuntime.keystrokeInitialDelay,
                NSWorkspaceActionRuntime.keystrokeRetryDelay,
            ]
        )
        XCTAssertTrue(posted.items.isEmpty)
        XCTAssertEqual(aborts.value, 0)

        // Cancel before retry fires (simulating re-summon, sleep/lock, or newer action).
        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        XCTAssertTrue(scheduler.runNext())

        XCTAssertTrue(posted.items.isEmpty, "Cancelled retry must not post keystroke")
        XCTAssertEqual(aborts.value, 0, "Cancelled retry must not invoke onAbort")
    }

    func testKeystrokeGenerationCancellationInvalidatesPriorGenerations() {
        let first = NSWorkspaceActionRuntime.nextKeystrokeGeneration()
        XCTAssertTrue(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(first))

        NSWorkspaceActionRuntime.cancelPendingKeystrokes()
        XCTAssertFalse(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(first))

        let second = NSWorkspaceActionRuntime.nextKeystrokeGeneration()
        XCTAssertGreaterThan(second, first)
        XCTAssertTrue(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(second))
        XCTAssertFalse(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(first))

        let third = NSWorkspaceActionRuntime.nextKeystrokeGeneration()
        XCTAssertGreaterThan(third, second)
        XCTAssertTrue(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(third))
        XCTAssertFalse(NSWorkspaceActionRuntime.isCurrentKeystrokeGeneration(second))
    }

    func testIsAllowedKeystrokeTargetAndExternalFrontmostPIDFirstSelfExclusion() {
        // PID-first self exclusion even when selfBundleID is nil (e.g. unbundled binary).
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: 4242,
                selfPID: 4242
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: "com.halo.other",
                targetPID: 4242,
                selfPID: 4242
            )
        )

        // External positive PID with nil or non-matching selfBundleID is allowed.
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: 9999,
                selfPID: 4242
            )
        )

        // Non-positive PIDs never trigger false PID equality rejections.
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: 0,
                selfPID: 0
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: -1,
                selfPID: -1
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: 0,
                selfPID: 4242
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isAllowedKeystrokeTarget(
                bundleID: "com.apple.Safari",
                selfBundleID: nil,
                targetPID: 4242,
                selfPID: 0
            )
        )

        // Pure helper: isMatchingExternalFrontmostTarget
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: "com.example.target",
                frontmostPID: 4242,
                targetBundleID: "com.example.target",
                selfBundleID: nil,
                selfPID: 4242
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: "COM.HALO.LAUNCHER",
                frontmostPID: 9999,
                targetBundleID: "com.halo.launcher",
                selfBundleID: "com.halo.launcher",
                selfPID: 4242
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: nil,
                frontmostPID: 9999,
                targetBundleID: "com.example.target",
                selfBundleID: nil,
                selfPID: 4242
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: "   ",
                frontmostPID: 9999,
                targetBundleID: "com.example.target",
                selfBundleID: nil,
                selfPID: 4242
            )
        )
        XCTAssertFalse(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: "com.example.other",
                frontmostPID: 9999,
                targetBundleID: "com.example.target",
                selfBundleID: nil,
                selfPID: 4242
            )
        )
        XCTAssertTrue(
            NSWorkspaceActionRuntime.isMatchingExternalFrontmostTarget(
                frontmostBundleID: "  COM.EXAMPLE.TARGET ",
                frontmostPID: 9999,
                targetBundleID: "com.example.target",
                selfBundleID: nil,
                selfPID: 4242
            )
        )
    }

    func testScheduleKeystrokeIfFrontmostAbortsWhenFrontmostPIDMatchesSelfEvenWithNilSelfBundleID() {
        let shortcut = KeyboardShortcut(keyCode: 17, modifierMask: 0x100000)
        let selfPID: pid_t = 4242
        let externalPID: pid_t = 9999

        // (a) Both initial and retry checks see frontmostPID == selfPID even though
        //     frontmostBundleID matches targetBundleID and selfBundleID == nil -> abort cleanly.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                frontmostPID: { selfPID },
                selfBundleID: nil,
                selfPID: selfPID,
                isLauncherVisible: { false },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(
                scheduler.delays,
                [
                    NSWorkspaceActionRuntime.keystrokeInitialDelay,
                    NSWorkspaceActionRuntime.keystrokeRetryDelay,
                ]
            )
            XCTAssertTrue(posted.items.isEmpty, "Must never deliver synthetic keystrokes to selfPID")
            XCTAssertEqual(aborts.value, 1, "Must invoke onAbort once when frontmost remains selfPID")
        }

        // (b) Initial check sees selfPID, retry sees externalPID -> posts on retry, no abort.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            let pidChecks = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "com.example.target",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.example.target" },
                frontmostPID: { pidChecks.increment() == 1 ? selfPID : externalPID },
                selfBundleID: nil,
                selfPID: selfPID,
                isLauncherVisible: { false },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertEqual(
                scheduler.delays,
                [
                    NSWorkspaceActionRuntime.keystrokeInitialDelay,
                    NSWorkspaceActionRuntime.keystrokeRetryDelay,
                ]
            )
            XCTAssertEqual(posted.items, [shortcut])
            XCTAssertEqual(aborts.value, 0)
        }

        // (c) Self bundleID target aborts immediately without scheduling timers.
        do {
            let scheduler = DeterministicScheduler()
            let posted = PostedShortcuts()
            let aborts = LockedCounter()
            NSWorkspaceActionRuntime.scheduleKeystrokeIfFrontmost(
                shortcut,
                targetBundleID: "COM.HALO.LAUNCHER",
                scheduleAfter: scheduler.schedule,
                isAXTrusted: { true },
                frontmostBundleID: { "com.halo.launcher" },
                frontmostPID: { externalPID },
                selfBundleID: "com.halo.launcher",
                selfPID: selfPID,
                isLauncherVisible: { false },
                post: { posted.append($0) },
                onAbort: { _ = aborts.increment() }
            )
            XCTAssertTrue(scheduler.delays.isEmpty)
            XCTAssertTrue(posted.items.isEmpty)
            XCTAssertEqual(aborts.value, 1)
        }
    }

    // MARK: - Helpers

    private func makeSignalStream() -> (AsyncStream<Void>, AsyncStream<Void>.Continuation) {
        var continuation: AsyncStream<Void>.Continuation!
        let stream = AsyncStream<Void> { continuation = $0 }
        return (stream, continuation)
    }
}

private final class DeferredScheduler: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedDelays: [TimeInterval] = []
    private var pending: [@Sendable () -> Void] = []

    var delays: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recordedDelays
    }

    func schedule(_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        lock.lock()
        recordedDelays.append(delay)
        pending.append(work)
        lock.unlock()
    }

    func runNext() -> Bool {
        lock.lock()
        guard !pending.isEmpty else {
            lock.unlock()
            return false
        }
        let work = pending.removeFirst()
        lock.unlock()
        work()
        return true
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

private final class DeterministicScheduler: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedDelays: [TimeInterval] = []

    var delays: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recordedDelays
    }

    func schedule(_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        lock.lock()
        recordedDelays.append(delay)
        lock.unlock()
        work()
    }
}

private final class PostedShortcuts: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [KeyboardShortcut] = []

    func append(_ shortcut: KeyboardShortcut) {
        lock.lock()
        storage.append(shortcut)
        lock.unlock()
    }

    var items: [KeyboardShortcut] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class FrontmostSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String?]
    private var index = 0

    init(_ values: [String?]) {
        self.values = values
    }

    func next() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard index < values.count else { return values.last ?? nil }
        let value = values[index]
        index += 1
        return value
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
