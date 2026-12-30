import XCTest
@testable import HaloUI

final class SettingsAppMetadataPolicyTests: XCTestCase {
    // MARK: - normalizedMetadataBundleIDs

    func test_normalizedMetadataBundleIDs_isDeterministicAcrossPermutations() {
        let permutations: [[String]] = [
            ["com.apple.Safari", "com.apple.Notes", "com.apple.finder"],
            ["com.apple.finder", "com.apple.Safari", "com.apple.Notes"],
            ["com.apple.Notes", "com.apple.finder", "com.apple.Safari"],
            ["  com.apple.Safari \n", "", "   ", "com.apple.Notes", "com.apple.Safari", "\tcom.apple.finder  ", "\n"],
        ]

        let expected = ["com.apple.Notes", "com.apple.Safari", "com.apple.finder"]
        for input in permutations {
            XCTAssertEqual(
                SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(input),
                expected
            )
        }
    }

    func test_normalizedMetadataBundleIDs_dropsBlanksAndDeduplicates() {
        let result = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs([
            "",
            "   ",
            "\n\t",
            " com.example.Beta ",
            "com.example.Alpha",
            "com.example.Beta",
            "\tcom.example.Alpha\n",
        ])

        XCTAssertEqual(result, ["com.example.Alpha", "com.example.Beta"])
    }

    // MARK: - normalizedEditorDisplayName

