import XCTest
@testable import HaloCore

final class Wave179WheelWarmupAndDockOrderTests: XCTestCase {
    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.66) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    private func resolvedSlot(
        index: Int,
        bundleID: String?,
        color: IdentityColor = IdentityConflictResolver.neutral
    ) -> WheelResolvedSlot {
        WheelResolvedSlot(
            index: index,
            app: bundleID.map { AppRef(bundleID: $0, name: $0) },
            isPinned: false,
            identityColor: color,
            hasCandidateColor: color.chroma > 0
        )
    }

    // MARK: - WheelSlotColorWarmupPolicy.resolvedColorUpdates

    func test_colorWarmup_resolvedColorUpdates_matchesCaseInsensitiveAndTrimmedAndRejectsBlanks() {
        let neutral = IdentityConflictResolver.neutral
        let blue = color(hue: 220)
        let green = color(hue: 145)
        let red = color(hue: 25)

        let currentSlots: [WheelSlotColorWarmupPolicy.SlotColorState] = [
            // Case-variant + whitespace-padded match, color changed -> MUST UPDATE
            .init(slotID: 0, bundleID: "  com.apple.safari \n", identityColor: neutral),
            // Case-variant match, color unchanged -> MUST SKIP
            .init(slotID: 1, bundleID: "COM.APPLE.NOTES", identityColor: green),
            // Blank current vs blank refreshed -> MUST NEVER MATCH
            .init(slotID: 2, bundleID: "   ", identityColor: neutral),
            // Empty current vs empty refreshed -> MUST NEVER MATCH
            .init(slotID: 3, bundleID: "", identityColor: neutral),
            // Different bundleID -> MUST SKIP
            .init(slotID: 4, bundleID: "com.apple.Mail", identityColor: neutral),
            // Uppercase refreshed vs lowercase current, color changed -> MUST UPDATE
            .init(slotID: 5, bundleID: "com.apple.terminal", identityColor: neutral),
        ]

        let refreshed = WheelSlotSnapshot(
            configuredSlotCount: 6,
            slots: [
                resolvedSlot(index: 0, bundleID: "com.apple.Safari", color: blue),
                resolvedSlot(index: 1, bundleID: " com.apple.Notes ", color: green),
                resolvedSlot(index: 2, bundleID: "\t\n", color: red),
                resolvedSlot(index: 3, bundleID: "", color: red),
                resolvedSlot(index: 4, bundleID: "com.apple.Calendar", color: red),
                resolvedSlot(index: 5, bundleID: "  COM.APPLE.TERMINAL  ", color: red),
            ]
        )

        let updates = WheelSlotColorWarmupPolicy.resolvedColorUpdates(
            currentSlots: currentSlots,
            refreshedSnapshot: refreshed
        )

        XCTAssertEqual(updates, [
            0: blue,
            5: red,
        ])
    }

    // MARK: - WheelSlotNameWarmupPolicy.resolvedCachedName

    func test_nameWarmup_resolvedCachedName_prefersExactThenDeterministicCaseInsensitiveFallback() {
        // Exact trimmed key beats case-variant key within the same dictionary.
        let exactWins = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: " com.apple.Safari ",
            nameCache: [
                "com.apple.Safari": "Exact Safari",
                "com.apple.safari": "Lower Safari",
                "COM.APPLE.SAFARI": "Upper Safari",
            ],
            runningNames: [:],
            usageNames: [:]
        )
        XCTAssertEqual(exactWins, "Exact Safari")

        // When exact key misses, deterministic fallback picks sorted trimmed key ("COM.APPLE.SAFARI" < "com.apple.Safari" < "com.apple.safari").
        let deterministicFallback = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: "Com.Apple.Safari",
            nameCache: [
                "com.apple.safari": "Lower Safari",
                "com.apple.Safari": "Mixed Safari",
                "COM.APPLE.SAFARI": "Upper Safari",
            ],
            runningNames: [:],
            usageNames: [:]
        )
        XCTAssertEqual(deterministicFallback, "Upper Safari")

        // When exact key misses and both clean and whitespace-padded forms exist for the same winning case-variant trimmed key,
        // the clean unpadded key wins over the whitespace-padded key (matching mergeNormalizedNames).
        let cleanBeatsPaddedCaseVariant = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: "Com.Apple.Safari",
            nameCache: [
                "  com.apple.Safari  ": "Padded Safari",
                "com.apple.Safari": "Clean Safari",
            ],
            runningNames: [:],
            usageNames: [:]
        )
        XCTAssertEqual(cleanBeatsPaddedCaseVariant, "Clean Safari")

        // When exact key holds only a raw-bundleID or blank placeholder, falls back to valid case-variant in same layer before lower layers.
        let placeholderExactFallsBackInLayer = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: "com.apple.Safari",
            nameCache: [
                "com.apple.Safari": "com.apple.safari",
                "  com.apple.safari  ": "  Cached Safari  ",
            ],
            runningNames: ["com.apple.Safari": "Running Safari"],
            usageNames: ["com.apple.Safari": "Usage Safari"]
        )
        XCTAssertEqual(placeholderExactFallsBackInLayer, "Cached Safari")

        // When nameCache only has placeholders/blanks across all casings, falls through to runningNames case-insensitively.
        let fallsThroughToRunning = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: "com.apple.Notes",
            nameCache: [
                "com.apple.Notes": "   ",
                "com.apple.notes": "COM.APPLE.NOTES",
            ],
            runningNames: [
                "COM.APPLE.NOTES": "  Notes Running ",
            ],
            usageNames: [
                "com.apple.Notes": "Notes Usage",
            ]
        )
        XCTAssertEqual(fallsThroughToRunning, "Notes Running")

        // When nameCache and runningNames miss or hold placeholders, falls through to usageNames case-insensitively.
        let fallsThroughToUsage = WheelSlotNameWarmupPolicy.resolvedCachedName(
            for: "com.apple.Mail",
            nameCache: ["com.apple.mail": "com.apple.Mail"],
            runningNames: ["COM.APPLE.MAIL": "\t"],
            usageNames: [" com.apple.mail ": "  Mail Usage "]
        )
        XCTAssertEqual(fallsThroughToUsage, "Mail Usage")
    }

    // MARK: - WheelSlotNameWarmupPolicy.resolvedNameUpdates

    func test_nameWarmup_resolvedNameUpdates_matchesExactFirstThenCaseInsensitiveAndSkipsPlaceholders() {
        let currentSlots: [WheelSlotNameWarmupPolicy.SlotNameState] = [
            // Exact key beats case-variant key
            .init(slotID: 0, bundleID: "com.apple.Safari", appName: "com.apple.Safari"),
            // Exact key holds placeholder -> falls back to valid case-variant key
            .init(slotID: 1, bundleID: "com.apple.Notes", appName: "com.apple.Notes"),
            // Exact key missing -> falls back deterministically to sorted case-variant key
            .init(slotID: 2, bundleID: " com.apple.Mail ", appName: nil),
            // Already matches resolved case-variant name -> skipped
            .init(slotID: 3, bundleID: "com.apple.Terminal", appName: "Terminal"),
            // Only placeholder under another casing -> skipped
            .init(slotID: 4, bundleID: "com.apple.Music", appName: "Music"),
            // Blank slot bundleID -> skipped
            .init(slotID: 5, bundleID: "   ", appName: nil),
        ]

        let resolvedNames: [String: String] = [
            "com.apple.Safari": "Safari Exact",
            "com.apple.safari": "Safari Lower",
            "com.apple.Notes": "com.apple.notes",
            "COM.APPLE.NOTES": "  Notes  ",
            "com.apple.mail": "Mail Lower",
            "COM.APPLE.MAIL": "Mail Upper",
            "com.apple.terminal": "Terminal",
            "com.apple.music": "COM.APPLE.MUSIC",
            "  ": "Should Never Match",
        ]

        let updates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSlots,
            resolvedNames: resolvedNames
        )

        XCTAssertEqual(updates, [
            0: "Safari Exact",
            1: "Notes",
            2: "Mail Upper",
        ])
    }

    // MARK: - WheelSlotNameWarmupPolicy.mergeNormalizedNames & hasNewNormalizedName

    func test_nameWarmup_mergeDoesNotDuplicateCaseVariantsAndUpgradesStaleCasePlaceholdersCleanly() {
        var cache: [String: String] = [
            "com.apple.Safari": "Safari",
            "com.apple.notes": "com.apple.notes",
            "COM.APPLE.NOTES": "   ",
            " com.apple.mail ": "COM.APPLE.MAIL",
        ]

        // 1. Incoming has only another casing of already-valid Safari -> no-op, no duplicate key inserted.
        let duplicateCasingIncoming = [
            "com.apple.safari": "Safari Lower",
            "COM.APPLE.SAFARI": "Safari Upper",
        ]
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: duplicateCasingIncoming,
                cachedNames: cache
            )
        )
        let didMutate1 = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            duplicateCasingIncoming,
            into: &cache
        )
        XCTAssertFalse(didMutate1)
        XCTAssertEqual(cache["com.apple.Safari"], "Safari")
        XCTAssertNil(cache["com.apple.safari"])
        XCTAssertNil(cache["COM.APPLE.SAFARI"])

        // 2. Incoming upgrades stale case-variant placeholders for Notes & Mail and removes all stale duplicate keys.
        let upgradeIncoming = [
            "com.apple.safari": "Ignored Duplicate",
            "com.apple.Notes": "  Notes  ",
            "com.apple.Mail": " Mail ",
            "com.apple.Terminal": "Terminal",
            "com.apple.terminal": "Terminal Duplicate",
        ]
        XCTAssertTrue(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: upgradeIncoming,
                cachedNames: cache
            )
        )
        let didMutate2 = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            upgradeIncoming,
            into: &cache
        )
        XCTAssertTrue(didMutate2)
        XCTAssertEqual(cache, [
            "com.apple.Safari": "Safari",
            "com.apple.Notes": "Notes",
            "com.apple.Mail": "Mail",
            "com.apple.Terminal": "Terminal",
        ])

        // 3. Re-running with any casing is idempotent and consistent with hasNewNormalizedName.
        let repeatIncoming = [
            "com.apple.notes": "Notes Alt",
            "COM.APPLE.MAIL": "Mail Alt",
            "com.apple.terminal": "Terminal Alt",
        ]
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: repeatIncoming,
                cachedNames: cache
            )
        )
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.mergeNormalizedNames(repeatIncoming, into: &cache)
        )
        XCTAssertEqual(cache.count, 4)
    }

    func test_nameWarmup_hasNewNormalizedName_staysConsistentWithMergeAcrossMatrix() {
        let scenarios: [(label: String, cache: [String: String], incoming: [String: String], expectedChanged: Bool)] = [
            (
                "empty incoming",
                ["com.apple.Safari": "Safari"],
                [:],
                false
            ),
            (
                "existing valid under mixed case, incoming lowercase",
                ["com.apple.Safari": "Safari"],
                ["com.apple.safari": "Safari"],
                false
            ),
            (
                "existing valid under lowercase, incoming uppercase",
                ["com.apple.safari": "Safari"],
                ["COM.APPLE.SAFARI": "Safari"],
                false
            ),
            (
                "existing valid under padded key, incoming trimmed",
                [" com.apple.safari ": "Safari"],
                ["com.apple.Safari": "Safari"],
                false
            ),
            (
                "existing valid plus stale case-variant placeholder, incoming valid",
                ["com.apple.Safari": "Safari", "com.apple.safari": "com.apple.safari"],
                ["com.apple.safari": "Safari"],
                false
            ),
            (
                "existing placeholder under lowercase, incoming valid mixed case",
                ["com.apple.safari": "com.apple.safari"],
                ["com.apple.Safari": "Safari"],
                true
            ),
            (
                "existing blank under uppercase, incoming valid lowercase",
                ["COM.APPLE.SAFARI": " \n\t "],
                ["com.apple.safari": "Safari"],
                true
            ),
            (
                "only incoming placeholders and blanks",
                [:],
                ["com.apple.Safari": "com.apple.safari", "com.apple.Notes": "   ", " ": "Ghost"],
                false
            ),
            (
                "mix of cached variant and one genuinely new app",
                ["com.apple.Safari": "Safari"],
                ["com.apple.safari": "Safari Alt", "com.apple.Notes": "Notes"],
                true
            ),
        ]

        for scenario in scenarios {
            let predicted = WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: scenario.incoming,
                cachedNames: scenario.cache
            )
            var mutatedCache = scenario.cache
            let actualChanged = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
                scenario.incoming,
                into: &mutatedCache
            )
            XCTAssertEqual(predicted, scenario.expectedChanged, "predicted mismatch for: \(scenario.label)")
            XCTAssertEqual(actualChanged, scenario.expectedChanged, "merge return mismatch for: \(scenario.label)")
            XCTAssertEqual(predicted, actualChanged, "hasNewNormalizedName must equal mergeNormalizedNames for: \(scenario.label)")
            XCTAssertEqual(mutatedCache != scenario.cache, actualChanged, "actual cache mutation must match return value for: \(scenario.label)")
        }
    }

    func test_nameWarmup_hasNewNormalizedName_closureChecksLowercaseAndSiblingCasings() {
        let lowerCached: Set<String> = ["com.apple.safari"]
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: ["com.apple.Safari": "Safari"],
                hasCachedName: { lowerCached.contains($0) }
            )
        )

        let mixedCached: Set<String> = ["com.apple.Safari"]
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    "com.apple.Safari": "com.apple.Safari",
                    "com.apple.safari": "Safari",
                ],
                hasCachedName: { mixedCached.contains($0) }
            )
        )
        XCTAssertTrue(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    "com.apple.Safari": "Safari",
                    "com.apple.Notes": "Notes",
                ],
                hasCachedName: { mixedCached.contains($0) }
            )
        )

        // Whitespace-duplicate sibling keys invoke the closure at most once per unique sibling.
        var queriedKeys: [String] = []
        XCTAssertTrue(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    "  com.apple.Safari  ": "com.apple.Safari",
                    "\tcom.apple.Safari\n": "com.apple.Safari",
                    "com.apple.safari": "Safari",
                ],
                hasCachedName: { key in
                    queriedKeys.append(key)
                    return false
                }
            )
        )
        XCTAssertEqual(queriedKeys, ["com.apple.safari", "com.apple.Safari"])
    }

    // MARK: - RunningDockOrder.orderedBundleIDs

    func test_runningDockOrder_deduplicatesAllBundleIDsCaseInsensitivelyPreservingFirstCasingAndEarliestDate() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let t2 = Date(timeIntervalSince1970: 3_000)
        let nanDate = Date(timeIntervalSinceReferenceDate: .nan)

        let ordered = RunningDockOrder.orderedBundleIDs(from: [
            // First-seen canonical casing "com.apple.Safari" with later date t2,
            // followed by lowercase duplicate with earliest date t0 -> keeps "com.apple.Safari" at t0.
            (bundleID: "com.apple.Safari", launchDate: t2),
            (bundleID: "  com.apple.Notes  ", launchDate: t1),
            (bundleID: "com.apple.safari", launchDate: t0),
            (bundleID: "COM.APPLE.SAFARI", launchDate: nil),
            // First-seen "com.example.App" has NaN date, later case variant has valid t1 -> keeps "com.example.App" at t1.
            (bundleID: "com.example.App", launchDate: nanDate),
            (bundleID: "com.example.app", launchDate: t1),
            // First-seen "com.apple.NOTES" (already seen as "com.apple.Notes") with nil -> ignored.
            (bundleID: "COM.APPLE.NOTES", launchDate: nil),
            // Finder still pins first across case variants.
            (bundleID: "com.apple.finder", launchDate: t2),
            (bundleID: "com.apple.Finder", launchDate: t0),
        ])

        XCTAssertEqual(
            ordered,
            [
                "com.apple.finder",
                "com.apple.Safari",
                "com.apple.Notes",
                "com.example.App",
            ]
        )
    }

    // MARK: - Switcher.launchScene

    func test_launchScene_deduplicatesCaseInsensitivelyPreservingFirstSeenTrimmedCasing() async {
        let runtime = CaseRecordingRuntime(
            runningLowercased: ["com.apple.safari"],
            launchSucceedsLowercased: ["com.apple.terminal"]
        )
        let switcher = Switcher(runtime: runtime)

        let summary = await switcher.launchScene(bundleIDs: [
            "  com.apple.Safari  ",
            "com.apple.safari",
            "COM.APPLE.SAFARI",
            "com.apple.Terminal",
            " com.apple.terminal\n",
            "com.missing.Broken",
            "COM.MISSING.BROKEN",
            "   ",
        ])

        XCTAssertEqual(
            summary,
            SceneLaunchSummary(
                launched: ["com.apple.Terminal"],
                alreadyRunning: ["com.apple.Safari"],
                failed: ["com.missing.Broken"]
            )
        )
        XCTAssertEqual(
            runtime.isRunningCalls,
            ["com.apple.Safari", "com.apple.Terminal", "com.missing.Broken"]
        )
        XCTAssertEqual(
            runtime.launchAsyncCalls,
            ["com.apple.Terminal", "com.missing.Broken"]
        )
    }
}

private final class CaseRecordingRuntime: AppRuntime, @unchecked Sendable {
    private let lock = NSLock()
    private let runningLowercased: Set<String>
    private let launchSucceedsLowercased: Set<String>
    private var _isRunningCalls: [String] = []
    private var _launchAsyncCalls: [String] = []

    init(runningLowercased: Set<String>, launchSucceedsLowercased: Set<String>) {
        self.runningLowercased = runningLowercased
        self.launchSucceedsLowercased = launchSucceedsLowercased
    }

    var isRunningCalls: [String] { lock.withLock { _isRunningCalls } }
    var launchAsyncCalls: [String] { lock.withLock { _launchAsyncCalls } }

    func isRunning(bundleID: String) -> Bool {
        lock.withLock { _isRunningCalls.append(bundleID) }
        return runningLowercased.contains(bundleID.lowercased())
    }

    func activate(bundleID: String) -> Bool { true }
    func launch(bundleID: String) -> Bool { launchSucceedsLowercased.contains(bundleID.lowercased()) }

    func launchAsync(bundleID: String) async -> Bool {
        lock.withLock { _launchAsyncCalls.append(bundleID) }
        return launchSucceedsLowercased.contains(bundleID.lowercased())
    }
}
