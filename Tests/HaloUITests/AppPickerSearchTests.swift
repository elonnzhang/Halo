import Foundation
import XCTest
@testable import HaloUI

final class AppPickerSearchTests: XCTestCase {
    private func makeApp(
        bundleID: String,
        name: String,
        path: String? = nil
    ) -> GridState.GridApp {
        let resolvedPath = path ?? "/Applications/\(name).app"
        return GridState.GridApp(
            bundleID: bundleID,
            name: name,
            url: URL(fileURLWithPath: resolvedPath)
        )
    }

    func testPrefixMatchOnNonRunningAppOutranksBundleIDMatchOnRunningApp() {
        let finder = makeApp(
            bundleID: "com.apple.finder",
            name: "Finder",
            path: "/System/Library/CoreServices/Finder.app"
        )
        let appStore = makeApp(
            bundleID: "com.apple.AppStore",
            name: "App Store",
            path: "/System/Applications/App Store.app"
        )

        let result = AppPickerSearch.rank(
            apps: [finder, appStore],
            query: "App",
            runningBundleIDs: [finder.bundleID]
        )

        XCTAssertEqual(result.topMatchID, "com.apple.AppStore")
        XCTAssertTrue(result.showsInstalledSectionFirst)
        XCTAssertEqual(result.installed.map(\.bundleID), ["com.apple.AppStore"])
        XCTAssertEqual(result.running.map(\.bundleID), ["com.apple.finder"])
        XCTAssertFalse(result.isEmpty)
    }

    func testPrefixMatchNotesOutranksSubstringMatchRunningKeynote() {
        let keynote = makeApp(
            bundleID: "com.apple.iWork.Keynote",
            name: "Keynote"
        )
        let notes = makeApp(
            bundleID: "com.apple.Notes",
            name: "Notes",
            path: "/System/Applications/Notes.app"
        )

        let result = AppPickerSearch.rank(
            apps: [keynote, notes],
            query: "Note",
            runningBundleIDs: [keynote.bundleID]
        )

        XCTAssertEqual(result.topMatchID, "com.apple.Notes")
        XCTAssertTrue(result.showsInstalledSectionFirst)
        XCTAssertEqual(result.installed.map(\.bundleID), ["com.apple.Notes"])
        XCTAssertEqual(result.running.map(\.bundleID), ["com.apple.iWork.Keynote"])
    }

    func testEqualScoreTiePrefersRunningAppAndKeepsRunningSectionFirst() {
        // Both names have length 9 and match prefix "Alpha" -> identical fuzzyScore (946),
        // while the non-running app sorts alphabetically before the running app.
        let alphaOne = makeApp(bundleID: "com.example.alpha.one", name: "Alpha One")
        let alphaTwo = makeApp(bundleID: "com.example.alpha.two", name: "Alpha Two")

        XCTAssertEqual(
            GridState.fuzzyScore(query: "Alpha", app: alphaOne),
            GridState.fuzzyScore(query: "Alpha", app: alphaTwo)
        )

        let result = AppPickerSearch.rank(
            apps: [alphaOne, alphaTwo],
            query: "Alpha",
            runningBundleIDs: [alphaTwo.bundleID]
        )

        XCTAssertEqual(result.topMatchID, alphaTwo.bundleID)
        XCTAssertFalse(result.showsInstalledSectionFirst)
        XCTAssertEqual(result.running.map(\.bundleID), [alphaTwo.bundleID])
        XCTAssertEqual(result.installed.map(\.bundleID), [alphaOne.bundleID])
    }

    func testEmptyAndWhitespaceQueriesReturnAlphabeticalSectionsWithNoTopMatch() {
        let zed = makeApp(bundleID: "dev.zed.Zed", name: "Zed")
        let arc = makeApp(bundleID: "company.thebrowser.Browser", name: "Arc")
        let notes = makeApp(bundleID: "com.apple.Notes", name: "Notes")
        let calendar = makeApp(bundleID: "com.apple.iCal", name: "Calendar")
        let duplicateNameB = makeApp(bundleID: "com.example.b.tool", name: "Tool")
        let duplicateNameA = makeApp(bundleID: "com.example.a.tool", name: "Tool")

        let apps = [zed, notes, duplicateNameB, arc, calendar, duplicateNameA]
        let runningIDs: Set<String> = [zed.bundleID, arc.bundleID]

        for query in ["", "   ", "\t\n  "] {
            let result = AppPickerSearch.rank(
                apps: apps,
                query: query,
                runningBundleIDs: runningIDs
            )

            XCTAssertNil(result.topMatchID)
            XCTAssertFalse(result.showsInstalledSectionFirst)
            XCTAssertEqual(result.running.map(\.bundleID), [arc.bundleID, zed.bundleID])
            XCTAssertEqual(
                result.installed.map(\.bundleID),
                [calendar.bundleID, notes.bundleID, duplicateNameA.bundleID, duplicateNameB.bundleID]
            )
            XCTAssertFalse(result.isEmpty)
        }
    }

    func testNoMatchesReturnsEmptyResult() {
        let safari = makeApp(bundleID: "com.apple.Safari", name: "Safari")
        let mail = makeApp(bundleID: "com.apple.mail", name: "Mail")

        let result = AppPickerSearch.rank(
            apps: [safari, mail],
            query: "zzzz-no-match",
            runningBundleIDs: [safari.bundleID]
        )

        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(result.running.isEmpty)
        XCTAssertTrue(result.installed.isEmpty)
        XCTAssertNil(result.topMatchID)
        XCTAssertFalse(result.showsInstalledSectionFirst)
    }