    func test_normalizedEditorDisplayName_rejectsNilBlanksAndRawBundleIDVariants() {
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: nil,
                forBundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "",
                forBundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "   \n\t ",
                forBundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "Safari",
                forBundleID: "   "
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "com.apple.Safari",
                forBundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "  COM.APPLE.SAFARI \n",
                forBundleID: " com.apple.Safari "
            )
        )
        XCTAssertNil(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "com.Apple.safari",
                forBundleID: "com.apple.Safari"
            )
        )
    }

    func test_normalizedEditorDisplayName_returnsTrimmedLocalizedNamesIncludingCJK() {
        XCTAssertEqual(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "  Safari \n",
                forBundleID: "com.apple.Safari"
            ),
            "Safari"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "  微信\t",
                forBundleID: "com.tencent.xinWeChat"
            ),
            "微信"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: "メモ",
                forBundleID: "com.apple.Notes"
            ),
            "メモ"
        )
    }

    // MARK: - sortedActionBundleIDs

    func test_sortedActionBundleIDs_ordersCaseInsensitivelyWithDeterministicBundleIDTieBreak() {
        let cachedNames: [String: String] = [
            "com.zeta.Helper": "Helper",
            "com.alpha.Helper": "helper",
            "com.mid.Helper": "HELPER",
            "com.apple.Safari": "Safari",
            "com.apple.calculator": "Calculator",
        ]

        let permutations: [[String]] = [
            ["com.apple.Safari", "com.zeta.Helper", "com.alpha.Helper", "com.apple.calculator", "com.mid.Helper"],
            ["com.mid.Helper", "com.apple.calculator", "com.zeta.Helper", "com.apple.Safari", "com.alpha.Helper"],
            ["com.alpha.Helper", "com.mid.Helper", "com.zeta.Helper", "com.apple.Safari", "com.apple.calculator"],
        ]

        let expected = [
            "com.apple.calculator",
            "com.alpha.Helper",
            "com.mid.Helper",
            "com.zeta.Helper",
            "com.apple.Safari",
        ]

        for input in permutations {
            XCTAssertEqual(
                SettingsAppMetadataPolicy.sortedActionBundleIDs(input, cachedNames: cachedNames),
                expected
            )
        }
    }

    func test_sortedActionBundleIDs_fallsBackToBundleIDWhenCacheHasBlankOrPlaceholder() {
        let cachedNames: [String: String] = [
            "com.beta.Missing": "   ",
            "com.alpha.Placeholder": "COM.ALPHA.PLACEHOLDER",
            "com.gamma.Real": "Alpha App",
        ]

        let sorted = SettingsAppMetadataPolicy.sortedActionBundleIDs(
            ["com.beta.Missing", "com.alpha.Placeholder", "com.gamma.Real", "  "],
            cachedNames: cachedNames
        )

        XCTAssertEqual(
            sorted,
            ["com.gamma.Real", "com.alpha.Placeholder", "com.beta.Missing"]
        )
    }

    // MARK: - pendingNameProbeBundleIDs & applyResolvedNames

    func test_missingAppRecordedInProbedMissingWithoutPoisoningCache() {
        var cachedNames: [String: String] = [:]
        var probedMissing: Set<String> = []
        let activeIDs = ["com.missing.App", "com.apple.Safari"]

        XCTAssertEqual(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: activeIDs,
                cachedNames: cachedNames,
                probedMissingIDs: probedMissing
            ),
            ["com.apple.Safari", "com.missing.App"]
        )

        SettingsAppMetadataPolicy.applyResolvedNames(
            ["com.apple.Safari": "Safari", "com.missing.App": "com.missing.App"],
            probedIDs: activeIDs,
            activeSet: Set(activeIDs),
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(cachedNames, ["com.apple.Safari": "Safari"])
        XCTAssertNil(cachedNames["com.missing.App"])
        XCTAssertEqual(probedMissing, ["com.missing.App"])

        // Already probed missing app is not re-probed in the same session.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: activeIDs,
                cachedNames: cachedNames,
                probedMissingIDs: probedMissing
            ),
            []
        )
    }

    func test_legacyPlaceholderInCacheIsReprobedAndUpgradedOrStripped() {
        var cachedNames: [String: String] = [
            "com.upgrade.App": "com.upgrade.App",
            "com.case.App": "COM.CASE.APP",
            "com.blank.App": "   ",
            "com.valid.App": "Valid App",
        ]
        var probedMissing: Set<String> = []
        let activeIDs = ["com.upgrade.App", "com.case.App", "com.blank.App", "com.valid.App"]

        XCTAssertEqual(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: activeIDs,
                cachedNames: cachedNames,
                probedMissingIDs: probedMissing
            ),
            ["com.blank.App", "com.case.App", "com.upgrade.App"]
        )

        SettingsAppMetadataPolicy.applyResolvedNames(
            ["com.upgrade.App": "Upgraded App"],
            probedIDs: ["com.upgrade.App", "com.case.App", "com.blank.App"],
            activeSet: Set(activeIDs),
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            cachedNames,
            [
                "com.upgrade.App": "Upgraded App",
                "com.valid.App": "Valid App",
            ]
        )
        XCTAssertEqual(probedMissing, ["com.blank.App", "com.case.App"])
    }

    func test_reinstalledAppResolvesRealNameAndClearsProbedMissing() {
        var cachedNames: [String: String] = [:]
        var probedMissing: Set<String> = ["com.reinstalled.App"]
        let activeSet: Set<String> = ["com.reinstalled.App"]

        // Simulate reopening Settings by clearing probedMissingIDs.
        probedMissing.removeAll()
        XCTAssertEqual(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: activeSet,
                cachedNames: cachedNames,
                probedMissingIDs: probedMissing
            ),
            ["com.reinstalled.App"]
        )

        // Even if probedMissing still held the ID (e.g. from Reveal or live snapshot),
        // applying a real resolved name clears probedMissing and caches the name.
        probedMissing = ["com.reinstalled.App"]
        SettingsAppMetadataPolicy.applyResolvedNames(
            ["com.reinstalled.App": "  Reinstalled App  "],
            probedIDs: ["com.reinstalled.App"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(cachedNames, ["com.reinstalled.App": "Reinstalled App"])
        XCTAssertTrue(probedMissing.isEmpty)
    }

    func test_applyResolvedNames_prunesInactiveKeysFromCacheAndProbedMissing() {
        var cachedNames: [String: String] = [
            "com.keep.App": "Keep",
            "com.removed.App": "Removed",
        ]
        var probedMissing: Set<String> = [
            "com.keep.Missing",
            "com.removed.Missing",
        ]
        let activeSet: Set<String> = ["com.keep.App", "com.keep.Missing"]

        SettingsAppMetadataPolicy.applyResolvedNames(
            ["com.removed.Late": "Late Result"],
            probedIDs: ["com.removed.Late"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(cachedNames, ["com.keep.App": "Keep"])
        XCTAssertEqual(probedMissing, ["com.keep.Missing"])
    }

    func test_pendingNameProbeBundleIDs_skipsValidSnapshotNames() {
        let pending = SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
            activeIDs: ["com.snap.Valid", "com.snap.Placeholder", "com.cached.Valid"],
            snapshotNames: [
                "com.snap.Valid": "Snapshot App",
                "com.snap.Placeholder": "com.snap.Placeholder",
            ],
            cachedNames: [
                "com.cached.Valid": "Cached App",
            ],
            probedMissingIDs: []
        )

        XCTAssertEqual(pending, ["com.snap.Placeholder"])
    }

    // MARK: - displayNameOrFallback

    func test_displayNameOrFallback_prefersValidCachedNameIncludingTrimmingAndCJK() {
        let cachedNames: [String: String] = [
            "com.apple.Safari": "  Safari \n",
            "com.tencent.xinWeChat": "\t微信  ",
            "com.apple.Notes": " メモ ",
        ]

        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: " com.apple.Safari ",
                cachedNames: cachedNames,
                fallback: "Fallback Safari"
            ),
            "Safari"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.tencent.xinWeChat",
                cachedNames: cachedNames,
                fallback: "WeChat"
            ),
            "微信"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.apple.Notes",
                cachedNames: cachedNames,
                fallback: nil
            ),
            "メモ"
        )
    }

    func test_displayNameOrFallback_ignoresInvalidCachedPlaceholdersAndFallsBackToValidFallback() {
        let cachedNames: [String: String] = [
            "com.blank.App": "   \n\t ",
            "com.exact.App": "com.exact.App",
            "com.case.App": "  COM.CASE.APP ",
        ]

        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.blank.App",
                cachedNames: cachedNames,
                fallback: "  Blank App  "
            ),
            "Blank App"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.exact.App",
                cachedNames: cachedNames,
                fallback: "\tExact App\n"
            ),
            "Exact App"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.case.App",
                cachedNames: cachedNames,
                fallback: "  微信  "
            ),
            "微信"
        )
    }

    func test_displayNameOrFallback_fallsBackToTrimmedBundleIDWhenFallbackIsBlankOrRawBundleID() {
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "  com.example.Tool \n",
                cachedNames: [:],
                fallback: "   \t\n "
            ),
            "com.example.Tool"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.example.Tool",
                cachedNames: [:],
                fallback: "com.example.Tool"
            ),
            "com.example.Tool"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.example.Tool",
                cachedNames: [:],
                fallback: "  COM.EXAMPLE.TOOL "
            ),
            "com.example.Tool"
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: " com.example.Tool ",
                cachedNames: [:],
                fallback: nil
            ),
            "com.example.Tool"
        )
    }

    // MARK: - shouldProbeSingleAppChip

    func test_shouldProbeSingleAppChip_handlesTargetMismatchMissingStateReopenAndInvalidName() {
        // Blank target never probes.
        XCTAssertFalse(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "   \n ",
                resolvedBundleID: nil,
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: false
            )
        )

        // Unresolved or mismatched bundle ID always probes, even if isProbedMissing was stale.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: nil,
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: true
            )
        )
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.Notes",
                resolvedName: "Notes",
                hasCachedIcon: true,
                isProbedMissing: true
            )
        )

        // Matching target with nil name probes when not yet probed missing.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.missing.App",
                resolvedBundleID: "com.missing.App",
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: false
            )
        )

        // Already probed missing suppresses repeat probe within the same session.
        XCTAssertFalse(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.missing.App",
                resolvedBundleID: "com.missing.App",
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: true
            )
        )

        // Clearing isProbedMissing (on pause/hide/reopen) re-enables probing.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.missing.App",
                resolvedBundleID: "com.missing.App",
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: false
            )
        )

        // Fully resolved valid name + cached icon does not re-probe.
        XCTAssertFalse(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: " com.apple.Safari ",
                resolvedBundleID: "com.apple.Safari ",
                resolvedName: "Safari",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )

        // Raw-bundleID placeholder or blank resolvedName triggers re-probe when !isProbedMissing.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.Safari",
                resolvedName: "com.apple.Safari",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.Safari",
                resolvedName: "  COM.APPLE.SAFARI ",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.Safari",
                resolvedName: "   ",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )

        // Valid name with missing icon triggers re-probe when !isProbedMissing.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.Safari",
                resolvedName: "Safari",
                hasCachedIcon: false,
                isProbedMissing: false
            )
        )
    }

    // MARK: - Diagnostics resolveAppInfoOffMain / displayNameOrFallback regression

    func test_diagnosticsInvalidInfoPlistNameDoesNotClobberUsageRecordFallback() {
        let bundleID = "com.example.DesignTool"
        let usageRecordFallback = "Design Studio"

        for badInfoPlistName in ["", "   \n\t ", bundleID, "COM.EXAMPLE.DESIGNTOOL", "  com.Example.designtool  "] {
            let normalized = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: badInfoPlistName,
                forBundleID: bundleID
            )
            XCTAssertNil(normalized)

            let cachedNames: [String: String] = normalized.map { [bundleID: $0] } ?? [:]
            XCTAssertEqual(
                SettingsAppMetadataPolicy.displayNameOrFallback(
                    forBundleID: bundleID,
                    cachedNames: cachedNames,
                    fallback: usageRecordFallback
                ),
                usageRecordFallback
            )

            // Even if a legacy cache entry still held the bad Info.plist string,
            // displayNameOrFallback ignores it and preserves the UsageRecord fallback.
            XCTAssertEqual(
                SettingsAppMetadataPolicy.displayNameOrFallback(
                    forBundleID: bundleID,
                    cachedNames: [bundleID: badInfoPlistName],
                    fallback: usageRecordFallback
                ),
                usageRecordFallback
            )
        }

        // If the UsageRecord fallback is also blank or a raw bundle ID, render trimmed bundleID (never blank).
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "  \(bundleID)  ",
                cachedNames: [:],
                fallback: "   "
            ),
            bundleID
        )
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: bundleID,
                cachedNames: [:],
                fallback: "COM.EXAMPLE.DESIGNTOOL"
            ),
            bundleID
        )
    }
}
