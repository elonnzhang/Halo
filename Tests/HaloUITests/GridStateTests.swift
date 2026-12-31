import XCTest
import Foundation
import AppKit
import HaloCore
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

    func test_searchMatchSummary_reportsMatchedOverTotalOnlyForNonBlankQuery() {
        let state = GridState()
        state.apps = [
            app("com.example.alpha", "Alpha"),
            app("com.example.beta", "Beta"),
            app("com.example.gamma", "Gamma"),
        ]

        XCTAssertNil(state.searchMatchSummary)

        state.searchQuery = "   "
        XCTAssertNil(state.searchMatchSummary)

        state.searchQuery = "beta"
        XCTAssertEqual(state.searchMatchSummary?.matched, 1)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.searchQuery = "example"
        XCTAssertEqual(state.searchMatchSummary?.matched, 3)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.searchQuery = "zzzz"
        XCTAssertEqual(state.searchMatchSummary?.matched, 0)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.clearSearch()
        XCTAssertNil(state.searchMatchSummary)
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

    func test_contextMenuOpen_pausesPointerSelection() {
        let state = GridState()
        let ids = ["com.example.a", "com.example.b"]
        state.apps = ids.map { app($0, $0) }
        state.selectedBundleID = "com.example.a"

        state.isContextMenuOpen = true
        XCTAssertTrue(state.isPointerSelectionPaused)
        state.hoverSelect(at: CGPoint(x: 10, y: 10), iconSize: 40)
        XCTAssertEqual(state.selectedBundleID, "com.example.a", "menu open keeps the menu's target selected")

        state.isContextMenuOpen = false
        XCTAssertFalse(state.isPointerSelectionPaused)
    }

    func test_contextMenuOpen_clearedByEndVisitAndResetViewport() {
        let state = GridState()
        state.isContextMenuOpen = true
        state.endVisit()
        XCTAssertFalse(state.isContextMenuOpen)

        state.isContextMenuOpen = true
        state.resetViewport()
        XCTAssertFalse(state.isContextMenuOpen)
        XCTAssertFalse(state.isPointerSelectionPaused)
    }

    func test_contextMenuClosedAt_preservedByEndVisitAndClearedByResetViewport() {
        let state = GridState()
        XCTAssertEqual(state.contextMenuClosedAt, 0)

        state.isContextMenuOpen = true
        state.contextMenuClosedAt = 1234.5
        state.endVisit()
        XCTAssertFalse(state.isContextMenuOpen)
        XCTAssertEqual(
            state.contextMenuClosedAt,
            1234.5,
            "endVisit() must preserve contextMenuClosedAt so late outside-click events from the closing menu are still ignored"
        )

        state.resetViewport()
        XCTAssertEqual(
            state.contextMenuClosedAt,
            0,
            "resetViewport() must reset contextMenuClosedAt for a fresh ALL visit"
        )
    }

    // MARK: - Zoom anchor includes the menu bar band

    func test_cursorOffset_anchorsOnViewportCentreBelowMenuBarInset() {
        let panel = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for menuBarInset in [CGFloat(0), 24, 38] {
            for pillCount in [1, 3] {
                let inset = GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: menuBarInset)
                // Same inset HoneycombGridView and HaloGridWindow hover hit-testing use.
                let expectedTopPadding = GridState.topChromeTopPadding(menuBarInset: menuBarInset)
                XCTAssertEqual(
                    inset,
                    expectedTopPadding + (pillCount > 1 ? 78 : 42),
                    "inset=\(menuBarInset) pills=\(pillCount)"
                )

                // The visual viewport centre (y-down) maps to a zero zoom anchor.
                let centreYDown = inset + (panel.height - inset) / 2
                let centreMouse = CGPoint(x: panel.midX, y: panel.maxY - centreYDown)
                let atCentre = GridState.cursorOffsetFromViewportCenter(
                    mouse: centreMouse,
                    panelFrame: panel,
                    topSafeInset: inset
                )
                XCTAssertEqual(atCentre.width, 0, accuracy: 0.001)
                XCTAssertEqual(atCentre.height, 0, accuracy: 0.001, "inset=\(menuBarInset) pills=\(pillCount)")

                // A cursor 100pt above that centre anchors exactly -100pt (y-down).
                let above = GridState.cursorOffsetFromViewportCenter(
                    mouse: CGPoint(x: centreMouse.x + 40, y: centreMouse.y + 100),
                    panelFrame: panel,
                    topSafeInset: inset
                )
                XCTAssertEqual(above.width, 40, accuracy: 0.001)
                XCTAssertEqual(above.height, -100, accuracy: 0.001)
            }
        }
        XCTAssertEqual(
            GridState.cursorOffsetFromViewportCenter(
                mouse: CGPoint(x: -5, y: 10),
                panelFrame: panel,
                topSafeInset: 52
            ),
            .zero
        )
    }

    // MARK: - Icon decode stays off the main actor

    private static let finderID = "com.apple.finder"

    private func waitUntil(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func test_requestIconDecode_returnsImmediatelyAndDecodesInBackground() async throws {
        let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.finderID))
        AppIconResolver._resetCacheForTests()
        let state = GridState()
        let revision = state.iconCacheRevision

        state.requestIconDecode(bundleID: Self.finderID, url: url)
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: Self.finderID), "request must not decode synchronously")
        XCTAssertEqual(state.iconCacheRevision, revision)
        XCTAssertTrue(state.isDecodingIcons)

        await waitUntil { state.iconCacheRevision != revision && !state.isDecodingIcons }
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: Self.finderID))
        XCTAssertEqual(state.iconCacheRevision, revision + 1, "one revision bump per decoded batch")

        // Already cached: no new decode work.
        state.requestIconDecode(bundleID: Self.finderID, url: url)
        XCTAssertFalse(state.isDecodingIcons)

        // After a cache eviction, requesting the same bundle ID must
        // re-decode instead of staying stuck on a placeholder.
        AppIconResolver._resetCacheForTests()
        let postEvictionRevision = state.iconCacheRevision
        state.requestIconDecode(bundleID: Self.finderID, url: url)
        XCTAssertTrue(state.isDecodingIcons)
        await waitUntil { state.iconCacheRevision != postEvictionRevision && !state.isDecodingIcons }
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: Self.finderID))
        XCTAssertEqual(state.iconCacheRevision, postEvictionRevision + 1)
    }

    func test_boundedCache_enforcesCountAndCostLRUAndSurvivesConcurrentAccess() async {
        // Count-limit LRU eviction preserves recently accessed entries.
        let countCache = AppIconResolver.BoundedCache<Int>(countLimit: 2)
        countCache.setValue(1, forKey: "a")
        countCache.setValue(2, forKey: "b")
        XCTAssertEqual(countCache.value(forKey: "a"), 1, "touching 'a' refreshes its recency")
        countCache.setValue(3, forKey: "c")
        XCTAssertEqual(countCache.count, 2)
        XCTAssertEqual(countCache.value(forKey: "a"), 1)
        XCTAssertNil(countCache.value(forKey: "b"), "least-recently-used key must evict")
        XCTAssertEqual(countCache.value(forKey: "c"), 3)

        // Cost-limit eviction tracks replacements without double-counting.
        let costCache = AppIconResolver.BoundedCache<Int>(countLimit: 10, totalCostLimit: 100)
        costCache.setValue(1, forKey: "x", cost: 60)
        costCache.setValue(2, forKey: "x", cost: 40)
        XCTAssertEqual(costCache.totalCost, 40)
        costCache.setValue(3, forKey: "y", cost: 50)
        XCTAssertEqual(costCache.totalCost, 90)
        costCache.setValue(4, forKey: "z", cost: 30)
        XCTAssertNil(costCache.value(forKey: "x"), "oldest key evicts when total cost exceeds limit")
        XCTAssertEqual(costCache.value(forKey: "y"), 3)
        XCTAssertEqual(costCache.value(forKey: "z"), 4)
        XCTAssertEqual(costCache.totalCost, 80)

        // Oversized entry exceeding totalCostLimit removes any prior entry and
        // is not cached, preserving other valid entries and the cost ceiling.
        costCache.setValue(99, forKey: "y", cost: 150)
        XCTAssertNil(costCache.value(forKey: "y"))
        XCTAssertEqual(costCache.value(forKey: "z"), 4)
        XCTAssertEqual(costCache.totalCost, 30)

        // setValueIfAbsent keeps existing entries untouched.
        costCache.setValueIfAbsent(42, forKey: "z", cost: 10)
        XCTAssertEqual(costCache.value(forKey: "z"), 4)
        costCache.setValueIfAbsent(42, forKey: "w", cost: 10)
        XCTAssertEqual(costCache.value(forKey: "w"), 42)

        // Concurrent readers, writers, and eviction respect count and cost limits.
        let shared = AppIconResolver.BoundedCache<Int>(countLimit: 16, totalCostLimit: 16 * 1024)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<64 {
                group.addTask {
                    shared.setValue(i, forKey: "k\(i)", cost: 1024)
                }
                group.addTask {
                    _ = shared.value(forKey: "k\(i / 2)")
                }
            }
        }
        XCTAssertLessThanOrEqual(shared.count, 16)
        XCTAssertLessThanOrEqual(shared.totalCost, 16 * 1024)
        XCTAssertGreaterThan(shared.count, 0)
    }

    func test_identityColor_cacheMissNeverDecodesIconOnMainActor() async {
        AppIconResolver._resetCacheForTests()
        let state = GridState()
        let revision = state.identityColorRevision

        XCTAssertNil(state.identityColor(for: Self.finderID))
        XCTAssertNil(
            AppIconResolver.cachedCGIcon(for: Self.finderID),
            "identityColor(for:) must not call cgIcon on the main actor"
        )
        // A repeated lookup while extraction is in flight stays a cheap no-op.
        XCTAssertNil(state.identityColor(for: Self.finderID))

        await waitUntil { state.identityColorRevision != revision }
        XCTAssertEqual(state.identityColorRevision, revision + 1)
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: Self.finderID), "background task decoded and cached the icon")
        XCTAssertNotNil(state.identityColor(for: Self.finderID))
    }

    // MARK: - Running-Only filter

    func test_runningOnlyFilter_filtersToRunningBundleIDsPreservingUsageRankOrder() {
        let state = GridState()
        // Ordered by usage rank (index 0 is highest rank).
        state.apps = [
            app("com.example.rank0", "Xcode"),
            app("com.example.rank1", "Safari"),
            app("com.example.rank2", "Notes"),
            app("com.example.rank3", "Terminal"),
        ]
        state.runningBundleIDs = ["com.example.rank3", "com.example.rank1", "com.example.uncatalogued"]

        XCTAssertEqual(state.runningAppsCount, 2)
        XCTAssertEqual(state.filteredApps.count, 4)

        state.runningOnlyFilter = true

        XCTAssertEqual(
            state.filteredApps.map(\.bundleID),
            ["com.example.rank1", "com.example.rank3"],
            "running-only filter must preserve usage rank order from apps"
        )
    }

    func test_runningOnlyFilter_combinedWithSearchQuery_intersectsCleanly() {
        let state = GridState()
        state.apps = [
            app("com.apple.Safari", "Safari"),
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.spotify.client", "Spotify"),
            app("com.apple.mail", "Mail"),
        ]
        state.runningBundleIDs = ["com.tinyspeck.slackmacgap", "com.apple.mail"]

        state.searchQuery = "s"
        XCTAssertEqual(
            state.filteredApps.map(\.bundleID),
            ["com.tinyspeck.slackmacgap", "com.apple.Safari", "com.spotify.client"]
        )

        state.runningOnlyFilter = true
        XCTAssertEqual(
            state.filteredApps.map(\.bundleID),
            ["com.tinyspeck.slackmacgap"],
            "running-only + searchQuery must return only running apps matching the query"
        )

        state.searchQuery = "safari"
        XCTAssertTrue(state.filteredApps.isEmpty, "non-running exact search match is excluded while runningOnlyFilter is on")

        state.runningOnlyFilter = false
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.apple.Safari"])
    }

    func test_searchMatchSummary_isNonNilWhenRunningOnlyFilterActiveWithEmptyQuery() {
        let state = GridState()
        state.apps = [
            app("com.example.a", "Alpha"),
            app("com.example.b", "Beta"),
            app("com.example.c", "Gamma"),
        ]
        state.runningBundleIDs = ["com.example.a", "com.example.c"]

        XCTAssertNil(state.searchMatchSummary)

        state.runningOnlyFilter = true
        XCTAssertEqual(state.searchMatchSummary?.matched, 2)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.searchQuery = "   "
        XCTAssertEqual(state.searchMatchSummary?.matched, 2)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.searchQuery = "gamma"
        XCTAssertEqual(state.searchMatchSummary?.matched, 1)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)

        state.runningBundleIDs = []
        state.searchQuery = ""
        XCTAssertEqual(state.searchMatchSummary?.matched, 0)
        XCTAssertEqual(state.searchMatchSummary?.total, 3)
    }

    func test_runningBundleIDsChange_whileRunningOnlyFilterActive_updatesFilteredAppsAndShiftsSelection() {
        let state = GridState()
        state.apps = [
            app("com.example.a", "Alpha"),
            app("com.example.b", "Beta"),
            app("com.example.c", "Gamma"),
        ]
        state.runningBundleIDs = ["com.example.a", "com.example.b", "com.example.c"]
        state.runningOnlyFilter = true
        state.selectedBundleID = "com.example.b"
        state.hoveredBundleID = "com.example.b"

        // Quitting the currently selected app shifts selection onto a valid remaining app.
        state.runningBundleIDs.remove("com.example.b")
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.a", "com.example.c"])
        XCTAssertEqual(state.selectedBundleID, "com.example.a")
        XCTAssertNil(state.hoveredBundleID)

        // Quitting a non-selected running app preserves the still-valid selection.
        state.runningBundleIDs.remove("com.example.c")
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.a"])
        XCTAssertEqual(state.selectedBundleID, "com.example.a")

        // Quitting the last remaining running app leaves filteredApps empty and selection nil.
        state.runningBundleIDs.remove("com.example.a")
        XCTAssertTrue(state.filteredApps.isEmpty)
        XCTAssertNil(state.selectedBundleID)
    }

    func test_toggleRunningOnlyFilter_reconcilesSelectionAndRestoresList() {
        let state = GridState()
        state.apps = [
            app("com.example.a", "Alpha"),
            app("com.example.b", "Beta"),
            app("com.example.c", "Gamma"),
        ]
        state.runningBundleIDs = ["com.example.b", "com.example.c"]
        state.selectedBundleID = "com.example.a"
        state.hoveredBundleID = "com.example.a"

        state.toggleRunningOnlyFilter()
        XCTAssertTrue(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.b", "com.example.c"])
        XCTAssertEqual(state.selectedBundleID, "com.example.b")
        XCTAssertNil(state.hoveredBundleID)

        // Keeping selection on a valid running app when already selected.
        state.selectedBundleID = "com.example.c"
        state.toggleRunningOnlyFilter()
        XCTAssertFalse(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.count, 3)
        XCTAssertEqual(state.selectedBundleID, "com.example.c")

        state.toggleRunningOnlyFilter()
        XCTAssertTrue(state.runningOnlyFilter)
        XCTAssertEqual(state.selectedBundleID, "com.example.c")
    }

    func test_endVisitPreservesRunningOnlyFilter_resetViewportClearsIt() {
        let state = GridState()
        state.apps = [
            app("com.example.a", "Alpha"),
            app("com.example.b", "Beta"),
        ]
        state.runningBundleIDs = ["com.example.b"]

        state.runningOnlyFilter = true
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.b"])

        // endVisit() keeps the on-screen filter intact while ALL fades out.
        state.endVisit()
        XCTAssertTrue(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.b"])

        // Next visit's resetViewport() clears the filter cleanly.
        state.resetViewport()
        XCTAssertFalse(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.count, 2)
    }

    // MARK: - Search ranking edge cases (CamelCase, acronyms, diacritics, CJK, bundle ID)

    func test_search_tierPrecedence_exactBeatsPrefixBeatsAcronymBeatsFuzzy() {
        let state = GridState()
        state.apps = [
            app("com.example.fuzzy", "Abstract"),               // Tier 5 fuzzy subsequence (a..r..c)
            app("com.example.acronym", "Apple Remote Control"), // Tier 3 acronym ("arc")
            app("com.example.prefix", "Archive Utility"),       // Tier 2 prefix ("arc...")
            app("company.thebrowser.Browser", "Arc"),           // Tier 1 exact ("arc")
        ]
        state.searchQuery = "arc"
        XCTAssertEqual(
            state.filteredApps.map(\.bundleID),
            [
                "company.thebrowser.Browser",
                "com.example.prefix",
                "com.example.acronym",
                "com.example.fuzzy",
            ]
        )
    }

    func test_search_camelCaseAcronymAndBundleIDFallback() {
        let state = GridState()
        state.apps = [
            app("com.apple.ActivityMonitor", "ActivityMonitor"),
            app("com.microsoft.VSCode", "Visual Studio Code"),
            app("com.apple.dt.Xcode", "Xcode"),
            app("com.googlecode.iterm2", "iTerm"),
        ]

        state.searchQuery = "vsc"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.microsoft.VSCode")

        state.searchQuery = "am"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.ActivityMonitor")

        state.searchQuery = "googlecode"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.googlecode.iterm2"])
    }

    func test_search_diacriticsCJKAndWhitespaceTrimming() {
        let state = GridState()
        // Intentionally use a bundleID that does NOT contain "cafe" so the test
        // proves diacritic-insensitive name matching rather than Tier 6 fallback.
        state.apps = [
            app("com.example.notesapp", "Café Notes"),
            app("com.example.wechat", "微信"),
            app("com.apple.finder", "Finder"),
        ]

        state.searchQuery = "  cafe  "
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.notesapp"])

        state.searchQuery = "微信"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.wechat"])

        state.searchQuery = "   "
        XCTAssertEqual(state.filteredApps.count, 3, "whitespace-only query must behave as unfiltered")
    }

    func test_search_multiCharCaseFolding_matchesExactPrefixAndSubsequence() throws {
        let state = GridState()
        // Neutral bundle IDs ensure matches come from app names rather than Tier 6 bundleID fallback.
        state.apps = [
            app("com.example.a", "Straße"),
            app("com.example.b", "ﬁle Manager"),
            app("com.example.c", "Oﬃce"),
            app("com.example.d", "My ﬁxle"),
        ]

        // Tier 5 subsequence across "ß" -> "ss"
        state.searchQuery = "sts"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.a"])
        let stsScore = try XCTUnwrap(GridState.fuzzyScore(query: "sts", name: "Straße", bundleID: "com.example.a"))
        XCTAssertGreaterThan(stsScore, 340)
        XCTAssertLessThan(stsScore, 640)

        // Tier 1 exact match across "ß" -> "ss"
        state.searchQuery = "strasse"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.a"])
        XCTAssertEqual(GridState.fuzzyScore(query: "strasse", name: "Straße", bundleID: "com.example.a"), 1200)

        // Tier 5 subsequence ("fl") and Tier 2 prefix ("file") across "ﬁ" -> "fi"
        state.searchQuery = "fl"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.example.b")

        state.searchQuery = "file"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.b", "com.example.d"])

        // Tier 5 subsequence across "ﬃ" -> "ffi"
        state.searchQuery = "ofce"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.c"])
    }

    func test_search_tier4WordBoundaryBonus_staysAlignedAfterMultiCharExpansion() throws {
        // Space-separated word boundary after "ß" -> "ss" (folded offset 8)
        let spaceBoundary = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "Straße Notes", bundleID: "com.example.a")
        )
        let midWord = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "Straßexnotes", bundleID: "com.example.b")
        )
        XCTAssertEqual(spaceBoundary - midWord, 80, "word-boundary bonus must stay aligned after multi-char expansion")

        // CamelCase word boundary after "ß" -> "ss" (folded offset 7)
        let camelBoundary = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "StraßeNotes", bundleID: "com.example.c")
        )
        let nonCamel = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "Straßenotes", bundleID: "com.example.d")
        )
        XCTAssertEqual(camelBoundary - nonCamel, 80, "CamelCase boundary must survive case folding after expansion")

        // Trailing character whose folded offset equals unfolded name.count must not crash or lose boundary
        let trailingCamel = try XCTUnwrap(
            GridState.fuzzyScore(query: "e", name: "StraßE", bundleID: "com.example.e")
        )
        let trailingLower = try XCTUnwrap(
            GridState.fuzzyScore(query: "e", name: "Straße", bundleID: "com.example.f")
        )
        XCTAssertEqual(trailingCamel - trailingLower, 80)

        // Substring starting inside an expanded ligature ("ﬁ" -> "fi") must not get a false word-boundary bonus
        let midLigature = try XCTUnwrap(
            GridState.fuzzyScore(query: "ile", name: "ﬁle", bundleID: "com.example.g")
        )
        XCTAssertEqual(midLigature, 640 - 4)
    }

    // MARK: - Hardened geometry, navigation, and search edge cases

    func test_viewportTopSafeInset_guardsNonFiniteNegativeAndExtremeInputs() {
        let nonFiniteInsets: [CGFloat] = [.nan, .infinity, -.infinity]
        for inset in nonFiniteInsets {
            XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: inset), 18)
            XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: inset), 60)
            XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 3, menuBarInset: inset), 96)
        }

        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: -100), 18)
        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: -0.5), 18)
        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: 0), 18)
        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: 8), 18)
        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: 24), 34)
        XCTAssertEqual(GridState.topChromeTopPadding(menuBarInset: 38), 48)

        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: Int.min, menuBarInset: -100), 60)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 0, menuBarInset: -0.5), 60)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 0), 60)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 2, menuBarInset: 0), 96)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 24), 76)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 2, menuBarInset: 24), 112)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: 1, menuBarInset: 38), 90)
        XCTAssertEqual(GridState.viewportTopSafeInset(profilePillCount: Int.max, menuBarInset: 38), 126)
    }

    func test_cursorOffsetFromViewportCenter_guardsNonFiniteAndDegenerateInputs() {
        let validPanel = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let validMouse = CGPoint(x: 720, y: 450)

        // Non-finite mouse coordinates
        for badMouse in [
            CGPoint(x: CGFloat.nan, y: 450),
            CGPoint(x: 720, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 450),
            CGPoint(x: 720, y: -CGFloat.infinity),
        ] {
            XCTAssertEqual(
                GridState.cursorOffsetFromViewportCenter(mouse: badMouse, panelFrame: validPanel, topSafeInset: 52),
                .zero
            )
        }

        // Null, infinite, empty, negative-size, non-finite, and maxX/maxY-overflow panel frames
        let badFrames: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: 0, height: 900),
            CGRect(x: 0, y: 0, width: 1440, height: 0),
            CGRect(x: 0, y: 0, width: -100, height: 900),
            CGRect(x: 0, y: 0, width: 1440, height: -100),
            CGRect(x: CGFloat.nan, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: CGFloat.infinity, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 900),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 900),
            CGRect(x: 0, y: CGFloat.greatestFiniteMagnitude, width: 1440, height: CGFloat.greatestFiniteMagnitude),
        ]
        for badFrame in badFrames {
            XCTAssertEqual(
                GridState.cursorOffsetFromViewportCenter(mouse: validMouse, panelFrame: badFrame, topSafeInset: 52),
                .zero
            )
        }

        // Non-finite topSafeInset returns .zero
        for badInset in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                GridState.cursorOffsetFromViewportCenter(mouse: validMouse, panelFrame: validPanel, topSafeInset: badInset),
                .zero
            )
        }

        // Negative topSafeInset clamps to 0
        let withNegative = GridState.cursorOffsetFromViewportCenter(
            mouse: validMouse,
            panelFrame: validPanel,
            topSafeInset: -40
        )
        let withZero = GridState.cursorOffsetFromViewportCenter(
            mouse: validMouse,
            panelFrame: validPanel,
            topSafeInset: 0
        )
        XCTAssertEqual(withNegative.width, withZero.width, accuracy: 0.001)
        XCTAssertEqual(withNegative.height, withZero.height, accuracy: 0.001)

        // Oversized topSafeInset (> frame.height) still produces a finite offset
        let oversized = GridState.cursorOffsetFromViewportCenter(
            mouse: validMouse,
            panelFrame: validPanel,
            topSafeInset: 1200
        )
        XCTAssertTrue(oversized.width.isFinite && oversized.height.isFinite)
    }

    func test_cursorOffsetFromViewportCenter_acceptsTopAndRightEdgesInclusively() {
        let panel = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let inset: CGFloat = 86
        let expectedCentreY = inset + (panel.height - inset) / 2

        // Top edge (y == maxY -> localY == 0).
        let topEdge = GridState.cursorOffsetFromViewportCenter(
            mouse: CGPoint(x: panel.midX, y: panel.maxY),
            panelFrame: panel,
            topSafeInset: inset
        )
        XCTAssertEqual(topEdge.width, 0, accuracy: 0.001)
        XCTAssertEqual(topEdge.height, -expectedCentreY, accuracy: 0.001)

        // Right edge (x == maxX -> localX == width).
        let rightEdge = GridState.cursorOffsetFromViewportCenter(
            mouse: CGPoint(x: panel.maxX, y: panel.maxY - expectedCentreY),
            panelFrame: panel,
            topSafeInset: inset
        )
        XCTAssertEqual(rightEdge.width, panel.width / 2, accuracy: 0.001)
        XCTAssertEqual(rightEdge.height, 0, accuracy: 0.001)

        // Top-right corner.
        let topRight = GridState.cursorOffsetFromViewportCenter(
            mouse: CGPoint(x: panel.maxX, y: panel.maxY),
            panelFrame: panel,
            topSafeInset: inset
        )
        XCTAssertEqual(topRight.width, panel.width / 2, accuracy: 0.001)
        XCTAssertEqual(topRight.height, -expectedCentreY, accuracy: 0.001)

        // Strictly outside maxX / maxY still falls back to .zero.
        XCTAssertEqual(
            GridState.cursorOffsetFromViewportCenter(
                mouse: CGPoint(x: panel.maxX + 0.5, y: panel.midY),
                panelFrame: panel,
                topSafeInset: inset
            ),
            .zero
        )
        XCTAssertEqual(
            GridState.cursorOffsetFromViewportCenter(
                mouse: CGPoint(x: panel.midX, y: panel.maxY + 0.5),
                panelFrame: panel,
                topSafeInset: inset
            ),
            .zero
        )
    }

    func test_neighbourBundleID_handlesEmptySingleZeroAndExtremeDeltaOrColumns() {
        let state = GridState()

        // Empty list always returns nil
        XCTAssertNil(state.neighbourBundleID(of: nil, delta: 1, columns: 0))
        XCTAssertNil(state.neighbourBundleID(of: "com.example.a", delta: Int.min, columns: -5))

        // Single app always resolves to that app without trapping
        state.apps = [app("com.example.only", "Only")]
        for delta in [Int.min, -10, -1, 0, 1, 10, Int.max] {
            for columns in [Int.min, -3, 0, 1, 5, Int.max] {
                XCTAssertEqual(
                    state.neighbourBundleID(of: "com.example.only", delta: delta, columns: columns),
                    "com.example.only"
                )
            }
        }

        // Multi-app honeycomb: nil/unknown seeds first for delta >= 0 and last for delta < 0
        let ids = (0..<19).map { "com.example.app\($0)" }
        state.apps = ids.map { app($0, $0) }
        let idSet = Set(ids)

        XCTAssertEqual(state.neighbourBundleID(of: nil, delta: 0, columns: 0), ids.first)
        XCTAssertEqual(state.neighbourBundleID(of: nil, delta: 1, columns: -2), ids.first)
        XCTAssertEqual(state.neighbourBundleID(of: nil, delta: Int.max, columns: 0), ids.first)
        XCTAssertEqual(state.neighbourBundleID(of: nil, delta: -1, columns: 0), ids.last)
        XCTAssertEqual(state.neighbourBundleID(of: "com.example.missing", delta: Int.min, columns: -1), ids.last)

        // delta == 0 keeps current selection unchanged
        XCTAssertEqual(state.neighbourBundleID(of: "com.example.app0", delta: 0, columns: 5), "com.example.app0")

        // Extreme deltas (including Int.min which would trap abs()) and columns <= 0 stay safe & valid
        for delta in [Int.min, -100, -5, -1, 1, 5, 100, Int.max] {
            for columns in [Int.min, -4, 0, 1, 5, Int.max] {
                let next = state.neighbourBundleID(of: "com.example.app0", delta: delta, columns: columns)
                XCTAssertNotNil(next)
                if let next {
                    XCTAssertTrue(idSet.contains(next), "unexpected bundleID \(next) for delta=\(delta) columns=\(columns)")
                }
            }
        }

        // Stepping horizontally and vertically from center (app0) moves to distinct neighbours
        let right = state.neighbourBundleID(of: "com.example.app0", delta: 1, columns: 5)
        let left = state.neighbourBundleID(of: "com.example.app0", delta: -1, columns: 5)
        let down = state.neighbourBundleID(of: "com.example.app0", delta: 5, columns: 5)
        let up = state.neighbourBundleID(of: "com.example.app0", delta: -5, columns: 5)
        XCTAssertNotEqual(right, "com.example.app0")
        XCTAssertNotEqual(left, "com.example.app0")
        XCTAssertNotEqual(down, "com.example.app0")
        XCTAssertNotEqual(up, "com.example.app0")
        XCTAssertEqual(Set([right, left, down, up].compactMap { $0 }).count, 4)
    }

    func test_fuzzyScore_edgeCases_emptyWhitespaceCombiningCJKAndLongStrings() throws {
        // Empty / whitespace / tabs / newlines / ideographic spaces return 0
        for blank in ["", "   ", "\t\n\r ", "\u{3000}"] {
            XCTAssertEqual(GridState.fuzzyScore(query: blank, name: "Finder", bundleID: "com.apple.finder"), 0)
            XCTAssertEqual(GridState.fuzzyScore(query: blank, name: "", bundleID: ""), 0)
        }

        // Lone combining mark folds to empty string and must not spuriously match everything
        XCTAssertNil(GridState.fuzzyScore(query: "\u{0301}", name: "Finder", bundleID: "com.apple.finder"))

        // Empty name and bundleID return nil for non-empty query
        XCTAssertNil(GridState.fuzzyScore(query: "finder", name: "", bundleID: ""))

        // Non-ASCII / CJK / emoji matching is deterministic across tiers
        XCTAssertEqual(GridState.fuzzyScore(query: "微信", name: "微信", bundleID: "com.tencent.xinWeChat"), 1200)
        let cjkPrefix = try XCTUnwrap(GridState.fuzzyScore(query: "微信", name: "微信开发者工具", bundleID: "com.tencent.dev"))
        let cjkSubstr = try XCTUnwrap(GridState.fuzzyScore(query: "开发", name: "微信开发者工具", bundleID: "com.tencent.dev"))
        let cjkSubseq = try XCTUnwrap(GridState.fuzzyScore(query: "微具", name: "微信开发者工具", bundleID: "com.tencent.dev"))
        XCTAssertGreaterThan(cjkPrefix, cjkSubstr)
        XCTAssertGreaterThan(cjkSubstr, cjkSubseq)
        XCTAssertGreaterThan(cjkSubseq, 340)

        // Very long repetitive strings stay fast, deterministic, and tier-bounded
        let longPrefix = String(repeating: "a", count: 4000)
        let longName = longPrefix + "Beta"
        let longSubstrQuery = String(repeating: "a", count: 1500) + "Beta"
        let tier4First = try XCTUnwrap(
            GridState.fuzzyScore(query: longSubstrQuery, name: longName, bundleID: "com.example.long")
        )
        let tier4Second = try XCTUnwrap(
            GridState.fuzzyScore(query: longSubstrQuery, name: longName, bundleID: "com.example.long")
        )
        XCTAssertEqual(tier4First, tier4Second)
        XCTAssertGreaterThanOrEqual(tier4First, 520)
        XCTAssertLessThanOrEqual(tier4First, 720)

        // High-bonus subsequence match hits the Tier 5 cap (519) and stays strictly below Tier 4's floor (520)
        let highBonusSubseqName = "Abx Cdx Efx Ghx Ijx Klx Mnx Opx"
        let highBonusSubseqQuery = "ab cd ef gh ij kl mn op"
        let tier5CappedScore = try XCTUnwrap(
            GridState.fuzzyScore(query: highBonusSubseqQuery, name: highBonusSubseqName, bundleID: "com.example.subseq")
        )
        XCTAssertEqual(tier5CappedScore, 519)
        XCTAssertLessThan(tier5CappedScore, 520)

        // Very long subsequence match also stays fast and bounded inside Tier 5 (< 520)
        let longSubseqName = String(repeating: "ab", count: 1000)
        let longSubseqQuery = String(repeating: "a", count: 1000)
        let tier5Score = try XCTUnwrap(
            GridState.fuzzyScore(query: longSubseqQuery, name: longSubseqName, bundleID: "com.example.subseq")
        )
        XCTAssertGreaterThan(tier5Score, 340)
        XCTAssertLessThan(tier5Score, 520)

        // Very long bundleID Tier 6 fallback stays bounded
        let longBundle = String(repeating: "x.", count: 2000) + "target"
        let tier6Score = try XCTUnwrap(
            GridState.fuzzyScore(query: "target", name: "Unrelated", bundleID: longBundle)
        )
        XCTAssertEqual(tier6Score, 120)
    }

    func test_hoverSelect_ignoresNonFinitePointsViewsAndFrames() {
        let state = GridState()
        state.apps = [app("com.example.a", "Alpha"), app("com.example.b", "Beta")]
        state.selectedBundleID = "com.example.a"
        state.hoveredBundleID = "com.example.a"

        // Geometry overload ignores non-finite point, zero/negative/non-finite size, non-finite inset
        state.hoverSelect(at: CGPoint(x: CGFloat.nan, y: 10), viewSize: CGSize(width: 800, height: 600), topSafeInset: 52)
        state.hoverSelect(at: CGPoint(x: 10, y: 10), viewSize: .zero, topSafeInset: 52)
        state.hoverSelect(at: CGPoint(x: 10, y: 10), viewSize: CGSize(width: -100, height: 600), topSafeInset: 52)
        state.hoverSelect(at: CGPoint(x: 10, y: 10), viewSize: CGSize(width: 800, height: 600), topSafeInset: .infinity)
        XCTAssertEqual(state.selectedBundleID, "com.example.a")
        XCTAssertEqual(state.hoveredBundleID, "com.example.a")

        // Cell-frame overload ignores non-finite point and skips degenerate cell frames
        state.cellFrames = [
            "com.example.a": .null,
            "com.example.b": CGRect(x: 100, y: 100, width: 60, height: 60),
        ]
        state.hoverSelect(at: CGPoint(x: CGFloat.infinity, y: 120), iconSize: 60)
        XCTAssertEqual(state.selectedBundleID, "com.example.a")

        state.hoverSelect(at: CGPoint(x: 130, y: 130), iconSize: 60)
        XCTAssertEqual(state.hoveredBundleID, "com.example.b")
        XCTAssertEqual(state.selectedBundleID, "com.example.b")
    }

    func test_searchMutationHelpers_handleEmptyAndNewlineWhitespaceQueries() {
        let state = GridState()
        state.apps = [app("com.example.a", "Alpha"), app("com.example.b", "Beta")]

        // Idempotent on empty query
        state.backspaceSearch()
        state.clearSearch()
        XCTAssertEqual(state.searchQuery, "")
        XCTAssertNil(state.searchMatchSummary)

        // Newline/tab-only query behaves as blank
        state.searchQuery = "\n\t  \r"
        XCTAssertNil(state.searchMatchSummary)
        XCTAssertEqual(state.filteredApps.count, 2)

        // appendSearch + backspaceSearch updates selection cleanly
        state.appendSearch("b")
        XCTAssertEqual(state.selectedBundleID, "com.example.b")
        state.backspaceSearch()
        XCTAssertEqual(state.searchQuery, "\n\t  \r")
        XCTAssertEqual(state.filteredApps.count, 2)
    }

    // MARK: - filteredAppsRevision monotonicity & stability

    func test_filteredAppsRevision_incrementsOnFilterInvalidationAndStaysStableOnNoOps() {
        let state = GridState()
        XCTAssertEqual(state.filteredAppsRevision, 0)

        let alpha = app("com.example.a", "Alpha")
        let beta = app("com.example.b", "Beta")
        let gamma = app("com.example.c", "Gamma")

        // Setting apps increments revision; assigning equal apps is a no-op.
        state.apps = [alpha, beta, gamma]
        XCTAssertEqual(state.filteredAppsRevision, 1)
        state.apps = [alpha, beta, gamma]
        XCTAssertEqual(state.filteredAppsRevision, 1)

        // Reading filteredApps never mutates filteredAppsRevision.
        _ = state.filteredApps
        _ = state.filteredApps
        XCTAssertEqual(state.filteredAppsRevision, 1)

        // Hover-only and selection-only updates keep revision stable.
        state.hoveredBundleID = alpha.bundleID
        state.selectedBundleID = beta.bundleID
        state.cellFrames = [
            alpha.bundleID: CGRect(x: 10, y: 10, width: 60, height: 60),
        ]
        state.hoverSelect(at: CGPoint(x: 30, y: 30), iconSize: 60)
        XCTAssertEqual(state.filteredAppsRevision, 1)

        // Reordering apps via moveApp increments revision.
        state.moveApp(bundleID: beta.bundleID, near: alpha.bundleID)
        XCTAssertEqual(state.filteredAppsRevision, 2)

        // Search query changes increment revision; no-op and whitespace-equivalent queries stay stable.
        state.searchQuery = "   "
        XCTAssertEqual(state.filteredAppsRevision, 2, "blank query on empty query must not bump revision")
        state.searchQuery = "alpha"
        XCTAssertEqual(state.filteredAppsRevision, 3)
        state.searchQuery = "alpha"
        XCTAssertEqual(state.filteredAppsRevision, 3)
        state.searchQuery = "  alpha  "
        XCTAssertEqual(state.filteredAppsRevision, 3, "whitespace-equivalent query must not bump revision")
        state.clearSearch()
        XCTAssertEqual(state.filteredAppsRevision, 4)
        state.clearSearch()
        XCTAssertEqual(state.filteredAppsRevision, 4)

        // runningBundleIDs changes while runningOnlyFilter is off stay stable.
        state.runningBundleIDs = [alpha.bundleID, beta.bundleID]
        XCTAssertEqual(state.filteredAppsRevision, 4)

        // Enabling runningOnlyFilter increments revision; setting same bool stays stable.
        state.runningOnlyFilter = true
        XCTAssertEqual(state.filteredAppsRevision, 5)
        state.runningOnlyFilter = true
        XCTAssertEqual(state.filteredAppsRevision, 5)

        // runningBundleIDs changes while runningOnlyFilter is active increment revision; equal set stays stable.
        state.runningBundleIDs = [alpha.bundleID, beta.bundleID]
        XCTAssertEqual(state.filteredAppsRevision, 5)
        state.runningBundleIDs = [alpha.bundleID]
        XCTAssertEqual(state.filteredAppsRevision, 6)

        // Disabling runningOnlyFilter increments revision.
        state.runningOnlyFilter = false
        XCTAssertEqual(state.filteredAppsRevision, 7)
    }

    // MARK: - O(1) appsByID index, cached runningAppsCount, observer isolation & 200-app search

    func test_appsByIDAndRunningAppsCount_stayStrictlyInSyncAcrossMutations() {
        let state = GridState()
        XCTAssertTrue(state.appsByID.isEmpty)
        XCTAssertNil(state.app(forBundleID: "com.example.a"))
        XCTAssertEqual(state.runningAppsCount, 0)

        let a = app("com.example.a", "Alpha")
        let b = app("com.example.b", "Beta")
        let c = app("com.example.c", "Gamma")
        let d = app("com.example.d", "Delta")

        // Setting runningBundleIDs before apps keeps count 0 until apps populate.
        state.runningBundleIDs = [b.bundleID, "com.example.uncatalogued"]
        XCTAssertEqual(state.runningAppsCount, 0)

        state.apps = [a, b, c]
        XCTAssertEqual(state.appsByID.count, 3)
        XCTAssertEqual(state.app(forBundleID: a.bundleID), a)
        XCTAssertEqual(state.app(forBundleID: b.bundleID), b)
        XCTAssertEqual(state.app(forBundleID: c.bundleID), c)
        XCTAssertNil(state.app(forBundleID: d.bundleID))
        XCTAssertEqual(state.runningAppsCount, 1)

        // Adding/removing running IDs updates cached runningAppsCount accurately.
        state.runningBundleIDs = [a.bundleID, b.bundleID, c.bundleID, "com.example.uncatalogued"]
        XCTAssertEqual(state.runningAppsCount, 3)

        state.runningBundleIDs.remove(b.bundleID)
        XCTAssertEqual(state.runningAppsCount, 2)

        // Replacing apps removes stale entries from appsByID and recalculates runningAppsCount.
        state.apps = [b, d]
        XCTAssertEqual(state.appsByID.count, 2)
        XCTAssertNil(state.app(forBundleID: a.bundleID))
        XCTAssertEqual(state.app(forBundleID: d.bundleID), d)
        XCTAssertEqual(state.runningAppsCount, 0)

        // Reordering via moveApp preserves appsByID and runningAppsCount.
        state.runningBundleIDs = [d.bundleID]
        XCTAssertEqual(state.runningAppsCount, 1)
        state.moveApp(bundleID: d.bundleID, near: b.bundleID)
        XCTAssertEqual(state.app(forBundleID: d.bundleID), d)
        XCTAssertEqual(state.runningAppsCount, 1)

        // Clearing apps empties both appsByID and runningAppsCount.
        state.apps = []
        XCTAssertTrue(state.appsByID.isEmpty)
        XCTAssertEqual(state.runningAppsCount, 0)
    }

    func test_hoverAndSelectionMutations_isolateFromGridStateObjectWillChange() {
        let state = GridState()
        let a = app("com.example.a", "Alpha")
        let b = app("com.example.b", "Beta")
        state.apps = [a, b]

        var gridChanges = 0
        var selectionChanges = 0
        let gridSub = state.objectWillChange.sink { gridChanges += 1 }
        let selectionSub = state.selection.objectWillChange.sink { selectionChanges += 1 }
        defer {
            _ = gridSub
            _ = selectionSub
        }

        state.hoveredBundleID = a.bundleID
        state.selectedBundleID = a.bundleID
        state.hoveredBundleID = b.bundleID
        state.selectedBundleID = b.bundleID
        state.hoveredBundleID = nil

        XCTAssertEqual(gridChanges, 0, "hover/selection sweeps must not invalidate GridState top-level observers")
        XCTAssertEqual(selectionChanges, 5)
    }

    func test_200AppSearchPerformance_andLookupConsistency() {
        let state = GridState()
        let words = ["Studio", "Monitor", "Editor", "Browser", "Terminal", "Player", "Notes", "Mail", "Design", "Client"]
        let catalog: [GridState.GridApp] = (0..<200).map { i in
            let name = "\(words[i % words.count]) Suite \(i)"
            let id = String(format: "com.bench.suite.%03d", i)
            return app(id, name)
        }
        state.apps = catalog
        state.runningBundleIDs = Set((0..<200).filter { $0.isMultiple(of: 4) }.map {
            String(format: "com.bench.suite.%03d", $0)
        })

        XCTAssertEqual(state.appsByID.count, 200)
        XCTAssertEqual(state.runningAppsCount, 50)
        for entry in catalog {
            XCTAssertEqual(state.app(forBundleID: entry.bundleID), entry)
        }

        let queries = ["stu", "ms", "editor", "ts1", "com.bench.suite.142", "zzznomatch", ""]
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10 {
            for query in queries {
                state.searchQuery = query
                _ = state.filteredApps
            }
            state.runningOnlyFilter = true
            state.searchQuery = "studio"
            let runningStudios = state.filteredApps
            XCTAssertFalse(runningStudios.isEmpty)
            XCTAssertTrue(runningStudios.allSatisfy { state.runningBundleIDs.contains($0.bundleID) })
            state.runningOnlyFilter = false
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, 2.0, "200-app repeated search workload exceeded 2.0s (\(elapsed)s)")
    }

    // MARK: - loadApps concurrency, coalescing, generation guard & deinit

    private actor ControlledScanner {
        private var continuations: [CheckedContinuation<[GridState.GridApp], Never>?] = []
        private var waiters: [(count: Int, cont: CheckedContinuation<Void, Never>)] = []
        private(set) var scanCount = 0

        func scan() async -> [GridState.GridApp] {
            scanCount += 1
            let currentCount = scanCount
            let matching = waiters.filter { $0.count <= currentCount }
            waiters.removeAll { $0.count <= currentCount }
            for waiter in matching {
                waiter.cont.resume()
            }
            return await withCheckedContinuation { continuation in
                continuations.append(continuation)
            }
        }

        func waitForScanCount(_ target: Int) async {
            if scanCount >= target { return }
            await withCheckedContinuation { continuation in
                waiters.append((target, continuation))
            }
        }

        func resumeScan(at index: Int, with apps: [GridState.GridApp]) {
            guard continuations.indices.contains(index), let continuation = continuations[index] else { return }
            continuations[index] = nil
            continuation.resume(returning: apps)
        }

        func resumeAllPending() {
            for index in continuations.indices {
                if let continuation = continuations[index] {
                    continuations[index] = nil
                    continuation.resume(returning: [])
                }
            }
            let pendingWaiters = waiters
            waiters.removeAll()
            for waiter in pendingWaiters {
                waiter.cont.resume()
            }
        }
    }

    private actor CancellationFlag {
        private(set) var cancelled = false

        func markCancelled() {
            cancelled = true
        }

        func waitUntilCancelled(timeout: Duration = .seconds(2)) async -> Bool {
            let deadline = ContinuousClock.now + timeout
            while !cancelled, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return cancelled
        }
    }

    func test_loadApps_coalescesOverlappingNonForcedLoad_andAppliesLatestRunningAndUsage() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }

        let alpha = app("com.example.a", "Alpha")
        let beta = app("com.example.b", "Beta")
        let gamma = app("com.example.c", "Gamma")

        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        XCTAssertTrue(state.isLoading)

        // Second non-forced load while the initial scan is still in flight must
        // not launch a duplicate scan, and must update usage + running sets.
        let betaUsage = UsageRecord(
            app: AppRef(bundleID: beta.bundleID, name: beta.name),
            activations: 42,
            lastUsed: Date()
        )
        state.loadApps(force: false, usageRecords: [betaUsage], runningBundleIDs: [beta.bundleID])
        // Concurrent running-app update while scan is still in flight.
        state.runningBundleIDs.insert(gamma.bundleID)

        let countBeforeFinish = await scanner.scanCount
        XCTAssertEqual(countBeforeFinish, 1, "overlapping non-forced load must coalesce onto the in-flight scan")

        await scanner.resumeScan(at: 0, with: [alpha, beta, gamma])
        await waitUntil { !state.isLoading }

        XCTAssertEqual(state.apps.first?.bundleID, beta.bundleID, "in-flight scan must commit using latest usageRecords")
        XCTAssertEqual(
            state.runningBundleIDs,
            [beta.bundleID, gamma.bundleID],
            "committing initial scan must preserve concurrent runningBundleIDs updates"
        )
        XCTAssertEqual(state.runningAppsCount, 2)
    }

    func test_loadApps_forcedReloadGenerationGuard_blocksStaleCommitAndPreservesIsLoading() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }

        let staleApp = app("com.example.stale", "Stale")
        let freshApp = app("com.example.fresh", "Fresh")

        // Scan 0 starts.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(1)
        XCTAssertTrue(state.isLoading)

        // Forced reload starts scan 1 and supersedes scan 0.
        state.loadApps(force: true, usageRecords: [], runningBundleIDs: [freshApp.bundleID])
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isLoading)

        // Scan 0 completes first (simulating a scanner that finishes after cancellation):
        // must neither write stale apps nor clear isLoading while scan 1 is still active.
        await scanner.resumeScan(at: 0, with: [staleApp])
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(state.isLoading, "stale scan completion must not clear isLoading for a newer forced scan")
        XCTAssertTrue(state.apps.isEmpty, "stale scan must not overwrite apps")

        // Scan 1 completes and commits fresh catalog cleanly.
        await scanner.resumeScan(at: 1, with: [freshApp])
        await waitUntil { !state.isLoading }
        XCTAssertEqual(state.apps.map(\.bundleID), [freshApp.bundleID])
        XCTAssertEqual(state.runningBundleIDs, [freshApp.bundleID])

        // Second scenario: scan 2 starts, then scan 3 forces reload and finishes BEFORE scan 2.
        let olderApp = app("com.example.older", "Older")
        let newestApp = app("com.example.newest", "Newest")

        state.loadApps(force: true, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(3)
        state.loadApps(force: true, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(4)

        await scanner.resumeScan(at: 3, with: [newestApp])
        await waitUntil { !state.isLoading }
        XCTAssertEqual(state.apps.map(\.bundleID), [newestApp.bundleID])

        // Late completion of superseded scan 2 must never clobber scan 3's result.
        await scanner.resumeScan(at: 2, with: [olderApp])
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.apps.map(\.bundleID), [newestApp.bundleID])
    }

    func test_gridState_deinit_cancelsInFlightLoadTask() async {
        let flag = CancellationFlag()
        let started = ControlledScanner()
        defer { Task { await started.resumeAllPending() } }

        do {
            let state = GridState()
            state.appScannerOverride = {
                await withTaskCancellationHandler {
                    await started.scan()
                } onCancel: {
                    Task { await flag.markCancelled() }
                }
            }
            state.loadApps(force: true)
            await started.waitForScanCount(1)
        }

        let wasCancelled = await flag.waitUntilCancelled(timeout: .seconds(2))
        XCTAssertTrue(wasCancelled, "deallocating GridState must cancel its in-flight loadTask")
        await started.resumeScan(at: 0, with: [])
    }

    func test_orderApps_handlesNonFiniteDatesNegativeAndOverflowActivationsDeterministically() {
        let now = Date()
        let nanApp = app("com.example.nan", "Alpha NaN")
        let nanRunningApp = app("com.example.nanRunning", "Beta NaN Running")
        let posInfApp = app("com.example.posInf", "Gamma PosInf")
        let negInfApp = app("com.example.negInf", "Delta NegInf")
        let overflowAgeApp = app("com.example.overflowAge", "Epsilon OverflowAge")
        let negativeActApp = app("com.example.negAct", "Zeta NegAct")
        let maxActApp = app("com.example.maxAct", "Eta MaxAct")
        let mixedDupApp = app("com.example.mixedDup", "Theta MixedDup")

        let apps = [
            nanApp,
            nanRunningApp,
            posInfApp,
            negInfApp,
            overflowAgeApp,
            negativeActApp,
            maxActApp,
            mixedDupApp,
        ]
        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: nanApp.bundleID, name: nanApp.name), activations: 50, lastUsed: Date(timeIntervalSinceReferenceDate: .nan)),
            UsageRecord(app: AppRef(bundleID: nanRunningApp.bundleID, name: nanRunningApp.name), activations: 50, lastUsed: Date(timeIntervalSinceReferenceDate: .nan)),
            UsageRecord(app: AppRef(bundleID: posInfApp.bundleID, name: posInfApp.name), activations: 25, lastUsed: Date(timeIntervalSinceReferenceDate: .infinity)),
            UsageRecord(app: AppRef(bundleID: negInfApp.bundleID, name: negInfApp.name), activations: 25, lastUsed: Date(timeIntervalSinceReferenceDate: -.infinity)),
            UsageRecord(app: AppRef(bundleID: overflowAgeApp.bundleID, name: overflowAgeApp.name), activations: 10, lastUsed: Date(timeIntervalSinceReferenceDate: -.greatestFiniteMagnitude)),
            UsageRecord(app: AppRef(bundleID: negativeActApp.bundleID, name: negativeActApp.name), activations: -42, lastUsed: now),
            // Duplicate Int.max records must saturate without integer overflow.
            UsageRecord(app: AppRef(bundleID: maxActApp.bundleID, name: maxActApp.name), activations: Int.max, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: maxActApp.bundleID, name: maxActApp.name), activations: Int.max, lastUsed: now),
            // Duplicate where one record is NaN and one is finite must preserve the finite date.
            UsageRecord(app: AppRef(bundleID: mixedDupApp.bundleID, name: mixedDupApp.name), activations: 5, lastUsed: Date(timeIntervalSinceReferenceDate: .nan)),
            UsageRecord(app: AppRef(bundleID: mixedDupApp.bundleID, name: mixedDupApp.name), activations: 7, lastUsed: now),
        ]
        let running: Set<String> = [nanRunningApp.bundleID]

        let forward = GridState.orderApps(apps, usageRecords: records, runningBundleIDs: running)
        let reversed = GridState.orderApps(apps.reversed(), usageRecords: records.reversed(), runningBundleIDs: running)

        XCTAssertEqual(forward.count, apps.count)
        XCTAssertEqual(forward.map(\.bundleID), reversed.map(\.bundleID), "ordering must be deterministic regardless of input order")
        for item in forward {
            XCTAssertTrue(item.usageScore.isFinite, "\(item.bundleID) must have a finite usageScore")
        }

        let scoreByID = Dictionary(uniqueKeysWithValues: forward.map { ($0.bundleID, $0.usageScore) })
        // Saturated Int.max activations with current timestamp wins first place.
        XCTAssertEqual(forward.first?.bundleID, maxActApp.bundleID)
        // Mixed duplicate (NaN + finite) retains finite recency + summed activations (12).
        XCTAssertGreaterThan(scoreByID[mixedDupApp.bundleID] ?? 0, scoreByID[negativeActApp.bundleID] ?? 0)
        // Negative activations are filtered out before canonicalisation and fall back to runningBonus (0 when not running).
        XCTAssertEqual(scoreByID[negativeActApp.bundleID] ?? -1, 0, accuracy: 0.0001)
        // Non-finite dates fall back strictly to runningBonus (1.35 when running, 0 otherwise).
        XCTAssertEqual(scoreByID[nanRunningApp.bundleID] ?? -1, 1.35, accuracy: 0.0001)
        XCTAssertEqual(scoreByID[nanApp.bundleID] ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(scoreByID[posInfApp.bundleID] ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(scoreByID[negInfApp.bundleID] ?? -1, 0, accuracy: 0.0001)
        // Extreme finite past date decays recency cleanly to 0 while keeping finite frequency score.
        XCTAssertEqual(scoreByID[overflowAgeApp.bundleID] ?? -1, log(11), accuracy: 0.0001)
    }

    func test_orderApps_ignoresZeroAndNegativeActivationStubsForScoreAndRecency() throws {
        let now = Date()
        let olderDate = now.addingTimeInterval(-3600 * 48) // 2 days ago

        let zeroStubIdle = app("com.example.zero.idle", "Zero Idle")
        let zeroStubRunning = app("com.example.zero.running", "Zero Running")
        let negStubIdle = app("com.example.neg.idle", "Neg Idle")
        let negStubRunning = app("com.example.neg.running", "Neg Running")
        let plainRunning = app("com.example.plain.running", "Plain Running")
        let activeBaseline = app("com.example.active.baseline", "Active Baseline")
        let activeWithZeroStub = app("com.example.active.zeroStub", "Active ZeroStub")
        let activeWithNegStub = app("com.example.active.negStub", "Active NegStub")

        let apps = [
            zeroStubIdle,
            zeroStubRunning,
            negStubIdle,
            negStubRunning,
            plainRunning,
            activeBaseline,
            activeWithZeroStub,
            activeWithNegStub,
        ]

        let recordsWithStubs: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: zeroStubIdle.bundleID, name: zeroStubIdle.name), activations: 0, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: zeroStubRunning.bundleID, name: zeroStubRunning.name), activations: 0, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: negStubIdle.bundleID, name: negStubIdle.name), activations: -7, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: negStubRunning.bundleID, name: negStubRunning.name), activations: -3, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: activeBaseline.bundleID, name: activeBaseline.name), activations: 4, lastUsed: olderDate),
            // Same active usage as baseline, plus a brand-new 0-activation or negative-activation stub.
            UsageRecord(app: AppRef(bundleID: activeWithZeroStub.bundleID, name: activeWithZeroStub.name), activations: 4, lastUsed: olderDate),
            UsageRecord(app: AppRef(bundleID: activeWithZeroStub.bundleID, name: activeWithZeroStub.name), activations: 0, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: activeWithNegStub.bundleID, name: activeWithNegStub.name), activations: 4, lastUsed: olderDate),
            UsageRecord(app: AppRef(bundleID: activeWithNegStub.bundleID, name: activeWithNegStub.name), activations: -10, lastUsed: now),
        ]
        let recordsWithoutStubs: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: activeBaseline.bundleID, name: activeBaseline.name), activations: 4, lastUsed: olderDate),
            UsageRecord(app: AppRef(bundleID: activeWithZeroStub.bundleID, name: activeWithZeroStub.name), activations: 4, lastUsed: olderDate),
            UsageRecord(app: AppRef(bundleID: activeWithNegStub.bundleID, name: activeWithNegStub.name), activations: 4, lastUsed: olderDate),
        ]
        let running: Set<String> = [zeroStubRunning.bundleID, negStubRunning.bundleID, plainRunning.bundleID]

        let forward = GridState.orderApps(apps, usageRecords: recordsWithStubs, runningBundleIDs: running)
        let reversed = GridState.orderApps(apps.reversed(), usageRecords: recordsWithStubs.reversed(), runningBundleIDs: running)
        let baselineRun = GridState.orderApps(apps, usageRecords: recordsWithoutStubs, runningBundleIDs: running)

        XCTAssertEqual(forward.map(\.bundleID), reversed.map(\.bundleID))
        XCTAssertEqual(forward.map(\.bundleID), baselineRun.map(\.bundleID))

        let forwardScores = Dictionary(uniqueKeysWithValues: forward.map { ($0.bundleID, $0.usageScore) })
        let reversedScores = Dictionary(uniqueKeysWithValues: reversed.map { ($0.bundleID, $0.usageScore) })
        let baselineScores = Dictionary(uniqueKeysWithValues: baselineRun.map { ($0.bundleID, $0.usageScore) })

        // Standalone 0 and negative stubs receive strictly runningBonus (0 idle, 1.35 running).
        XCTAssertEqual(forwardScores[zeroStubIdle.bundleID] ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(forwardScores[negStubIdle.bundleID] ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(forwardScores[zeroStubRunning.bundleID] ?? -1, 1.35, accuracy: 0.0001)
        XCTAssertEqual(forwardScores[negStubRunning.bundleID] ?? -1, 1.35, accuracy: 0.0001)
        XCTAssertEqual(forwardScores[plainRunning.bundleID] ?? -1, 1.35, accuracy: 0.0001)

        // Genuine active apps outrank running apps, which outrank idle stubs.
        let activeRank = try XCTUnwrap(forward.firstIndex { $0.bundleID == activeBaseline.bundleID })
        let runningRank = try XCTUnwrap(forward.firstIndex { $0.bundleID == plainRunning.bundleID })
        let zeroIdleRank = try XCTUnwrap(forward.firstIndex { $0.bundleID == zeroStubIdle.bundleID })
        let negIdleRank = try XCTUnwrap(forward.firstIndex { $0.bundleID == negStubIdle.bundleID })
        XCTAssertLessThan(activeRank, runningRank)
        XCTAssertLessThan(runningRank, zeroIdleRank)
        XCTAssertLessThan(runningRank, negIdleRank)

        // Newer 0 / negative stubs must not boost recency or alter the active app's score in either order.
        let baseScore = try XCTUnwrap(forwardScores[activeBaseline.bundleID])
        XCTAssertEqual(forwardScores[activeWithZeroStub.bundleID] ?? -1, baseScore, accuracy: 1e-12)
        XCTAssertEqual(forwardScores[activeWithNegStub.bundleID] ?? -1, baseScore, accuracy: 1e-12)
        XCTAssertEqual(reversedScores[activeWithZeroStub.bundleID] ?? -1, reversedScores[activeBaseline.bundleID] ?? -2, accuracy: 1e-12)
        XCTAssertEqual(reversedScores[activeWithNegStub.bundleID] ?? -1, reversedScores[activeBaseline.bundleID] ?? -2, accuracy: 1e-12)
        XCTAssertEqual(forwardScores[activeWithZeroStub.bundleID] ?? -1, baselineScores[activeWithZeroStub.bundleID] ?? -2, accuracy: 1e-4)
        XCTAssertEqual(forwardScores[activeWithNegStub.bundleID] ?? -1, baselineScores[activeWithNegStub.bundleID] ?? -2, accuracy: 1e-4)
    }

    func test_orderApps_breaksEqualScoreAndCaseInsensitiveNameTiesByBundleIDAscending() {
        let notesA = app("com.alpha.notes", "notes")
        let notesB = app("com.beta.notes", "Notes")
        let apps = [notesB, notesA]

        let forward = GridState.orderApps(apps, usageRecords: [], runningBundleIDs: [])
        let reversed = GridState.orderApps(apps.reversed(), usageRecords: [], runningBundleIDs: [])

        XCTAssertEqual(forward.map(\.bundleID), ["com.alpha.notes", "com.beta.notes"])
        XCTAssertEqual(reversed.map(\.bundleID), ["com.alpha.notes", "com.beta.notes"])
    }

    // MARK: - Batch 119 / Wave-45: scanInstalledApps symlink & package guards

    private func makeTempScanRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-gridscan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return root
    }

    private func createFakeAppBundle(
        at appURL: URL,
        bundleID: String,
        displayName: String? = nil
    ) throws {
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1",
        ]
        if let displayName {
            plist["CFBundleDisplayName"] = displayName
            plist["CFBundleName"] = displayName
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
    }

    func test_scanInstalledApps_skipsDirectorySymlinkLoopsWithoutHangingOrDuplicates() throws {
        let root = try makeTempScanRoot()
        let external = try makeTempScanRoot()

        try createFakeAppBundle(
            at: root.appendingPathComponent("Top.app", isDirectory: true),
            bundleID: "com.test.scan.top",
            displayName: "Top"
        )
        try createFakeAppBundle(
            at: external.appendingPathComponent("External.app", isDirectory: true),
            bundleID: "com.test.scan.external",
            displayName: "External"
        )

        // Direct self-loop and subdirectory back-loop plus symlink to an external folder.
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("LoopDir"),
            withDestinationURL: root
        )
        let subdir = root.appendingPathComponent("Subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: subdir.appendingPathComponent("BackToRoot"),
            withDestinationURL: root
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("LinkedExternalDir"),
            withDestinationURL: external
        )

        let scanned = GridState.scanInstalledApps(in: [root])
        XCTAssertEqual(scanned.map(\.bundleID), ["com.test.scan.top"])
    }

    func test_scanInstalledApps_doesNotRecurseIntoNonAppPackages() throws {
        let root = try makeTempScanRoot()

        try createFakeAppBundle(
            at: root.appendingPathComponent("Visible.app", isDirectory: true),
            bundleID: "com.test.scan.visible",
            displayName: "Visible"
        )

        let packages = [
            ("Demo.bundle", "com.test.scan.helper.bundle"),
            ("Demo.framework", "com.test.scan.helper.framework"),
            ("Demo.rtfd", "com.test.scan.helper.rtfd"),
            ("Demo.xcodeproj", "com.test.scan.helper.xcodeproj"),
        ]
        for (pkgName, helperID) in packages {
            let pkgURL = root.appendingPathComponent(pkgName, isDirectory: true)
            try FileManager.default.createDirectory(at: pkgURL, withIntermediateDirectories: true)
            try createFakeAppBundle(
                at: pkgURL.appendingPathComponent("Helper.app", isDirectory: true),
                bundleID: helperID,
                displayName: "Helper"
            )
        }

        let scanned = GridState.scanInstalledApps(in: [root])
        XCTAssertEqual(scanned.map(\.bundleID), ["com.test.scan.visible"])
    }

    func test_scanInstalledApps_discoversTopLevelSymlinkedAppBundles() throws {
        let root = try makeTempScanRoot()
        let cellar = try makeTempScanRoot()

        let realAppURL = cellar.appendingPathComponent("RealTarget.app", isDirectory: true)
        try createFakeAppBundle(
            at: realAppURL,
            bundleID: "com.test.scan.symlinked",
            displayName: "Symlinked Tool"
        )

        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Symlinked.app"),
            withDestinationURL: realAppURL
        )
        // Dangling .app symlink must be ignored cleanly without crashing.
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Broken.app"),
            withDestinationURL: cellar.appendingPathComponent("Missing.app")
        )

        let scanned = GridState.scanInstalledApps(in: [root])
        XCTAssertEqual(scanned.map(\.bundleID), ["com.test.scan.symlinked"])
        XCTAssertEqual(scanned.first?.name, "Symlinked Tool")
    }

    func test_scanInstalledApps_traversesRegularSubdirectoriesAndMatchesUppercaseAppExtension() throws {
        let root = try makeTempScanRoot()

        let utilities = root.appendingPathComponent("Utilities", isDirectory: true)
        try FileManager.default.createDirectory(at: utilities, withIntermediateDirectories: true)
        try createFakeAppBundle(
            at: utilities.appendingPathComponent("SubTool.app", isDirectory: true),
            bundleID: "com.test.scan.subtool",
            displayName: "SubTool"
        )

        let depthTwoDir = root
            .appendingPathComponent("Outer", isDirectory: true)
            .appendingPathComponent("Inner", isDirectory: true)
        try FileManager.default.createDirectory(at: depthTwoDir, withIntermediateDirectories: true)
        try createFakeAppBundle(
            at: depthTwoDir.appendingPathComponent("DepthTwo.app", isDirectory: true),
            bundleID: "com.test.scan.depthtwo",
            displayName: "DepthTwo"
        )

        // Depth 3 must remain outside the depth < 2 recursion bound.
        let depthThreeDir = depthTwoDir.appendingPathComponent("TooDeep", isDirectory: true)
        try FileManager.default.createDirectory(at: depthThreeDir, withIntermediateDirectories: true)
        try createFakeAppBundle(
            at: depthThreeDir.appendingPathComponent("DepthThree.app", isDirectory: true),
            bundleID: "com.test.scan.depththree",
            displayName: "DepthThree"
        )

        // Uppercase .APP extension must be matched case-insensitively.
        try createFakeAppBundle(
            at: root.appendingPathComponent("UPPER.APP", isDirectory: true),
            bundleID: "com.test.scan.upper",
            displayName: "Upper Tool"
        )

        let scanned = GridState.scanInstalledApps(in: [root])
        XCTAssertEqual(
            scanned.map(\.bundleID),
            ["com.test.scan.depthtwo", "com.test.scan.subtool", "com.test.scan.upper"]
        )
    }

    func test_scanInstalledApps_excludesMatchingBundleIDAndRetainsSiblingBundles() throws {
        let root = try makeTempScanRoot()

        try createFakeAppBundle(
            at: root.appendingPathComponent("Halo.app", isDirectory: true),
            bundleID: "com.halo.launcher",
            displayName: "Halo"
        )
        try createFakeAppBundle(
            at: root.appendingPathComponent("Alpha.app", isDirectory: true),
            bundleID: "com.test.scan.alpha",
            displayName: "Alpha"
        )
        try createFakeAppBundle(
            at: root.appendingPathComponent("Beta.app", isDirectory: true),
            bundleID: "com.test.scan.beta",
            displayName: "Beta"
        )

        let excludingExact = GridState.scanInstalledApps(in: [root], excludingBundleID: "com.halo.launcher")
        XCTAssertEqual(excludingExact.map(\.bundleID), ["com.test.scan.alpha", "com.test.scan.beta"])

        let excludingTrimmed = GridState.scanInstalledApps(in: [root], excludingBundleID: "  com.halo.launcher \n")
        XCTAssertEqual(excludingTrimmed.map(\.bundleID), ["com.test.scan.alpha", "com.test.scan.beta"])

        let excludingNil = GridState.scanInstalledApps(in: [root], excludingBundleID: nil)
        XCTAssertEqual(
            excludingNil.map(\.bundleID),
            ["com.test.scan.alpha", "com.test.scan.beta", "com.halo.launcher"]
        )

        let excludingBlank = GridState.scanInstalledApps(in: [root], excludingBundleID: "   ")
        XCTAssertEqual(
            excludingBlank.map(\.bundleID),
            ["com.test.scan.alpha", "com.test.scan.beta", "com.halo.launcher"]
        )
    }

    // MARK: - Termination running-state policy

    func test_shouldClearRunningStateImmediately_onlyWhenAcceptedAndZeroUnterminatedRemain() {
        XCTAssertTrue(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: true,
                remainingUnterminatedCount: 0
            )
        )
        XCTAssertFalse(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: true,
                remainingUnterminatedCount: 1
            ),
            "app may cancel an unsaved-document Quit prompt while still unterminated"
        )
        XCTAssertFalse(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: true,
                remainingUnterminatedCount: 3
            )
        )
        XCTAssertFalse(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: true,
                remainingUnterminatedCount: -1
            )
        )
        XCTAssertFalse(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: false,
                remainingUnterminatedCount: 0
            )
        )
        XCTAssertFalse(
            GridState.shouldClearRunningStateImmediately(
                terminateAccepted: false,
                remainingUnterminatedCount: 2
            )
        )
    }

    // MARK: - Batch 142: Cached reload after clearing usage & in-flight zoomTarget reset

    func test_loadApps_cachedReloadClearsStaleUsageAndRunningOrderWhenHistoryCleared() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }

        let alpha = app("com.example.a", "Alpha")
        let beta = app("com.example.b", "Beta")
        let zeta = app("com.example.z", "Zeta")
        let zetaUsage = UsageRecord(
            app: AppRef(bundleID: zeta.bundleID, name: zeta.name),
            activations: 25,
            lastUsed: Date()
        )

        state.loadApps(force: false, usageRecords: [zetaUsage], runningBundleIDs: [beta.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [zeta, alpha, beta])
        await waitUntil { !state.isLoading }

        XCTAssertEqual(state.apps.map(\.bundleID), [zeta.bundleID, beta.bundleID, alpha.bundleID])
        XCTAssertGreaterThan(state.apps[0].usageScore, 0)
        XCTAssertGreaterThan(state.apps[1].usageScore, 0)
        XCTAssertEqual(state.apps[2].usageScore, 0)

        // Clearing 7-day usage history & running apps on cached reload must zero all
        // usage scores and restore canonical alphabetical order without re-scanning.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        let scanCountAfterClear = await scanner.scanCount
        XCTAssertEqual(scanCountAfterClear, 1)
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID, zeta.bundleID])
        XCTAssertTrue(state.apps.allSatisfy { $0.usageScore == 0 })

        // Running-only boost (no usageRecords) is also cleared when runningBundleIDs empties.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [zeta.bundleID])
        XCTAssertEqual(state.apps.first?.bundleID, zeta.bundleID)
        XCTAssertEqual(state.apps.first?.usageScore ?? 0, 1.35, accuracy: 0.0001)

        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID, zeta.bundleID])
        XCTAssertTrue(state.apps.allSatisfy { $0.usageScore == 0 })
    }

    func test_toggleRunningOnlyFilter_resetsInFlightZoomTargetEvenWhenZoomIsStillOne() {
        let state = GridState()
        state.apps = [
            app("com.example.a", "Alpha"),
            app("com.example.b", "Beta"),
            app("com.example.c", "Gamma"),
        ]
        state.runningBundleIDs = ["com.example.b"]
        state.lens.reduceMotionOverride = false
        state.lens.sync(ids: state.apps.map(\.bundleID), metrics: .scaled(1))

        // Start a keyboard zoom spring without stepping physics: zoom is still 1.0,
        // but zoomTarget is in flight at 1.3.
        state.lens.zoomBy(factor: 1.3)
        XCTAssertEqual(state.lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(state.lens.zoomTarget ?? 0, 1.3, accuracy: 0.0001)

        state.toggleRunningOnlyFilter()
        XCTAssertTrue(state.runningOnlyFilter)
        XCTAssertEqual(
            state.lens.zoomTarget ?? 0,
            1.0,
            accuracy: 0.0001,
            "toggleRunningOnlyFilter must reset an in-flight zoomTarget even while zoom is still 1.0"
        )

        for _ in 0..<180 { _ = state.lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(state.lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertNil(state.lens.zoomTarget)

        // When already settled at 1.0 with no in-flight zoomTarget, toggling does not
        // spuriously start a resetZoom animation.
        state.toggleRunningOnlyFilter()
        XCTAssertFalse(state.runningOnlyFilter)
        XCTAssertNil(state.lens.zoomTarget)
        state.lens.stop()
    }

    // MARK: - Batch 145 / Wave-58: Icon decode queue cancellation & generation guard

    private actor ControlledIconBatchDecoder {
        private var continuations: [CheckedContinuation<(decoded: Int, failed: [String]), Never>?] = []
        private var waiters: [(count: Int, cont: CheckedContinuation<Void, Never>)] = []
        private(set) var receivedBatches: [[String]] = []

        func decode(_ bundleIDs: [String]) async -> (decoded: Int, failed: [String]) {
            receivedBatches.append(bundleIDs)
            let currentCount = receivedBatches.count
            let matching = waiters.filter { $0.count <= currentCount }
            waiters.removeAll { $0.count <= currentCount }
            for waiter in matching {
                waiter.cont.resume()
            }
            return await withCheckedContinuation { continuation in
                continuations.append(continuation)
            }
        }

        func waitForBatchCount(_ target: Int) async {
            if receivedBatches.count >= target { return }
            await withCheckedContinuation { continuation in
                waiters.append((target, continuation))
            }
        }

        func resumeBatch(at index: Int, with result: (decoded: Int, failed: [String])) {
            guard continuations.indices.contains(index), let continuation = continuations[index] else { return }
            continuations[index] = nil
            continuation.resume(returning: result)
        }

        func resumeAllPending() {
            for index in continuations.indices {
                if let continuation = continuations[index] {
                    continuations[index] = nil
                    continuation.resume(returning: (0, []))
                }
            }
            let pendingWaiters = waiters
            waiters.removeAll()
            for waiter in pendingWaiters {
                waiter.cont.resume()
            }
        }
    }

    func test_cancelIconDecodeQueue_clearsQueuesAndBlocksStaleGenerationWrites() async {
        AppIconResolver._resetCacheForTests()
        let decoder = ControlledIconBatchDecoder()
        defer { Task { await decoder.resumeAllPending() } }

        let state = GridState()
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }
        let baselineRevision = state.iconCacheRevision

        // Enqueue more than one batch so urgentIconQueue still holds pending items while batch 0 is in flight.
        for i in 0..<(GridState.iconDecodeBatchSize + 3) {
            state.requestIconDecode(bundleID: "com.test.stale.\(i)", url: nil)
        }
        await decoder.waitForBatchCount(1)
        XCTAssertTrue(state.isDecodingIcons)
        XCTAssertGreaterThan(state.pendingUrgentIconCount, 0)
        XCTAssertGreaterThan(state.inFlightUrgentIconCount, 0)

        // Cancel the queue while batch 0 is suspended mid-flight.
        state.cancelIconDecodeQueue()
        XCTAssertFalse(state.isDecodingIcons)
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        XCTAssertEqual(state.failedIconDecodeCount, 0)

        // Start a brand-new decode generation before the stale batch completes.
        state.requestIconDecode(bundleID: "com.test.fresh.0", url: nil)
        await decoder.waitForBatchCount(2)
        XCTAssertTrue(state.isDecodingIcons)

        // Complete the stale batch 0 with a decoded hit and a failure.
        await decoder.resumeBatch(at: 0, with: (decoded: 2, failed: ["com.test.stale.0"]))
        try? await Task.sleep(for: .milliseconds(30))

        // Stale completion must NOT bump iconCacheRevision, record stale failures, or nil out the new task.
        XCTAssertEqual(state.iconCacheRevision, baselineRevision)
        XCTAssertEqual(state.failedIconDecodeCount, 0)
        XCTAssertTrue(state.isDecodingIcons, "stale generation exit must not clear active newer iconDecodeTask")

        // Complete the fresh batch 1 and verify it commits cleanly.
        await decoder.resumeBatch(at: 1, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.iconCacheRevision, baselineRevision + 1)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
    }

    func test_loadAppsForce_cancelsInFlightIconDecodeQueueAndPreventsStaleWrites() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

        // Initial load populates prefetch queue with more apps than one batch size.
        let initialApps = (0..<(GridState.iconDecodeBatchSize + 4)).map {
            app("com.test.initial.\($0)", "Initial\($0)")
        }
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: initialApps)
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)

        XCTAssertTrue(state.isDecodingIcons)
        XCTAssertGreaterThan(state.pendingPrefetchIconCount, 0)

        // Forced reload must immediately cancel the stale icon decode loop and drain pending queues.
        let revisionBeforeForce = state.iconCacheRevision
        state.loadApps(force: true)
        await scanner.waitForScanCount(2)

        XCTAssertFalse(state.isDecodingIcons)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        XCTAssertEqual(state.failedIconDecodeCount, 0)

        // Stale prefetch batch finishing during the forced reload must be ignored.
        await decoder.resumeBatch(at: 0, with: (decoded: 3, failed: ["com.test.initial.0"]))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(state.iconCacheRevision, revisionBeforeForce)
        XCTAssertEqual(state.failedIconDecodeCount, 0)

        // Finish forced scan with a single new app; only the new generation decodes it.
        let reloadedApps = [app("com.test.reloaded.0", "Reloaded")]
        await scanner.resumeScan(at: 1, with: reloadedApps)
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(2)

        let batches = await decoder.receivedBatches
        XCTAssertEqual(batches.count, 2)
        XCTAssertEqual(batches[1], ["com.test.reloaded.0"])

        await decoder.resumeBatch(at: 1, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.iconCacheRevision, revisionBeforeForce + 2, "+1 on scan commit, +1 on new icon batch")
    }

    func test_hasActiveSearchQuery_ignoresWhitespaceOnlyInput() {
        let state = GridState()
        XCTAssertFalse(state.hasActiveSearchQuery)

        for blank in ["", " ", "   ", "\t\n", " \r\n\t "] {
            state.searchQuery = blank
            XCTAssertFalse(state.hasActiveSearchQuery, "Expected hasActiveSearchQuery == false for \(blank.debugDescription)")
        }

        for active in ["a", " saf ", "\tSafari\n"] {
            state.searchQuery = active
            XCTAssertTrue(state.hasActiveSearchQuery, "Expected hasActiveSearchQuery == true for \(active.debugDescription)")
        }
    }

    // MARK: - Batch 181: loadApps selection reconciliation (warm re-entry & cold scan)

    func test_loadApps_warmReentryAfterResetViewport_reconcilesSelectedBundleIDSynchronously() {
        let state = GridState()
        let alpha = app("com.example.alpha", "Alpha")
        let beta = app("com.example.beta", "Beta")
        let gamma = app("com.example.gamma", "Gamma")
        state.apps = [alpha, beta, gamma]

        // Simulate GridModeController.enter(): resetViewport() clears selection,
        // then warm loadApps() runs synchronously without SwiftUI layout.
        state.resetViewport()
        XCTAssertNil(state.selectedBundleID)

        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        XCTAssertEqual(
            state.selectedBundleID,
            state.filteredApps.first?.bundleID,
            "warm re-entry with unchanged ordering must immediately seed selectedBundleID for Tab → Return"
        )
        XCTAssertEqual(state.selectedBundleID, alpha.bundleID)

        // Warm re-entry with usage/running re-ranking picks the newly top-ranked app.
        state.resetViewport()
        XCTAssertNil(state.selectedBundleID)

        let gammaUsage = UsageRecord(
            app: AppRef(bundleID: gamma.bundleID, name: gamma.name),
            activations: 20,
            lastUsed: Date()
        )
        state.loadApps(force: false, usageRecords: [gammaUsage], runningBundleIDs: [beta.bundleID])
        XCTAssertEqual(state.filteredApps.first?.bundleID, gamma.bundleID)
        XCTAssertEqual(
            state.selectedBundleID,
            gamma.bundleID,
            "warm re-entry after usage re-ranking must seed the top-ranked app immediately"
        )

        // Calling warm loadApps() while an already-valid selection exists preserves it.
        state.selectedBundleID = beta.bundleID
        state.loadApps(force: false, usageRecords: [gammaUsage], runningBundleIDs: [beta.bundleID])
        XCTAssertEqual(state.selectedBundleID, beta.bundleID)
    }

    func test_loadApps_coldScanCompletion_reconcilesSelectionWithConcurrentSearchAndRunningOnlyFilter() async {
        let alpha = app("com.example.alpha", "Alpha")
        let safari = app("com.apple.Safari", "Safari")
        let slack = app("com.tinyspeck.slackmacgap", "Slack")
        let notes = app("com.apple.Notes", "Notes")

        // 1. Cold scan with concurrent search typed while `apps` is empty.
        do {
            let scanner = ControlledScanner()
            defer { Task { await scanner.resumeAllPending() } }
            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }

            state.loadApps(force: false, usageRecords: [], runningBundleIDs: [slack.bundleID, notes.bundleID])
            await scanner.waitForScanCount(1)
            XCTAssertTrue(state.isLoading)
            XCTAssertNil(state.selectedBundleID)

            state.appendSearch("s")
            state.appendSearch("a")
            state.appendSearch("f")
            XCTAssertNil(state.selectedBundleID, "selection remains nil while cold scan has not completed")

            await scanner.resumeScan(at: 0, with: [alpha, safari, slack, notes])
            await waitUntil { !state.isLoading }

            XCTAssertEqual(state.filteredApps.map(\.bundleID), [safari.bundleID])
            XCTAssertEqual(
                state.selectedBundleID,
                safari.bundleID,
                "cold scan completion must reconcile selectedBundleID to the first search match"
            )
        }

        // 2. Cold scan with concurrent runningOnlyFilter (and search) while `apps` is empty.
        do {
            let scanner = ControlledScanner()
            defer { Task { await scanner.resumeAllPending() } }
            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }

            state.loadApps(force: false, usageRecords: [], runningBundleIDs: [slack.bundleID, notes.bundleID])
            await scanner.waitForScanCount(1)
            XCTAssertTrue(state.isLoading)

            state.toggleRunningOnlyFilter()
            XCTAssertTrue(state.runningOnlyFilter)
            XCTAssertNil(state.selectedBundleID, "selection remains nil while cold scan is loading")

            state.appendSearch("s")
            XCTAssertNil(state.selectedBundleID)

            // Safari is non-running, so once scan completes only running apps matching "s"
            // remain — Slack (prefix match) ranks ahead of Notes (trailing substring).
            await scanner.resumeScan(at: 0, with: [alpha, safari, slack, notes])
            await waitUntil { !state.isLoading }

            XCTAssertEqual(state.filteredApps.map(\.bundleID), [slack.bundleID, notes.bundleID])
            XCTAssertEqual(
                state.selectedBundleID,
                slack.bundleID,
                "cold scan completion must reconcile selectedBundleID to the top-ranked running match"
            )
        }

        // 3. Cold scan with concurrent runningOnlyFilter alone (no search) resolves to first running app,
        //    and when 0 apps match keeps selectedBundleID nil.
        do {
            let scanner = ControlledScanner()
            defer { Task { await scanner.resumeAllPending() } }
            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }

            state.loadApps(force: false, usageRecords: [], runningBundleIDs: [notes.bundleID])
            await scanner.waitForScanCount(1)
            state.toggleRunningOnlyFilter()
            XCTAssertNil(state.selectedBundleID)

            await scanner.resumeScan(at: 0, with: [alpha, safari, notes])
            await waitUntil { !state.isLoading }

            XCTAssertEqual(state.filteredApps.map(\.bundleID), [notes.bundleID])
            XCTAssertEqual(
                state.selectedBundleID,
                notes.bundleID,
                "cold scan completion with runningOnlyFilter must select the first running app"
            )
        }

        do {
            let scanner = ControlledScanner()
            defer { Task { await scanner.resumeAllPending() } }
            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }

            state.loadApps(force: false, usageRecords: [], runningBundleIDs: [notes.bundleID])
            await scanner.waitForScanCount(1)
            state.toggleRunningOnlyFilter()
            state.appendSearch("s")
            state.appendSearch("a")
            state.appendSearch("f")
            XCTAssertNil(state.selectedBundleID)

            await scanner.resumeScan(at: 0, with: [alpha, safari, slack, notes])
            await waitUntil { !state.isLoading }

            XCTAssertTrue(state.filteredApps.isEmpty)
            XCTAssertNil(
                state.selectedBundleID,
                "selectedBundleID must stay nil when concurrent filter + search produces 0 matches"
            )
        }

        // 4. Forced reload preserves a valid user selection made while scan was in flight,
        //    and falls back to filteredApps.first if the selected app disappears from the new scan.
        do {
            let scanner = ControlledScanner()
            defer { Task { await scanner.resumeAllPending() } }
            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }
            state.apps = [alpha, safari, notes]

            state.loadApps(force: true, usageRecords: [], runningBundleIDs: [])
            await scanner.waitForScanCount(1)
            state.selectedBundleID = notes.bundleID

            await scanner.resumeScan(at: 0, with: [alpha, safari, notes])
            await waitUntil { !state.isLoading }
            XCTAssertEqual(
                state.selectedBundleID,
                notes.bundleID,
                "unfiltered forced scan completion must preserve an already-valid selection"
            )

            state.loadApps(force: true, usageRecords: [], runningBundleIDs: [])
            await scanner.waitForScanCount(2)
            state.selectedBundleID = notes.bundleID
            state.hoveredBundleID = notes.bundleID

            await scanner.resumeScan(at: 1, with: [alpha, safari])
            await waitUntil { !state.isLoading }
            XCTAssertEqual(
                state.selectedBundleID,
                alpha.bundleID,
                "forced scan completion must fall back to filteredApps.first when prior selection is no longer present"
            )
            XCTAssertNil(
                state.hoveredBundleID,
                "forced scan completion must clear stale hoveredBundleID when hovered app disappears"
            )
        }
    }

    // MARK: - Batch 183: Running-only filter zoom reset preserves selectedBundleID camera focus

    func test_toggleRunningOnlyFilter_preservesSelectedBundleIDCameraFocusWhenFilteredListUnchanged() {
        let viewSize = CGSize(width: 1440, height: 900)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1, viewSize: viewSize)
        let ids = (0..<19).map { "com.example.app.\($0)" }
        let apps = ids.map { app($0, "App \($0)") }
        let targetID = ids[10]

        // 1. Animated mode: zoomed ALL with all apps running and non-first selectedBundleID.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            state.apps = apps
            state.runningBundleIDs = Set(ids)
            lens.sync(ids: ids, metrics: metrics)

            let targetCell = lens.cells[10]
            XCTAssertNotEqual(targetCell, lens.cells[0], "selected cell must not be the origin cell")

            state.selectedBundleID = targetID
            lens.centre(on: targetID)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            lens.zoomBy(factor: 1.45)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)
            XCTAssertEqual(lens.at.x, targetCell.x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, targetCell.y, accuracy: 0.5)

            state.toggleRunningOnlyFilter()
            XCTAssertTrue(state.runningOnlyFilter)
            XCTAssertEqual(state.selectedBundleID, targetID)
            XCTAssertEqual(state.filteredApps.map(\.bundleID), ids)

            // Simulate HoneycombLensView syncing with the unchanged filtered list.
            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)

            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertEqual(lens.at.x, targetCell.x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, targetCell.y, accuracy: 0.5)
            lens.stop()
        }

        // 2. Reduce Motion mode: snaps zoom to 1.0 immediately while staying centered on selectedBundleID.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = true
            state.apps = apps
            state.runningBundleIDs = Set(ids)
            lens.sync(ids: ids, metrics: metrics)

            let targetCell = lens.cells[10]
            state.selectedBundleID = targetID
            lens.centre(on: targetID)
            lens.zoomBy(factor: 1.45)
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.0001)
            XCTAssertEqual(lens.at, targetCell)

            state.toggleRunningOnlyFilter()
            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)

            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.at, targetCell)
            XCTAssertFalse(lens.hasActiveAnimation)
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }

        // 3. Default lens.resetZoom() (⌘0) still centers on cells.first in both animated and Reduce Motion modes,
        //    and an unknown centeringOn bundle ID falls back to cells.first.
        for reduceMotion in [false, true] {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = reduceMotion
            state.apps = apps
            lens.sync(ids: ids, metrics: metrics)

            state.selectedBundleID = targetID
            lens.centre(on: targetID)
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            lens.zoomBy(factor: 1.35)
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            XCTAssertEqual(lens.at.x, lens.cells[10].x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, lens.cells[10].y, accuracy: 0.5)

            lens.resetZoom()
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)

            lens.centre(on: targetID)
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            lens.zoomBy(factor: 1.35)
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            XCTAssertEqual(lens.at.x, lens.cells[10].x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, lens.cells[10].y, accuracy: 0.5)
            lens.resetZoom(centeringOn: "com.example.nonexistent")
            if !reduceMotion {
                for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertEqual(lens.at.x, lens.cells[0].x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, lens.cells[0].y, accuracy: 0.5)
            lens.stop()
        }
    }

    // MARK: - Batch 185: Finder discovery (additionalAppURLs) & localized display names

    func test_scanInstalledApps_additionalAppURLs_discoversSortsDeduplicatesExcludesAndSkipsInvalid() throws {
        let root = try makeTempScanRoot()
        let standalone = try makeTempScanRoot()

        try createFakeAppBundle(
            at: root.appendingPathComponent("Alpha.app", isDirectory: true),
            bundleID: "com.test.add.alpha",
            displayName: "Alpha"
        )
        try createFakeAppBundle(
            at: root.appendingPathComponent("Zeta.app", isDirectory: true),
            bundleID: "com.test.add.zeta",
            displayName: "Zeta"
        )

        // Standalone bundles outside searchPaths.
        let middleURL = standalone.appendingPathComponent("Middle.app", isDirectory: true)
        try createFakeAppBundle(at: middleURL, bundleID: "com.test.add.middle", displayName: "Middle")

        let duplicateAlphaURL = standalone.appendingPathComponent("DuplicateAlpha.app", isDirectory: true)
        try createFakeAppBundle(
            at: duplicateAlphaURL,
            bundleID: "com.test.add.alpha",
            displayName: "Duplicate Alpha"
        )

        let excludedURL = standalone.appendingPathComponent("Excluded.app", isDirectory: true)
        try createFakeAppBundle(at: excludedURL, bundleID: "com.test.add.excluded", displayName: "Excluded")

        let symlinkTargetURL = standalone.appendingPathComponent("TargetSolo.app", isDirectory: true)
        try createFakeAppBundle(at: symlinkTargetURL, bundleID: "com.test.add.linked", displayName: "Linked")
        let linkedURL = standalone.appendingPathComponent("LinkedSolo.app")
        try FileManager.default.createSymbolicLink(at: linkedURL, withDestinationURL: symlinkTargetURL)

        let danglingLinkURL = standalone.appendingPathComponent("Dangling.app")
        try FileManager.default.createSymbolicLink(
            at: danglingLinkURL,
            withDestinationURL: standalone.appendingPathComponent("Nowhere.app")
        )

        // Nonexistent, non-.app, regular-file .app, and Info.plist-less .app entries.
        let missingURL = standalone.appendingPathComponent("Missing.app", isDirectory: true)
        let plainFileURL = standalone.appendingPathComponent("Readme.txt")
        try Data("hello".utf8).write(to: plainFileURL)
        let plainDirURL = standalone.appendingPathComponent("PlainFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: plainDirURL, withIntermediateDirectories: true)
        let fakeAppFileURL = standalone.appendingPathComponent("NotABundle.app")
        try Data("not a dir".utf8).write(to: fakeAppFileURL)
        let emptyAppDirURL = standalone.appendingPathComponent("NoPlist.app", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyAppDirURL, withIntermediateDirectories: true)

        let extras = [
            middleURL,
            duplicateAlphaURL,
            excludedURL,
            linkedURL,
            danglingLinkURL,
            missingURL,
            plainFileURL,
            plainDirURL,
            fakeAppFileURL,
            emptyAppDirURL,
        ]

        let scannedExcluding = GridState.scanInstalledApps(
            in: [root],
            additionalAppURLs: extras,
            excludingBundleID: "com.test.add.excluded"
        )
        XCTAssertEqual(
            scannedExcluding.map(\.bundleID),
            ["com.test.add.alpha", "com.test.add.linked", "com.test.add.middle", "com.test.add.zeta"]
        )
        XCTAssertEqual(
            scannedExcluding.first(where: { $0.bundleID == "com.test.add.alpha" })?.name,
            "Alpha",
            "searchPaths entry must win deduplication over later additionalAppURLs entry"
        )

        let scannedAll = GridState.scanInstalledApps(
            in: [root],
            additionalAppURLs: extras,
            excludingBundleID: nil
        )
        XCTAssertEqual(
            scannedAll.map(\.bundleID),
            [
                "com.test.add.alpha",
                "com.test.add.excluded",
                "com.test.add.linked",
                "com.test.add.middle",
                "com.test.add.zeta",
            ]
        )
    }

    func test_scanInstalledApps_includesFinderOnLiveHost() throws {
        let finderPath = "/System/Library/CoreServices/Finder.app"
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: finderPath),
            "Finder.app is not present at \(finderPath)"
        )

        let scanned = GridState.scanInstalledApps()
        let finder = try XCTUnwrap(
            scanned.first(where: { $0.bundleID.lowercased() == "com.apple.finder" }),
            "GridState.scanInstalledApps() must include /System/Library/CoreServices/Finder.app"
        )
        XCTAssertEqual(finder.bundleID, "com.apple.finder")
        XCTAssertFalse(finder.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(finder.url.standardizedFileURL.path, URL(fileURLWithPath: finderPath).standardizedFileURL.path)
    }

    func test_resolvedAppDisplayName_respectsFiveTierPriorityAndSkipsBlankOrNonStringValues() {
        let bundleURL = URL(fileURLWithPath: "/Applications/Fallback Stem.app")

        // Tier 1: localized CFBundleDisplayName (trimmed)
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: [
                    "CFBundleDisplayName": "  访达 \n",
                    "CFBundleName": "Localized Short",
                ],
                info: [
                    "CFBundleDisplayName": "Info Display",
                    "CFBundleName": "Info Short",
                ],
                bundleURL: bundleURL
            ),
            "访达"
        )

        // Tier 2: localized CFBundleName when localized CFBundleDisplayName is blank or non-String
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: [
                    "CFBundleDisplayName": "   \t\n ",
                    "CFBundleName": "  计算器 ",
                ],
                info: [
                    "CFBundleDisplayName": "Calculator Display",
                    "CFBundleName": "Calculator",
                ],
                bundleURL: bundleURL
            ),
            "计算器"
        )
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: [
                    "CFBundleDisplayName": 42,
                    "CFBundleName": "Localized Name",
                ],
                info: [
                    "CFBundleDisplayName": "Info Display",
                ],
                bundleURL: bundleURL
            ),
            "Localized Name"
        )

        // Tier 3: unlocalized info CFBundleDisplayName when localized entries are missing/blank/non-String
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: [
                    "CFBundleDisplayName": NSNull(),
                    "CFBundleName": "   ",
                ],
                info: [
                    "CFBundleDisplayName": "  Info Display Name \n",
                    "CFBundleName": "Info Short",
                ],
                bundleURL: bundleURL
            ),
            "Info Display Name"
        )

        // Tier 4: unlocalized info CFBundleName when CFBundleDisplayName is blank/non-String
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: nil,
                info: [
                    "CFBundleDisplayName": 99,
                    "CFBundleName": "\tInfo Short Name ",
                ],
                bundleURL: bundleURL
            ),
            "Info Short Name"
        )

        // Tier 5: trimmed bundle filename stem when all dictionary values are absent/blank/non-String
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: ["CFBundleDisplayName": "", "CFBundleName": false],
                info: ["CFBundleDisplayName": " \n ", "CFBundleName": ["not", "string"]],
                bundleURL: bundleURL
            ),
            "Fallback Stem"
        )

        // Tier 5 edge case: whitespace-only stem falls back to lastPathComponent
        let whitespaceStemURL = URL(fileURLWithPath: "/Applications/   .app")
        XCTAssertEqual(
            GridState.resolvedAppDisplayName(
                localizedInfo: nil,
                info: nil,
                bundleURL: whitespaceStemURL
            ),
            "   .app"
        )
    }

    func test_scanInstalledApps_usesLocalizedInfoPlistStringsDisplayName() throws {
        let root = try makeTempScanRoot()

        // 1. Bundle with localized CFBundleDisplayName overriding Info.plist CFBundleDisplayName.
        let localizedDisplayApp = root.appendingPathComponent("RawTool.app", isDirectory: true)
        let contentsA = localizedDisplayApp.appendingPathComponent("Contents", isDirectory: true)
        let resourcesA = contentsA.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsA, withIntermediateDirectories: true)
        let plistA: [String: Any] = [
            "CFBundleIdentifier": "com.test.scan.localized.display",
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1",
            "CFBundleDevelopmentRegion": "en",
            "CFBundleDisplayName": "Raw Display Name",
            "CFBundleName": "Raw Short Name",
        ]
        try PropertyListSerialization.data(fromPropertyList: plistA, format: .xml, options: 0)
            .write(to: contentsA.appendingPathComponent("Info.plist"))

        for lproj in ["Base.lproj", "en.lproj"] {
            let lprojURL = resourcesA.appendingPathComponent(lproj, isDirectory: true)
            try FileManager.default.createDirectory(at: lprojURL, withIntermediateDirectories: true)
            try "\"CFBundleDisplayName\" = \"Localized Display Title\";\n"
                .write(to: lprojURL.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)
        }

        // 2. Bundle with localized CFBundleName beating unlocalized Info.plist CFBundleDisplayName.
        let localizedShortApp = root.appendingPathComponent("ShortTool.app", isDirectory: true)
        let contentsB = localizedShortApp.appendingPathComponent("Contents", isDirectory: true)
        let resourcesB = contentsB.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsB, withIntermediateDirectories: true)
        let plistB: [String: Any] = [
            "CFBundleIdentifier": "com.test.scan.localized.short",
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1",
            "CFBundleDevelopmentRegion": "en",
            "CFBundleDisplayName": "Unlocalized Display",
            "CFBundleName": "Unlocalized Short",
        ]
        try PropertyListSerialization.data(fromPropertyList: plistB, format: .xml, options: 0)
            .write(to: contentsB.appendingPathComponent("Info.plist"))

        for lproj in ["Base.lproj", "en.lproj"] {
            let lprojURL = resourcesB.appendingPathComponent(lproj, isDirectory: true)
            try FileManager.default.createDirectory(at: lprojURL, withIntermediateDirectories: true)
            try "\"CFBundleName\" = \"Localized Short Title\";\n"
                .write(to: lprojURL.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)
        }

        let scanned = GridState.scanInstalledApps(in: [root], excludingBundleID: nil)
        XCTAssertEqual(
            scanned.first(where: { $0.bundleID == "com.test.scan.localized.display" })?.name,
            "Localized Display Title"
        )
        XCTAssertEqual(
            scanned.first(where: { $0.bundleID == "com.test.scan.localized.short" })?.name,
            "Localized Short Title"
        )
    }

    func test_filteredApps_localizedAppsMatchLocalizedNameAndUnlocalizedBundleStem() {
        let state = GridState()
        let calculator = GridState.GridApp(
            bundleID: "com.apple.calculator",
            name: "计算器",
            url: URL(fileURLWithPath: "/System/Applications/Calculator.app")
        )
        let finder = GridState.GridApp(
            bundleID: "com.apple.finder",
            name: "访达",
            url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        )
        let settings = GridState.GridApp(
            bundleID: "com.apple.systempreferences",
            name: "系统设置",
            url: URL(fileURLWithPath: "/System/Applications/System Settings.app")
        )
        let chatGPTClassic = GridState.GridApp(
            bundleID: "com.openai.chat",
            name: "ChatGPT Classic",
            url: URL(fileURLWithPath: "/Applications/ChatGPT Classic.app")
        )
        state.apps = [chatGPTClassic, calculator, finder, settings]

        // Localized CJK queries match directly.
        state.searchQuery = "计算器"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.apple.calculator"])

        state.searchQuery = "访达"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.apple.finder"])

        // English query `"calc"` ranks localized Calculator.app ahead of unrelated
        // loose fuzzy subsequence hits like `"ChatGPT Classic"`.
        state.searchQuery = "calc"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.calculator")

        // English queries `"finder"` and `"settings"` still find localized apps.
        state.searchQuery = "finder"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.finder")

        state.searchQuery = "settings"
        XCTAssertEqual(state.filteredApps.first?.bundleID, "com.apple.systempreferences")

        // Primary display-name match still beats identical-tier bundle-stem fallback.
        let literalCalc = app("com.example.calc", "Calculator")
        state.apps = [calculator, literalCalc]
        state.searchQuery = "calc"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.calc", "com.apple.calculator"])

        // Direct fuzzyScore(query:app:) edge cases: blank query, exact -10 stem tie-break, non-.app URL.
        XCTAssertEqual(GridState.fuzzyScore(query: "   ", app: calculator), 0)
        if let literalScore = GridState.fuzzyScore(query: "calc", app: literalCalc),
           let localizedScore = GridState.fuzzyScore(query: "calc", app: calculator) {
            XCTAssertEqual(literalScore - localizedScore, 10)
        } else {
            XCTFail("Expected both Calculator variants to match 'calc'")
        }
        let nonAppURL = GridState.GridApp(
            bundleID: "com.example.tool",
            name: "工具",
            url: URL(fileURLWithPath: "/Applications/Calculator.tool")
        )
        XCTAssertNil(GridState.fuzzyScore(query: "calc", app: nonAppURL))
    }

    // MARK: - Batch 190: Identity color cache reset & generation guard on forced reload

    private actor ControlledIdentityColorExtractor {
        private var continuations: [CheckedContinuation<(color: IdentityColor?, iconDecoded: Bool), Never>?] = []
        private var waiters: [(count: Int, cont: CheckedContinuation<Void, Never>)] = []
        private(set) var receivedBundleIDs: [String] = []

        func extract(_ bundleID: String) async -> (color: IdentityColor?, iconDecoded: Bool) {
            await withCheckedContinuation { continuation in
                continuations.append(continuation)
                receivedBundleIDs.append(bundleID)
                let currentCount = receivedBundleIDs.count
                let matching = waiters.filter { $0.count <= currentCount }
                waiters.removeAll { $0.count <= currentCount }
                for waiter in matching {
                    waiter.cont.resume()
                }
            }
        }

        func waitForRequestCount(_ target: Int) async {
            if receivedBundleIDs.count >= target { return }
            await withCheckedContinuation { continuation in
                waiters.append((target, continuation))
            }
        }

        func resumeRequest(at index: Int, color: IdentityColor?, iconDecoded: Bool = false) {
            guard continuations.indices.contains(index), let continuation = continuations[index] else { return }
            continuations[index] = nil
            continuation.resume(returning: (color, iconDecoded))
        }

        func resumeRequest(for bundleID: String, color: IdentityColor?, iconDecoded: Bool = false) {
            guard let index = receivedBundleIDs.indices.first(where: {
                receivedBundleIDs[$0] == bundleID && continuations[$0] != nil
            }) else { return }
            resumeRequest(at: index, color: color, iconDecoded: iconDecoded)
        }

        func resumeAllPending() {
            for index in continuations.indices {
                if let continuation = continuations[index] {
                    continuations[index] = nil
                    continuation.resume(returning: (nil, false))
                }
            }
            let pendingWaiters = waiters
            waiters.removeAll()
            for waiter in pendingWaiters {
                waiter.cont.resume()
            }
        }
    }

    func test_loadAppsForce_clearsIdentityColorCacheIncludingNilMissesAndInFlightState() async {
        let scanner = ControlledScanner()
        let extractor = ControlledIdentityColorExtractor()
        defer {
            Task {
                await scanner.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        let oldColorA = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210)
        let newColorA = IdentityColor(lightness: 0.68, chroma: 0.20, hue: 35)
        let newColorB = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 145)

        // 1. Populate cache with a non-nil hit (appA), a cached nil miss (appB),
        //    and leave a third extraction in flight (appC).
        let rev0 = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: "com.test.color.a"))
        XCTAssertNil(state.identityColor(for: "com.test.color.b"))
        XCTAssertNil(state.identityColor(for: "com.test.color.c"))
        await extractor.waitForRequestCount(3)
        XCTAssertEqual(state.inFlightIdentityColorCount, 3)

        await extractor.resumeRequest(for: "com.test.color.a", color: oldColorA)
        await extractor.resumeRequest(for: "com.test.color.b", color: nil)
        await waitUntil { state.identityColorRevision == rev0 + 2 }

        XCTAssertEqual(state.identityColor(for: "com.test.color.a"), oldColorA)
        XCTAssertNil(state.identityColor(for: "com.test.color.b"), "cached nil miss returns nil immediately")
        XCTAssertEqual(state.cachedIdentityColorCount, 2)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1, "appC remains in flight; cached nil miss must not re-dispatch")
        let countBeforeForce = await extractor.receivedBundleIDs.count
        XCTAssertEqual(countBeforeForce, 3)

        // 2. Forced reload clears cached hits, cached nil misses, and in-flight state,
        //    advances generation, and bumps identityColorRevision.
        let genBeforeForce = state.currentIdentityColorGeneration
        let revBeforeForce = state.identityColorRevision
        state.loadApps(force: true)
        await scanner.waitForScanCount(1)

        XCTAssertEqual(state.currentIdentityColorGeneration, genBeforeForce + 1)
        XCTAssertEqual(state.cachedIdentityColorCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.identityColorRevision, revBeforeForce + 1)

        // 3. Re-querying both appA and previously nil-cached appB dispatches fresh extractions cleanly.
        let revAfterForce = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: "com.test.color.a"))
        XCTAssertNil(state.identityColor(for: "com.test.color.b"))
        await extractor.waitForRequestCount(5)
        XCTAssertEqual(state.inFlightIdentityColorCount, 2)

        await extractor.resumeRequest(for: "com.test.color.a", color: newColorA)
        await extractor.resumeRequest(for: "com.test.color.b", color: newColorB)
        await waitUntil { state.identityColorRevision == revAfterForce + 2 }

        XCTAssertEqual(state.identityColor(for: "com.test.color.a"), newColorA)
        XCTAssertEqual(state.identityColor(for: "com.test.color.b"), newColorB)
        XCTAssertEqual(state.cachedIdentityColorCount, 2)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)

        await scanner.resumeScan(at: 0, with: [])
        await waitUntil { !state.isLoading }
    }

    func test_loadAppsForce_ignoresStaleIdentityColorCompletionsFromPriorGeneration() async {
        let scanner = ControlledScanner()
        let extractor = ControlledIdentityColorExtractor()
        defer {
            Task {
                await scanner.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        let staleColor = IdentityColor(lightness: 0.55, chroma: 0.14, hue: 15)
        let freshColor = IdentityColor(lightness: 0.70, chroma: 0.19, hue: 260)

        // Start a gen-0 extraction and hold it suspended.
        let oldGeneration = state.currentIdentityColorGeneration
        XCTAssertNil(state.identityColor(for: "com.test.stale.race"))
        await extractor.waitForRequestCount(1)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1)

        // Force reload advances generation and clears cache + in-flight set.
        state.loadApps(force: true)
        await scanner.waitForScanCount(1)
        XCTAssertEqual(state.currentIdentityColorGeneration, oldGeneration + 1)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.cachedIdentityColorCount, 0)

        // Direct stale finishIdentityColor callback with older generation must be dropped silently.
        let identityRevBeforeDirect = state.identityColorRevision
        let iconRevBeforeDirect = state.iconCacheRevision
        state.finishIdentityColor(
            staleColor,
            for: "com.test.direct.stale",
            iconDecoded: true,
            generation: oldGeneration
        )
        XCTAssertEqual(state.identityColorRevision, identityRevBeforeDirect)
        XCTAssertEqual(state.iconCacheRevision, iconRevBeforeDirect)
        XCTAssertEqual(state.cachedIdentityColorCount, 0)

        // Start a fresh gen-1 extraction for the SAME bundle ID before the gen-0 task finishes.
        XCTAssertNil(state.identityColor(for: "com.test.stale.race"))
        await extractor.waitForRequestCount(2)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1)

        let identityRevBeforeStaleResume = state.identityColorRevision
        let iconRevBeforeStaleResume = state.iconCacheRevision

        // Resume the stale gen-0 task with a color and iconDecoded=true: must be completely ignored.
        await extractor.resumeRequest(at: 0, color: staleColor, iconDecoded: true)
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(state.identityColorRevision, identityRevBeforeStaleResume)
        XCTAssertEqual(state.iconCacheRevision, iconRevBeforeStaleResume)
        XCTAssertEqual(state.cachedIdentityColorCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1, "stale completion must not clear active gen-1 in-flight entry")

        // Resume the gen-1 task and verify it populates cache and bumps revision once.
        await extractor.resumeRequest(at: 1, color: freshColor, iconDecoded: false)
        await waitUntil { state.identityColorRevision != identityRevBeforeStaleResume }

        XCTAssertEqual(state.identityColorRevision, identityRevBeforeStaleResume + 1)
        XCTAssertEqual(state.iconCacheRevision, iconRevBeforeStaleResume)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.identityColor(for: "com.test.stale.race"), freshColor)

        await scanner.resumeScan(at: 0, with: [])
        await waitUntil { !state.isLoading }
    }

    // MARK: - Batch 195: Icon decode queue deduplication, failed-icon skip & urgentInFlight preservation

    func test_iconDecodeQueue_deduplicatesOverlapBetweenUrgentAndPrefetchWithoutWastingBatchSlots() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

        // Load 2 full batches of apps: P0..P5 immediately enter prefetch Batch 0,
        // leaving P6..P11 pending in prefetchIconQueue.
        let batchSize = GridState.iconDecodeBatchSize
        let scannedApps = (0..<(batchSize * 2)).map {
            app(String(format: "com.test.dedup.%02d", $0), String(format: "App%02d", $0))
        }
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: scannedApps)
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)

        // While Batch 0 is suspended, Canvas requests urgent decodes for P6 and P7
        // which are also at the front of prefetchIconQueue.
        let overlap0 = scannedApps[batchSize].bundleID
        let overlap1 = scannedApps[batchSize + 1].bundleID
        state.requestIconDecode(bundleID: overlap0, url: nil)
        state.requestIconDecode(bundleID: overlap1, url: nil)
        XCTAssertEqual(state.pendingUrgentIconCount, 2)
        XCTAssertEqual(state.inFlightUrgentIconCount, 2)
        XCTAssertEqual(state.pendingPrefetchIconCount, batchSize)

        // Finish Batch 0; Batch 1 must pull overlap0 & overlap1 from urgent ONCE
        // and fill the remaining 4 slots with P8..P11 without duplicating or displacing them.
        await decoder.resumeBatch(at: 0, with: (decoded: batchSize, failed: []))
        await decoder.waitForBatchCount(2)

        let batches = await decoder.receivedBatches
        let expectedBatch1 = scannedApps[batchSize..<(batchSize * 2)].map(\.bundleID)
        XCTAssertEqual(batches[1], expectedBatch1)
        XCTAssertEqual(Set(batches[1]).count, batchSize, "no bundleID may appear twice in the same decode batch")
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)

        await decoder.resumeBatch(at: 1, with: (decoded: batchSize, failed: []))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
    }

    func test_iconDecodeQueue_skipsFailedIconsWhenPrefetchQueueDrains() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

        // Batch 0 takes P0..P5; prefetchIconQueue retains F6, F7, F8.
        let batchSize = GridState.iconDecodeBatchSize
        let scannedApps = (0..<(batchSize + 3)).map {
            app(String(format: "com.test.fail.%02d", $0), String(format: "FailApp%02d", $0))
        }
        let failingID = scannedApps[batchSize].bundleID
        let remainingPrefetchIDs = scannedApps[(batchSize + 1)...].map(\.bundleID)

        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: scannedApps)
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        XCTAssertEqual(state.pendingPrefetchIconCount, 3)

        // Fill Batch 1 completely with urgent requests including failingID so
        // prefetchIconQueue stays untouched until Batch 2.
        var urgentBatchIDs: [String] = []
        for i in 0..<(batchSize - 1) {
            let id = "com.test.urgent.\(i)"
            urgentBatchIDs.append(id)
            state.requestIconDecode(bundleID: id, url: nil)
        }
        urgentBatchIDs.append(failingID)
        state.requestIconDecode(bundleID: failingID, url: nil)
        XCTAssertEqual(state.pendingUrgentIconCount, batchSize)

        // Finish Batch 0 -> Batch 1 decodes the urgent batch.
        await decoder.resumeBatch(at: 0, with: (decoded: batchSize, failed: []))
        await decoder.waitForBatchCount(2)
        let batchesAfter1 = await decoder.receivedBatches
        XCTAssertEqual(batchesAfter1[1], urgentBatchIDs)
        XCTAssertEqual(state.pendingPrefetchIconCount, 3)

        // Fail failingID in Batch 1 -> Batch 2 drains prefetchIconQueue and MUST skip failingID.
        await decoder.resumeBatch(at: 1, with: (decoded: batchSize - 1, failed: [failingID]))
        await decoder.waitForBatchCount(3)

        let batchesAfter2 = await decoder.receivedBatches
        XCTAssertEqual(batchesAfter2[2], remainingPrefetchIDs)
        XCTAssertFalse(batchesAfter2[2].contains(failingID), "failed bundleID must not be re-sent from prefetchIconQueue")

        await decoder.resumeBatch(at: 2, with: (decoded: remainingPrefetchIDs.count, failed: []))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.failedIconDecodeCount, 1)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
    }

    func test_iconDecodeQueue_prefetchCompletionPreservesQueuedUrgentInFlightAndCleansUpOnDrain() async throws {
        let batchSize = GridState.iconDecodeBatchSize

        // 1. BundleID mid-prefetch when requested urgently stays in urgentIconInFlight
        //    after prefetch completes while still queued behind another urgent batch,
        //    preventing duplicate urgent enqueueing and draining cleanly to 0.
        do {
            AppIconResolver._resetCacheForTests()
            let scanner = ControlledScanner()
            let decoder = ControlledIconBatchDecoder()
            defer {
                Task {
                    await scanner.resumeAllPending()
                    await decoder.resumeAllPending()
                }
            }

            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }
            state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

            let prefetchApps = (0..<batchSize).map {
                app(String(format: "com.test.midprefetch.%02d", $0), String(format: "Pref%02d", $0))
            }
            let targetID = prefetchApps[0].bundleID

            state.loadApps(force: false)
            await scanner.waitForScanCount(1)
            await scanner.resumeScan(at: 0, with: prefetchApps)
            await waitUntil { !state.isLoading }
            await decoder.waitForBatchCount(1)

            // Queue a full urgent batch ahead of targetID, then request targetID while
            // Batch 0 is still prefetching targetID.
            for i in 0..<batchSize {
                state.requestIconDecode(bundleID: "com.test.ahead.\(i)", url: nil)
            }
            state.requestIconDecode(bundleID: targetID, url: nil)
            XCTAssertEqual(state.pendingUrgentIconCount, batchSize + 1)
            XCTAssertEqual(state.inFlightUrgentIconCount, batchSize + 1)

            // Batch 0 (prefetch-only) finishes -> Batch 1 starts decoding com.test.ahead.0..<batchSize.
            // targetID is still waiting in urgentIconQueue and MUST remain in urgentIconInFlight.
            await decoder.resumeBatch(at: 0, with: (decoded: batchSize, failed: []))
            await decoder.waitForBatchCount(2)
            XCTAssertEqual(state.pendingUrgentIconCount, 1)
            XCTAssertEqual(state.inFlightUrgentIconCount, batchSize + 1)

            // Next VSync frame re-requests targetID: must coalesce without growing urgentIconQueue.
            state.requestIconDecode(bundleID: targetID, url: nil)
            XCTAssertEqual(state.pendingUrgentIconCount, 1, "prefetch completion must not evict still-queued urgentIconInFlight")
            XCTAssertEqual(state.inFlightUrgentIconCount, batchSize + 1)

            // Finish Batch 1 -> Batch 2 decodes targetID urgently.
            await decoder.resumeBatch(at: 1, with: (decoded: batchSize, failed: []))
            await decoder.waitForBatchCount(3)
            let batches = await decoder.receivedBatches
            XCTAssertEqual(batches[2], [targetID])

            // Finish Batch 2 -> urgentIconInFlight drains cleanly to 0.
            await decoder.resumeBatch(at: 2, with: (decoded: 1, failed: []))
            await waitUntil { !state.isDecodingIcons }
            XCTAssertEqual(state.pendingUrgentIconCount, 0)
            XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        }

        // 2. When the mid-prefetch item FAILS in Batch 0, the queued urgent entry is
        //    skipped on the next drain and cleaned out of urgentIconInFlight without a retry batch.
        do {
            AppIconResolver._resetCacheForTests()
            let scanner = ControlledScanner()
            let decoder = ControlledIconBatchDecoder()
            defer {
                Task {
                    await scanner.resumeAllPending()
                    await decoder.resumeAllPending()
                }
            }

            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }
            state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

            let targetID = "com.test.midprefetch.fail"
            state.loadApps(force: false)
            await scanner.waitForScanCount(1)
            await scanner.resumeScan(at: 0, with: [app(targetID, "FailTarget")])
            await waitUntil { !state.isLoading }
            await decoder.waitForBatchCount(1)

            state.requestIconDecode(bundleID: targetID, url: nil)
            XCTAssertEqual(state.pendingUrgentIconCount, 1)
            XCTAssertEqual(state.inFlightUrgentIconCount, 1)

            await decoder.resumeBatch(at: 0, with: (decoded: 0, failed: [targetID]))
            await waitUntil { !state.isDecodingIcons }

            let batches = await decoder.receivedBatches
            XCTAssertEqual(batches.count, 1, "failed mid-prefetch icon must not be decoded a second time")
            XCTAssertEqual(state.pendingUrgentIconCount, 0)
            XCTAssertEqual(state.inFlightUrgentIconCount, 0)
            XCTAssertEqual(state.failedIconDecodeCount, 1)
        }

        // 3. When the mid-prefetch item SUCCEEDS and populates AppIconResolver's cache in Batch 0,
        //    the queued urgent entry is skipped without a second decode and cleaned out of urgentIconInFlight.
        do {
            let finderURL = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.finderID))
            AppIconResolver._resetCacheForTests()
            let scanner = ControlledScanner()
            let decoder = ControlledIconBatchDecoder()
            defer {
                Task {
                    await scanner.resumeAllPending()
                    await decoder.resumeAllPending()
                }
            }

            let state = GridState()
            state.appScannerOverride = { await scanner.scan() }
            state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

            state.loadApps(force: false)
            await scanner.waitForScanCount(1)
            await scanner.resumeScan(at: 0, with: [GridState.GridApp(bundleID: Self.finderID, name: "Finder", url: finderURL)])
            await waitUntil { !state.isLoading }
            await decoder.waitForBatchCount(1)

            state.requestIconDecode(bundleID: Self.finderID, url: finderURL)
            XCTAssertEqual(state.pendingUrgentIconCount, 1)
            XCTAssertEqual(state.inFlightUrgentIconCount, 1)

            // Populate the real icon cache as the prefetch worker would, then complete Batch 0.
            XCTAssertNotNil(AppIconResolver.cgIcon(for: Self.finderID, url: finderURL))
            await decoder.resumeBatch(at: 0, with: (decoded: 1, failed: []))
            await waitUntil { !state.isDecodingIcons }

            let batches = await decoder.receivedBatches
            XCTAssertEqual(batches.count, 1, "cached mid-prefetch icon must not trigger a duplicate urgent batch")
            XCTAssertEqual(state.pendingUrgentIconCount, 0)
            XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        }
    }

    // MARK: - Batch 209: Silent background catalog staleness refresh

    private final class MutableFingerprintBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: GridState.CatalogFingerprint

        init(_ initial: GridState.CatalogFingerprint) {
            self.value = initial
        }

        func get() -> GridState.CatalogFingerprint {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set(_ next: GridState.CatalogFingerprint) {
            lock.lock()
            defer { lock.unlock() }
            value = next
        }
    }

    private func fakeFingerprint(tag: String, timestamp: TimeInterval) -> GridState.CatalogFingerprint {
        GridState.CatalogFingerprint(entries: [
            GridState.CatalogFingerprint.Entry(
                path: "/Applications/\(tag)",
                exists: true,
                modifiedAt: Date(timeIntervalSince1970: timestamp)
            )
        ])
    }

    func test_loadAppsWarmReentry_skipsRescanWhenCatalogFingerprintIsUnchanged() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "root", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let alpha = app("com.example.alpha", "Alpha")
        let beta = app("com.example.beta", "Beta")

        // Cold initial scan populates apps and records the baseline fingerprint.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha, beta])
        await waitUntil { !state.isLoading }
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID])

        // Warm re-entry with an unchanged fingerprint updates order synchronously
        // without setting isLoading or triggering a second scan.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [beta.bundleID])
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.apps.map(\.bundleID), [beta.bundleID, alpha.bundleID])

        await waitUntil { !state.isCheckingCatalogStaleness }
        let scanCount = await scanner.scanCount
        XCTAssertEqual(scanCount, 1, "warm re-entry must skip rescan when CatalogFingerprint is unchanged")
        XCTAssertFalse(state.isLoading)
    }

    func test_loadAppsWarmReentry_silentlyRefreshesWhenCatalogFingerprintChanges() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        let extractor = ControlledIdentityColorExtractor()
        defer {
            AppIconResolver._resetCacheForTests()
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let keptApp = app("com.test.catalog.kept", "Kept App")
        let removedApp = app("com.test.catalog.removed", "Removed App")
        let newlyInstalled = app("com.test.catalog.added", "Added App")

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        // 1. Cold scan populates [keptApp, removedApp] with fingerprint v1.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [keptApp.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [keptApp, removedApp])
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 2, failed: []))
        await waitUntil { !state.isDecodingIcons }

        // 2. Populate identityColorCache for removedApp, iconDecodeFailed for newlyInstalled,
        //    and AppIconResolver's negative cache for newlyInstalled.
        let removedColor = IdentityColor(lightness: 0.62, chroma: 0.16, hue: 200)
        let colorRevBefore = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: removedApp.bundleID))
        await extractor.waitForRequestCount(1)
        await extractor.resumeRequest(for: removedApp.bundleID, color: removedColor)
        await waitUntil { state.identityColorRevision == colorRevBefore + 1 }
        XCTAssertEqual(state.cachedIdentityColorCount, 1)

        state.requestIconDecode(bundleID: newlyInstalled.bundleID, url: newlyInstalled.url)
        await decoder.waitForBatchCount(2)
        await decoder.resumeBatch(at: 1, with: (decoded: 0, failed: [newlyInstalled.bundleID]))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.failedIconDecodeCount, 1)

        AppIconResolver._setNegativeCacheForTests(
            ttl: 30,
            clock: { 500 },
            urlResolver: { _ in nil }
        )
        XCTAssertNil(AppIconResolver.applicationURL(for: newlyInstalled.bundleID))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(newlyInstalled.bundleID))

        // 3. Configure active search & Running-Only filter, then change fingerprint to v2.
        state.searchQuery = "app"
        state.runningOnlyFilter = true
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))

        let iconRevBefore = state.iconCacheRevision
        let filteredRevBefore = state.filteredAppsRevision
        state.loadApps(
            force: false,
            usageRecords: [],
            runningBundleIDs: [keptApp.bundleID, newlyInstalled.bundleID]
        )
        // Warm path remains synchronous and non-blocking with search & filter intact.
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.searchQuery, "app")
        XCTAssertTrue(state.runningOnlyFilter)

        // Background staleness check detects v2 != v1 and runs scan #2 off-main.
        await scanner.waitForScanCount(2)
        XCTAssertFalse(state.isLoading, "silent background refresh must never flip isLoading to true")

        await scanner.resumeScan(at: 1, with: [keptApp, newlyInstalled])
        await waitUntil { !state.isCheckingCatalogStaleness }

        // Drain the gentle prefetch batch queued for newlyInstalled.
        await decoder.waitForBatchCount(3)
        let batches = await decoder.receivedBatches
        XCTAssertEqual(batches[2], [newlyInstalled.bundleID])
        await decoder.resumeBatch(at: 2, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }

        XCTAssertEqual(
            Set(state.apps.map(\.bundleID)),
            Set([keptApp.bundleID, newlyInstalled.bundleID])
        )
        XCTAssertNil(state.app(forBundleID: removedApp.bundleID))
        XCTAssertNotNil(state.app(forBundleID: newlyInstalled.bundleID))
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.searchQuery, "app", "silent refresh must preserve active searchQuery")
        XCTAssertTrue(state.runningOnlyFilter, "silent refresh must preserve runningOnlyFilter")
        XCTAssertEqual(state.failedIconDecodeCount, 0, "newly installed app must be cleared from iconDecodeFailed")
        XCTAssertFalse(
            AppIconResolver._isMissingCachedForTests(newlyInstalled.bundleID),
            "newly installed app must be invalidated from AppIconResolver negative cache"
        )
        XCTAssertEqual(
            state.cachedIdentityColorCount,
            0,
            "removed app must be cleaned from identityColorCache"
        )
        XCTAssertGreaterThan(state.iconCacheRevision, iconRevBefore)
        XCTAssertGreaterThan(state.filteredAppsRevision, filteredRevBefore)
    }

    func test_catalogModificationFingerprint_detectsBundleChangesInRootAndDepthOneSubdirectory() throws {
        let root = try makeTempScanRoot()
        let utilities = root.appendingPathComponent("Utilities", isDirectory: true)
        try FileManager.default.createDirectory(at: utilities, withIntermediateDirectories: true)

        let extraDir = try makeTempScanRoot()
        let finderApp = extraDir.appendingPathComponent("Finder.app", isDirectory: true)
        try createFakeAppBundle(at: finderApp, bundleID: "com.test.finder", displayName: "Finder")

        // Symlink loop and non-app bundle in root must be skipped safely without hanging.
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("LoopBack"),
            withDestinationURL: root
        )
        let nonAppBundle = root.appendingPathComponent("Plugin.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: nonAppBundle, withIntermediateDirectories: true)

        let fp0 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        let fp0Repeat = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertEqual(fp0, fp0Repeat, "fingerprint must be deterministic when directories are unchanged")

        // Adding a .app bundle in the root directory changes the fingerprint.
        let rootApp = root.appendingPathComponent("Alpha.app", isDirectory: true)
        try createFakeAppBundle(at: rootApp, bundleID: "com.test.fp.alpha", displayName: "Alpha")
        let fp1 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertNotEqual(fp1, fp0, "adding .app to root must change CatalogFingerprint")

        // Removing a .app bundle from the root directory changes the fingerprint.
        try FileManager.default.removeItem(at: rootApp)
        let fp2 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertNotEqual(fp2, fp1, "removing .app from root must change CatalogFingerprint")

        // Adding a .app bundle inside a depth-1 subdirectory (Utilities) changes the fingerprint.
        let subApp = utilities.appendingPathComponent("SubTool.app", isDirectory: true)
        try createFakeAppBundle(at: subApp, bundleID: "com.test.fp.subtool", displayName: "SubTool")
        let fp3 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertNotEqual(fp3, fp2, "adding .app to depth-1 subdirectory must change CatalogFingerprint")

        // Removing a .app bundle from the depth-1 subdirectory changes the fingerprint.
        try FileManager.default.removeItem(at: subApp)
        let fp4 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertNotEqual(fp4, fp3, "removing .app from depth-1 subdirectory must change CatalogFingerprint")

        // Modifying a file inside a skipped .bundle directory must NOT change the fingerprint.
        let innerFile = nonAppBundle.appendingPathComponent("marker.txt")
        try Data("x".utf8).write(to: innerFile)
        let fp5 = GridState.catalogModificationFingerprint(in: [root], additionalAppURLs: [finderApp])
        XCTAssertEqual(fp5, fp4, "changes inside skipped .bundle packages must not alter CatalogFingerprint")
    }

    func test_loadAppsWarmReentry_doesNotSpuriouslyRescanManuallySeededAppsWithoutPriorScan() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = {
            GridState.CatalogFingerprint(entries: [
                GridState.CatalogFingerprint.Entry(
                    path: "/Applications",
                    exists: true,
                    modifiedAt: Date()
                )
            ])
        }

        let alpha = app("com.example.seed.alpha", "Alpha")
        let beta = app("com.example.seed.beta", "Beta")
        state.apps = [alpha, beta]

        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [beta.bundleID])
        XCTAssertFalse(
            state.isCheckingCatalogStaleness,
            "warm loadApps must not start a staleness rescan when lastCatalogFingerprint is nil"
        )
        XCTAssertEqual(state.apps.map(\.bundleID), [beta.bundleID, alpha.bundleID])

        try? await Task.sleep(for: .milliseconds(30))
        let scanCount = await scanner.scanCount
        XCTAssertEqual(scanCount, 0, "manually seeded apps must never be spuriously rescanned or wiped")
        XCTAssertEqual(state.apps.map(\.bundleID), [beta.bundleID, alpha.bundleID])
    }

    func test_loadAppsForce_cancelsInFlightStalenessRefreshAndBlocksStaleOverwrite() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let initialApp = app("com.test.force.initial", "Initial")
        let staleApp = app("com.test.force.stale", "Stale")
        let forcedApp = app("com.test.force.forced", "Forced")
        let freshApp = app("com.test.force.fresh", "Fresh")

        // 1. Cold scan populates initialApp with fingerprint v1.
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [initialApp])
        await waitUntil { !state.isLoading }

        // 2. Warm re-entry with changed fingerprint v2 starts background scan #2 (held suspended).
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // 3. Forced reload cancels the in-flight staleness check and runs scan #3 with v3.
        fingerprintBox.set(fakeFingerprint(tag: "v3", timestamp: 3000))
        state.loadApps(force: true)
        XCTAssertFalse(state.isCheckingCatalogStaleness)
        await scanner.waitForScanCount(3)
        await scanner.resumeScan(at: 2, with: [forcedApp])
        await waitUntil { !state.isLoading }
        XCTAssertEqual(state.apps.map(\.bundleID), [forcedApp.bundleID])

        // 4. Start a newer staleness check (scan #4, fingerprint v4) before resuming stale scan #2.
        fingerprintBox.set(fakeFingerprint(tag: "v4", timestamp: 4000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(4)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // 5. Resuming stale scan #2 must neither overwrite forcedApp nor clear the active scan #4 task.
        await scanner.resumeScan(at: 1, with: [staleApp])
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(state.apps.map(\.bundleID), [forcedApp.bundleID])
        XCTAssertTrue(
            state.isCheckingCatalogStaleness,
            "stale cancelled staleness task must not clear a newer refreshIfStaleTask"
        )

        // 6. Completing scan #4 applies freshApp cleanly.
        await scanner.resumeScan(at: 3, with: [freshApp])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertEqual(state.apps.map(\.bundleID), [freshApp.bundleID])
    }

    func test_catalogModificationFingerprint_detectsMissingDirectoryTransitioningToExisting() throws {
        let parent = try makeTempScanRoot()
        let missingAppsDir = parent.appendingPathComponent("HomeApps", isDirectory: true)

        let fpMissing = GridState.catalogModificationFingerprint(in: [missingAppsDir], additionalAppURLs: [])
        XCTAssertEqual(fpMissing.entries.count, 1)
        XCTAssertEqual(fpMissing.entries.first?.exists, false)
        XCTAssertNil(fpMissing.entries.first?.modifiedAt)

        try FileManager.default.createDirectory(at: missingAppsDir, withIntermediateDirectories: true)
        let fpCreated = GridState.catalogModificationFingerprint(in: [missingAppsDir], additionalAppURLs: [])
        XCTAssertNotEqual(fpCreated, fpMissing, "creating a previously missing watched root must change fingerprint")
        XCTAssertEqual(fpCreated.entries.count, 1)
        XCTAssertEqual(fpCreated.entries.first?.exists, true)
        XCTAssertNotNil(fpCreated.entries.first?.modifiedAt)
    }

    func test_loadAppsWarmReentry_backgroundRefreshPreservesNonFirstSearchSelectionAndIgnoresScoreDrift() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let alpha1 = app("com.test.sel.a1", "Alpha One")
        let alpha2 = app("com.test.sel.a2", "Alpha Two")
        let alpha3 = app("com.test.sel.a3", "Alpha Three")
        let zeta = app("com.test.sel.z9", "Zeta")
        let usage = [
            UsageRecord(
                app: AppRef(bundleID: alpha1.bundleID, name: alpha1.name),
                activations: 5,
                lastUsed: Date().addingTimeInterval(-60)
            )
        ]

        // 1. Cold scan populates [alpha1, alpha2, alpha3].
        state.loadApps(force: false, usageRecords: usage, runningBundleIDs: [])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha1, alpha2, alpha3])
        await waitUntil { !state.isLoading }

        // 2. Warm re-entry starts background refresh (scan #2); while scan #2 is in flight,
        //    the user types a search query and selects non-#0 item (alpha2).
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false, usageRecords: usage, runningBundleIDs: [])
        await scanner.waitForScanCount(2)
        state.searchQuery = "alpha"
        state.selectedBundleID = alpha2.bundleID
        state.hoveredBundleID = alpha2.bundleID

        // 3. Unrelated app (zeta) added: selection & hover on alpha2 must stay intact.
        await scanner.resumeScan(at: 1, with: [alpha1, alpha2, alpha3, zeta])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertEqual(
            state.selectedBundleID,
            alpha2.bundleID,
            "background catalog refresh must not hijack a valid non-#0 search selection back to index 0"
        )
        XCTAssertEqual(state.hoveredBundleID, alpha2.bundleID)

        // 4. Spurious directory mtime bump (e.g. .DS_Store touch) with identical catalog & order
        //    must ignore floating-point Date() usageScore drift and avoid revision churn.
        fingerprintBox.set(fakeFingerprint(tag: "v3", timestamp: 3000))
        state.loadApps(force: false, usageRecords: usage, runningBundleIDs: [])
        await scanner.waitForScanCount(3)
        state.selectedBundleID = alpha2.bundleID
        try? await Task.sleep(for: .milliseconds(15))
        let filteredRevBeforeNoOp = state.filteredAppsRevision
        let iconRevBeforeNoOp = state.iconCacheRevision
        await scanner.resumeScan(at: 2, with: [alpha1, alpha2, alpha3, zeta])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertEqual(state.filteredAppsRevision, filteredRevBeforeNoOp)
        XCTAssertEqual(state.iconCacheRevision, iconRevBeforeNoOp)
        XCTAssertEqual(state.selectedBundleID, alpha2.bundleID)

        // 5. Removing the specifically selected & hovered app clears hover and falls back to #0 match.
        fingerprintBox.set(fakeFingerprint(tag: "v4", timestamp: 4000))
        state.loadApps(force: false, usageRecords: usage, runningBundleIDs: [])
        await scanner.waitForScanCount(4)
        state.selectedBundleID = alpha2.bundleID
        state.hoveredBundleID = alpha2.bundleID
        await scanner.resumeScan(at: 3, with: [alpha1, alpha3, zeta])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertNil(state.hoveredBundleID)
        XCTAssertEqual(state.selectedBundleID, alpha1.bundleID)
    }

    func test_loadAppsWarmReentry_deduplicatesConcurrentStalenessChecks() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let alpha = app("com.test.dedup.alpha", "Alpha")
        let beta = app("com.test.dedup.beta", "Beta")

        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        // Trigger staleness check #1 (scan #2 held suspended).
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // Back-to-back warm re-entry while staleness check is in flight must deduplicate
        // without launching scan #3, while updating latest runningBundleIDs for commit.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [beta.bundleID])
        try? await Task.sleep(for: .milliseconds(30))
        let countWhileInFlight = await scanner.scanCount
        XCTAssertEqual(countWhileInFlight, 2, "concurrent warm re-entries must share one in-flight staleness check")

        await scanner.resumeScan(at: 1, with: [alpha, beta])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertEqual(state.apps.map(\.bundleID), [beta.bundleID, alpha.bundleID])
    }

    func test_appIconResolver_invalidateIconEvictsPositiveAndNegativeCachesAndRefreshReDecodesUpdatedApp() async throws {
        let finderURL = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.finderID))
        AppIconResolver._resetCacheForTests()
        defer { AppIconResolver._resetCacheForTests() }

        // 1. Direct AppIconResolver.invalidateIcon(for:) evicts both NSImage & CGImage positive caches.
        XCTAssertNotNil(AppIconResolver.cgIcon(for: Self.finderID, url: finderURL))
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: Self.finderID))
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: Self.finderID))

        AppIconResolver.invalidateIcon(for: Self.finderID)
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: Self.finderID))
        XCTAssertNil(AppIconResolver.cachedIcon(for: Self.finderID))

        // 2. Also evicts negative cache entries.
        let missingID = "com.test.invalidate.missing"
        AppIconResolver._setNegativeCacheForTests(ttl: 30, clock: { 100 }, urlResolver: { _ in nil })
        XCTAssertNil(AppIconResolver.applicationURL(for: missingID))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(missingID))
        AppIconResolver.invalidateIcon(for: missingID)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(missingID))

        // 3. Background refresh for an updated app (URL changed) evicts its cached CGImage,
        //    bumps identityColorGeneration & identityColorRevision, and queues a fresh decode.
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        let extractor = ControlledIdentityColorExtractor()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        let oldFinder = GridState.GridApp(bundleID: Self.finderID, name: "Finder", url: finderURL)
        let movedFinder = GridState.GridApp(
            bundleID: Self.finderID,
            name: "Finder",
            url: URL(fileURLWithPath: "/Applications/Finder.app")
        )

        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [oldFinder])
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }

        // Populate positive icon cache & in-flight identity color extraction for Finder.
        XCTAssertNotNil(AppIconResolver.cgIcon(for: Self.finderID, url: finderURL))
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: Self.finderID))
        let colorGenBefore = state.currentIdentityColorGeneration
        let colorRevBefore = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: Self.finderID))
        await extractor.waitForRequestCount(1)

        // Fingerprint changes and Finder URL updates: positive cache evicted, generation bumped, fresh prefetch queued.
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        await scanner.resumeScan(at: 1, with: [movedFinder])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertNil(
            AppIconResolver.cachedCGIcon(for: Self.finderID),
            "updated app must evict its stale cached CGImage on background refresh"
        )
        XCTAssertEqual(state.currentIdentityColorGeneration, colorGenBefore + 1)
        XCTAssertGreaterThan(state.identityColorRevision, colorRevBefore)

        // Stale in-flight identity color completion from prior generation must be ignored.
        let staleColor = IdentityColor(lightness: 0.5, chroma: 0.1, hue: 120)
        await extractor.resumeRequest(at: 0, color: staleColor)
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertEqual(state.cachedIdentityColorCount, 0)

        await decoder.waitForBatchCount(2)
        let batches = await decoder.receivedBatches
        XCTAssertEqual(batches[1], [Self.finderID])
        await decoder.resumeBatch(at: 1, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }
    }

    // MARK: - Wave-92: Hover polling across pointer-selection pause & endVisit cleanup

    private func screenPointForCell(
        at index: Int,
        in gridWindow: HaloGridWindow,
        state: HaloState
    ) -> CGPoint {
        let frame = gridWindow.panel.frame
        let topSafeInset = GridState.viewportTopSafeInset(
            profilePillCount: state.profilePills.count,
            menuBarInset: state.gridState.menuBarInset
        )
        let effectiveHeight = max(1, frame.height - topSafeInset)
        let centre = CGPoint(x: frame.width / 2, y: topSafeInset + effectiveHeight / 2)
        var hitMetrics = state.gridState.lens.metrics
        hitMetrics.topInset = topSafeInset
        let placed = HoneycombLensGeometry.place(
            cell: state.gridState.lens.displayCells[index],
            at: state.gridState.lens.at,
            viewSize: frame.size,
            metrics: hitMetrics,
            zoom: state.gridState.lens.zoom,
            centre: centre
        )
        return CGPoint(x: frame.minX + placed.center.x, y: frame.maxY - placed.center.y)
    }

    func test_shouldProcessHoverPoll_exhaustiveTruthTable() {
        let origin = CGPoint(x: 320, y: 240)
        let moved = CGPoint(x: 410, y: 265)
        let lastLocations: [(label: String, value: CGPoint?, differs: Bool)] = [
            ("nil", nil, true),
            ("same", origin, false),
            ("moved", moved, true),
        ]

        for isVisible in [false, true] {
            for isGridMode in [false, true] {
                for isPaused in [false, true] {
                    for last in lastLocations {
                        let expected = isVisible && isGridMode && !isPaused && last.differs
                        let actual = HaloGridWindow.shouldProcessHoverPoll(
                            isPanelVisible: isVisible,
                            isGridMode: isGridMode,
                            isPointerSelectionPaused: isPaused,
                            mouse: origin,
                            lastHoverLocation: last.value
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "visible=\(isVisible) gridMode=\(isGridMode) paused=\(isPaused) last=\(last.label)"
                        )
                    }
                }
            }
        }
    }

    func test_pollHover_movedCursorDuringPause_selectsIconImmediatelyWhenPauseClears() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        let ids = ["com.example.a", "com.example.b", "com.example.c"]
        state.gridState.apps = ids.map { app($0, $0) }
        state.gridState.lens.sync(ids: ids, metrics: .scaled(1))
        state.gridState.menuBarInset = 0

        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        gridWindow.panel.setFrame(frame, display: false)
        gridWindow.panel.alphaValue = 0
        gridWindow.panel.orderFrontRegardless()
        XCTAssertTrue(gridWindow.panel.isVisible)
        // `HoneycombGridView.onAppear` starts the entry-bloom suppression; clear it
        // explicitly so we can seed an unpaused baseline before testing each pause source.
        state.gridState.pointerSelectionSuppressed = false
        state.gridState.lens.stop()
        XCTAssertFalse(state.gridState.isPointerSelectionPaused)

        let pointA = screenPointForCell(at: 0, in: gridWindow, state: state)
        let pointB = screenPointForCell(at: 1, in: gridWindow, state: state)
        let pointC = screenPointForCell(at: 2, in: gridWindow, state: state)
        XCTAssertNotEqual(pointA, pointB)
        XCTAssertNotEqual(pointB, pointC)

        // Seed initial hover on cell A.
        gridWindow.pollHover(mouse: pointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointA)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.a")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.a")

        // 1. Bloom suppression (`pointerSelectionSuppressed`): moving the mouse to B
        //    during pause must NOT overwrite `lastHoverLocation`, so the first poll
        //    after suppression clears immediately selects B.
        state.gridState.pointerSelectionSuppressed = true
        gridWindow.pollHover(mouse: pointB)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointA)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.a")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.a")

        state.gridState.pointerSelectionSuppressed = false
        gridWindow.pollHover(mouse: pointB)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointB)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.b")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        // 2. Context menu open (`isContextMenuOpen`): moving the mouse to C while
        //    the menu is open must NOT overwrite `lastHoverLocation`, so the first
        //    poll after closing the menu immediately selects C.
        state.gridState.isContextMenuOpen = true
        gridWindow.pollHover(mouse: pointC)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointB)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        state.gridState.isContextMenuOpen = false
        gridWindow.pollHover(mouse: pointC)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointC)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.c")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.c")

        // 3. Lens motion (`lens.isMoving`): moving the mouse during active scroll/glide
        //    must NOT overwrite `lastHoverLocation`; once motion stops, the next poll
        //    selects the icon under the moved cursor.
        state.gridState.lens.scroll(by: CGSize(width: 2, height: 0), phase: .changed)
        XCTAssertTrue(state.gridState.lens.isMoving)
        let movedPointA = screenPointForCell(at: 0, in: gridWindow, state: state)
        XCTAssertNotEqual(movedPointA, pointC)
        gridWindow.pollHover(mouse: movedPointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointC)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.c")

        state.gridState.lens.stop()
        XCTAssertFalse(state.gridState.lens.isMoving)
        gridWindow.pollHover(mouse: movedPointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, movedPointA)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.a")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.a")

        // 4. Cursor leaving the panel during pause is also deferred until pause ends.
        let outside = CGPoint(x: frame.maxX + 40, y: frame.midY)
        state.gridState.selectedBundleID = "com.example.b"
        state.gridState.hoveredBundleID = "com.example.b"
        state.gridState.pointerSelectionSuppressed = true
        gridWindow.pollHover(mouse: outside)
        XCTAssertEqual(gridWindow.lastHoverLocation, movedPointA)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.b")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        state.gridState.pointerSelectionSuppressed = false
        gridWindow.pollHover(mouse: outside)
        XCTAssertEqual(gridWindow.lastHoverLocation, outside)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, state.gridState.lens.centredID)
    }

    func test_pollHover_stationaryCursorDuringPause_preservesKeyboardSelectionAfterPauseClears() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        let ids = ["com.example.a", "com.example.b", "com.example.c"]
        state.gridState.apps = ids.map { app($0, $0) }
        state.gridState.lens.sync(ids: ids, metrics: .scaled(1))
        state.gridState.menuBarInset = 0

        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }
        gridWindow.panel.setFrame(NSRect(x: 0, y: 0, width: 1440, height: 900), display: false)
        gridWindow.panel.alphaValue = 0
        gridWindow.panel.orderFrontRegardless()
        XCTAssertTrue(gridWindow.panel.isVisible)
        state.gridState.pointerSelectionSuppressed = false
        state.gridState.lens.stop()
        XCTAssertFalse(state.gridState.isPointerSelectionPaused)

        let pointA = screenPointForCell(at: 0, in: gridWindow, state: state)
        gridWindow.pollHover(mouse: pointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointA)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.a")

        // User navigates by keyboard while cursor stays parked on cell A during pause.
        state.gridState.pointerSelectionSuppressed = true
        state.gridState.hoveredBundleID = nil
        state.gridState.selectedBundleID = "com.example.c"
        gridWindow.pollHover(mouse: pointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointA)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.c")

        // Once pause ends, a stationary cursor must still NOT hijack keyboard selection.
        state.gridState.pointerSelectionSuppressed = false
        gridWindow.pollHover(mouse: pointA)
        XCTAssertEqual(gridWindow.lastHoverLocation, pointA)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.c")
    }

    func test_endVisit_clearsPointerSelectionSuppressedWhilePreservingVisitScreenState() {
        let state = GridState()
        let ids = ["com.example.a", "com.example.b"]
        state.apps = ids.map { app($0, $0) }
        state.runningBundleIDs = ["com.example.b"]
        state.searchQuery = "example"
        state.runningOnlyFilter = true
        state.selectedBundleID = "com.example.b"
        state.hoveredBundleID = "com.example.b"
        state.committingBundleID = "com.example.b"
        state.isContextMenuOpen = true
        state.contextMenuClosedAt = 42.5
        state.pointerSelectionSuppressed = true

        XCTAssertTrue(state.isPointerSelectionPaused)

        state.endVisit()

        XCTAssertFalse(state.pointerSelectionSuppressed)
        XCTAssertFalse(state.isContextMenuOpen)
        XCTAssertFalse(state.isPointerSelectionPaused)
        XCTAssertNil(state.hoveredBundleID)
        XCTAssertNil(state.committingBundleID)
        XCTAssertEqual(state.searchQuery, "example")
        XCTAssertTrue(state.runningOnlyFilter)
        XCTAssertEqual(state.selectedBundleID, "com.example.b")
        XCTAssertEqual(state.contextMenuClosedAt, 42.5)
    }

    // MARK: - Batch 217 / Wave-94: External running app discovery & unresolved running rescan

    func test_scanInstalledApps_discoversExternalAdditionalAppsWhileStandardDirWinsDuplicates() throws {
        let standardDir = try makeTempScanRoot()
        let externalDir = try makeTempScanRoot()

        let canonicalSafari = standardDir.appendingPathComponent("Safari.app", isDirectory: true)
        try createFakeAppBundle(at: canonicalSafari, bundleID: "com.test.shared.safari", displayName: "Safari")

        let duplicateSafari = externalDir.appendingPathComponent("SafariCopy.app", isDirectory: true)
        try createFakeAppBundle(at: duplicateSafari, bundleID: "com.test.shared.safari", displayName: "Safari Copy")

        let externalSim = externalDir.appendingPathComponent("Simulator.app", isDirectory: true)
        try createFakeAppBundle(at: externalSim, bundleID: "com.test.external.simulator", displayName: "Simulator")

        let excludedSelf = externalDir.appendingPathComponent("Halo.app", isDirectory: true)
        try createFakeAppBundle(at: excludedSelf, bundleID: "com.test.halo.self", displayName: "Halo")

        let scanned = GridState.scanInstalledApps(
            in: [standardDir],
            additionalAppURLs: [duplicateSafari, externalSim, excludedSelf],
            excludingBundleID: "com.test.halo.self"
        )

        XCTAssertEqual(
            scanned.map(\.bundleID),
            ["com.test.shared.safari", "com.test.external.simulator"]
        )
        XCTAssertEqual(
            scanned.first(where: { $0.bundleID == "com.test.shared.safari" })?.url.standardizedFileURL,
            canonicalSafari.standardizedFileURL,
            "standard application directory URL must win over duplicate external URL"
        )
        XCTAssertEqual(
            scanned.first(where: { $0.bundleID == "com.test.external.simulator" })?.url.standardizedFileURL,
            externalSim.standardizedFileURL,
            "external app passed via additionalAppURLs must be discovered"
        )
    }

    func test_hasUnresolvedRunningApps_excludesSelfIndexedCheckedAndBlankIDs() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "root", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let alpha = app("com.test.indexed.alpha", "Alpha")
        let checkedGhostID = "com.test.checked.ghost"
        let selfID = "com.test.halo.self"

        // Cold scan records alpha in appsByID and checkedGhostID in lastCheckedRunningBundleIDs.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID, checkedGhostID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        XCTAssertFalse(
            state.hasUnresolvedRunningApps([], excludingBundleID: selfID),
            "empty running set has no unresolved apps"
        )
        XCTAssertFalse(
            state.hasUnresolvedRunningApps(["", "   ", "\n\t"], excludingBundleID: selfID),
            "blank/whitespace bundle IDs must be ignored"
        )
        XCTAssertFalse(
            state.hasUnresolvedRunningApps([selfID], excludingBundleID: selfID),
            "self bundleID must be excluded"
        )
        XCTAssertFalse(
            state.hasUnresolvedRunningApps([alpha.bundleID], excludingBundleID: selfID),
            "already-indexed app must not be treated as unresolved"
        )
        XCTAssertFalse(
            state.hasUnresolvedRunningApps([checkedGhostID], excludingBundleID: selfID),
            "already-checked running bundleID must not be treated as unresolved"
        )
        XCTAssertFalse(
            state.hasUnresolvedRunningApps(
                ["", "  ", selfID, alpha.bundleID, checkedGhostID],
                excludingBundleID: selfID
            )
        )
        XCTAssertTrue(
            state.hasUnresolvedRunningApps(
                [selfID, alpha.bundleID, checkedGhostID, "com.test.external.new"],
                excludingBundleID: selfID
            ),
            "newly launched external bundleID must be flagged as unresolved"
        )
    }

    func test_loadAppsWarmReentry_rescansForUnresolvedRunningAppWithUnchangedFingerprintWithoutThrashing() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let unchangedFingerprint = fakeFingerprint(tag: "static", timestamp: 1000)
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { unchangedFingerprint }

        let alpha = app("com.test.warm.alpha", "Alpha")
        let externalSim = GridState.GridApp(
            bundleID: "com.test.external.sim",
            name: "Simulator",
            url: URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
        )
        let nonAppProcessID = "com.test.noapp.daemon"

        // 1. Cold scan populates only [alpha] with unchanged fingerprint.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID])

        // 2. Warm re-entry with UNCHANGED fingerprint when externalSim & nonAppProcessID launch:
        //    must silently rescan even though directory fingerprint did not change.
        state.loadApps(
            force: false,
            usageRecords: [],
            runningBundleIDs: [alpha.bundleID, externalSim.bundleID, nonAppProcessID]
        )
        XCTAssertFalse(state.isLoading, "warm running-app discovery must stay non-blocking")
        await scanner.waitForScanCount(2)
        // Scan #2 discovers externalSim while nonAppProcessID has no .app bundle and stays absent.
        await scanner.resumeScan(at: 1, with: [alpha, externalSim])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertEqual(
            Set(state.apps.map(\.bundleID)),
            Set([alpha.bundleID, externalSim.bundleID])
        )
        XCTAssertNotNil(state.app(forBundleID: externalSim.bundleID))
        XCTAssertNil(state.app(forBundleID: nonAppProcessID))

        // 3. Subsequent warm re-entries with the SAME running set (including unresolved nonAppProcessID)
        //    must NOT thrash-rescan because nonAppProcessID is now recorded in lastCheckedRunningBundleIDs.
        state.loadApps(
            force: false,
            usageRecords: [],
            runningBundleIDs: [alpha.bundleID, externalSim.bundleID, nonAppProcessID]
        )
        await waitUntil { !state.isCheckingCatalogStaleness }
        let countAfterRepeat = await scanner.scanCount
        XCTAssertEqual(
            countAfterRepeat,
            2,
            "unresolved non-app process must not trigger repeated rescan thrashing"
        )

        // 4. Forced reload clears lastCheckedRunningBundleIDs so future checks start fresh.
        state.loadApps(force: true, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(3)
        await scanner.resumeScan(at: 2, with: [alpha])
        await waitUntil { !state.isLoading }

        XCTAssertTrue(
            state.hasUnresolvedRunningApps([nonAppProcessID], excludingBundleID: nil),
            "loadApps(force: true) must reset lastCheckedRunningBundleIDs"
        )
    }

    // MARK: - Batch 224 / Wave-97: Newly-arrived #0 search match promotion & coalesced cold-scan rescan

    func test_backgroundCatalogRefresh_promotesNewlyArrivedTopSearchMatch_withoutHijackingUnchangedTop() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }

        let notifications = app("com.example.notifications", "Notifications")
        let notion = app("notion.id", "Notion")
        let notionCalendar = app("com.notion.calendar", "Notion Calendar")

        // 1. Cold scan populates only Notifications.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [notifications])
        await waitUntil { !state.isLoading }

        // 2. Warm re-entry starts background refresh (scan #2); while in flight, user searches "notion"
        //    and currently has the lower-scoring "Notifications" selected at #0.
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(2)
        state.searchQuery = "notion"
        state.selectedBundleID = notifications.bundleID
        XCTAssertEqual(state.filteredApps.map(\.bundleID), [notifications.bundleID])

        // 3. Scan #2 inserts exact-match "Notion" at #0: selection must promote to "Notion".
        await scanner.resumeScan(at: 1, with: [notifications, notion])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertEqual(state.filteredApps.map(\.bundleID), [notion.bundleID, notifications.bundleID])
        XCTAssertEqual(
            state.selectedBundleID,
            notion.bundleID,
            "newly arrived higher-scoring #0 search match must be promoted to selectedBundleID"
        )

        // 4. If user explicitly selects non-#0 ("Notifications") and a subsequent refresh inserts
        //    only a lower-scoring match ("Notion Calendar") so #0 stays "Notion", preserve selection.
        fingerprintBox.set(fakeFingerprint(tag: "v3", timestamp: 3000))
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(3)
        state.selectedBundleID = notifications.bundleID
        await scanner.resumeScan(at: 2, with: [notifications, notion, notionCalendar])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertEqual(state.filteredApps.first?.bundleID, notion.bundleID)
        XCTAssertEqual(
            state.selectedBundleID,
            notifications.bundleID,
            "refresh that does not change #0 top match must preserve user's non-#0 selection"
        )
    }

    func test_toggleRunningOnlyFilter_promotesNewlyRevealedTopSearchMatch() {
        let state = GridState()
        let safari = app("com.apple.Safari", "Safari")
        let safariTP = app("com.apple.SafariTechnologyPreview", "Safari Technology Preview")
        let safariBookmarks = app("com.example.safari.bookmarks", "Safari Bookmarks")
        state.apps = [safari, safariTP, safariBookmarks]
        state.runningBundleIDs = [safariTP.bundleID]
        state.runningOnlyFilter = true
        state.searchQuery = "safari"
        state.selectedBundleID = safariTP.bundleID

        XCTAssertEqual(state.filteredApps.map(\.bundleID), [safariTP.bundleID])

        // Turning Running-Only off reveals exact match "Safari" at #0 -> promote selection to "Safari".
        state.toggleRunningOnlyFilter()
        XCTAssertFalse(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.first?.bundleID, safari.bundleID)
        XCTAssertEqual(
            state.selectedBundleID,
            safari.bundleID,
            "toggling runningOnlyFilter off while searching must promote newly revealed #0 match"
        )

        // When #0 ("Safari") does NOT change on toggle-off, preserve user's explicit non-#0 selection.
        state.runningBundleIDs = [safari.bundleID, safariTP.bundleID]
        state.runningOnlyFilter = true
        state.selectedBundleID = safariTP.bundleID
        XCTAssertEqual(state.filteredApps.first?.bundleID, safari.bundleID)

        state.toggleRunningOnlyFilter()
        XCTAssertFalse(state.runningOnlyFilter)
        XCTAssertEqual(state.filteredApps.first?.bundleID, safari.bundleID)
        XCTAssertEqual(
            state.selectedBundleID,
            safariTP.bundleID,
            "toggling runningOnlyFilter when #0 does not change must preserve non-#0 selection"
        )
    }

    func test_runningBundleIDsInsert_whileRunningOnlySearchActive_promotesNewlyArrivedTopMatch() {
        let state = GridState()
        let safari = app("com.apple.Safari", "Safari")
        let safariTP = app("com.apple.SafariTechnologyPreview", "Safari Technology Preview")
        let safariBookmarks = app("com.example.safari.bookmarks", "Safari Bookmarks")
        state.apps = [safari, safariTP, safariBookmarks]
        state.runningBundleIDs = [safariTP.bundleID]
        state.runningOnlyFilter = true
        state.searchQuery = "safari"
        state.selectedBundleID = safariTP.bundleID

        XCTAssertEqual(state.filteredApps.map(\.bundleID), [safariTP.bundleID])

        // Exact match "Safari" finishes launching while searching under Running-Only -> jumps to #0 and promotes.
        state.runningBundleIDs.insert(safari.bundleID)
        XCTAssertEqual(state.filteredApps.map(\.bundleID), [safari.bundleID, safariTP.bundleID])
        XCTAssertEqual(
            state.selectedBundleID,
            safari.bundleID,
            "newly launched higher-scoring #0 match in runningBundleIDs must be promoted"
        )

        // User arrows to #1 ("Safari Technology Preview"); launching lower-scoring "Safari Bookmarks"
        // leaves #0 unchanged ("Safari") so user's non-#0 selection is preserved.
        state.selectedBundleID = safariTP.bundleID
        state.runningBundleIDs.insert(safariBookmarks.bundleID)
        XCTAssertEqual(state.filteredApps.first?.bundleID, safari.bundleID)
        XCTAssertEqual(
            state.selectedBundleID,
            safariTP.bundleID,
            "launching a lower-scoring app that keeps #0 unchanged must not hijack non-#0 selection"
        )
    }

    func test_loadAppsCoalescedColdScan_triggersBackgroundRescanForNewlyRunningUnresolvedApp() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let unchangedFingerprint = fakeFingerprint(tag: "static", timestamp: 1000)
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { unchangedFingerprint }

        let alpha = app("com.test.cold.alpha", "Alpha")
        let externalSim = GridState.GridApp(
            bundleID: "com.test.cold.external.sim",
            name: "Simulator",
            url: URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
        )

        // 1. Start cold scan #1 with only [alpha] running.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        XCTAssertTrue(state.isLoading)

        // 2. While cold scan #1 is in flight, externalSim launches and coalesces into the in-flight load.
        state.loadApps(
            force: false,
            usageRecords: [],
            runningBundleIDs: [alpha.bundleID, externalSim.bundleID]
        )
        let countDuringColdScan = await scanner.scanCount
        XCTAssertEqual(countDuringColdScan, 1, "overlapping non-forced cold load must coalesce")
        XCTAssertTrue(state.isLoading)

        // 3. Cold scan #1 commits with only [alpha] (externalSim was not yet scanned):
        //    must automatically schedule background rescan #2 even with an unchanged fingerprint.
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // 4. Background rescan #2 discovers externalSim and settles without triggering scan #3.
        await scanner.resumeScan(at: 1, with: [alpha, externalSim])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertEqual(
            Set(state.apps.map(\.bundleID)),
            Set([alpha.bundleID, externalSim.bundleID])
        )
        XCTAssertNotNil(state.app(forBundleID: externalSim.bundleID))
        let finalScanCount = await scanner.scanCount
        XCTAssertEqual(finalScanCount, 2, "coalesced cold-scan follow-up must run a single silent rescan")
    }

    // MARK: - Batch 232 / Wave-101: Identity color task cancellation & unified live regular app predicate

    private actor CancellationTrackingIdentityColorExtractor {
        private var cancelledIDs: Set<String> = []
        private var startedIDs: [String] = []
        private var continuations: [String: [CheckedContinuation<(color: IdentityColor?, iconDecoded: Bool), Never>]] = [:]
        private var startWaiters: [(count: Int, cont: CheckedContinuation<Void, Never>)] = []
        private var cancelWaiters: [(id: String, cont: CheckedContinuation<Void, Never>)] = []

        func extract(_ bundleID: String) async -> (color: IdentityColor?, iconDecoded: Bool) {
            await withTaskCancellationHandler {
                await suspend(for: bundleID)
            } onCancel: {
                Task { await self.markCancelled(bundleID) }
            }
        }

        private func suspend(for bundleID: String) async -> (color: IdentityColor?, iconDecoded: Bool) {
            if Task.isCancelled {
                markCancelled(bundleID)
                return (nil, false)
            }
            return await withCheckedContinuation { continuation in
                startedIDs.append(bundleID)
                continuations[bundleID, default: []].append(continuation)
                let count = startedIDs.count
                let ready = startWaiters.filter { $0.count <= count }
                startWaiters.removeAll { $0.count <= count }
                for waiter in ready {
                    waiter.cont.resume()
                }
            }
        }

        private func markCancelled(_ bundleID: String) {
            cancelledIDs.insert(bundleID)
            if let pending = continuations.removeValue(forKey: bundleID) {
                for continuation in pending {
                    continuation.resume(returning: (nil, false))
                }
            }
            let ready = cancelWaiters.filter { $0.id == bundleID }
            cancelWaiters.removeAll { $0.id == bundleID }
            for waiter in ready {
                waiter.cont.resume()
            }
        }

        func waitForStartCount(_ target: Int) async {
            if startedIDs.count >= target { return }
            await withCheckedContinuation { continuation in
                startWaiters.append((target, continuation))
            }
        }

        func waitForCancellation(of bundleID: String) async {
            if cancelledIDs.contains(bundleID) { return }
            await withCheckedContinuation { continuation in
                cancelWaiters.append((bundleID, continuation))
            }
        }

        func isCancelled(_ bundleID: String) -> Bool {
            cancelledIDs.contains(bundleID)
        }

        func resumeFirst(for bundleID: String, color: IdentityColor?, iconDecoded: Bool = false) {
            guard var list = continuations[bundleID], !list.isEmpty else { return }
            let first = list.removeFirst()
            if list.isEmpty {
                continuations.removeValue(forKey: bundleID)
            } else {
                continuations[bundleID] = list
            }
            first.resume(returning: (color, iconDecoded))
        }

        func resumeAllPending() {
            let all = continuations.values.flatMap { $0 }
            continuations.removeAll()
            for continuation in all {
                continuation.resume(returning: (nil, false))
            }
            let sWaiters = startWaiters
            startWaiters.removeAll()
            for waiter in sWaiters { waiter.cont.resume() }
            let cWaiters = cancelWaiters
            cancelWaiters.removeAll()
            for waiter in cWaiters { waiter.cont.resume() }
        }
    }

    func test_endVisit_cancelsInFlightIdentityColorTasksWhilePreservingCachedColors() async {
        let extractor = CancellationTrackingIdentityColorExtractor()
        defer { Task { await extractor.resumeAllPending() } }

        let state = GridState()
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        let cachedColor = IdentityColor(lightness: 0.64, chroma: 0.17, hue: 220)
        let freshColor = IdentityColor(lightness: 0.71, chroma: 0.19, hue: 40)

        // 1. Populate one cached color and leave a second extraction in flight.
        let rev0 = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: "com.test.visit.cached"))
        XCTAssertNil(state.identityColor(for: "com.test.visit.inflight"))
        await extractor.waitForStartCount(2)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 2)
        XCTAssertEqual(state.inFlightIdentityColorCount, 2)

        await extractor.resumeFirst(for: "com.test.visit.cached", color: cachedColor)
        await waitUntil { state.identityColorRevision == rev0 + 1 }
        XCTAssertEqual(state.identityColor(for: "com.test.visit.cached"), cachedColor)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1)

        // 2. endVisit() cancels the in-flight task and bumps generation, without clearing cached colors.
        let genBefore = state.currentIdentityColorGeneration
        let revBeforeEndVisit = state.identityColorRevision
        state.endVisit()

        await extractor.waitForCancellation(of: "com.test.visit.inflight")
        let wasCancelled = await extractor.isCancelled("com.test.visit.inflight")
        XCTAssertTrue(wasCancelled, "endVisit() must actively cancel in-flight identityColor tasks")
        XCTAssertEqual(state.currentIdentityColorGeneration, genBefore + 1)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.cachedIdentityColorCount, 1)
        XCTAssertEqual(state.identityColor(for: "com.test.visit.cached"), cachedColor)
        XCTAssertEqual(state.identityColorRevision, revBeforeEndVisit)

        // 3. Re-querying the previously cancelled bundle ID spawns a fresh task and completes cleanly.
        XCTAssertNil(state.identityColor(for: "com.test.visit.inflight"))
        await extractor.waitForStartCount(3)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1)
        await extractor.resumeFirst(for: "com.test.visit.inflight", color: freshColor)
        await waitUntil { state.identityColorRevision == revBeforeEndVisit + 1 }
        XCTAssertEqual(state.identityColor(for: "com.test.visit.inflight"), freshColor)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
    }

    func test_loadAppsForceAndBackgroundRefresh_cancelInFlightIdentityColorTasksCleanly() async {
        let scanner = ControlledScanner()
        let extractor = CancellationTrackingIdentityColorExtractor()
        defer {
            Task {
                await scanner.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        let alpha = app("com.test.cancel.alpha", "Alpha")
        let beta = app("com.test.cancel.beta", "Beta")
        let gamma = app("com.test.cancel.gamma", "Gamma")

        // 1. Cold scan populates [alpha].
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        // 2. loadApps(force: true) actively cancels in-flight identityColor tasks.
        XCTAssertNil(state.identityColor(for: alpha.bundleID))
        await extractor.waitForStartCount(1)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1)

        state.loadApps(force: true)
        await scanner.waitForScanCount(2)
        await extractor.waitForCancellation(of: alpha.bundleID)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)

        await scanner.resumeScan(at: 1, with: [alpha])
        await waitUntil { !state.isLoading }

        // 3. Background refresh with addedIDs only cancels in-flight tasks for addedIDs
        //    while preserving unrelated in-flight tasks for unchanged apps.
        XCTAssertNil(state.identityColor(for: alpha.bundleID))
        XCTAssertNil(state.identityColor(for: beta.bundleID))
        await extractor.waitForStartCount(3)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 2)

        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(3)
        await scanner.resumeScan(at: 2, with: [alpha, beta])
        await waitUntil { !state.isCheckingCatalogStaleness }

        await extractor.waitForCancellation(of: beta.bundleID)
        let betaCancelled = await extractor.isCancelled(beta.bundleID)
        XCTAssertTrue(betaCancelled, "addedIDs background refresh must cancel matching in-flight identityColor task")
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1, "unchanged app's in-flight task must remain active")
        XCTAssertEqual(state.inFlightIdentityColorCount, 1)

        // Unchanged app's in-flight task still completes cleanly.
        let alphaColor = IdentityColor(lightness: 0.62, chroma: 0.16, hue: 180)
        let revBeforeAlpha = state.identityColorRevision
        await extractor.resumeFirst(for: alpha.bundleID, color: alphaColor)
        await waitUntil { state.identityColorRevision == revBeforeAlpha + 1 }
        XCTAssertEqual(state.identityColor(for: alpha.bundleID), alphaColor)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)

        // 4. Background refresh with removedIDs cancels all in-flight tasks and bumps generation.
        XCTAssertNil(state.identityColor(for: gamma.bundleID))
        await extractor.waitForStartCount(4)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1)

        let genBeforeRemoval = state.currentIdentityColorGeneration
        fingerprintBox.set(fakeFingerprint(tag: "v3", timestamp: 3000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(4)
        await scanner.resumeScan(at: 3, with: [alpha])
        await waitUntil { !state.isCheckingCatalogStaleness }

        await extractor.waitForCancellation(of: gamma.bundleID)
        XCTAssertEqual(state.currentIdentityColorGeneration, genBeforeRemoval + 1)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
    }

    func test_gridStateDeinit_cancelsInFlightIdentityColorTasks() async {
        let extractor = CancellationTrackingIdentityColorExtractor()
        defer { Task { await extractor.resumeAllPending() } }

        do {
            let state = GridState()
            state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }
            XCTAssertNil(state.identityColor(for: "com.test.deinit.app"))
            await extractor.waitForStartCount(1)
            XCTAssertEqual(state.activeIdentityColorTaskCount, 1)
        }

        await extractor.waitForCancellation(of: "com.test.deinit.app")
        let cancelled = await extractor.isCancelled("com.test.deinit.app")
        XCTAssertTrue(cancelled, "deinit must cancel any still-running identityColor tasks")
    }

    func test_normalizedLiveRegularBundleID_exhaustivePredicateRules() {
        // 1. Valid live .regular app with pid > 0 and surrounding whitespace trims cleanly.
        XCTAssertEqual(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "  com.apple.Safari \n\t ",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 4242,
                excludingBundleID: "com.halo.launcher",
                excludingPID: nil
            ),
            "com.apple.Safari"
        )

        // 2. Non-positive PIDs (0, -1, pid_t.min) are rejected.
        for badPID: pid_t in [0, -1, pid_t.min] {
            XCTAssertNil(
                GridState.normalizedLiveRegularBundleID(
                    bundleID: "com.apple.Safari",
                    activationPolicy: .regular,
                    isTerminated: false,
                    processIdentifier: badPID,
                    excludingBundleID: "com.halo.launcher",
                    excludingPID: nil
                ),
                "pid=\(badPID) must be rejected"
            )
        }

        // 3. Non-.regular activation policies (.accessory, .prohibited) are rejected.
        for policy: NSApplication.ActivationPolicy in [.accessory, .prohibited] {
            XCTAssertNil(
                GridState.normalizedLiveRegularBundleID(
                    bundleID: "com.apple.Safari",
                    activationPolicy: policy,
                    isTerminated: false,
                    processIdentifier: 100,
                    excludingBundleID: "com.halo.launcher",
                    excludingPID: nil
                ),
                "activationPolicy=\(policy.rawValue) must be rejected"
            )
        }

        // 4. Terminated apps are rejected.
        XCTAssertNil(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "com.apple.Safari",
                activationPolicy: .regular,
                isTerminated: true,
                processIdentifier: 100,
                excludingBundleID: "com.halo.launcher",
                excludingPID: nil
            )
        )

        // 5. Nil, empty, and whitespace-only bundle IDs are rejected.
        for blankID: String? in [nil, "", "   ", "\n\t  "] {
            XCTAssertNil(
                GridState.normalizedLiveRegularBundleID(
                    bundleID: blankID,
                    activationPolicy: .regular,
                    isTerminated: false,
                    processIdentifier: 100,
                    excludingBundleID: "com.halo.launcher",
                    excludingPID: nil
                )
            )
        }

        // 6. Exact, mixed-case, and whitespace-padded self-exclusion matches are rejected.
        XCTAssertNil(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "com.halo.launcher",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 100,
                excludingBundleID: "com.halo.launcher",
                excludingPID: nil
            )
        )
        XCTAssertNil(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "  COM.HALO.Launcher\t",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 100,
                excludingBundleID: " com.halo.launcher \n",
                excludingPID: nil
            )
        )

        // 7. Nil or blank excludingBundleID allows valid live .regular apps.
        XCTAssertEqual(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "com.halo.launcher",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 100,
                excludingBundleID: nil,
                excludingPID: nil
            ),
            "com.halo.launcher"
        )
        XCTAssertEqual(
            GridState.normalizedLiveRegularBundleID(
                bundleID: " com.halo.launcher ",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 100,
                excludingBundleID: "   ",
                excludingPID: nil
            ),
            "com.halo.launcher"
        )
    }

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

    func test_normalizedExternalBundleID_trimsAndExcludesCaseInsensitively() {
        // Trims surrounding whitespace and newlines for valid external bundle IDs.
        XCTAssertEqual(
            GridState.normalizedExternalBundleID(
                "  com.apple.Safari \n\t ",
                excludingBundleID: "com.halo.launcher"
            ),
            "com.apple.Safari"
        )

        // Rejects nil, empty, and whitespace-only bundle IDs.
        for blank: String? in [nil, "", "   ", "\n\t "] {
            XCTAssertNil(
                GridState.normalizedExternalBundleID(
                    blank,
                    excludingBundleID: "com.halo.launcher"
                )
            )
        }

        // Rejects exact, mixed-case, and whitespace-padded self bundle IDs.
        XCTAssertNil(
            GridState.normalizedExternalBundleID(
                "com.halo.launcher",
                excludingBundleID: "com.halo.launcher"
            )
        )
        XCTAssertNil(
            GridState.normalizedExternalBundleID(
                "  COM.HALO.Launcher\t",
                excludingBundleID: " com.halo.launcher \n"
            )
        )

        // Allows any non-blank bundle ID when excludingBundleID is nil or blank.
        XCTAssertEqual(
            GridState.normalizedExternalBundleID("com.halo.launcher", excludingBundleID: nil),
            "com.halo.launcher"
        )
        XCTAssertEqual(
            GridState.normalizedExternalBundleID(" com.halo.launcher ", excludingBundleID: "   "),
            "com.halo.launcher"
        )
    }

    func test_liveRegularRunningBundleIDs_filtersSelfBlocklistNonPositivePIDAndInactiveApps() {
        let apps: [NSRunningApplication] = [
            // Valid live .regular apps (including surrounding whitespace).
            MockRunningApplication(bundleIdentifier: "com.apple.Safari", activationPolicy: .regular, isTerminated: false, processIdentifier: 101),
            MockRunningApplication(bundleIdentifier: "  com.apple.Notes \n", activationPolicy: .regular, isTerminated: false, processIdentifier: 102),
            // Halo itself running with .regular policy while Settings/Studio is open (exact & mixed-case/padded).
            MockRunningApplication(bundleIdentifier: "com.halo.launcher", activationPolicy: .regular, isTerminated: false, processIdentifier: 200),
            MockRunningApplication(bundleIdentifier: " COM.HALO.Launcher ", activationPolicy: .regular, isTerminated: false, processIdentifier: 201),
            // Blocklisted system processes (including padded variant).
            MockRunningApplication(bundleIdentifier: "com.apple.loginwindow", activationPolicy: .regular, isTerminated: false, processIdentifier: 300),
            MockRunningApplication(bundleIdentifier: " com.apple.dock ", activationPolicy: .regular, isTerminated: false, processIdentifier: 301),
            // Non-positive PIDs.
            MockRunningApplication(bundleIdentifier: "com.example.ZeroPID", activationPolicy: .regular, isTerminated: false, processIdentifier: 0),
            MockRunningApplication(bundleIdentifier: "com.example.NegPID", activationPolicy: .regular, isTerminated: false, processIdentifier: -1),
            MockRunningApplication(bundleIdentifier: "com.example.MinPID", activationPolicy: .regular, isTerminated: false, processIdentifier: pid_t.min),
            // Terminated .regular app.
            MockRunningApplication(bundleIdentifier: "com.example.Terminated", activationPolicy: .regular, isTerminated: true, processIdentifier: 400),
            // Non-.regular activation policies.
            MockRunningApplication(bundleIdentifier: "com.example.Accessory", activationPolicy: .accessory, isTerminated: false, processIdentifier: 401),
            MockRunningApplication(bundleIdentifier: "com.example.Prohibited", activationPolicy: .prohibited, isTerminated: false, processIdentifier: 402),
            // Nil / blank bundle IDs.
            MockRunningApplication(bundleIdentifier: nil, activationPolicy: .regular, isTerminated: false, processIdentifier: 403),
            MockRunningApplication(bundleIdentifier: "   \t\n ", activationPolicy: .regular, isTerminated: false, processIdentifier: 404),
        ]

        // Default empty blocklist keeps valid live .regular external apps including loginwindow/dock.
        let withoutBlocklist = GridState.liveRegularRunningBundleIDs(
            from: apps,
            excludingBundleID: "com.halo.launcher",
            excludingPID: nil
        )
        XCTAssertEqual(
            withoutBlocklist,
            ["com.apple.Safari", "com.apple.Notes", "com.apple.loginwindow", "com.apple.dock"]
        )

        // Explicit blocklist removes matching normalized bundle IDs as well.
        let withBlocklist = GridState.liveRegularRunningBundleIDs(
            from: apps,
            excludingBundleID: "  com.halo.launcher ",
            excludingPID: nil,
            blocklist: ["com.apple.loginwindow", "com.apple.dock"]
        )
        XCTAssertEqual(withBlocklist, ["com.apple.Safari", "com.apple.Notes"])

        // Direct single-app helper agrees on self-.regular and pid <= 0 rejection.
        XCTAssertFalse(GridState.isLiveRegularRunningApp(apps[2], excludingBundleID: "com.halo.launcher", excludingPID: nil))
        XCTAssertFalse(GridState.isLiveRegularRunningApp(apps[6], excludingBundleID: "com.halo.launcher", excludingPID: nil))
        XCTAssertTrue(GridState.isLiveRegularRunningApp(apps[0], excludingBundleID: "com.halo.launcher", excludingPID: nil))
    }

    func test_normalizedLiveRegularBundleID_excludesMatchingSelfPIDBeforeBundleIDCheck() {
        let selfPID: pid_t = 7777

        // Matching positive excludingPID returns nil even with nil or non-matching excludingBundleID.
        XCTAssertNil(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "com.apple.Safari",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: selfPID,
                excludingBundleID: nil,
                excludingPID: selfPID
            )
        )
        XCTAssertNil(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "com.apple.Safari",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: selfPID,
                excludingBundleID: "com.halo.other",
                excludingPID: selfPID
            )
        )

        // Different positive excludingPID does not filter an unrelated PID.
        XCTAssertEqual(
            GridState.normalizedLiveRegularBundleID(
                bundleID: "  com.apple.Safari ",
                activationPolicy: .regular,
                isTerminated: false,
                processIdentifier: 7778,
                excludingBundleID: nil,
                excludingPID: selfPID
            ),
            "com.apple.Safari"
        )

        // Nil or non-positive excludingPID does not filter valid positive PIDs.
        for ignoredPID: pid_t? in [nil, 0, -1, pid_t.min] {
            XCTAssertEqual(
                GridState.normalizedLiveRegularBundleID(
                    bundleID: "com.apple.Safari",
                    activationPolicy: .regular,
                    isTerminated: false,
                    processIdentifier: selfPID,
                    excludingBundleID: nil,
                    excludingPID: ignoredPID
                ),
                "com.apple.Safari",
                "excludingPID=\(String(describing: ignoredPID)) must not filter pid \(selfPID)"
            )
        }
    }

    func test_liveRegularRunningBundleIDs_excludesMatchingSelfPIDWithNilBundleID() {
        let selfPID: pid_t = 8888
        let selfApp = MockRunningApplication(
            bundleIdentifier: "com.halo.unbundled",
            activationPolicy: .regular,
            isTerminated: false,
            processIdentifier: selfPID
        )
        let externalApp = MockRunningApplication(
            bundleIdentifier: "com.apple.Safari",
            activationPolicy: .regular,
            isTerminated: false,
            processIdentifier: 8889
        )
        let peerSameBundleApp = MockRunningApplication(
            bundleIdentifier: "com.apple.Notes",
            activationPolicy: .regular,
            isTerminated: false,
            processIdentifier: 8890
        )

        let apps: [NSRunningApplication] = [selfApp, externalApp, peerSameBundleApp]

        XCTAssertEqual(
            GridState.liveRegularRunningBundleIDs(
                from: apps,
                excludingBundleID: nil,
                excludingPID: selfPID
            ),
            ["com.apple.Safari", "com.apple.Notes"]
        )
        XCTAssertFalse(
            GridState.isLiveRegularRunningApp(
                selfApp,
                excludingBundleID: nil,
                excludingPID: selfPID
            )
        )
        XCTAssertTrue(
            GridState.isLiveRegularRunningApp(
                externalApp,
                excludingBundleID: nil,
                excludingPID: selfPID
            )
        )

        // Non-positive or nil excludingPID leaves all valid live .regular apps intact.
        for ignoredPID: pid_t? in [nil, 0, -1] {
            XCTAssertEqual(
                GridState.liveRegularRunningBundleIDs(
                    from: apps,
                    excludingBundleID: nil,
                    excludingPID: ignoredPID
                ),
                ["com.halo.unbundled", "com.apple.Safari", "com.apple.Notes"]
            )
        }
    }

    // MARK: - Batch 237 / Wave-104: Background catalog refresh stale iconDecodeTask cancellation

    private final class RecordedIconBatchRequestsBox: @unchecked Sendable {
        private let lock = NSLock()
        private var batches: [[(bundleID: String, url: URL?)]] = []

        func append(_ batch: [(bundleID: String, url: URL?)]) {
            lock.lock()
            batches.append(batch)
            lock.unlock()
        }

        func snapshot() -> [[(bundleID: String, url: URL?)]] {
            lock.lock()
            defer { lock.unlock() }
            return batches
        }
    }

    func test_backgroundCatalogRefresh_cancelsStaleInFlightIconBatchWithoutPoisoningFailedSetAndRequeuesSurvivingUrgent() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        let recordedRequests = RecordedIconBatchRequestsBox()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let oldURL = URL(fileURLWithPath: "/Applications/OldLocation/Updated.app")
        let newURL = URL(fileURLWithPath: "/Applications/NewLocation/Updated.app")
        let survivingURL = URL(fileURLWithPath: "/Applications/Surviving.app")
        let idleURL = URL(fileURLWithPath: "/Applications/Idle.app")

        let updatedOld = GridState.GridApp(bundleID: "com.test.race.updated", name: "Updated", url: oldURL)
        let updatedNew = GridState.GridApp(bundleID: "com.test.race.updated", name: "Updated", url: newURL)
        let surviving = GridState.GridApp(bundleID: "com.test.race.surviving", name: "Surviving", url: survivingURL)
        let idle = GridState.GridApp(bundleID: "com.test.race.idle", name: "Idle", url: idleURL)

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "v1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }
        state.iconBatchRequestObserver = { batch in recordedRequests.append(batch) }

        // 1. Cold scan populates initial catalog and finishes initial prefetch (Batch 0).
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [updatedOld, surviving, idle])
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 3, failed: []))
        await waitUntil { !state.isDecodingIcons }

        // 2. Request urgent decodes for both updatedOld (old URL) and surviving (valid URL);
        //    suspend Batch 1 mid-flight while the app moves on disk.
        state.requestIconDecode(bundleID: updatedOld.bundleID, url: oldURL)
        state.requestIconDecode(bundleID: surviving.bundleID, url: survivingURL)
        await decoder.waitForBatchCount(2)
        XCTAssertTrue(state.isDecodingIcons)
        XCTAssertEqual(state.inFlightUrgentIconCount, 2)

        let requestsBeforeRefresh = recordedRequests.snapshot()
        XCTAssertEqual(requestsBeforeRefresh.count, 2)
        XCTAssertEqual(requestsBeforeRefresh[1].map(\.bundleID), [updatedOld.bundleID, surviving.bundleID])
        XCTAssertEqual(requestsBeforeRefresh[1].first?.url, oldURL)

        // 3. Warm re-entry detects changed fingerprint and runs background catalog refresh
        //    delivering updatedNew (moved to newURL) while Batch 1 is still suspended.
        fingerprintBox.set(fakeFingerprint(tag: "v2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        await scanner.resumeScan(at: 1, with: [updatedNew, surviving, idle])
        await waitUntil { !state.isCheckingCatalogStaleness }

        // 4. Refresh must cancel Batch 1's generation and immediately start a fresh Batch 2
        //    covering surviving (re-queued urgently) and updatedNew with its newURL.
        await decoder.waitForBatchCount(3)
        XCTAssertTrue(state.isDecodingIcons)
        XCTAssertEqual(state.app(forBundleID: updatedNew.bundleID)?.url, newURL)

        let requestsAfterRefresh = recordedRequests.snapshot()
        XCTAssertEqual(requestsAfterRefresh.count, 3)
        let freshBatch = requestsAfterRefresh[2]
        XCTAssertEqual(freshBatch.map(\.bundleID), [surviving.bundleID, updatedNew.bundleID])
        XCTAssertEqual(freshBatch[0].url, survivingURL)
        XCTAssertEqual(freshBatch[1].url, newURL, "fresh decode batch must use the updated app's new URL")

        // 5. Stale Batch 1 now completes with a failure for the vanished oldURL and a stale decoded hit:
        //    must be completely ignored — never poisoning iconDecodeFailed, bumping revision, or niling Batch 2.
        let revisionBeforeStaleReturn = state.iconCacheRevision
        await decoder.resumeBatch(at: 1, with: (decoded: 1, failed: [updatedOld.bundleID]))
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(
            state.failedIconDecodeCount,
            0,
            "stale cancelled batch failure must not permanently poison iconDecodeFailed"
        )
        XCTAssertEqual(
            state.iconCacheRevision,
            revisionBeforeStaleReturn,
            "stale cancelled batch must not bump iconCacheRevision"
        )
        XCTAssertTrue(
            state.isDecodingIcons,
            "stale cancelled batch exit must not clobber active new iconDecodeTask"
        )

        // 6. Fresh Batch 2 finishes cleanly and drains urgentIconInFlight to 0.
        await decoder.resumeBatch(at: 2, with: (decoded: 2, failed: []))
        await waitUntil { !state.isDecodingIcons }

        XCTAssertEqual(state.failedIconDecodeCount, 0)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)
        XCTAssertEqual(state.iconCacheRevision, revisionBeforeStaleReturn + 1)
    }

    func test_backgroundCatalogRefresh_removedOnlyCancelsStaleBatchAndRestartsSurvivingUrgentDecode() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let removed = app("com.test.removeonly.removed", "Removed")
        let surviving = app("com.test.removeonly.surviving", "Surviving")

        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "r1", timestamp: 1000))
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

        // 1. Cold scan populates [removed, surviving] and drains initial prefetch (Batch 0).
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [removed, surviving])
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 2, failed: []))
        await waitUntil { !state.isDecodingIcons }

        // 2. Suspend urgent Batch 1 decoding both removed and surviving.
        state.requestIconDecode(bundleID: removed.bundleID, url: removed.url)
        state.requestIconDecode(bundleID: surviving.bundleID, url: surviving.url)
        await decoder.waitForBatchCount(2)
        XCTAssertEqual(state.inFlightUrgentIconCount, 2)

        // 3. Background refresh removes `removed` only (empty addedIDs and updatedIDs):
        //    cancels stale Batch 1 and MUST still restart decoding for surviving (not strand it).
        fingerprintBox.set(fakeFingerprint(tag: "r2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        await scanner.resumeScan(at: 1, with: [surviving])
        await waitUntil { !state.isCheckingCatalogStaleness }

        await decoder.waitForBatchCount(3)
        let batches = await decoder.receivedBatches
        XCTAssertEqual(batches[2], [surviving.bundleID])
        XCTAssertEqual(state.inFlightUrgentIconCount, 1)

        // 4. Stale Batch 1 fails both IDs -> completely ignored.
        await decoder.resumeBatch(at: 1, with: (decoded: 0, failed: [removed.bundleID, surviving.bundleID]))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(state.failedIconDecodeCount, 0)
        XCTAssertTrue(state.isDecodingIcons)

        // 5. Fresh Batch 2 succeeds for surviving and drains cleanly.
        await decoder.resumeBatch(at: 2, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }
        XCTAssertEqual(state.failedIconDecodeCount, 0)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)
    }

    // MARK: - Batch 253 / Wave-112: cancelBackgroundWork() for system suspend / terminate

    func test_cancelBackgroundWork_cancelsColdLoadBlocksStaleCompletionAndAllowsFreshLoad() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        let scanCancelled = CancellationFlag()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
            }
        }

        let alpha = app("com.test.suspend.alpha", "Alpha")
        let beta = app("com.test.suspend.beta", "Beta")
        let state = GridState()
        state.appScannerOverride = {
            let result = await scanner.scan()
            if Task.isCancelled {
                await scanCancelled.markCancelled()
            }
            return result
        }
        let coldFingerprint = fakeFingerprint(tag: "cold", timestamp: 1000)
        state.catalogFingerprintOverride = { coldFingerprint }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }

        // 1. Start a cold scan with an unresolved running app (which would trigger both icon
        //    prefetch and a follow-up staleness rescan if stale completion leaked through).
        state.loadApps(force: false, runningBundleIDs: ["com.test.suspend.unresolved"])
        await scanner.waitForScanCount(1)
        XCTAssertTrue(state.isLoading)
        XCTAssertTrue(state.apps.isEmpty)

        // 2. System suspend/lock cancels all background work immediately.
        state.cancelBackgroundWork()
        XCTAssertFalse(state.isLoading, "cancelBackgroundWork() must clear isLoading for an interrupted cold scan")
        XCTAssertTrue(state.apps.isEmpty)
        XCTAssertFalse(state.isDecodingIcons)
        XCTAssertFalse(state.isCheckingCatalogStaleness)

        // 3. Stale cold scan completes after cancelBackgroundWork(): must NOT populate apps,
        //    spawn icon prefetch batches, or start a background staleness refresh.
        let revisionBeforeStale = state.iconCacheRevision
        await scanner.resumeScan(at: 0, with: [alpha, beta])
        let wasCancelled = await scanCancelled.waitUntilCancelled()
        XCTAssertTrue(wasCancelled, "loadTask must observe task cancellation")
        try? await Task.sleep(for: .milliseconds(40))

        XCTAssertTrue(state.apps.isEmpty, "stale cancelled cold scan must not repopulate apps")
        XCTAssertFalse(state.isLoading)
        XCTAssertFalse(state.isDecodingIcons, "stale cancelled cold scan must not start icon prefetch")
        XCTAssertFalse(state.isCheckingCatalogStaleness, "stale cancelled cold scan must not start refreshIfStaleTask")
        XCTAssertEqual(state.iconCacheRevision, revisionBeforeStale)
        let batchesAfterStale = await decoder.receivedBatches
        XCTAssertTrue(batchesAfterStale.isEmpty)

        // 4. Subsequent loadApps() after wake starts a clean fresh cold scan and succeeds.
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isLoading)
        await scanner.resumeScan(at: 1, with: [alpha, beta])
        await waitUntil { !state.isLoading }

        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID])
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 2, failed: []))
        await waitUntil { !state.isDecodingIcons }
    }

    func test_cancelBackgroundWork_cancelsRefreshIconDecodeAndIdentityColorTasksWhilePreservingWarmState() async {
        AppIconResolver._resetCacheForTests()
        let scanner = ControlledScanner()
        let decoder = ControlledIconBatchDecoder()
        let extractor = CancellationTrackingIdentityColorExtractor()
        defer {
            Task {
                await scanner.resumeAllPending()
                await decoder.resumeAllPending()
                await extractor.resumeAllPending()
            }
        }

        let alpha = app("com.test.warm.alpha", "Alpha")
        let beta = app("com.test.warm.beta", "Beta")
        let gamma = app("com.test.warm.gamma", "Gamma")
        let cachedColor = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 210)
        let fingerprintBox = MutableFingerprintBox(fakeFingerprint(tag: "w1", timestamp: 1000))

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { fingerprintBox.get() }
        state.iconBatchDecoderOverride = { ids in await decoder.decode(ids) }
        state.identityColorExtractorOverride = { bundleID in await extractor.extract(bundleID) }

        // 1. Complete initial cold load, prefetch, and one cached identity color.
        state.loadApps(force: false)
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha, beta])
        await waitUntil { !state.isLoading }
        await decoder.waitForBatchCount(1)
        await decoder.resumeBatch(at: 0, with: (decoded: 2, failed: []))
        await waitUntil { !state.isDecodingIcons }

        let colorRev0 = state.identityColorRevision
        XCTAssertNil(state.identityColor(for: alpha.bundleID))
        await extractor.waitForStartCount(1)
        await extractor.resumeFirst(for: alpha.bundleID, color: cachedColor)
        await waitUntil { state.identityColorRevision == colorRev0 + 1 }
        XCTAssertEqual(state.identityColor(for: alpha.bundleID), cachedColor)

        // 2. Put all three background task families in flight simultaneously:
        //    (a) refreshIfStaleTask (with pendingForceRescan also armed)
        fingerprintBox.set(fakeFingerprint(tag: "w2", timestamp: 2000))
        state.loadApps(force: false)
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isCheckingCatalogStaleness)
        state.loadApps(force: false, runningBundleIDs: ["com.test.warm.unresolved"])

        //    (b) iconDecodeTask + queued urgent items
        for i in 0..<(GridState.iconDecodeBatchSize + 2) {
            state.requestIconDecode(bundleID: "com.test.warm.urgent.\(i)", url: nil)
        }
        await decoder.waitForBatchCount(2)
        XCTAssertTrue(state.isDecodingIcons)
        XCTAssertGreaterThan(state.pendingUrgentIconCount, 0)
        XCTAssertGreaterThan(state.inFlightUrgentIconCount, 0)

        //    (c) identityColorTasks
        XCTAssertNil(state.identityColor(for: beta.bundleID))
        await extractor.waitForStartCount(2)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 1)
        XCTAssertEqual(state.inFlightIdentityColorCount, 1)

        // 3. cancelBackgroundWork() cancels all background tasks while preserving warm apps,
        //    cached identity colors, and lastCatalogFingerprint.
        let iconRevBeforeCancel = state.iconCacheRevision
        let colorGenBeforeCancel = state.currentIdentityColorGeneration
        state.cancelBackgroundWork()

        XCTAssertFalse(state.isCheckingCatalogStaleness)
        XCTAssertFalse(state.isDecodingIcons)
        XCTAssertEqual(state.pendingUrgentIconCount, 0)
        XCTAssertEqual(state.pendingPrefetchIconCount, 0)
        XCTAssertEqual(state.inFlightUrgentIconCount, 0)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.currentIdentityColorGeneration, colorGenBeforeCancel + 1)
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID], "warm apps must be preserved")
        XCTAssertEqual(state.identityColor(for: alpha.bundleID), cachedColor, "cached identity colors must be preserved")

        await extractor.waitForCancellation(of: beta.bundleID)
        let betaWasCancelled = await extractor.isCancelled(beta.bundleID)
        XCTAssertTrue(betaWasCancelled, "in-flight identityColorTasks must be cancelled")

        // 4. Stale completions from the cancelled refresh and icon decode batch are ignored
        //    and do not mutate apps, poison iconDecodeFailed, or chain pendingForceRescan.
        await scanner.resumeScan(at: 1, with: [gamma])
        await decoder.resumeBatch(at: 1, with: (decoded: 2, failed: [alpha.bundleID]))
        try? await Task.sleep(for: .milliseconds(40))

        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID])
        XCTAssertFalse(state.isCheckingCatalogStaleness, "pendingForceRescan must not chain after cancelBackgroundWork()")
        XCTAssertFalse(state.isDecodingIcons)
        XCTAssertEqual(state.failedIconDecodeCount, 0)
        XCTAssertEqual(state.iconCacheRevision, iconRevBeforeCancel)

        // 5. Because lastCatalogFingerprint was preserved (w1 != w2), the next warm re-entry
        //    still detects staleness and runs a fresh background refresh cleanly.
        state.loadApps(force: false)
        await scanner.waitForScanCount(3)
        XCTAssertTrue(state.isCheckingCatalogStaleness)
        await scanner.resumeScan(at: 2, with: [alpha, beta, gamma])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertEqual(state.apps.map(\.bundleID), [alpha.bundleID, beta.bundleID, gamma.bundleID])

        // Drain the fresh prefetch batch for newly added gamma cleanly.
        await decoder.waitForBatchCount(3)
        await decoder.resumeBatch(at: 2, with: (decoded: 1, failed: []))
        await waitUntil { !state.isDecodingIcons }
    }

    // MARK: - Batch 266 / Wave-118: Live unresolved running-app discovery while ALL is open

    private final class BlockingFingerprintGate: @unchecked Sendable {
        private let lock = NSLock()
        private var armed = false
        private var entered = DispatchSemaphore(value: 0)
        private var release = DispatchSemaphore(value: 0)
        private var value: GridState.CatalogFingerprint

        init(_ initial: GridState.CatalogFingerprint) {
            self.value = initial
        }

        func set(_ next: GridState.CatalogFingerprint) {
            lock.lock()
            value = next
            lock.unlock()
        }

        func armOnce() {
            lock.lock()
            armed = true
            entered = DispatchSemaphore(value: 0)
            release = DispatchSemaphore(value: 0)
            lock.unlock()
        }

        func read() -> GridState.CatalogFingerprint {
            lock.lock()
            let shouldBlock = armed
            armed = false
            let enteredSem = entered
            let releaseSem = release
            lock.unlock()

            if shouldBlock {
                enteredSem.signal()
                releaseSem.wait()
            }

            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func waitUntilEntered() async {
            let sem: DispatchSemaphore = {
                lock.lock()
                defer { lock.unlock() }
                return entered
            }()
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    sem.wait()
                    continuation.resume()
                }
            }
        }

        func resume() {
            let sem: DispatchSemaphore = {
                lock.lock()
                defer { lock.unlock() }
                return release
            }()
            sem.signal()
        }
    }

    func test_runningBundleIDsInsert_discoversNewlyLaunchedExternalAppWhileAllIsOpen() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let unchangedFingerprint = fakeFingerprint(tag: "live-open", timestamp: 1000)
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { unchangedFingerprint }

        let alpha = app("com.test.live.alpha", "Alpha")
        let beta = app("com.test.live.beta", "Beta")
        let externalSim = GridState.GridApp(
            bundleID: "com.test.live.external.sim",
            name: "Simulator",
            url: URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
        )

        // 1. Cold scan populates [alpha, beta] with only alpha running.
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha, beta])
        await waitUntil { !state.isLoading }

        state.runningOnlyFilter = true
        XCTAssertEqual(state.runningAppsCount, 1)
        XCTAssertEqual(state.filteredApps.map(\.bundleID), [alpha.bundleID])

        // 2. While ALL is open, an external .regular app launches and AppDelegate inserts its
        //    bundle ID into runningBundleIDs (directory fingerprint unchanged).
        state.runningBundleIDs.insert(externalSim.bundleID)
        XCTAssertFalse(state.isLoading, "live external-app discovery must stay non-blocking")
        await scanner.waitForScanCount(2)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // 3. Forced background rescan discovers externalSim, updates apps, runningAppsCount,
        //    and surfaces it in filteredApps under Running-Only mode.
        await scanner.resumeScan(at: 1, with: [alpha, beta, externalSim])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertNotNil(state.app(forBundleID: externalSim.bundleID))
        XCTAssertEqual(state.apps.count, 3)
        XCTAssertEqual(state.runningAppsCount, 2)
        XCTAssertEqual(
            Set(state.filteredApps.map(\.bundleID)),
            Set([alpha.bundleID, externalSim.bundleID])
        )
        let finalScanCount = await scanner.scanCount
        XCTAssertEqual(finalScanCount, 2)

        // 4. Direct test fixtures that set `apps` manually (lastCatalogFingerprint == nil)
        //    must NOT trigger background rescans when runningBundleIDs mutates.
        let manualState = GridState()
        manualState.appScannerOverride = { await scanner.scan() }
        manualState.apps = [alpha, beta]
        manualState.runningBundleIDs.insert("com.test.manual.uncatalogued")
        XCTAssertFalse(manualState.isCheckingCatalogStaleness)
        let scanCountAfterManual = await scanner.scanCount
        XCTAssertEqual(scanCountAfterManual, 2)
    }

    func test_runningBundleIDsInsert_coalescesViaPendingForceRescanWhileStalenessCheckInFlight() async {
        let scanner = ControlledScanner()
        let gate = BlockingFingerprintGate(fakeFingerprint(tag: "coal-v1", timestamp: 1000))
        defer {
            gate.resume()
            Task { await scanner.resumeAllPending() }
        }

        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { gate.read() }

        let alpha = app("com.test.coal.alpha", "Alpha")
        let externalSim = GridState.GridApp(
            bundleID: "com.test.coal.external.sim",
            name: "Simulator",
            url: URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
        )
        let externalScreenSharing = GridState.GridApp(
            bundleID: "com.test.coal.external.screensharing",
            name: "Screen Sharing",
            url: URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Screen Sharing.app")
        )

        // 1. Cold scan populates [alpha].
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        // 2. Start a warm mtime staleness check (unchanged fingerprint) and pause it mid-flight
        //    before the fingerprint comparison finishes.
        gate.armOnce()
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await gate.waitUntilEntered()
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        // While the mtime check is in flight, externalSim launches -> sets pendingForceRescan = true.
        state.runningBundleIDs.insert(externalSim.bundleID)
        let countBeforeRelease = await scanner.scanCount
        XCTAssertEqual(countBeforeRelease, 1)

        // Release the paused mtime check (returns unchanged fingerprint): it must coalesce via
        // pendingForceRescan and immediately kick off forced scan #2 to discover externalSim.
        gate.resume()
        await scanner.waitForScanCount(2)
        await scanner.resumeScan(at: 1, with: [alpha, externalSim])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertNotNil(state.app(forBundleID: externalSim.bundleID))
        XCTAssertEqual(state.runningAppsCount, 2)

        // 3. Also verify coalescing when an in-flight staleness check IS actively scanning
        //    (changed fingerprint) and another external app launches mid-scan.
        gate.set(fakeFingerprint(tag: "coal-v2", timestamp: 2000))
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID, externalSim.bundleID])
        await scanner.waitForScanCount(3)
        XCTAssertTrue(state.isCheckingCatalogStaleness)

        state.runningBundleIDs.insert(externalScreenSharing.bundleID)
        // Scan #3 completes before externalScreenSharing was on the snapshot -> pendingForceRescan
        // triggers follow-up scan #4 to discover externalScreenSharing.
        await scanner.resumeScan(at: 2, with: [alpha, externalSim])
        await scanner.waitForScanCount(4)
        await scanner.resumeScan(at: 3, with: [alpha, externalSim, externalScreenSharing])
        await waitUntil { !state.isCheckingCatalogStaleness }

        XCTAssertNotNil(state.app(forBundleID: externalScreenSharing.bundleID))
        XCTAssertEqual(state.runningAppsCount, 3)
        let finalCount = await scanner.scanCount
        XCTAssertEqual(finalCount, 4)
    }

    func test_runningBundleIDsInsert_doesNotThrashOnAlreadyCheckedUnresolvableBundleID() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let unchangedFingerprint = fakeFingerprint(tag: "no-thrash", timestamp: 1000)
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { unchangedFingerprint }

        let alpha = app("com.test.thrash.alpha", "Alpha")
        let ghostID = "com.test.thrash.unresolvable.ghost"

        // 1. Cold scan populates [alpha].
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        // 2. First appearance of unresolvable ghostID triggers exactly one forced discovery scan (#2).
        state.runningBundleIDs.insert(ghostID)
        await scanner.waitForScanCount(2)
        await scanner.resumeScan(at: 1, with: [alpha])
        await waitUntil { !state.isCheckingCatalogStaleness }
        XCTAssertNil(state.app(forBundleID: ghostID))

        // 3. Subsequent mutations touching ghostID or already-indexed apps must NOT thrash rescans.
        state.runningBundleIDs.insert(alpha.bundleID)
        state.runningBundleIDs.remove(ghostID)
        state.runningBundleIDs.insert(ghostID)
        state.runningBundleIDs = [alpha.bundleID, ghostID]
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertFalse(state.isCheckingCatalogStaleness)
        let finalScanCount = await scanner.scanCount
        XCTAssertEqual(finalScanCount, 2, "already-checked unresolvable bundleID must not thrash rescans")
    }

    func test_runningBundleIDsInsert_caseInsensitiveSelfExclusionDoesNotTriggerRescan() async {
        let scanner = ControlledScanner()
        defer { Task { await scanner.resumeAllPending() } }

        let unchangedFingerprint = fakeFingerprint(tag: "self-ci", timestamp: 1000)
        let state = GridState()
        state.appScannerOverride = { await scanner.scan() }
        state.catalogFingerprintOverride = { unchangedFingerprint }
        state.excludedSelfBundleIDOverride = "com.halo.launcher"

        let alpha = app("com.test.selfci.alpha", "Alpha")

        // 1. Cold scan populates [alpha].
        state.loadApps(force: false, usageRecords: [], runningBundleIDs: [alpha.bundleID])
        await scanner.waitForScanCount(1)
        await scanner.resumeScan(at: 0, with: [alpha])
        await waitUntil { !state.isLoading }

        // 2. Direct hasUnresolvedRunningApps check matches self bundle ID case-insensitively.
        XCTAssertFalse(
            state.hasUnresolvedRunningApps(
                ["com.HALO.launcher", "  COM.HALO.LAUNCHER \n", "com.halo.launcher"],
                excludingBundleID: " com.halo.launcher "
            ),
            "self-exclusion must be case-insensitive after trimming whitespace"
        )

        // 3. Inserting mixed-case / whitespace-padded self bundle IDs into runningBundleIDs
        //    must NOT trigger a background discovery rescan.
        state.runningBundleIDs.insert("com.HALO.launcher")
        state.runningBundleIDs.insert("  COM.HALO.Launcher\t")
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertFalse(state.isCheckingCatalogStaleness)
        let finalScanCount = await scanner.scanCount
        XCTAssertEqual(finalScanCount, 1, "case-insensitive self bundleID must not trigger rescan")
    }

    // MARK: - Stale lens search selection protection & blank-area / secondary-display hover guards

    func test_resolveHoverSelection_policyTruthTable() {
        let filtered: Set<String> = ["com.apple.calculator", "com.apple.finder"]

        // 1. Valid hit in filteredApps selects and hovers that hit.
        let validHit = GridState.resolveHoverSelection(
            hitID: "com.apple.finder",
            previousHoveredID: nil,
            currentSelectedID: "com.apple.calculator",
            centredID: "com.apple.calculator",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertEqual(validHit.hovered, "com.apple.finder")
        XCTAssertEqual(validHit.selected, "com.apple.finder")

        // 2. Stale hit NOT in filteredApps is rejected and never overwrites a valid selection.
        let staleHit = GridState.resolveHoverSelection(
            hitID: "com.apple.Safari",
            previousHoveredID: nil,
            currentSelectedID: "com.apple.calculator",
            centredID: "com.apple.Safari",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertNil(staleHit.hovered)
        XCTAssertEqual(staleHit.selected, "com.apple.calculator")

        // 3. Nil hit with keyboard/search selection (previousHoveredID == nil) preserves valid selection.
        let keyboardKept = GridState.resolveHoverSelection(
            hitID: nil,
            previousHoveredID: nil,
            currentSelectedID: "com.apple.finder",
            centredID: "com.apple.calculator",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertNil(keyboardKept.hovered)
        XCTAssertEqual(keyboardKept.selected, "com.apple.finder")

        // 4. Nil hit after pointer-owned hover (previousHoveredID == currentSelectedID) releases to valid centredID.
        let hoverReleased = GridState.resolveHoverSelection(
            hitID: nil,
            previousHoveredID: "com.apple.finder",
            currentSelectedID: "com.apple.finder",
            centredID: "com.apple.calculator",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertNil(hoverReleased.hovered)
        XCTAssertEqual(hoverReleased.selected, "com.apple.calculator")

        // 5. Nil/invalid currentSelectedID falls back to valid centredID, or firstFilteredID when centredID is stale/nil.
        let fallbackToCentred = GridState.resolveHoverSelection(
            hitID: nil,
            previousHoveredID: nil,
            currentSelectedID: "com.apple.Safari",
            centredID: "com.apple.finder",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertNil(fallbackToCentred.hovered)
        XCTAssertEqual(fallbackToCentred.selected, "com.apple.finder")

        let fallbackToFirst = GridState.resolveHoverSelection(
            hitID: nil,
            previousHoveredID: nil,
            currentSelectedID: nil,
            centredID: "com.apple.Safari",
            firstFilteredID: "com.apple.calculator",
            isMemberOfFilteredApps: { filtered.contains($0) }
        )
        XCTAssertNil(fallbackToFirst.hovered)
        XCTAssertEqual(fallbackToFirst.selected, "com.apple.calculator")

        // 6. Empty filteredApps clears both hovered and selected even if centredID is stale.
        let empty = GridState.resolveHoverSelection(
            hitID: "com.apple.Safari",
            previousHoveredID: nil,
            currentSelectedID: "com.apple.Safari",
            centredID: "com.apple.Safari",
            firstFilteredID: nil,
            isMemberOfFilteredApps: { _ in false }
        )
        XCTAssertNil(empty.hovered)
        XCTAssertNil(empty.selected)
    }

    func test_pollHover_staleLensAfterSearchQuery_neverOverwritesSearchSelection() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        let safari = app("com.apple.Safari", "Safari")
        let calculator = app("com.apple.calculator", "Calculator")
        let finder = app("com.apple.finder", "Finder")
        state.gridState.apps = [safari, calculator, finder]
        state.gridState.lens.sync(ids: state.gridState.filteredApps.map(\.bundleID), metrics: .scaled(1))
        state.gridState.menuBarInset = 0

        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        gridWindow.panel.setFrame(frame, display: false)
        gridWindow.panel.alphaValue = 0
        gridWindow.panel.orderFrontRegardless()
        state.gridState.pointerSelectionSuppressed = false
        state.gridState.lens.stop()

        let safariPoint = screenPointForCell(at: 0, in: gridWindow, state: state)
        let blankPoint = CGPoint(x: frame.minX + 12, y: frame.minY + 12)
        let topChromePoint = CGPoint(x: frame.midX, y: frame.maxY - 10)
        let secondaryDisplayPoint = CGPoint(x: frame.maxX + 120, y: frame.midY)

        // Hover Safari before typing search query.
        gridWindow.pollHover(mouse: safariPoint)
        XCTAssertEqual(state.gridState.hoveredBundleID, safari.bundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, safari.bundleID)
        XCTAssertTrue(state.gridState.isLensSyncedWithFilteredApps)

        // User types "calc" — filteredApps updates to [Calculator] and selectedBundleID becomes Calculator,
        // while lens.ids / lens.centredID remain stale (still [Safari, Calculator, Finder] / Safari)
        // until SwiftUI runs the next syncModel frame.
        "calc".forEach { state.gridState.appendSearch($0) }
        XCTAssertEqual(state.gridState.filteredApps.map(\.bundleID), [calculator.bundleID])
        XCTAssertEqual(state.gridState.selectedBundleID, calculator.bundleID)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertFalse(state.gridState.isLensSyncedWithFilteredApps)
        XCTAssertEqual(state.gridState.lens.centredID, safari.bundleID)

        // 1. Hover poll over Safari's stale icon coordinate must NOT select or hover Safari.
        let nudgedSafariPoint = CGPoint(x: safariPoint.x + 1, y: safariPoint.y)
        gridWindow.pollHover(mouse: nudgedSafariPoint)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, calculator.bundleID)

        // 2. Hover poll over blank margin must NOT fall back to stale lens.centredID (Safari).
        gridWindow.pollHover(mouse: blankPoint)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, calculator.bundleID)

        // 3. Hover poll over top search chrome must NOT fall back to stale lens.centredID.
        gridWindow.pollHover(mouse: topChromePoint)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, calculator.bundleID)

        // 4. Hover poll on a secondary display (outside panel.frame) must NOT fall back to Safari.
        gridWindow.pollHover(mouse: secondaryDisplayPoint)
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, calculator.bundleID)

        // 5. Once search yields zero results before lens.sync runs, hover poll must never resurrect Safari.
        state.gridState.appendSearch("z")
        XCTAssertTrue(state.gridState.filteredApps.isEmpty)
        XCTAssertNil(state.gridState.selectedBundleID)
        gridWindow.pollHover(mouse: CGPoint(x: secondaryDisplayPoint.x + 2, y: secondaryDisplayPoint.y))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertNil(state.gridState.selectedBundleID)
    }

    func test_pollHover_blankAreaTopChromeAndSecondaryDisplay_preservesKeyboardArrowSelection() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        let ids = ["com.example.a", "com.example.b", "com.example.c"]
        state.gridState.apps = ids.map { app($0, $0) }
        state.gridState.lens.sync(ids: ids, metrics: .scaled(1))
        state.gridState.menuBarInset = 0

        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        gridWindow.panel.setFrame(frame, display: false)
        gridWindow.panel.alphaValue = 0
        gridWindow.panel.orderFrontRegardless()
        state.gridState.pointerSelectionSuppressed = false
        state.gridState.lens.stop()
        XCTAssertTrue(state.gridState.isLensSyncedWithFilteredApps)
        XCTAssertEqual(state.gridState.lens.centredID, "com.example.a")

        // User navigates with arrow key to item #1 while lens.centredID stays at item #0 on a small grid.
        state.gridState.hoveredBundleID = nil
        state.gridState.selectedBundleID = "com.example.b"

        // 1. 1pt mouse jitter on a secondary display must NOT reset selection back to item #0.
        gridWindow.pollHover(mouse: CGPoint(x: frame.maxX + 40, y: frame.midY))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        gridWindow.pollHover(mouse: CGPoint(x: frame.maxX + 41, y: frame.midY))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        // 2. Mouse jitter over top search chrome must NOT hijack keyboard selection.
        gridWindow.pollHover(mouse: CGPoint(x: frame.midX, y: frame.maxY - 12))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        // 3. Mouse jitter over blank margin inside the panel must NOT hijack keyboard selection.
        gridWindow.pollHover(mouse: CGPoint(x: frame.minX + 16, y: frame.minY + 16))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.b")

        // 4. Directly hovering item #2 still selects item #2 responsively.
        let pointC = screenPointForCell(at: 2, in: gridWindow, state: state)
        gridWindow.pollHover(mouse: pointC)
        XCTAssertEqual(state.gridState.hoveredBundleID, "com.example.c")
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.c")

        // 5. Invalid/nil selectedBundleID still falls back to valid lens.centredID on outside/blank hover.
        state.gridState.hoveredBundleID = nil
        state.gridState.selectedBundleID = "com.example.removed"
        gridWindow.pollHover(mouse: CGPoint(x: frame.maxX + 55, y: frame.midY))
        XCTAssertNil(state.gridState.hoveredBundleID)
        XCTAssertEqual(state.gridState.selectedBundleID, "com.example.a")
    }

    func test_hoverSelectIconSize_preservesKeyboardSelectionAndIgnoresStaleCentredID() {
        let state = GridState()
        let safari = app("com.apple.Safari", "Safari")
        let calculator = app("com.apple.calculator", "Calculator")
        state.apps = [safari, calculator]
        state.lens.sync(ids: [safari.bundleID, calculator.bundleID], metrics: .scaled(1))
        state.cellFrames = [
            safari.bundleID: CGRect(x: 0, y: 0, width: 60, height: 60),
            calculator.bundleID: CGRect(x: 100, y: 0, width: 60, height: 60),
        ]

        // Keyboard selection on Calculator (hoveredBundleID == nil) survives blank-space hover.
        state.hoveredBundleID = nil
        state.selectedBundleID = calculator.bundleID
        state.hoverSelect(at: CGPoint(x: 600, y: 600), iconSize: 60)
        XCTAssertNil(state.hoveredBundleID)
        XCTAssertEqual(state.selectedBundleID, calculator.bundleID)

        // Search narrows to [Calculator] while lens.centredID is still stale Safari:
        // blank-space hover with nil selection falls back to Calculator, never stale Safari.
        state.searchQuery = "calc"
        state.selectedBundleID = nil
        state.hoverSelect(at: CGPoint(x: 600, y: 600), iconSize: 60)
        XCTAssertNil(state.hoveredBundleID)
        XCTAssertEqual(state.selectedBundleID, calculator.bundleID)
    }

    // MARK: - Batch 271 / Wave-121: Whitespace-only searchQuery consistency

    func test_appendSearch_ignoresLeadingWhitespaceWhenInactive_andPreservesInternalSpaces() {
        let state = GridState()
        let studio = app("com.example.studio", "Visual Studio")
        let visual = app("com.example.visual", "Visualizer")
        state.apps = [visual, studio]
        state.hoveredBundleID = visual.bundleID
        state.selectedBundleID = visual.bundleID

        // Leading whitespace is ignored when no search is active; hover and selection remain untouched.
        for ws: Character in [" ", "\t", "\n"] {
            state.appendSearch(ws)
        }
        XCTAssertEqual(state.searchQuery, "")
        XCTAssertFalse(state.hasActiveSearchQuery)
        XCTAssertEqual(state.hoveredBundleID, visual.bundleID)
        XCTAssertEqual(state.selectedBundleID, visual.bundleID)

        // Even if searchQuery was set directly to whitespace-only, appending more whitespace is a no-op.
        state.searchQuery = "   "
        state.hoveredBundleID = visual.bundleID
        state.appendSearch(" ")
        XCTAssertEqual(state.searchQuery, "   ")
        XCTAssertFalse(state.hasActiveSearchQuery)
        XCTAssertEqual(state.hoveredBundleID, visual.bundleID)

        // Multi-word input with leading spaces ignores leading spaces and preserves internal spaces.
        state.clearSearch()
        "  Visual Studio".forEach { state.appendSearch($0) }
        XCTAssertEqual(state.searchQuery, "Visual Studio")
        XCTAssertTrue(state.hasActiveSearchQuery)
        XCTAssertEqual(state.filteredApps.map(\.bundleID), [studio.bundleID])
        XCTAssertEqual(state.selectedBundleID, studio.bundleID)
    }

    func test_gridKeyRouting_spaceCommitsWhenSearchQueryIsEmptyOrWhitespaceOnly() {
        let state = GridState()
        state.apps = [app("com.example.studio", "Visual Studio")]

        for blank in ["", " ", "   ", "\t\n "] {
            state.searchQuery = blank
            XCTAssertFalse(state.hasActiveSearchQuery, "blank='\(blank.debugDescription)'")
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: 49,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: !state.hasActiveSearchQuery
                ),
                .commit,
                "bare Space must commit when searchQuery is blank ('\(blank.debugDescription)')"
            )
        }

        // Once an active query exists, Space continues handling so multi-word app names stay typeable.
        state.clearSearch()
        "Visual".forEach { state.appendSearch($0) }
        XCTAssertTrue(state.hasActiveSearchQuery)
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: false,
                searchIsEmpty: !state.hasActiveSearchQuery
            ),
            .continueHandling
        )
        state.appendSearch(" ")
        "Studio".forEach { state.appendSearch($0) }
        XCTAssertEqual(state.searchQuery, "Visual Studio")
    }

    // MARK: - Batch 286 / Wave-128: scanInstalledApps case-insensitive dedup, isFileURL, two-phase traversal

    func test_scanInstalledApps_excludesSelfCaseInsensitively() throws {
        let root = try makeTempScanRoot()

        try createFakeAppBundle(
            at: root.appendingPathComponent("Halo.app", isDirectory: true),
            bundleID: "com.halo.launcher",
            displayName: "Halo"
        )
        try createFakeAppBundle(
            at: root.appendingPathComponent("Alpha.app", isDirectory: true),
            bundleID: "com.test.scan.alpha",
            displayName: "Alpha"
        )

        let excludedMixedCase = GridState.scanInstalledApps(
            in: [root],
            excludingBundleID: "com.halo.Launcher"
        )
        XCTAssertEqual(excludedMixedCase.map(\.bundleID), ["com.test.scan.alpha"])

        let excludedUpperTrimmed = GridState.scanInstalledApps(
            in: [root],
            excludingBundleID: "  COM.HALO.LAUNCHER \n"
        )
        XCTAssertEqual(excludedUpperTrimmed.map(\.bundleID), ["com.test.scan.alpha"])
    }

    func test_scanInstalledApps_deduplicatesCaseVariantBundleIDsPreservingFirstCasing() throws {
        let primaryDir = try makeTempScanRoot()
        let secondaryDir = try makeTempScanRoot()

        let primaryURL = primaryDir.appendingPathComponent("ExampleApp.app", isDirectory: true)
        try createFakeAppBundle(
            at: primaryURL,
            bundleID: "com.example.App",
            displayName: "Primary Example"
        )
        let lowerDuplicateURL = secondaryDir.appendingPathComponent("ExampleCopy.app", isDirectory: true)
        try createFakeAppBundle(
            at: lowerDuplicateURL,
            bundleID: "com.example.app",
            displayName: "Secondary Example"
        )
        let extraUpperDuplicateURL = secondaryDir.appendingPathComponent("ExampleExtra.app", isDirectory: true)
        try createFakeAppBundle(
            at: extraUpperDuplicateURL,
            bundleID: "COM.EXAMPLE.APP",
            displayName: "Extra Example"
        )

        let scanned = GridState.scanInstalledApps(
            in: [primaryDir, secondaryDir],
            additionalAppURLs: [extraUpperDuplicateURL],
            excludingBundleID: nil
        )
        XCTAssertEqual(scanned.count, 1)
        XCTAssertEqual(scanned.first?.bundleID, "com.example.App", "winning bundle's original casing must be preserved")
        XCTAssertEqual(scanned.first?.name, "Primary Example")
        XCTAssertEqual(scanned.first?.url.standardizedFileURL, primaryURL.standardizedFileURL)
    }

    func test_scanInstalledApps_ignoresNonFileURLsInAdditionalAppURLs() throws {
        let localDir = try makeTempScanRoot()
        let realAppURL = localDir.appendingPathComponent("RemoteLookalike.app", isDirectory: true)
        try createFakeAppBundle(
            at: realAppURL,
            bundleID: "com.test.nonfile.lookalike",
            displayName: "Lookalike"
        )

        var components = URLComponents()
        components.scheme = "https"
        components.host = "example.com"
        components.path = realAppURL.path
        let nonFileURL = try XCTUnwrap(components.url)

        XCTAssertFalse(nonFileURL.isFileURL)
        XCTAssertEqual(nonFileURL.pathExtension.lowercased(), "app")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: nonFileURL.path),
            "precondition: non-file URL's .path resolves to an existing local .app bundle"
        )

        let scanned = GridState.scanInstalledApps(
            in: [],
            additionalAppURLs: [nonFileURL],
            excludingBundleID: nil
        )
        XCTAssertTrue(scanned.isEmpty, "non-file URLs must never be collected as local apps")
    }

    func test_scanInstalledApps_twoPhaseTraversalPrefersTopLevelBundleOverLexicallyEarlierSubdir() throws {
        let root = try makeTempScanRoot()

        let backupsDir = root.appendingPathComponent("AAA_Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let nestedFooURL = backupsDir.appendingPathComponent("Foo.app", isDirectory: true)
        try createFakeAppBundle(
            at: nestedFooURL,
            bundleID: "com.example.foo",
            displayName: "Backup Foo"
        )

        let topLevelFooURL = root.appendingPathComponent("Foo.app", isDirectory: true)
        try createFakeAppBundle(
            at: topLevelFooURL,
            bundleID: "com.example.Foo",
            displayName: "Official Foo"
        )

        // Also verify depth-1 beats depth-2 when a depth-2 folder sorts lexically earlier.
        let deepNestedDir = backupsDir.appendingPathComponent("AAA_Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: deepNestedDir, withIntermediateDirectories: true)
        let deepBarURL = deepNestedDir.appendingPathComponent("Bar.app", isDirectory: true)
        try createFakeAppBundle(
            at: deepBarURL,
            bundleID: "com.example.bar",
            displayName: "Archived Bar"
        )
        let depthOneBarURL = backupsDir.appendingPathComponent("Bar.app", isDirectory: true)
        try createFakeAppBundle(
            at: depthOneBarURL,
            bundleID: "com.example.Bar",
            displayName: "Current Bar"
        )

        XCTAssertLessThan(
            backupsDir.path(percentEncoded: false),
            topLevelFooURL.path(percentEncoded: false),
            "precondition: AAA_Backups must sort lexically before Foo.app"
        )

        let scanned = GridState.scanInstalledApps(in: [root], excludingBundleID: nil)
        XCTAssertEqual(scanned.count, 2)

        let foo = try XCTUnwrap(scanned.first(where: { $0.bundleID.lowercased() == "com.example.foo" }))
        XCTAssertEqual(foo.url.standardizedFileURL, topLevelFooURL.standardizedFileURL)
        XCTAssertEqual(foo.name, "Official Foo")
        XCTAssertEqual(foo.bundleID, "com.example.Foo")

        let bar = try XCTUnwrap(scanned.first(where: { $0.bundleID.lowercased() == "com.example.bar" }))
        XCTAssertEqual(bar.url.standardizedFileURL, depthOneBarURL.standardizedFileURL)
        XCTAssertEqual(bar.name, "Current Bar")
        XCTAssertEqual(bar.bundleID, "com.example.Bar")
    }

    // MARK: - Batch 347 / Wave-159: Running-only filter zoom reset & stale-layout handoff

    func test_toggleRunningOnlyFilter_fromEmptyZoomedState_preservesAnimatedZoomResetUntilSync() {
        let viewSize = CGSize(width: 1440, height: 900)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1, viewSize: viewSize)
        let ids = (0..<19).map { "com.example.app.\($0)" }
        let apps = ids.map { app($0, "App \($0)") }

        // 1. Reduce Motion OFF: 0 -> N recovery preserves spring zoom reset across sync.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            state.apps = apps
            state.runningBundleIDs = [ids[10], ids[12]]
            state.runningOnlyFilter = true
            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics)

            lens.zoomBy(factor: 1.45)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)

            // Filtered view drops to 0 results (e.g. last running app quits) while zoomed in.
            state.runningBundleIDs = []
            XCTAssertTrue(state.filteredApps.isEmpty)
            lens.sync(ids: [], metrics: metrics, animated: true)
            XCTAssertTrue(lens.cells.isEmpty)
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)
            XCTAssertFalse(lens.needsDisplayTick)

            // Toggling Running-Only off recovers N apps: must queue animated zoomTarget == 1.0
            // instead of snapping zoom to 1.0 while lens.cells is momentarily empty.
            state.toggleRunningOnlyFilter()
            XCTAssertFalse(state.runningOnlyFilter)
            XCTAssertEqual(state.filteredApps.map(\.bundleID), ids)
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005, "0 -> N must not snap zoom before sync when Reduce Motion is off")
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.panTarget, "must not arm stale panTarget before sync")
            XCTAssertTrue(lens.hasActiveAnimation)
            XCTAssertTrue(lens.needsDisplayTick)

            // Subsequent HoneycombLensView sync populates the N cells and keeps the zoom spring alive.
            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)
            XCTAssertEqual(lens.cells.count, ids.count)
            XCTAssertEqual(lens.zoom, 1.45, accuracy: 0.005)
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
            XCTAssertTrue(lens.hasActiveAnimation)
            XCTAssertTrue(lens.needsDisplayTick)

            // A few physics steps animate smoothly between 1.45 and 1.0.
            for _ in 0..<4 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertLessThan(lens.zoom, 1.44)
            XCTAssertGreaterThan(lens.zoom, 1.02)

            // Settles cleanly at 1.0x.
            for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.hasActiveAnimation)
            lens.stop()
        }

        // 2. Reduce Motion OFF: 0 -> 0 (still empty after toggle) snaps immediately and resets rawPinchZoom.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            state.apps = apps
            state.runningBundleIDs = []
            lens.sync(ids: ids, metrics: metrics)

            lens.magnify(by: 0.45, phase: .began)
            lens.magnify(by: 0, phase: .ended)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertGreaterThan(lens.zoom, 1.2)

            state.searchQuery = "zzzz_no_match"
            state.runningOnlyFilter = true
            XCTAssertTrue(state.filteredApps.isEmpty)
            lens.sync(ids: [], metrics: metrics, animated: true)
            XCTAssertTrue(lens.cells.isEmpty)

            state.toggleRunningOnlyFilter()
            XCTAssertFalse(state.runningOnlyFilter)
            XCTAssertTrue(state.filteredApps.isEmpty)
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.hasActiveAnimation)
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }

        // 3. Reduce Motion ON: 0 -> N snaps zoom & rawPinchZoom immediately with zero display tick.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = true
            state.apps = apps
            state.runningBundleIDs = [ids[10]]
            state.runningOnlyFilter = true
            lens.sync(ids: [ids[10]], metrics: metrics)

            lens.magnify(by: 0.45, phase: .began)
            lens.magnify(by: 0, phase: .ended)
            XCTAssertGreaterThan(lens.zoom, 1.2)
            XCTAssertGreaterThan(lens.rawPinchZoom, 1.2)

            state.runningBundleIDs = []
            lens.sync(ids: [], metrics: metrics, animated: true)

            state.toggleRunningOnlyFilter()
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertFalse(lens.hasActiveAnimation)
            XCTAssertFalse(lens.needsDisplayTick)

            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)
            XCTAssertEqual(lens.at, lens.cells[0])
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }
    }

    func test_toggleRunningOnlyFilter_whenFilteredListChanges_doesNotSnapOrPanTowardStaleCellBeforeSync() {
        let viewSize = CGSize(width: 1440, height: 900)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1, viewSize: viewSize)
        let ids = (0..<19).map { "com.example.app.\($0)" }
        let apps = ids.map { app($0, "App \($0)") }
        let initialSelectedID = ids[5]
        let runningIDs = [ids[10], ids[12]]

        // 1. Reduce Motion OFF: toggling N -> M must not arm panTarget toward stale pre-sync cell[10].
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = false
            state.apps = apps
            state.runningBundleIDs = Set(runningIDs)
            lens.sync(ids: ids, metrics: metrics)

            let initialCell = lens.cells[5]
            let staleRunningCell = lens.cells[10]
            XCTAssertNotEqual(initialCell, .zero)
            XCTAssertNotEqual(staleRunningCell, .zero)
            XCTAssertNotEqual(initialCell, staleRunningCell)

            state.selectedBundleID = initialSelectedID
            lens.centre(on: initialSelectedID)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            lens.zoomBy(factor: 1.45)
            for _ in 0..<180 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.at.x, initialCell.x, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, initialCell.y, accuracy: 0.5)
            let preToggleAt = lens.at

            state.toggleRunningOnlyFilter()
            XCTAssertTrue(state.runningOnlyFilter)
            XCTAssertEqual(state.filteredApps.map(\.bundleID), runningIDs)
            XCTAssertEqual(state.selectedBundleID, ids[10])

            // Before sync arrives: zoomTarget is 1.0, panTarget stays nil, and camera stays at preToggleAt.
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.panTarget, "must not glide toward stale cell[10] before layout sync")
            XCTAssertEqual(lens.at.x, preToggleAt.x, accuracy: 0.001)
            XCTAssertEqual(lens.at.y, preToggleAt.y, accuracy: 0.001)

            // Once HoneycombLensView syncs the updated 2-app layout, camera targets new cell[0] (.zero) directly.
            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)
            XCTAssertEqual(lens.panTarget, lens.cells[0])
            XCTAssertEqual(lens.cells[0], .zero)
            XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)

            for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
            XCTAssertEqual(lens.at.x, 0, accuracy: 0.5)
            XCTAssertEqual(lens.at.y, 0, accuracy: 0.5)
            XCTAssertFalse(lens.hasActiveAnimation)
            lens.stop()
        }

        // 2. Reduce Motion ON: toggling N -> M must not snap `at` to stale pre-sync cell[10] before sync.
        do {
            let state = GridState()
            let lens = state.lens
            lens.reduceMotionOverride = true
            state.apps = apps
            state.runningBundleIDs = Set(runningIDs)
            lens.sync(ids: ids, metrics: metrics)

            let initialCell = lens.cells[5]
            let staleRunningCell = lens.cells[10]
            XCTAssertNotEqual(initialCell, staleRunningCell)

            state.selectedBundleID = initialSelectedID
            lens.centre(on: initialSelectedID)
            lens.magnify(by: 0.45, phase: .began)
            lens.magnify(by: 0, phase: .ended)
            XCTAssertGreaterThan(lens.zoom, 1.2)
            XCTAssertGreaterThan(lens.rawPinchZoom, 1.2)
            let preToggleAt = lens.at

            state.toggleRunningOnlyFilter()
            XCTAssertTrue(state.runningOnlyFilter)
            XCTAssertEqual(state.selectedBundleID, ids[10])

            // Zoom & rawPinchZoom snap immediately, while camera stays put until sync jumps once to new cell[0].
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertNil(lens.zoomTarget)
            XCTAssertNil(lens.panTarget)
            XCTAssertEqual(lens.at.x, preToggleAt.x, accuracy: 0.001, "must not snap to stale cell[10] before sync")
            XCTAssertEqual(lens.at.y, preToggleAt.y, accuracy: 0.001)
            XCTAssertNotEqual(lens.at, staleRunningCell)
            XCTAssertFalse(lens.needsDisplayTick)

            lens.sync(ids: state.filteredApps.map(\.bundleID), metrics: metrics, animated: true)
            XCTAssertEqual(lens.at, lens.cells[0])
            XCTAssertEqual(lens.at, .zero)
            XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
            XCTAssertEqual(lens.rawPinchZoom, 1.0, accuracy: 0.0001)
            XCTAssertFalse(lens.needsDisplayTick)
            lens.stop()
        }
    }

    func test_neighbourBundleID_reflowLagFallbackPreservesLensMetricsStretchWidescreenAndPortrait() {
        let ids = (0..<19).map { "com.example.app.\($0)" }
        let apps = ids.map { app($0, "App \($0)") }
        let columns = 5
        let deltas: [(label: String, delta: Int)] = [
            ("down", columns),
            ("left", -1),
            ("right", 1),
            ("up", -columns),
        ]

        // Circular (1, 1) reference state for confirming widescreen/portrait diverge from circular fallback.
        let circularState = GridState()
        circularState.apps = apps
        circularState.lens.sync(
            ids: ids,
            metrics: HoneycombLensGeometry.Metrics(
                iconSize: 76,
                spacing: 100,
                stretch: CGSize(width: 1.0, height: 1.0)
            )
        )

        // 1. Widescreen stretch (1.78 x 1.0) during reflow lag (lens.cells.count != filteredApps.count).
        do {
            let widescreenMetrics = HoneycombLensGeometry.Metrics(
                iconSize: 76,
                spacing: 100,
                stretch: CGSize(width: 1.78, height: 1.0)
            )
            let synced = GridState()
            synced.apps = apps
            synced.lens.sync(ids: ids, metrics: widescreenMetrics)

            let lagging = GridState()
            lagging.apps = apps
            // Sync with a different list length so lens.cells.count != filteredApps.count
            // while retaining widescreen lens.metrics.
            lagging.lens.sync(ids: Array(ids.prefix(5)), metrics: widescreenMetrics)
            XCTAssertNotEqual(lagging.lens.cells.count, lagging.filteredApps.count)
            XCTAssertEqual(lagging.lens.metrics, widescreenMetrics)

            // Every app and cardinal direction must match the synced widescreen honeycomb exactly.
            for id in ids {
                for entry in deltas {
                    XCTAssertEqual(
                        lagging.neighbourBundleID(of: id, delta: entry.delta, columns: columns),
                        synced.neighbourBundleID(of: id, delta: entry.delta, columns: columns),
                        "widescreen reflow-lag mismatch from \(id) going \(entry.label)"
                    )
                }
            }

            // Confirm widescreen fallback genuinely differs from the circular (1, 1) layout on ↓ and ← from center.
            let centerID = ids[0]
            XCTAssertNotEqual(
                lagging.neighbourBundleID(of: centerID, delta: columns, columns: columns),
                circularState.neighbourBundleID(of: centerID, delta: columns, columns: columns),
                "widescreen ↓ from center must differ from circular (1, 1) fallback"
            )
            XCTAssertNotEqual(
                lagging.neighbourBundleID(of: centerID, delta: -1, columns: columns),
                circularState.neighbourBundleID(of: centerID, delta: -1, columns: columns),
                "widescreen ← from center must differ from circular (1, 1) fallback"
            )
        }

        // 2. Portrait stretch (1.0 x 1.78) during reflow lag.
        do {
            let portraitMetrics = HoneycombLensGeometry.Metrics(
                iconSize: 76,
                spacing: 100,
                stretch: CGSize(width: 1.0, height: 1.78)
            )
            let synced = GridState()
            synced.apps = apps
            synced.lens.sync(ids: ids, metrics: portraitMetrics)

            let lagging = GridState()
            lagging.apps = apps
            lagging.lens.sync(ids: Array(ids.prefix(5)), metrics: portraitMetrics)
            XCTAssertNotEqual(lagging.lens.cells.count, lagging.filteredApps.count)
            XCTAssertEqual(lagging.lens.metrics, portraitMetrics)

            for id in ids {
                for entry in deltas {
                    XCTAssertEqual(
                        lagging.neighbourBundleID(of: id, delta: entry.delta, columns: columns),
                        synced.neighbourBundleID(of: id, delta: entry.delta, columns: columns),
                        "portrait reflow-lag mismatch from \(id) going \(entry.label)"
                    )
                }
            }

            // Confirm portrait fallback genuinely differs from circular (1, 1) from center.
            let centerID = ids[0]
            XCTAssertNotEqual(
                lagging.neighbourBundleID(of: centerID, delta: columns, columns: columns),
                circularState.neighbourBundleID(of: centerID, delta: columns, columns: columns),
                "portrait ↓ from center must differ from circular (1, 1) fallback"
            )
            XCTAssertNotEqual(
                lagging.neighbourBundleID(of: centerID, delta: 1, columns: columns),
                circularState.neighbourBundleID(of: centerID, delta: 1, columns: columns),
                "portrait → from center must differ from circular (1, 1) fallback"
            )
            XCTAssertNotEqual(
                lagging.neighbourBundleID(of: centerID, delta: -1, columns: columns),
                circularState.neighbourBundleID(of: centerID, delta: -1, columns: columns),
                "portrait ← from center must differ from circular (1, 1) fallback"
            )
        }
    }
}
