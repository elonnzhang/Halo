import AppKit
import XCTest
@testable import HaloUI

final class Wave197SettingsMetadataAndLiveRunStateTests: XCTestCase {
    private typealias LiveCandidate = NSWorkspaceArcRuntime.LiveRunningCandidate

    // MARK: - Bug 424-1: SettingsAppMetadataPolicy coexisting case-variant active keys

    func test_applyResolvedNames_preservesCoexistingCaseVariantActiveKeysWithoutErasingSibling() {
        var cachedNames: [String: String] = [
            "com.apple.Safari": "Safari",
            "com.apple.safari": "Safari",
        ]
        var probedMissing: Set<String> = []
        let activeSet: Set<String> = ["com.apple.Safari", "com.apple.safari"]

        // Resolving only one casing must NOT erase its active case-variant sibling
        // or push the sibling into `probedMissingIDs`.
        SettingsAppMetadataPolicy.applyResolvedNames(
            ["com.apple.Safari": "Safari"],
            probedIDs: ["com.apple.Safari", "com.apple.safari"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            cachedNames,
            [
                "com.apple.Safari": "Safari",
                "com.apple.safari": "Safari",
            ]
        )
        XCTAssertTrue(probedMissing.isEmpty)

        // Fresh resolved name under one casing updates both active case-variant keys
        // without erasing either.
        SettingsAppMetadataPolicy.applyResolvedNames(
            ["COM.APPLE.SAFARI": "Safari Technology Preview"],
            probedIDs: ["com.apple.Safari"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            cachedNames,
            [
                "com.apple.Safari": "Safari Technology Preview",
                "com.apple.safari": "Safari Technology Preview",
            ]
        )
        XCTAssertTrue(probedMissing.isEmpty)
    }

    func test_applyResolvedNames_preservesDistinctExactCachedNamesAndUpgradesSiblingPlaceholder() {
        // When resolvedNames is empty and both active siblings have valid distinct exact names,
        // exact-first lookup preserves each key's own exact entry.
        var cachedNames: [String: String] = [
            "com.apple.Safari": "Safari Upper",
            "com.apple.safari": "Safari Lower",
        ]
        var probedMissing: Set<String> = []
        let activeSet: Set<String> = ["com.apple.Safari", "com.apple.safari"]

        SettingsAppMetadataPolicy.applyResolvedNames(
            [:],
            probedIDs: [],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            cachedNames,
            [
                "com.apple.Safari": "Safari Upper",
                "com.apple.safari": "Safari Lower",
            ]
        )
        XCTAssertTrue(probedMissing.isEmpty)

        // When one sibling holds a raw-bundleID placeholder, it is upgraded from
        // the valid case-variant sibling instead of being pushed to probedMissing.
        var mixedCache: [String: String] = [
            "com.apple.Safari": "Safari",
            "com.apple.safari": "com.apple.safari",
        ]
        SettingsAppMetadataPolicy.applyResolvedNames(
            [:],
            probedIDs: ["com.apple.safari"],
            activeSet: activeSet,
            into: &mixedCache,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            mixedCache,
            [
                "com.apple.Safari": "Safari",
                "com.apple.safari": "Safari",
            ]
        )
        XCTAssertTrue(probedMissing.isEmpty)
    }

    func test_applyResolvedNames_crossCaseMissingAndReinstallRecovery() {
        var cachedNames: [String: String] = [:]
        var probedMissing: Set<String> = []
        let activeSet: Set<String> = ["com.missing.App", "com.missing.app"]

        // Probing one casing with only a raw-bundleID placeholder records both
        // active variants as probed-missing without poisoning cachedNames.
        SettingsAppMetadataPolicy.applyResolvedNames(
            ["COM.MISSING.APP": "com.missing.App"],
            probedIDs: ["com.missing.App"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertTrue(cachedNames.isEmpty)
        XCTAssertEqual(probedMissing, ["com.missing.App", "com.missing.app"])

        // Later resolving a real name under a different casing populates both
        // active keys and clears probedMissingIDs.
        SettingsAppMetadataPolicy.applyResolvedNames(
            ["COM.MISSING.APP": "  Recovered App \n"],
            probedIDs: ["com.missing.app"],
            activeSet: activeSet,
            into: &cachedNames,
            probedMissingIDs: &probedMissing
        )

        XCTAssertEqual(
            cachedNames,
            [
                "com.missing.App": "Recovered App",
                "com.missing.app": "Recovered App",
            ]
        )
        XCTAssertTrue(probedMissing.isEmpty)
    }

    // MARK: - Bug 424-1: Cross-case resolution across all SettingsAppMetadataPolicy helpers

    func test_pendingNameProbeBundleIDs_resolvesCrossCaseSnapshotCacheAndProbedMissing() {
        let pending = SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
            activeIDs: [
                "com.snap.App",
                "com.cache.App",
                "com.missing.App",
                "com.placeholder.App",
                "com.needs.Probe",
            ],
            snapshotNames: [
                "COM.SNAP.APP": "Snapshot App",
                "COM.PLACEHOLDER.APP": "com.placeholder.app",
            ],
            cachedNames: [
                "  com.cache.app \n": "Cached App",
                "com.placeholder.app": "   ",
            ],
            probedMissingIDs: [
                "  COM.MISSING.APP\t",
            ]
        )

        XCTAssertEqual(pending, ["com.needs.Probe", "com.placeholder.App"])
    }

    func test_sortedActionBundleIDs_resolvesCrossCaseNamesWithExactFirstPriorityAndPlaceholderRejection() {
        let cachedNames: [String: String] = [
            // Exact key should beat case-variant key.
            "com.alpha.Exact": "Zeta Exact",
            "COM.ALPHA.EXACT": "Alpha Variant",
            // Cross-case match when exact key is absent.
            "COM.BETA.CROSS": "Bravo App",
            // Cross-case raw-bundleID placeholder must be rejected (falls back to bundleID).
            "COM.GAMMA.RAW": "com.gamma.raw",
        ]

        let sorted = SettingsAppMetadataPolicy.sortedActionBundleIDs(
            ["com.alpha.Exact", "com.beta.Cross", "com.gamma.Raw"],
            cachedNames: cachedNames
        )

        // Expected display labels:
        // - com.beta.Cross -> "Bravo App"
        // - com.gamma.Raw  -> "com.gamma.Raw" (raw placeholder rejected)
        // - com.alpha.Exact -> "Zeta Exact" (exact key wins over "Alpha Variant")
        XCTAssertEqual(sorted, ["com.beta.Cross", "com.gamma.Raw", "com.alpha.Exact"])
    }

    func test_displayNameOrFallback_resolvesCrossCaseWithExactFirstPriorityAndRejectsRawPlaceholders() {
        // Exact match takes priority over case-variant match.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.apple.Safari",
                cachedNames: [
                    "com.apple.Safari": "Safari Exact",
                    "com.apple.safari": "Safari Lower",
                ],
                fallback: "Fallback"
            ),
            "Safari Exact"
        )

        // Exact key holding a raw-bundleID placeholder falls through to a valid case-variant entry.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "  com.apple.Safari \n",
                cachedNames: [
                    "com.apple.Safari": "COM.APPLE.SAFARI",
                    "com.apple.safari": "  Safari Variant  ",
                ],
                fallback: "Fallback"
            ),
            "Safari Variant"
        )

