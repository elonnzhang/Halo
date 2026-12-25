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
}
