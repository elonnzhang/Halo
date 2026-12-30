import XCTest
import Foundation
@testable import HaloUI

@MainActor
final class Wave178FuzzySearchRankingTests: XCTestCase {
    private func app(_ id: String, _ name: String) -> GridState.GridApp {
        GridState.GridApp(
            bundleID: id,
            name: name,
            url: URL(fileURLWithPath: "/Applications/\(name).app")
        )
    }

    // MARK: - Tier 4: All-occurrence KMP prefers later word boundary over earlier mid-word match

    func test_tier4_prefersLaterWordBoundaryOverEarlierMidWordSubstring() throws {
        // "man" appears mid-word at offset 3 in "Command Manager" (score 640 - 12 = 628)
        // AND at word boundary offset 8 ("Manager", score 640 + 80 - 32 = 688).
        let managerScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "man", name: "Command Manager", bundleID: "com.example.a")
        )
        let centerScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "man", name: "Command Center", bundleID: "com.example.b")
        )

        XCTAssertEqual(managerScore, 688)
        XCTAssertEqual(centerScore, 628)
        XCTAssertGreaterThan(managerScore, centerScore)
        XCTAssertGreaterThanOrEqual(managerScore, 520)
        XCTAssertLessThanOrEqual(managerScore, 720)
        XCTAssertGreaterThanOrEqual(centerScore, 520)
        XCTAssertLessThanOrEqual(centerScore, 720)

        // Overlapping KMP pattern where a later CamelCase boundary beats an earlier mid-word hit.
        let camelBoundaryScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "aa", name: "xaaaAa", bundleID: "com.example.c")
        )
        let midWordOnlyScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "aa", name: "xaaaaa", bundleID: "com.example.d")
        )
        XCTAssertEqual(camelBoundaryScore, 640 + 80 - 4 * 4)
        XCTAssertEqual(midWordOnlyScore, 640 - 1 * 4)
        XCTAssertGreaterThan(camelBoundaryScore, midWordOnlyScore)

        // End-to-end GridState ranking places "Command Manager" ahead of "Command Center".
        let state = GridState()
        state.apps = [
            app("com.example.center", "Command Center"),
            app("com.example.manager", "Command Manager"),
        ]
        state.searchQuery = "man"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.manager", "com.example.center"])
    }

    // MARK: - Tier 5: Exact rolling-row DP optimal subsequence alignment

    func test_tier5_optimalSubsequenceAlignment_ranksNaturalMultiWordQueriesAccurately() throws {
        // 1. "sset" -> "System Settings" aligns S(0) + S(7)e(8)t(9) = 340 + 60 = 400,
        //    beating "Sunset" S(0) + s(3)e(4)t(5) = 340 + 56 = 396.
        let systemSettings = try XCTUnwrap(
            GridState.fuzzyScore(query: "sset", name: "System Settings", bundleID: "com.apple.systempreferences")
        )
        let sunset = try XCTUnwrap(
            GridState.fuzzyScore(query: "sset", name: "Sunset", bundleID: "com.example.sunset")
        )
        XCTAssertEqual(systemSettings, 400)
        XCTAssertEqual(sunset, 396)
        XCTAssertGreaterThan(systemSettings, sunset)

        let state = GridState()
        state.apps = [
            app("com.example.sunset", "Sunset"),
            app("com.apple.systempreferences", "System Settings"),
        ]
        state.searchQuery = "sset"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.apple.systempreferences", "com.example.sunset"])

        // 2. "smon" -> "System Monitor" aligns S(0) + M(7)o(8)n(9) = 400,
        //    beating greedy S(0)m(5)o(8)n(9) (348) and single-word decoy "Salmon" (396).
        let systemMonitor = try XCTUnwrap(
            GridState.fuzzyScore(query: "smon", name: "System Monitor", bundleID: "com.example.smon")
        )
        let salmon = try XCTUnwrap(
            GridState.fuzzyScore(query: "smon", name: "Salmon", bundleID: "com.example.salmon")
        )
        XCTAssertEqual(systemMonitor, 400)
        XCTAssertEqual(salmon, 396)
        XCTAssertGreaterThan(systemMonitor, salmon)

        // 3. "vscode" -> "Visual Studio Code" aligns V(0), S(7), C(14)o(15)d(16)e(17) = 416
        //    (strictly higher than greedy V(0)s(2)C(14)o(15)d(16)e(17) = 388).
        let vsCode = try XCTUnwrap(
            GridState.fuzzyScore(query: "vscode", name: "Visual Studio Code", bundleID: "com.microsoft.VSCode")
        )
        XCTAssertEqual(vsCode, 416)
        XCTAssertGreaterThan(vsCode, 388)

        // 4. "asist" -> "Migration Assistant" aligns A(10) + s + i(13)s(14)t(15) = 414
        //    (strictly higher than greedy a(4)... = 341 and decoy "Elastic List" = 378).
        let migrationAssistant = try XCTUnwrap(
            GridState.fuzzyScore(query: "asist", name: "Migration Assistant", bundleID: "com.apple.MigrateAssistant")
        )
        let elasticList = try XCTUnwrap(
            GridState.fuzzyScore(query: "asist", name: "Elastic List", bundleID: "com.example.elastic")
        )
        XCTAssertEqual(migrationAssistant, 414)
        XCTAssertEqual(elasticList, 378)
        XCTAssertGreaterThan(migrationAssistant, elasticList)

        // Non-matching subsequence still returns nil immediately.
        XCTAssertNil(
            GridState.fuzzyScore(query: "zzzx", name: "System Settings", bundleID: "com.apple.systempreferences")
        )
    }

    // MARK: - Tier 5 ceiling & O(N) long-string fallback

    func test_tier5_dpPreservesTierCeilingAndLongStringFallback() throws {
        // High-bonus DP match stays capped at 519, strictly below Tier 4 floor (520).
        let highBonusName = "Abx Cdx Efx Ghx Ijx Klx Mnx Opx"
        let highBonusQuery = "ab cd ef gh ij kl mn op"
        let dpCapped = try XCTUnwrap(
            GridState.fuzzyScore(query: highBonusQuery, name: highBonusName, bundleID: "com.example.cap")
        )
        XCTAssertEqual(dpCapped, 519)
        XCTAssertLessThan(dpCapped, 520)

        // m > 32 triggers O(N) greedy fallback cleanly and stays within [341, 519].
        let longQuery = String(repeating: "ab", count: 20) // m = 40 > 32
        let mediumName = String(repeating: "axb", count: 25) // n = 75 <= 128
        let longQueryScore = try XCTUnwrap(
            GridState.fuzzyScore(query: longQuery, name: mediumName, bundleID: "com.example.longq")
        )
        XCTAssertGreaterThanOrEqual(longQueryScore, 341)
        XCTAssertLessThanOrEqual(longQueryScore, 519)

        // n > 128 triggers O(N) greedy fallback cleanly and stays within [341, 519].
        let longName = String(repeating: "PrefixWord ", count: 14) + "Target App" // n > 128
        let longNameScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "ptapp", name: longName, bundleID: "com.example.longn")
        )
        XCTAssertGreaterThanOrEqual(longNameScore, 341)
        XCTAssertLessThanOrEqual(longNameScore, 519)

        // Both m > 32 and n > 128 remain fast, deterministic, and bounded.
        let hugeName = String(repeating: "ab", count: 1000)
        let hugeQuery = String(repeating: "a", count: 500)
        let hugeScore = try XCTUnwrap(
            GridState.fuzzyScore(query: hugeQuery, name: hugeName, bundleID: "com.example.huge")
        )
        XCTAssertGreaterThanOrEqual(hugeScore, 341)
        XCTAssertLessThanOrEqual(hugeScore, 519)
    }
}
