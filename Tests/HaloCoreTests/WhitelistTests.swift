import XCTest
@testable import HaloCore

@MainActor
final class WhitelistTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    func test_emptyByDefault() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertTrue(prefs.whitelistedBundleIDs.isEmpty)
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
    }

    func test_addingBundleID_suppresses() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.microsoft.VSCode"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.Safari"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: nil))
    }

    func test_whitelistPersists() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.whitelistedBundleIDs = ["org.blenderfoundation.blender"]
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.whitelistedBundleIDs, ["org.blenderfoundation.blender"])
    }

    func test_dedupOnAssignment() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.whitelistedBundleIDs = ["a", "a", "b", "a"]
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["a", "b"])
    }

    func test_suggestionsFiltered_keepsInstalledInCuratedOrder() {
        let installed: Set<String> = ["com.vmware.fusion", "com.apple.dt.Xcode", "not.in.curated"]
        XCTAssertEqual(
            WhitelistSuggestions.filtered { installed.contains($0) },
            ["com.apple.dt.Xcode", "com.vmware.fusion"]
        )
    }

    func test_suggestionsFiltered_allOrNone() {
        XCTAssertEqual(WhitelistSuggestions.filtered { _ in true }, WhitelistSuggestions.curated)
        XCTAssertTrue(WhitelistSuggestions.filtered { _ in false }.isEmpty)
    }

    func test_merging_emptyExisting_deduplicatesRecommendedInOrder() {
        let recommended = [
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.apple.dt.Xcode",
            "com.figma.Desktop",
        ]
        XCTAssertEqual(
            WhitelistSuggestions.merging(recommended, into: []),
            ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.figma.Desktop"]
        )
    }

    func test_merging_overlappingExistingAndRecommended_preservesExistingThenAppendsMissing() {
        let existing = [
            "com.custom.Game",
            "com.microsoft.VSCode",
            "com.custom.Game",
            "com.custom.Editor",
        ]
        let recommended = [
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.figma.Desktop",
            "com.apple.dt.Xcode",
        ]
        XCTAssertEqual(
            WhitelistSuggestions.merging(recommended, into: existing),
            [
                "com.custom.Game",
                "com.microsoft.VSCode",
                "com.custom.Editor",
                "com.apple.dt.Xcode",
                "com.figma.Desktop",
            ]
        )
    }

    func test_merging_existingIsAlreadySuperset_preservesOrderWithoutDuplicates() {
        let existing = [
            "com.figma.Desktop",
            "com.custom.App",
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
        ]
        let recommended = [
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.figma.Desktop",
        ]
        XCTAssertEqual(
            WhitelistSuggestions.merging(recommended, into: existing),
            existing
        )
    }

    func test_merging_trimsAndSkipsBlankBundleIDsBeforeDeduplicating() {
        let existing = [
            "",
            "   ",
            "  com.apple.dt.Xcode  ",
            "\tcom.custom.App\n",
            "com.apple.dt.Xcode",
        ]
        let recommended = [
            "   ",
            "\n",
            " com.apple.dt.Xcode\n",
            "  com.figma.Desktop  ",
            "com.figma.Desktop",
            "com.microsoft.VSCode",
        ]
        XCTAssertEqual(
            WhitelistSuggestions.merging(recommended, into: existing),
            [
                "com.apple.dt.Xcode",
                "com.custom.App",
                "com.figma.Desktop",
                "com.microsoft.VSCode",
            ]
        )
    }

    // MARK: - Cached O(1) whitelist hot path (Wave-12 P3 #9)

    func test_cachedWhitelist_staysSyncedAcrossMutationsAndReloads() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: nil))

        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.apple.dt.Xcode"]
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.dt.Xcode", "com.microsoft.VSCode"])
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.microsoft.VSCode"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.Safari"))

        // External UserDefaults mutations invalidate the in-memory cache immediately
        // via UserDefaults.didChangeNotification (Wave-24 unified cache invalidation).
        defaults.set(try JSONEncoder().encode(["com.apple.Safari"]), forKey: "halo.prefs.whitelist.v1")
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.apple.Safari"))

        // Mutating through AppPreferences invalidates/updates both cache and UserDefaults.
        prefs.whitelistedBundleIDs = ["com.figma.Desktop"]
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.figma.Desktop"))

        // Fresh instance loads persisted list into its own fresh cache.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.whitelistedBundleIDs, ["com.figma.Desktop"])
        XCTAssertTrue(reloaded.isHaloSuppressed(forFrontmost: "com.figma.Desktop"))
        XCTAssertFalse(reloaded.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))

        // Clearing whitelist clears both cache and persistence.
        reloaded.whitelistedBundleIDs = []
        XCTAssertFalse(reloaded.isHaloSuppressed(forFrontmost: "com.figma.Desktop"))
        let afterClear = AppPreferences(defaults: defaults)
        XCTAssertTrue(afterClear.whitelistedBundleIDs.isEmpty)
        XCTAssertFalse(afterClear.isHaloSuppressed(forFrontmost: "com.figma.Desktop"))
    }
}
