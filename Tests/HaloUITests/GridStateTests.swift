import XCTest
import Foundation
import AppKit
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

    // MARK: - Zoom anchor includes the menu bar band

    func test_cursorOffset_anchorsOnViewportCentreBelowMenuBarInset() {
        let panel = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for menuBarInset in [CGFloat(0), 24, 38] {
            for pillCount in [1, 3] {
                let inset = GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: menuBarInset)
                // Same inset HoneycombGridView and HaloGridWindow hover hit-testing use.
                XCTAssertEqual(inset, (pillCount > 1 ? 86 : 52) + menuBarInset, "inset=\(menuBarInset) pills=\(pillCount)")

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
}
