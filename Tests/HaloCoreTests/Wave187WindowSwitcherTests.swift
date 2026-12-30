import XCTest
@testable import HaloCore

private actor RecordingWindowRuntime: WindowRuntime {
    private let windows: [AppWindowSummary]
    private let raiseResult: Bool
    private(set) var listCalls: [(bundleID: String, limit: Int)] = []
    private(set) var legacyRaiseCalls: [(id: Int, bundleID: String)] = []
    private(set) var titledRaiseCalls: [(id: Int, title: String?, bundleID: String)] = []

    init(windows: [AppWindowSummary] = [], raiseResult: Bool = true) {
        self.windows = windows
        self.raiseResult = raiseResult
    }

    func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary] {
        listCalls.append((bundleID, limit))
        return windows
    }

    func raiseWindow(id: Int, bundleID: String) async -> Bool {
        legacyRaiseCalls.append((id, bundleID))
        return raiseResult
    }

    func raiseWindow(id: Int, title: String?, bundleID: String) async -> Bool {
        titledRaiseCalls.append((id, title, bundleID))
        return raiseResult
    }
}

private func makeWindow(_ id: Int, _ title: String, minimized: Bool = false) -> AppWindowSummary {
    AppWindowSummary(id: id, title: title, isMinimized: minimized)
}

final class Wave187WindowSwitcherTests: XCTestCase {
    func test_switchableWindows_rejectsBlankBundleID_andTrimsValidBundleID() async {
        let windows = [makeWindow(0, "Alpha"), makeWindow(1, "Beta")]
        let runtime = RecordingWindowRuntime(windows: windows)
        let switcher = WindowSwitcher(runtime: runtime)

        for blank in ["", "   ", "\t\n\r "] {
            let result = await switcher.switchableWindows(forBundleID: blank)
            XCTAssertEqual(result, [], "blank bundleID should return []")
        }
        let callsAfterBlanks = await runtime.listCalls
        XCTAssertTrue(callsAfterBlanks.isEmpty, "runtime.listWindows must not be called for blank bundleIDs")

        let validResult = await switcher.switchableWindows(forBundleID: " \tcom.test.trimmed \n")
        XCTAssertEqual(validResult, windows)
        let callsAfterValid = await runtime.listCalls
        XCTAssertEqual(callsAfterValid.count, 1)
        XCTAssertEqual(callsAfterValid[0].bundleID, "com.test.trimmed")
        XCTAssertEqual(callsAfterValid[0].limit, WindowSwitcher.maxDisplayedWindows)
    }

    func test_switchableWindows_filtersNegativeIDs_andDeduplicatesIDsBeforeThreshold() async {
        // Negative IDs are dropped before the >= 2 window threshold.
        let negativeOnly = [
            makeWindow(-1, "Negative One"),
            makeWindow(Int.min, "Negative Min"),
            makeWindow(0, "Only Valid"),
        ]
        let negativeResult = await WindowSwitcher(runtime: RecordingWindowRuntime(windows: negativeOnly))
            .switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(negativeResult, [])

        // Duplicate IDs collapse to one before the >= 2 window threshold.
        let duplicateOnly = [
            makeWindow(4, "First Four"),
            makeWindow(4, "Duplicate Four"),
        ]
        let duplicateResult = await WindowSwitcher(runtime: RecordingWindowRuntime(windows: duplicateOnly))
            .switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(duplicateResult, [])

        // Mixed list: skips negative IDs and blank titles without poisoning seenIDs,
        // keeps first valid occurrence per ID in order, and caps at maxDisplayedWindows.
        let mixed = [
            makeWindow(-3, "Bad Negative"),
            makeWindow(1, "First 1"),
            makeWindow(1, "Shadowed 1", minimized: true),
            makeWindow(2, "   \n"),
            makeWindow(2, "Valid 2", minimized: true),
            makeWindow(3, "Third"),
            makeWindow(3, "Shadowed 3"),
            makeWindow(4, "Fourth"),
            makeWindow(5, "Fifth"),
            makeWindow(6, "Sixth"),
        ]
        let mixedResult = await WindowSwitcher(runtime: RecordingWindowRuntime(windows: mixed))
            .switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(mixedResult.map(\.id), [1, 2, 3, 4, 5])
        XCTAssertEqual(mixedResult.map(\.title), ["First 1", "Valid 2", "Third", "Fourth", "Fifth"])
        XCTAssertEqual(mixedResult.map(\.isMinimized), [false, true, false, false, false])
    }

