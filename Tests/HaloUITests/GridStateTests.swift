import XCTest
import Foundation
@testable import HaloUI

@MainActor
final class GridStateTests: XCTestCase {
    private func app(_ id: String, _ name: String) -> GridState.GridApp {
        GridState.GridApp(bundleID: id, name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"))
    }

    func test_filteredApps_matchesNameAndBundleID_caseInsensitively() {
        let state = GridState()
        state.apps = [app("com.example.Editor", "Notes"), app("com.example.mail", "Mail")]

        state.searchQuery = "  EDIT  "
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.Editor"])

        state.searchQuery = "MAIL"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.mail"])
    }

    func test_filteredApps_supportsAcronymCamelCaseAndFuzzyRanking() {
        let state = GridState()
        state.apps = [
            app("com.apple.Finder", "Finder"),
            app("com.microsoft.VSCode", "Visual Studio Code"),
            app("com.apple.ActivityMonitor", "Activity Monitor"),
            app("com.apple.Safari", "Safari"),
            app("com.apple.dt.Xcode", "Xcode"),
        ]

        // Initials / acronym match
        state.searchQuery = "vsc"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.microsoft.VSCode")

        state.searchQuery = "am"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.ActivityMonitor")

        // Fuzzy subsequence match
        state.searchQuery = "fdr"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.Finder")

        // Prefix beats loose fuzzy match
        state.searchQuery = "saf"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.Safari")
    }

    func test_filteredApps_invalidatesWhenAppsAreReplacedOrMoved() {
        let state = GridState()
        state.apps = [app("com.example.a", "Alpha"), app("com.example.b", "Beta")]
        state.searchQuery = "example"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.a", "com.example.b"])

        state.moveApp(bundleID: "com.example.b", near: "com.example.a")
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.b", "com.example.a"])

        state.apps = [app("com.example.c", "Gamma")]
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.c"])
    }

    func test_searchInput_seedsFirstMatchForReturnCommit_andClearResetsQuery() {
        let state = GridState()
        state.apps = [app("com.example.alpha", "Alpha"), app("com.example.beta", "Beta")]

        state.appendSearch("b")
        XCTAssertEqual(state.selectedBundleID, "com.example.beta")

        state.clearSearch()
        XCTAssertEqual(state.searchQuery, "")
        XCTAssertEqual(state.filteredApps.count, 2)
    }

    func test_searchAcceptsSpaces_soMultiWordNamesStayFindable() {
        let state = GridState()
        state.apps = [app("com.example.studio", "Visual Studio"), app("com.example.visual", "Visualizer")]

        "visual s".forEach { state.appendSearch($0) }

        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.studio"])
        XCTAssertEqual(state.selectedBundleID, "com.example.studio")
    }

    func test_runningAppsBoostEvenWithoutUsageHistory() {
        let apps = [
            app("com.example.a", "Alpha"),
            app("com.example.z", "Zeta"),
        ]
        let ordered = GridState.orderApps(apps, usageRecords: [], runningBundleIDs: ["com.example.z"])
        XCTAssertEqual(ordered.first?.bundleID, "com.example.z")
    }

    func test_endVisit_dropsTheLaunchHighlightButKeepsWhatIsOnScreen() {
        let state = GridState()
        let ids = ["com.example.a", "com.example.b", "com.example.c"]
        state.apps = ids.map { app($0, $0) }
        state.lens.sync(ids: ids, metrics: .scaled(1))
        state.searchQuery = "example"
        state.selectedBundleID = "com.example.b"
        state.hoveredBundleID = "com.example.b"
        state.committingBundleID = "com.example.b"

        state.endVisit()

        XCTAssertNil(state.committingBundleID)
        XCTAssertNil(state.hoveredBundleID)
        XCTAssertFalse(state.lens.isMoving)
        XCTAssertEqual(state.lens.cells.count, ids.count)
        XCTAssertEqual(state.searchQuery, "example")
        XCTAssertEqual(state.selectedBundleID, "com.example.b")
    }

    func test_pointerSelectionPause_coversEveryMotionSource() {
        let state = GridState()
        XCTAssertFalse(state.isPointerSelectionPaused)

        state.pointerSelectionSuppressed = true
        XCTAssertTrue(state.isPointerSelectionPaused)
        state.pointerSelectionSuppressed = false

        let ids = ["com.example.a", "com.example.b"]
        state.lens.sync(ids: ids, metrics: .scaled(1))
        state.lens.scroll(by: CGSize(width: 10, height: 0), phase: .changed)
        XCTAssertTrue(state.isPointerSelectionPaused, "active scroll pauses pointer selection")
        state.lens.stop()
        XCTAssertFalse(state.isPointerSelectionPaused)
    }
}