        // Cross-case match when exact key is absent.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.apple.Notes",
                cachedNames: ["COM.APPLE.NOTES": "Notes"],
                fallback: "Fallback Notes"
            ),
            "Notes"
        )

        // Cross-case raw-bundleID placeholder is rejected and falls back to valid fallback.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "com.example.Tool",
                cachedNames: ["COM.EXAMPLE.TOOL": "com.example.tool"],
                fallback: "  Example Tool "
            ),
            "Example Tool"
        )

        // When both cross-case cache and fallback are raw bundle IDs, returns trimmed bundleID.
        XCTAssertEqual(
            SettingsAppMetadataPolicy.displayNameOrFallback(
                forBundleID: "  com.example.Tool  ",
                cachedNames: ["COM.EXAMPLE.TOOL": "COM.EXAMPLE.TOOL"],
                fallback: "com.example.tool"
            ),
            "com.example.Tool"
        )
    }

    func test_shouldProbeSingleAppChip_comparesResolvedBundleIDCaseInsensitively() {
        // Case-variant resolvedBundleID with valid name + cached icon does not re-probe.
        XCTAssertFalse(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "  com.apple.Safari \n",
                resolvedBundleID: " COM.APPLE.SAFARI ",
                resolvedName: "Safari",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )

        // Case-variant resolvedBundleID already probed missing stays suppressed.
        XCTAssertFalse(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.missing.App",
                resolvedBundleID: "COM.MISSING.APP",
                resolvedName: nil,
                hasCachedIcon: false,
                isProbedMissing: true
            )
        )

        // Case-variant resolvedBundleID still re-probes when name is a raw-bundleID placeholder or icon is missing.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.safari",
                resolvedName: "COM.APPLE.SAFARI",
                hasCachedIcon: true,
                isProbedMissing: false
            )
        )
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "com.apple.safari",
                resolvedName: "Safari",
                hasCachedIcon: false,
                isProbedMissing: false
            )
        )

        // Mismatched or blank resolvedBundleID always probes even if isProbedMissing is true.
        XCTAssertTrue(
            SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: "com.apple.Safari",
                resolvedBundleID: "   ",
                resolvedName: "Safari",
                hasCachedIcon: true,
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
    }

    // MARK: - Bug 424-2: NSWorkspaceArcRuntime liveRunningBundleIDKeys & containsBundleID

    func test_liveRunningBundleIDKeysAndContainsBundleID_handlesCaseWhitespaceAndExclusions() {
        let candidates: [LiveCandidate] = [
            LiveCandidate(bundleIdentifier: "com.apple.Safari", processIdentifier: 1001, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "  com.Example.MenuBar \n", processIdentifier: 1002, isTerminated: false, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: "com.example.Prohibited", processIdentifier: 1003, isTerminated: false, activationPolicy: .prohibited),
            LiveCandidate(bundleIdentifier: "com.example.ZeroPID", processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "com.example.NegativePID", processIdentifier: -15, isTerminated: false, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: "com.example.TerminatedRegular", processIdentifier: 1004, isTerminated: true, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "com.example.TerminatedAccessory", processIdentifier: 1005, isTerminated: true, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: nil, processIdentifier: 1006, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "", processIdentifier: 1007, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "   \t\n ", processIdentifier: 1008, isTerminated: false, activationPolicy: .accessory),
            // Bundle with both prohibited helper and live regular instance must be included.
            LiveCandidate(bundleIdentifier: "com.example.Mixed", processIdentifier: 1009, isTerminated: false, activationPolicy: .prohibited),
            LiveCandidate(bundleIdentifier: "\tCOM.EXAMPLE.MIXED ", processIdentifier: 1010, isTerminated: false, activationPolicy: .regular),
        ]

        let keys = NSWorkspaceArcRuntime.liveRunningBundleIDKeys(from: candidates)
        XCTAssertEqual(
            keys,
            Set([
                "com.apple.safari",
                "com.example.menubar",
                "com.example.mixed",
            ])
        )

        // Exact, case-variant, and whitespace-padded queries all match.
        for matching in [
            "com.apple.Safari",
            "com.apple.safari",
            "COM.APPLE.SAFARI",
            "  com.Apple.safari\n",
            "com.example.menubar",
            "\tCOM.EXAMPLE.MENUBAR  ",
            "com.example.Mixed",
        ] {
            XCTAssertTrue(
                NSWorkspaceArcRuntime.containsBundleID(matching, inNormalizedKeys: keys),
                "Expected \(matching.debugDescription) to match normalized keys"
            )
        }

        // Excluded processes and blank queries return false.
        for nonMatching in [
            "",
            "   \t\n ",
            "com.example.Prohibited",
            "com.example.ZeroPID",
            "com.example.NegativePID",
            "com.example.TerminatedRegular",
            "com.example.TerminatedAccessory",
            "com.apple.Notes",
        ] {
            XCTAssertFalse(
                NSWorkspaceArcRuntime.containsBundleID(nonMatching, inNormalizedKeys: keys),
                "Expected \(nonMatching.debugDescription) not to match normalized keys"
            )
        }
    }

    func test_haloLiveRunningBundleIDKeys_emptyAndLiveFinderCaseVariants() {
        XCTAssertTrue(NSRunningApplication.haloLiveRunningBundleIDKeys(from: []).isEmpty)

        if NSRunningApplication.haloLiveInstance(forBundleID: "com.apple.finder") != nil {
            let liveKeys = NSRunningApplication.haloLiveRunningBundleIDKeys()
            for variant in ["com.apple.finder", "com.apple.Finder", "COM.APPLE.FINDER", "  com.apple.Finder\n"] {
                XCTAssertTrue(
                    NSWorkspaceArcRuntime.containsBundleID(variant, inNormalizedKeys: liveKeys),
                    "Expected live Finder keys to match \(variant.debugDescription)"
                )
            }
        }
    }

    // MARK: - Bug 424-2: NSWorkspaceArcRuntime removingBundleID

    func test_removingBundleID_removesAllCaseAndWhitespaceVariantsWhilePreservingSiblings() {
        let initial: Set<String> = [
            "com.apple.Safari",
            "com.apple.safari",
            "  COM.APPLE.SAFARI \n",
            "com.apple.Notes",
            "com.apple.finder",
            "   ",
        ]

        let afterRemoval = NSWorkspaceArcRuntime.removingBundleID(
            "  com.Apple.SAFARI\t",
            from: initial
        )

        XCTAssertEqual(
            afterRemoval,
            Set([
                "com.apple.Notes",
                "com.apple.finder",
                "   ",
            ])
        )

        // Blank or whitespace-only target is a safe no-op (preserves all entries including blanks).
        for blank in ["", " ", "  \t\n "] {
            XCTAssertEqual(
                NSWorkspaceArcRuntime.removingBundleID(blank, from: initial),
                initial
            )
        }
    }
}
