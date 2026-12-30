import AppKit
import Foundation
import os
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave179GridAndPickerCaseTests: XCTestCase {
    private final class MockRunningApplication: NSRunningApplication, @unchecked Sendable {
        private let simulatedBundleID: String?
        private let simulatedPolicy: NSApplication.ActivationPolicy
        private let simulatedTerminated: Bool
        private let simulatedPID: pid_t

        init(
            bundleIdentifier: String?,
            activationPolicy: NSApplication.ActivationPolicy = .regular,
            isTerminated: Bool = false,
            processIdentifier: pid_t = 1234
        ) {
            self.simulatedBundleID = bundleIdentifier
            self.simulatedPolicy = activationPolicy
            self.simulatedTerminated = isTerminated
            self.simulatedPID = processIdentifier
            super.init()
        }

        override var bundleIdentifier: String? { simulatedBundleID }
        override var activationPolicy: NSApplication.ActivationPolicy { simulatedPolicy }
        override var isTerminated: Bool { simulatedTerminated }
        override var processIdentifier: pid_t { simulatedPID }
    }
    private func makeApp(
        bundleID: String,
        name: String,
        path: String? = nil
    ) -> GridState.GridApp {
        GridState.GridApp(
            bundleID: bundleID,
            name: name,
            url: URL(fileURLWithPath: path ?? "/Applications/\(name).app")
        )
    }

    // MARK: - Normalized Bundle-ID Helpers

    func test_normalizedBundleIDKey_andKeys_trimLowercaseAndIgnoreBlank() {
        XCTAssertNil(GridState.normalizedBundleIDKey(""))
        XCTAssertNil(GridState.normalizedBundleIDKey("   \t\n "))
        XCTAssertEqual(
            GridState.normalizedBundleIDKey("  com.microsoft.VSCode \n"),
            "com.microsoft.vscode"
        )

        let keys = GridState.normalizedBundleIDKeys([
            "",
            "  ",
            "com.microsoft.VSCode",
            "COM.MICROSOFT.VSCODE",
            " com.apple.Safari\t",
            "\nCOM.APPLE.SAFARI",
        ])
        XCTAssertEqual(keys, Set(["com.microsoft.vscode", "com.apple.safari"]))
    }

    // MARK: - GridState Index, Running Status, Count, & Filter

    func test_gridState_appLookup_prefersExactThenFallsBackCaseInsensitively() {
        let state = GridState()
        let vscode = makeApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let safari = makeApp(bundleID: "com.apple.Safari", name: "Safari")
        let safariUpper = makeApp(bundleID: "COM.APPLE.SAFARI", name: "Safari Copy")
        state.apps = [vscode, safari, safariUpper]

        XCTAssertEqual(state.app(forBundleID: "com.microsoft.VSCode"), vscode)
        XCTAssertEqual(state.app(forBundleID: "com.microsoft.vscode"), vscode)
        XCTAssertEqual(state.app(forBundleID: "  COM.MICROSOFT.VSCODE\n"), vscode)
        XCTAssertEqual(state.app(forBundleID: "com.apple.Safari"), safari)
        XCTAssertEqual(state.app(forBundleID: "COM.APPLE.SAFARI"), safariUpper)
        XCTAssertEqual(state.app(forBundleID: "com.apple.safari"), safari)
        XCTAssertNil(state.app(forBundleID: ""))
        XCTAssertNil(state.app(forBundleID: "   "))
        XCTAssertNil(state.app(forBundleID: "com.unknown.App"))

        // Clearing apps keeps both exact and lowercased indexes in sync.
        state.apps = []
        XCTAssertNil(state.app(forBundleID: "com.microsoft.vscode"))
    }

    func test_gridState_runningStatusCountAndRunningOnlyFilter_matchCaseInsensitivelyBothOrders() {
        let vscode = makeApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let safari = makeApp(bundleID: "com.apple.Safari", name: "Safari")
        let notes = makeApp(bundleID: "com.apple.Notes", name: "Notes")
        let mail = makeApp(bundleID: "com.apple.mail", name: "Mail")

        // Order A: apps set first, then runningBundleIDs updated (fast path: running < apps).
        let stateA = GridState()
        stateA.apps = [vscode, safari, notes, mail]
        stateA.runningBundleIDs = ["  COM.MICROSOFT.VSCODE ", "com.apple.safari", "   "]

        XCTAssertTrue(stateA.isRunning(bundleID: "com.microsoft.VSCode"))
        XCTAssertTrue(stateA.isRunning(bundleID: "com.microsoft.vscode"))
        XCTAssertTrue(stateA.isRunning(bundleID: "  com.apple.Safari\n"))
        XCTAssertFalse(stateA.isRunning(bundleID: "com.apple.Notes"))
        XCTAssertFalse(stateA.isRunning(bundleID: ""))
        XCTAssertFalse(stateA.isRunning(bundleID: "   "))
        XCTAssertEqual(stateA.runningAppsCount, 2)

        stateA.runningOnlyFilter = true
        XCTAssertEqual(stateA.filteredApps.map(\.bundleID), [vscode.bundleID, safari.bundleID])

        // Slow path (running >= apps) produces identical count.
        stateA.runningBundleIDs = [
            "COM.MICROSOFT.VSCODE",
            "com.apple.safari",
            "com.external.One",
            "com.external.Two",
            "com.external.Three",
        ]
        XCTAssertEqual(stateA.runningAppsCount, 2)
        XCTAssertEqual(stateA.filteredApps.map(\.bundleID), [vscode.bundleID, safari.bundleID])

        // Order B: runningBundleIDs set first, then apps populated (`rebuildAppIndexAndRunningCount`).
        let stateB = GridState()
        stateB.runningBundleIDs = ["com.microsoft.vscode", "  COM.APPLE.MAIL\n"]
        stateB.apps = [vscode, safari, notes, mail]

        XCTAssertEqual(stateB.runningAppsCount, 2)
        stateB.runningOnlyFilter = true
        XCTAssertEqual(stateB.filteredApps.map(\.bundleID), [vscode.bundleID, mail.bundleID])
    }

    // MARK: - Unresolved Running-App Discovery & Normalized `lastCheckedRunningBundleIDs`

    func test_gridState_hasUnresolvedRunningApps_matchesCaseInsensitivelyAndRemembersCheckedKeys() async {
        let state = GridState()
        let vscode = makeApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let scanCalls = OSAllocatedUnfairLock(initialState: 0)

        state.excludedSelfBundleIDOverride = "com.halo.Launcher"
        state.catalogFingerprintOverride = { GridState.CatalogFingerprint(entries: []) }
        state.appScannerOverride = {
            scanCalls.withLock { $0 += 1 }
            return [vscode]
        }

        state.loadApps(
            force: true,
            runningBundleIDs: ["com.microsoft.vscode", "com.external.Tool"]
        )

        // Wait briefly for initial loadApps task to commit.
        for _ in 0..<50 where state.isLoading {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(scanCalls.withLock { $0 }, 1)

        // Case-variant of catalogued app, excluded self app, and already-checked external app are all resolved.
        XCTAssertFalse(
            state.hasUnresolvedRunningApps(
                ["  COM.MICROSOFT.VSCODE ", "COM.HALO.LAUNCHER", " COM.EXTERNAL.TOOL\n", "   "],
                excludingBundleID: "com.halo.Launcher"
            )
        )

        // Genuinely unseen running app still registers as unresolved.
        XCTAssertTrue(
            state.hasUnresolvedRunningApps(
                ["COM.MICROSOFT.VSCODE", "com.external.NewApp"],
                excludingBundleID: "com.halo.Launcher"
            )
        )
    }

    // MARK: - GridState.orderApps Case-Insensitive Usage & Running Bonus

    func test_orderApps_matchesUsageRecordsAndRunningBonusCaseInsensitively() {
        let vscode = makeApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let safari = makeApp(bundleID: "com.apple.Safari", name: "Safari")
        let notes = makeApp(bundleID: "com.apple.Notes", name: "Notes")
        let now = Date()

        // Two case-variant usage records for VSCode merge via HaloEngine.canonicalise
        // and still match GridApp "com.microsoft.VSCode".
        let usageRecords = [
            UsageRecord(
                app: AppRef(bundleID: "com.microsoft.vscode", name: "VSCode"),
                activations: 4,
                lastUsed: now.addingTimeInterval(-3600)
            ),
            UsageRecord(
                app: AppRef(bundleID: "COM.MICROSOFT.VSCODE", name: "Visual Studio Code"),
                activations: 6,
                lastUsed: now
            ),
        ]

        // Running bonus for Safari arrives with uppercase + whitespace padding.
        let ordered = GridState.orderApps(
            [notes, safari, vscode],
            usageRecords: usageRecords,
            runningBundleIDs: ["  COM.APPLE.SAFARI\n"]
        )

        XCTAssertEqual(ordered.map(\.bundleID), [vscode.bundleID, safari.bundleID, notes.bundleID])
        XCTAssertGreaterThan(ordered[0].usageScore, ordered[1].usageScore)
        XCTAssertEqual(ordered[1].usageScore, 1.35, accuracy: 0.0001)
        XCTAssertEqual(ordered[2].usageScore, 0, accuracy: 0.0001)
    }

    // MARK: - SelectionBadgeOverlay & HoneycombLensView Running-Status Parity

    func test_selectionBadgeAndLensCanvasAccessibilityValue_resolveRunningCaseInsensitively() {
        let runningWord = NSLocalizedString("Running", comment: "App running status for VoiceOver")
        let runningSet: Set<String> = ["  COM.MICROSOFT.VSCODE ", "com.apple.safari"]

        XCTAssertTrue(
            SelectionBadgeOverlay.isSelectedAppRunning(
                bundleID: "com.microsoft.VSCode",
                runningBundleIDs: runningSet
            )
        )
        XCTAssertTrue(
            SelectionBadgeOverlay.isSelectedAppRunning(
                bundleID: "com.apple.Safari",
                runningBundleIDs: runningSet
            )
        )
        XCTAssertFalse(
            SelectionBadgeOverlay.isSelectedAppRunning(
                bundleID: "com.apple.Notes",
                runningBundleIDs: runningSet
            )
        )
        XCTAssertFalse(
            SelectionBadgeOverlay.isSelectedAppRunning(
                bundleID: "   ",
                runningBundleIDs: runningSet
            )
        )

        let state = GridState()
        let vscode = makeApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let blankApp = makeApp(bundleID: "   ", name: "Blank")
        state.apps = [vscode, blankApp]
        state.runningBundleIDs = ["com.microsoft.vscode"]

        XCTAssertTrue(state.isRunning(vscode))
        XCTAssertFalse(state.isRunning(blankApp))
        XCTAssertTrue(
            SelectionBadgeOverlay.isSelectedAppRunning(
                vscode,
                runningBundleIDKeys: state.runningBundleIDKeys
            )
        )
        XCTAssertFalse(
            SelectionBadgeOverlay.isSelectedAppRunning(
                blankApp,
                runningBundleIDKeys: state.runningBundleIDKeys
            )
        )
        XCTAssertTrue(
            SelectionBadgeOverlay.isSelectedAppRunning(
                bundleID: "  COM.MICROSOFT.VSCODE ",
                runningBundleIDKeys: state.runningBundleIDKeys
            )
        )

        let value = HoneycombLensView.canvasAccessibilityValue(
            appName: vscode.name,
            bundleID: vscode.bundleID,
            isRunning: state.isRunning(vscode),
            activePinnedBundleIDKeys: []
        )
        XCTAssertEqual(value, "Visual Studio Code, \(runningWord)")
    }

    // MARK: - GridState.liveRegularRunningBundleIDs Blocklist Case/Whitespace Parity

    func test_liveRegularRunningBundleIDs_excludesCaseVariantAndPaddedBlocklistEntries() {
        let apps: [NSRunningApplication] = [
            MockRunningApplication(bundleIdentifier: "com.apple.Safari", processIdentifier: 101),
            MockRunningApplication(bundleIdentifier: "  com.microsoft.VSCode \n", processIdentifier: 102),
            MockRunningApplication(bundleIdentifier: "com.apple.loginwindow", processIdentifier: 103),
            MockRunningApplication(bundleIdentifier: " COM.APPLE.DOCK ", processIdentifier: 104),
        ]

        let result = GridState.liveRegularRunningBundleIDs(
            from: apps,
            excludingBundleID: "com.halo.launcher",
            excludingPID: nil,
            blocklist: ["  COM.APPLE.LOGINWINDOW ", "\tcom.apple.dock\n", "   ", ""]
        )

        XCTAssertEqual(result, ["com.apple.Safari", "com.microsoft.VSCode"])
    }

    // MARK: - AppPickerSearch Case-Insensitive Partitioning & Tie-Breaking

    func test_appPickerSearch_emptyQueryAndSearchTieBreaking_matchRunningCaseInsensitively() {
        let alphaOne = makeApp(bundleID: "com.example.Alpha.One", name: "Alpha One")
        let alphaTwo = makeApp(bundleID: "com.example.Alpha.Two", name: "Alpha Two")
        let zed = makeApp(bundleID: "dev.zed.Zed", name: "Zed")

        // Empty query partitions running vs installed using trimmed case-insensitive keys.
        let emptyResult = AppPickerSearch.rank(
            apps: [zed, alphaOne, alphaTwo],
            query: "   ",
            runningBundleIDs: ["  COM.EXAMPLE.ALPHA.TWO ", "DEV.ZED.ZED", "   "]
        )
        XCTAssertNil(emptyResult.topMatchID)
        XCTAssertFalse(emptyResult.showsInstalledSectionFirst)
        XCTAssertEqual(emptyResult.running.map(\.bundleID), [alphaTwo.bundleID, zed.bundleID])
        XCTAssertEqual(emptyResult.installed.map(\.bundleID), [alphaOne.bundleID])

        // Equal fuzzy score tie breaks in favor of case-variant running app, keeping Running first.
        XCTAssertEqual(
            GridState.fuzzyScore(query: "Alpha", app: alphaOne),
            GridState.fuzzyScore(query: "Alpha", app: alphaTwo)
        )
        let searchResult = AppPickerSearch.rank(
            apps: [alphaOne, alphaTwo, zed],
            query: "Alpha",
            runningBundleIDs: ["  com.example.alpha.two\n"]
        )
        XCTAssertEqual(searchResult.topMatchID, alphaTwo.bundleID)
        XCTAssertFalse(searchResult.showsInstalledSectionFirst)
        XCTAssertEqual(searchResult.running.map(\.bundleID), [alphaTwo.bundleID])
        XCTAssertEqual(searchResult.installed.map(\.bundleID), [alphaOne.bundleID])
    }
}
