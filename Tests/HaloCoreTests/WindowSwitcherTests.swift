import XCTest
@testable import HaloCore

private actor FakeWindowRuntime: WindowRuntime {
    private let windows: [AppWindowSummary]
    private let raiseResult: Bool
    private(set) var listCalls: [(bundleID: String, limit: Int)] = []
    private(set) var raiseCalls: [(id: Int, bundleID: String)] = []

    init(windows: [AppWindowSummary] = [], raiseResult: Bool = true) {
        self.windows = windows
        self.raiseResult = raiseResult
    }

    func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary] {
        listCalls.append((bundleID, limit))
        return windows
    }

    func raiseWindow(id: Int, bundleID: String) async -> Bool {
        raiseCalls.append((id, bundleID))
        return raiseResult
    }
}

private actor TitleAwareWindowRuntime: WindowRuntime {
    private let raiseResult: Bool
    private(set) var legacyRaiseCalls: [(id: Int, bundleID: String)] = []
    private(set) var titledRaiseCalls: [(id: Int, title: String?, bundleID: String)] = []

    init(raiseResult: Bool = true) {
        self.raiseResult = raiseResult
    }

    func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary] {
        []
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

private func window(_ id: Int, _ title: String, minimized: Bool = false) -> AppWindowSummary {
    AppWindowSummary(id: id, title: title, isMinimized: minimized)
}

final class WindowSwitcherTests: XCTestCase {
    func test_emptyList_returnsEmpty() async {
        let runtime = FakeWindowRuntime()
        let switcher = WindowSwitcher(runtime: runtime)
        let result = await switcher.switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(result, [])
        let calls = await runtime.listCalls
        XCTAssertEqual(calls.map(\.bundleID), ["com.test.app"])
        XCTAssertEqual(calls.map(\.limit), [WindowSwitcher.maxDisplayedWindows])
    }

    func test_singleWindow_returnsEmpty() async {
        let switcher = WindowSwitcher(runtime: FakeWindowRuntime(windows: [window(0, "Only")]))
        let result = await switcher.switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(result, [])
    }

    func test_twoWindows_areReturnedInOrder() async {
        let windows = [window(0, "A"), window(1, "B", minimized: true)]
        let switcher = WindowSwitcher(runtime: FakeWindowRuntime(windows: windows))
        let result = await switcher.switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(result, windows)
    }

    func test_manyWindows_truncateToMaxDisplayed() async {
        let windows = (0..<8).map { window($0, "W\($0)") }
        let switcher = WindowSwitcher(runtime: FakeWindowRuntime(windows: windows))
        let result = await switcher.switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(WindowSwitcher.maxDisplayedWindows, 5)
        XCTAssertEqual(result.map(\.id), [0, 1, 2, 3, 4])
    }

    func test_emptyTitles_areFiltered_beforeCountThreshold() async {
        let windows = [window(0, ""), window(1, "Real"), window(2, "   \n")]
        let switcher = WindowSwitcher(runtime: FakeWindowRuntime(windows: windows))
        let result = await switcher.switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(result, [], "one titled window is not worth a capsule row")

        let mixed = [window(0, ""), window(1, "One"), window(2, "Two")]
        let mixedResult = await WindowSwitcher(runtime: FakeWindowRuntime(windows: mixed))
            .switchableWindows(forBundleID: "com.test.app")
        XCTAssertEqual(mixedResult.map(\.id), [1, 2])
    }

    func test_raise_delegatesToRuntime() async {
        let runtime = FakeWindowRuntime(raiseResult: false)
        let switcher = WindowSwitcher(runtime: runtime)
        let ok = await switcher.raise(windowID: 3, bundleID: "com.test.app")
        XCTAssertFalse(ok)
        let calls = await runtime.raiseCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.id, 3)
        XCTAssertEqual(calls.first?.bundleID, "com.test.app")
    }

    func test_raiseWithTitle_forwardsTitleToTitleAwareRuntime() async {
        let runtime = TitleAwareWindowRuntime(raiseResult: true)
        let switcher = WindowSwitcher(runtime: runtime)

        let okTitled = await switcher.raise(windowID: 2, title: "Project Notes", bundleID: "com.test.app")
        let okUntitled = await switcher.raise(windowID: 4, bundleID: "com.test.app")
        XCTAssertTrue(okTitled)
        XCTAssertTrue(okUntitled)

        let titledCalls = await runtime.titledRaiseCalls
        let legacyCalls = await runtime.legacyRaiseCalls
        XCTAssertTrue(legacyCalls.isEmpty)
        XCTAssertEqual(titledCalls.count, 2)
        XCTAssertEqual(titledCalls[0].id, 2)
        XCTAssertEqual(titledCalls[0].title, "Project Notes")
        XCTAssertEqual(titledCalls[0].bundleID, "com.test.app")
        XCTAssertEqual(titledCalls[1].id, 4)
        XCTAssertNil(titledCalls[1].title)
        XCTAssertEqual(titledCalls[1].bundleID, "com.test.app")
    }

    func test_raiseWithTitle_legacyRuntimeFallsBackViaDefaultExtension() async {
        let runtime = FakeWindowRuntime(raiseResult: true)
        let switcher = WindowSwitcher(runtime: runtime)

        let ok = await switcher.raise(windowID: 5, title: "Spec Draft", bundleID: "com.test.legacy")
        XCTAssertTrue(ok)

        let calls = await runtime.raiseCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.id, 5)
        XCTAssertEqual(calls.first?.bundleID, "com.test.legacy")
    }
}