    func test_raise_rejectsNegativeWindowIDOrBlankBundleID_andNormalizesTitleAndBundleID() async {
        let runtime = RecordingWindowRuntime(raiseResult: true)
        let switcher = WindowSwitcher(runtime: runtime)

        // Negative window IDs are rejected without calling runtime.
        let negOne = await switcher.raise(windowID: -1, title: "Doc", bundleID: "com.test.app")
        let negMin = await switcher.raise(windowID: Int.min, bundleID: "com.test.app")
        XCTAssertFalse(negOne)
        XCTAssertFalse(negMin)

        // Blank bundleIDs are rejected without calling runtime.
        let emptyBundle = await switcher.raise(windowID: 0, title: "Doc", bundleID: "")
        let wsBundle = await switcher.raise(windowID: 2, title: "Doc", bundleID: "  \t\n ")
        let wsBundleLegacy = await switcher.raise(windowID: 3, bundleID: "\n ")
        XCTAssertFalse(emptyBundle)
        XCTAssertFalse(wsBundle)
        XCTAssertFalse(wsBundleLegacy)

        let callsAfterRejections = await runtime.titledRaiseCalls
        let legacyAfterRejections = await runtime.legacyRaiseCalls
        XCTAssertTrue(callsAfterRejections.isEmpty)
        XCTAssertTrue(legacyAfterRejections.isEmpty)

        // Valid raises trim bundleID and normalize title (blank -> nil, padded -> trimmed).
        let okTrimmedTitle = await switcher.raise(
            windowID: 0,
            title: "  Project Spec \n",
            bundleID: "  com.test.app\t\n"
        )
        let okBlankTitle = await switcher.raise(
            windowID: 2,
            title: "  \t\n ",
            bundleID: " com.test.app "
        )
        let okEmptyTitle = await switcher.raise(
            windowID: 3,
            title: "",
            bundleID: "com.test.app"
        )
        let okNilTitle = await switcher.raise(
            windowID: 4,
            title: nil,
            bundleID: "\ncom.test.other  "
        )
        XCTAssertTrue(okTrimmedTitle)
        XCTAssertTrue(okBlankTitle)
        XCTAssertTrue(okEmptyTitle)
        XCTAssertTrue(okNilTitle)

        let titledCalls = await runtime.titledRaiseCalls
        let legacyCalls = await runtime.legacyRaiseCalls
        XCTAssertTrue(legacyCalls.isEmpty)
        XCTAssertEqual(titledCalls.count, 4)

        XCTAssertEqual(titledCalls[0].id, 0)
        XCTAssertEqual(titledCalls[0].title, "Project Spec")
        XCTAssertEqual(titledCalls[0].bundleID, "com.test.app")

        XCTAssertEqual(titledCalls[1].id, 2)
        XCTAssertNil(titledCalls[1].title)
        XCTAssertEqual(titledCalls[1].bundleID, "com.test.app")

        XCTAssertEqual(titledCalls[2].id, 3)
        XCTAssertNil(titledCalls[2].title)
        XCTAssertEqual(titledCalls[2].bundleID, "com.test.app")

        XCTAssertEqual(titledCalls[3].id, 4)
        XCTAssertNil(titledCalls[3].title)
        XCTAssertEqual(titledCalls[3].bundleID, "com.test.other")
    }
}