    func testLocalizedAppNameWithEnglishQueryPreservesFuzzyScoreRanking() {
        let calculator = makeApp(
            bundleID: "com.apple.calculator",
            name: "计算器",
            path: "/System/Applications/Calculator.app"
        )
        let finder = makeApp(
            bundleID: "com.apple.finder",
            name: "访达",
            path: "/System/Library/CoreServices/Finder.app"
        )
        let runningBundleHit = makeApp(
            bundleID: "com.calc.helper",
            name: "Monitor",
            path: "/Applications/Monitor.app"
        )

        let calcResult = AppPickerSearch.rank(
            apps: [runningBundleHit, finder, calculator],
            query: "Calc",
            runningBundleIDs: [runningBundleHit.bundleID]
        )

        XCTAssertEqual(calcResult.topMatchID, calculator.bundleID)
        XCTAssertTrue(calcResult.showsInstalledSectionFirst)
        XCTAssertEqual(calcResult.installed.map(\.bundleID), [calculator.bundleID])
        XCTAssertEqual(calcResult.running.map(\.bundleID), [runningBundleHit.bundleID])

        let finderResult = AppPickerSearch.rank(
            apps: [calculator, finder],
            query: "Find",
            runningBundleIDs: [finder.bundleID]
        )

        XCTAssertEqual(finderResult.topMatchID, finder.bundleID)
        XCTAssertFalse(finderResult.showsInstalledSectionFirst)
        XCTAssertEqual(finderResult.running.map(\.bundleID), [finder.bundleID])
        XCTAssertTrue(finderResult.installed.isEmpty)
    }

    func testShouldAnimateSkeletonTruthTable() {
        var defaultCases = 0
        for reduceMotion in [false, true] {
            for isWindowActive in [false, true] {
                defaultCases += 1
                let expected = !reduceMotion && isWindowActive
                XCTAssertEqual(
                    AppPickerSearch.shouldAnimateSkeleton(
                        reduceMotion: reduceMotion,
                        isWindowActive: isWindowActive
                    ),
                    expected,
                    "Default failed for reduceMotion=\(reduceMotion), isWindowActive=\(isWindowActive)"
                )
            }
        }
        XCTAssertEqual(defaultCases, 4)

        var testedCases = 0
        for reduceMotion in [false, true] {
            for isWindowActive in [false, true] {
                for isHostPaused in [false, true] {
                    testedCases += 1
                    let expected = !reduceMotion && isWindowActive && !isHostPaused
                    XCTAssertEqual(
                        AppPickerSearch.shouldAnimateSkeleton(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isHostPaused: isHostPaused
                        ),
                        expected,
                        "Failed for reduceMotion=\(reduceMotion), isWindowActive=\(isWindowActive), isHostPaused=\(isHostPaused)"
                    )
                }
            }
        }
        XCTAssertEqual(testedCases, 8)
    }

    func testShouldRunCatalogWorkTruthTable() {
        XCTAssertFalse(AppPickerSearch.shouldRunCatalogWork(isWindowActive: false))
        XCTAssertTrue(AppPickerSearch.shouldRunCatalogWork(isWindowActive: true))

        var testedCases = 0
        for isWindowActive in [false, true] {
            for isHostPaused in [false, true] {
                testedCases += 1
                let expected = isWindowActive && !isHostPaused
                XCTAssertEqual(
                    AppPickerSearch.shouldRunCatalogWork(
                        isWindowActive: isWindowActive,
                        isHostPaused: isHostPaused
                    ),
                    expected,
                    "Failed for isWindowActive=\(isWindowActive), isHostPaused=\(isHostPaused)"
                )
            }
        }
        XCTAssertEqual(testedCases, 4)
    }

    func testShouldResumePrefetchTruthTable() {
        var defaultCases = 0
        for isWindowActive in [false, true] {
            for isLoading in [false, true] {
                for hasCompletedPrefetch in [false, true] {
                    for hasPendingEntries in [false, true] {
                        defaultCases += 1
                        let expected = isWindowActive
                            && !isLoading
                            && !hasCompletedPrefetch
                            && hasPendingEntries
                        XCTAssertEqual(
                            AppPickerSearch.shouldResumePrefetch(
                                isWindowActive: isWindowActive,
                                isLoading: isLoading,
                                hasCompletedPrefetch: hasCompletedPrefetch,
                                hasPendingEntries: hasPendingEntries
                            ),
                            expected,
                            "Default failed for isWindowActive=\(isWindowActive), isLoading=\(isLoading), hasCompletedPrefetch=\(hasCompletedPrefetch), hasPendingEntries=\(hasPendingEntries)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(defaultCases, 16)

        var testedCases = 0
        for isWindowActive in [false, true] {
            for isLoading in [false, true] {
                for hasCompletedPrefetch in [false, true] {
                    for hasPendingEntries in [false, true] {
                        for isHostPaused in [false, true] {
                            testedCases += 1
                            let expected = isWindowActive
                                && !isHostPaused
                                && !isLoading
                                && !hasCompletedPrefetch
                                && hasPendingEntries
                            XCTAssertEqual(
                                AppPickerSearch.shouldResumePrefetch(
                                    isWindowActive: isWindowActive,
                                    isLoading: isLoading,
                                    hasCompletedPrefetch: hasCompletedPrefetch,
                                    hasPendingEntries: hasPendingEntries,
                                    isHostPaused: isHostPaused
                                ),
                                expected,
                                "Failed for isWindowActive=\(isWindowActive), isLoading=\(isLoading), hasCompletedPrefetch=\(hasCompletedPrefetch), hasPendingEntries=\(hasPendingEntries), isHostPaused=\(isHostPaused)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(testedCases, 32)
    }
}
