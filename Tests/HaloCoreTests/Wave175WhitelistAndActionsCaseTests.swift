import Combine
import XCTest
@testable import HaloCore

final class Wave175WhitelistAndActionsCaseTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - AppPreferences Whitelist

    @MainActor
    func test_isHaloSuppressed_matchesCaseAndWhitespaceVariants_whilePreservingOrderedStorage() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        prefs.whitelistedBundleIDs = [
            "com.microsoft.VSCode",
            "com.missing.White",
            "COM.MISSING.WHITE",
            "  com.apple.dt.Xcode \n",
        ]

        // Exact-case ordered storage & Wave-174 ConfigDoctor contract stay intact.
        XCTAssertEqual(
            prefs.whitelistedBundleIDs,
            ["com.microsoft.VSCode", "com.missing.White", "COM.MISSING.WHITE", "com.apple.dt.Xcode"]
        )

        // O(1) suppression check matches case and whitespace variants.
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.microsoft.VSCode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.microsoft.vscode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "  COM.MICROSOFT.VSCODE\t\n"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.missing.white"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.Safari"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "   "))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: nil))

        // Reloading from UserDefaults hydrates the lowercased cache set cleanly.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(
            reloaded.whitelistedBundleIDs,
            ["com.microsoft.VSCode", "com.missing.White", "COM.MISSING.WHITE", "com.apple.dt.Xcode"]
        )
        XCTAssertTrue(reloaded.isHaloSuppressed(forFrontmost: "com.microsoft.vscode"))
        XCTAssertTrue(reloaded.isHaloSuppressed(forFrontmost: "COM.APPLE.DT.XCODE"))
        XCTAssertFalse(reloaded.isHaloSuppressed(forFrontmost: "com.apple.Finder"))
    }

    // MARK: - WhitelistSuggestions

    func test_whitelistSuggestionsMerging_deduplicatesMixedCasePreservingExistingCasingAndOrder() {
        let existing = [
            "com.custom.Game",
            "com.microsoft.vscode",
            "  COM.MICROSOFT.VSCODE ",
            "com.apple.dt.xcode",
        ]
        let recommended = [
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.figma.Desktop",
            "COM.FIGMA.DESKTOP",
            "com.vscodium",
        ]

        XCTAssertEqual(
            WhitelistSuggestions.merging(recommended, into: existing),
            [
                "com.custom.Game",
                "com.microsoft.vscode",
                "com.apple.dt.xcode",
                "com.figma.Desktop",
                "com.vscodium",
            ]
        )
    }

    func test_whitelistSuggestionsAddedCount_ignoresCollapsedCaseVariantDuplicatesInExisting() {
        let existingWithDuplicates = [
            "com.microsoft.VSCode",
            "com.microsoft.vscode",
        ]
        let recommendedWithOneNew = [
            "com.microsoft.VSCode",
            "com.figma.Desktop",
        ]

        let merged = WhitelistSuggestions.merging(recommendedWithOneNew, into: existingWithDuplicates)
        XCTAssertEqual(merged, ["com.microsoft.VSCode", "com.figma.Desktop"])
        // Naive `merged.count - existing.count` would be 0; `addedCount` must report 1.
        XCTAssertEqual(
            WhitelistSuggestions.addedCount(merging: recommendedWithOneNew, into: existingWithDuplicates),
            1
        )

        // When all recommended apps are already covered (even under different casings or whitespace), returns 0.
        XCTAssertEqual(
            WhitelistSuggestions.addedCount(
                merging: ["  COM.MICROSOFT.VSCODE \n", "   "],
                into: existingWithDuplicates
            ),
            0
        )
    }

    // MARK: - SuppressionTracker & SuppressionMonitor

    func test_suppressionTracker_crossCaseRecordCountClearAndPrune() {
        var tracker = SuppressionTracker()

        // Recording mixed-case variants reuses the existing bucket key without splitting counts.
        tracker.record(bundleID: "com.microsoft.VSCode", trigger: .hotkey, at: t0)
        tracker.record(bundleID: "  com.microsoft.vscode\n", trigger: .doubleTap, at: t0.addingTimeInterval(1))
        tracker.record(bundleID: "COM.MICROSOFT.VSCODE", trigger: .hotkey, at: t0.addingTimeInterval(2))
        tracker.record(bundleID: "com.apple.dt.Xcode", trigger: .doubleTap, at: t0.addingTimeInterval(3))

        XCTAssertEqual(Set(tracker.countsByBundleID.keys), ["com.microsoft.VSCode", "com.apple.dt.Xcode"])
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 3)
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.vscode"), 3)
        XCTAssertEqual(tracker.count(forBundleID: "  COM.MICROSOFT.VSCODE "), 3)
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.xcode"), 1)
        XCTAssertEqual(tracker.totalCount, 4)

        // Pruning with a case-variant keeping set keeps matching entries and drops non-matching ones.
        tracker.prune(keeping: ["  com.microsoft.vscode\n"])
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 3)
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 0)
        XCTAssertEqual(tracker.totalCount, 3)
        XCTAssertEqual(tracker.events.count, 3)

        // Clearing via a different casing removes every case-matching count and event.
        tracker.clear(bundleID: "com.microsoft.vscode")
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 0)
        XCTAssertEqual(tracker.totalCount, 0)
        XCTAssertTrue(tracker.countsByBundleID.isEmpty)
        XCTAssertTrue(tracker.events.isEmpty)

        // Clearing when nothing matches is a clean no-op.
        let snapshot = tracker
        tracker.clear(bundleID: "com.unknown.App")
        XCTAssertEqual(tracker, snapshot)
    }

    func test_suppressionTracker_sumsAndClearsPreexistingSplitCaseBuckets() {
        var tracker = SuppressionTracker(
            maxEvents: 30,
            events: [
                SuppressionEvent(bundleID: "com.microsoft.VSCode", trigger: .hotkey, timestamp: t0),
                SuppressionEvent(bundleID: "com.microsoft.vscode", trigger: .doubleTap, timestamp: t0.addingTimeInterval(1)),
                SuppressionEvent(bundleID: "com.apple.dt.Xcode", trigger: .hotkey, timestamp: t0.addingTimeInterval(2)),
            ],
            countsByBundleID: [
                "com.microsoft.VSCode": 2,
                "com.microsoft.vscode": 3,
                "com.apple.dt.Xcode": 1,
            ],
            totalCount: 6
        )

        XCTAssertEqual(tracker.count(forBundleID: "COM.MICROSOFT.VSCODE"), 5)
        tracker.clear(bundleID: "COM.MICROSOFT.VSCODE")
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.VSCode"), 0)
        XCTAssertEqual(tracker.count(forBundleID: "com.microsoft.vscode"), 0)
        XCTAssertEqual(tracker.count(forBundleID: "com.apple.dt.Xcode"), 1)
        XCTAssertEqual(tracker.totalCount, 1)
        XCTAssertEqual(tracker.events.map(\.bundleID), ["com.apple.dt.Xcode"])
    }

    @MainActor
    func test_suppressionMonitor_crossCaseClearAndPruneSkipSpuriousNotifications() {
        let monitor = SuppressionMonitor()
        monitor.record(bundleID: "com.microsoft.VSCode", trigger: .hotkey, at: t0)
        monitor.record(bundleID: "com.apple.dt.Xcode", trigger: .doubleTap, at: t0.addingTimeInterval(1))

        var publishes = 0
        let sub = monitor.objectWillChange.sink { publishes += 1 }
        defer { sub.cancel() }

        // No-op clear for absent / blank ID emits 0 notifications.
        monitor.clear(bundleID: "com.apple.Safari")
        monitor.clear(bundleID: "   \n")
        XCTAssertEqual(publishes, 0)

        // No-op prune with case-variant + padded allowed set emits 0 notifications.
        monitor.prune(keeping: ["  COM.MICROSOFT.VSCODE ", "\tcom.apple.dt.xcode\n"])
        XCTAssertEqual(publishes, 0)
        XCTAssertEqual(monitor.tracker.totalCount, 2)

        // Pruning down to case-variant VSCode drops Xcode with exactly 1 notification.
        monitor.prune(keeping: ["com.microsoft.vscode"])
        XCTAssertEqual(publishes, 1)
        XCTAssertEqual(monitor.tracker.totalCount, 1)
        XCTAssertEqual(monitor.tracker.count(forBundleID: "com.microsoft.VSCode"), 1)

        // Clearing via case variant drops VSCode with 1 notification; repeat clear emits 0.
        monitor.clear(bundleID: "COM.MICROSOFT.VSCODE")
        XCTAssertEqual(publishes, 2)
        XCTAssertEqual(monitor.tracker.totalCount, 0)

        monitor.clear(bundleID: "com.microsoft.VSCode")
        XCTAssertEqual(publishes, 2)
    }

    // MARK: - AppPreferences Actions Case-Insensitive Lookup & Edit Helpers

    @MainActor
    func test_actions_exactFirstAndCaseInsensitiveFallbackWhenCoexistingKeysExist() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let upperAction = HaloAction(label: "Upper", kind: .openFolder, payload: "~/Desktop")
        let lowerAction = HaloAction(label: "Lower", kind: .openURL, payload: "https://example.com")

        // setActions preserves exact-key storage semantics (Wave-174 ConfigDoctor contract).
        prefs.setActions([upperAction], forBundleID: "com.apple.Finder")
        prefs.setActions([lowerAction], forBundleID: "com.apple.finder")

        XCTAssertEqual(Set(prefs.actionBoundBundleIDs), ["com.apple.Finder", "com.apple.finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [upperAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.finder"), [lowerAction])

        // Non-exact case variant falls back deterministically to the first sorted key ("com.apple.Finder" < "com.apple.finder").
        XCTAssertEqual(prefs.actions(forBundleID: "COM.APPLE.FINDER"), [upperAction])
    }

    @MainActor
    func test_actionEditHelpers_caseVariantMutatesExistingKeyWithoutSplitting() throws {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a1 = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let a2 = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        let a3 = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")

        prefs.setActions([a1], forBundleID: "com.apple.Finder")
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.finder"), [a1])
        XCTAssertEqual(prefs.actions(forBundleID: "  COM.APPLE.FINDER\n"), [a1])

        // appendAction via lowercase hits existing "com.apple.Finder".
        XCTAssertTrue(prefs.appendAction(a2, forBundleID: "com.apple.finder"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [a1, a2])

        // updateAction(by ID) via uppercase hits existing "com.apple.Finder".
        var editedA2 = a2
        editedA2.label = "Docs Edited"
        XCTAssertTrue(prefs.updateAction(editedA2, forBundleID: "COM.APPLE.FINDER"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Downloads", "Docs Edited"])

        // updateAction(at:) via mixed case hits existing "com.apple.Finder".
        var editedA1 = a1
        editedA1.label = "Downloads Edited"
        prefs.updateAction(editedA1, at: 0, forBundleID: "com.Apple.finder")
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Downloads Edited", "Docs Edited"])

        // moveAction via lowercase hits existing "com.apple.Finder".
        prefs.moveAction(from: 1, to: 0, forBundleID: "com.apple.finder")
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Docs Edited", "Downloads Edited"])

        // duplicateAction via uppercase hits existing "com.apple.Finder".
        let clone = try XCTUnwrap(prefs.duplicateAction(at: 0, forBundleID: "COM.APPLE.FINDER"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").count, 3)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder")[1].id, clone.id)

        // removeAction via lowercase removes from existing "com.apple.Finder".
        prefs.removeAction(at: 1, forBundleID: "com.apple.finder")
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [editedA2, editedA1])

        // restoreAction via uppercase inserts into existing "com.apple.Finder".
        XCTAssertTrue(prefs.restoreAction(a3, at: 1, forBundleID: "COM.APPLE.FINDER"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [editedA2, a3, editedA1])

        // Remove two items and test restoreActions via lowercase.
        prefs.removeAction(at: 2, forBundleID: "com.apple.finder")
        prefs.removeAction(at: 1, forBundleID: "com.apple.finder")
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [editedA2])

        XCTAssertTrue(prefs.restoreActions([a3, editedA1], forBundleID: "com.apple.finder"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [editedA2, a3, editedA1])

        // Reload confirms only the single original key persisted.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.finder"), [editedA2, a3, editedA1])

        // Removing the last remaining action via case variant removes the original key completely.
        prefs.removeAction(at: 2, forBundleID: "COM.APPLE.FINDER")
        prefs.removeAction(at: 1, forBundleID: "com.apple.finder")
        prefs.removeAction(at: 0, forBundleID: "com.Apple.FINDER")
        XCTAssertTrue(prefs.actionBoundBundleIDs.isEmpty)
        XCTAssertTrue(prefs.actions(forBundleID: "com.apple.Finder").isEmpty)
    }
}
