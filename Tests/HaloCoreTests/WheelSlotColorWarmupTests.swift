import XCTest
@testable import HaloCore

final class WheelSlotColorWarmupTests: XCTestCase {
    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.66) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    private func resolvedSlot(
        index: Int,
        bundleID: String?,
        color: IdentityColor = IdentityConflictResolver.neutral,
        isPinned: Bool = false,
        hasCandidateColor: Bool = false
    ) -> WheelResolvedSlot {
        WheelResolvedSlot(
            index: index,
            app: bundleID.map { AppRef(bundleID: $0, name: $0) },
            isPinned: isPinned,
            identityColor: color,
            hasCandidateColor: hasCandidateColor
        )
    }

    func test_missingColorBundleIDs_skipsOverridesCachedEmptyAndDeduplicatesInSlotOrder() {
        let overrideColor = color(hue: 120)
        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 8,
            slots: [
                resolvedSlot(index: 0, bundleID: nil),                       // empty slot -> skip
                resolvedSlot(index: 1, bundleID: "   "),                     // blank bundleID -> skip
                resolvedSlot(index: 2, bundleID: "com.example.overridden"),  // manual override -> skip
                resolvedSlot(index: 3, bundleID: "com.example.cached"),      // already cached -> skip
                resolvedSlot(index: 4, bundleID: "com.example.coldA"),       // include #1
                resolvedSlot(index: 5, bundleID: "com.example.coldB"),       // include #2
                resolvedSlot(index: 6, bundleID: "com.example.coldA"),       // duplicate -> skip
                resolvedSlot(index: 7, bundleID: " com.example.coldC \n"),   // trimmed -> include #3
            ]
        )

        let cached: Set<String> = ["com.example.cached"]
        let overrides: [String: IdentityColor] = [
            "com.example.overridden": overrideColor,
        ]

        let missing = WheelSlotColorWarmupPolicy.missingColorBundleIDs(
            in: snapshot,
            identityOverrides: overrides,
            isCached: { cached.contains($0) }
        )

        XCTAssertEqual(
            missing,
            ["com.example.coldA", "com.example.coldB", "com.example.coldC"]
        )
    }

    func test_resolvedColorUpdates_onlyReturnsChangedMatchingBundleSlotsAndPreservesMismatched() {
        let neutral = IdentityConflictResolver.neutral
        let blue = color(hue: 220)
        let green = color(hue: 145)
        let red = color(hue: 25)
        let purple = color(hue: 290)

        let currentSlots: [WheelSlotColorWarmupPolicy.SlotColorState] = [
            // Slot 0: neutral -> blue (matching bundleID, changed) -> MUST UPDATE
            .init(slotID: 0, bundleID: "com.example.safari", identityColor: neutral),
            // Slot 1: green -> green (matching bundleID, unchanged) -> MUST SKIP
            .init(slotID: 1, bundleID: "com.example.notes", identityColor: green),
            // Slot 2: bundleID changed in refreshed snapshot -> MUST SKIP
            .init(slotID: 2, bundleID: "com.example.mail", identityColor: neutral),
            // Slot 3: empty slot in current -> MUST SKIP
            .init(slotID: 3, bundleID: nil, identityColor: neutral),
            // Slot 4: occupied in current, now empty in refreshed -> MUST SKIP
            .init(slotID: 4, bundleID: "com.example.finder", identityColor: neutral),
            // Slot 5: hue-shifted conflict update (red -> purple, matching bundleID) -> MUST UPDATE
            .init(slotID: 5, bundleID: "com.example.music", identityColor: red),
            // Slot 6: missing from refreshed snapshot -> MUST SKIP
            .init(slotID: 6, bundleID: "com.example.calendar", identityColor: neutral),
        ]

        let refreshedSnapshot = WheelSlotSnapshot(
            configuredSlotCount: 8,
            slots: [
                resolvedSlot(index: 0, bundleID: "com.example.safari", color: blue, hasCandidateColor: true),
                resolvedSlot(index: 1, bundleID: "com.example.notes", color: green, hasCandidateColor: true),
                resolvedSlot(index: 2, bundleID: "com.example.different", color: red, hasCandidateColor: true),
                resolvedSlot(index: 3, bundleID: "com.example.newapp", color: blue, hasCandidateColor: true),
                resolvedSlot(index: 4, bundleID: nil, color: neutral, hasCandidateColor: false),
                resolvedSlot(index: 5, bundleID: "com.example.music", color: purple, hasCandidateColor: true),
            ]
        )

        let updates = WheelSlotColorWarmupPolicy.resolvedColorUpdates(
            currentSlots: currentSlots,
            refreshedSnapshot: refreshedSnapshot
        )

        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(updates[0], blue)
        XCTAssertEqual(updates[5], purple)
        XCTAssertNil(updates[1])
        XCTAssertNil(updates[2])
        XCTAssertNil(updates[3])
        XCTAssertNil(updates[4])
        XCTAssertNil(updates[6])
    }

    // MARK: - WheelSlotNameWarmupPolicy

    func test_nameWarmupPolicy_resolvedCachedName_honorsPriorityAndTrimsBlankValues() {
        let nameCache = [
            "com.example.primary": "  Cached Safari  ",
            "com.example.blankCache": "   \n\t ",
            "com.example.allBlank": "   ",
        ]
        let runningNames = [
            "com.example.primary": "Running Safari",
            "com.example.blankCache": "  Running Notes \n",
            "com.example.blankRunning": "  ",
            "com.example.allBlank": "\t",
        ]
        let usageNames = [
            "com.example.primary": "Usage Safari",
            "com.example.blankCache": "Usage Notes",
            "com.example.blankRunning": "  Usage Mail  ",
            "com.example.usageOnly": " Calendar ",
            "com.example.allBlank": "\n",
        ]

        // Blank bundleID always resolves to nil.
        XCTAssertNil(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "  \n\t ",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            )
        )

        // nameCache wins over runningNames and usageNames, with trimmed key and value.
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: " com.example.primary \n",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Cached Safari"
        )

        // Blank nameCache entry falls through to runningNames.
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.example.blankCache",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Running Notes"
        )

        // Blank runningNames entry falls through to usageNames.
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.example.blankRunning",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Usage Mail"
        )

        // usageNames-only hit returns trimmed value.
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.example.usageOnly",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Calendar"
        )

        // All-blank or absent keys return nil.
        XCTAssertNil(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.example.allBlank",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            )
        )
        XCTAssertNil(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.example.unknown",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            )
        )
    }

    func test_nameWarmupPolicy_missingNameBundleIDs_skipsCachedEmptyAndDeduplicatesInSlotOrder() {
        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 8,
            slots: [
                resolvedSlot(index: 0, bundleID: nil),                      // empty slot -> skip
                resolvedSlot(index: 1, bundleID: "   \n "),                 // blank bundleID -> skip
                resolvedSlot(index: 2, bundleID: "com.example.cached"),     // already cached -> skip
                resolvedSlot(index: 3, bundleID: "com.example.coldA"),      // include #1
                resolvedSlot(index: 4, bundleID: "com.example.coldB"),      // include #2
                resolvedSlot(index: 5, bundleID: "com.example.coldA"),      // duplicate -> skip
                resolvedSlot(index: 6, bundleID: " com.example.coldC \t"),  // trimmed -> include #3
                resolvedSlot(index: 7, bundleID: " com.example.cached "),   // trimmed cached -> skip
            ]
        )

        let cached: Set<String> = ["com.example.cached"]
        let missing = WheelSlotNameWarmupPolicy.missingNameBundleIDs(
            in: snapshot,
            hasCachedName: { cached.contains($0) }
        )

        XCTAssertEqual(
            missing,
            ["com.example.coldA", "com.example.coldB", "com.example.coldC"]
        )
    }

    func test_nameWarmupPolicy_resolvedNameUpdates_onlyPatchesMatchingChangedNonEmptySlots() {
        let currentSlots: [WheelSlotNameWarmupPolicy.SlotNameState] = [
            // Slot 0: fallback bundleID -> trimmed localized name -> MUST UPDATE
            .init(slotID: 0, bundleID: "com.example.safari", appName: "com.example.safari"),
            // Slot 1: already matches trimmed resolved name -> MUST SKIP
            .init(slotID: 1, bundleID: "com.example.notes", appName: "Notes"),
            // Slot 2: missing from resolvedNames -> MUST SKIP
            .init(slotID: 2, bundleID: "com.example.missing", appName: "com.example.missing"),
            // Slot 3: empty slot (nil bundleID) -> MUST SKIP
            .init(slotID: 3, bundleID: nil, appName: nil),
            // Slot 4: blank bundleID -> MUST SKIP
            .init(slotID: 4, bundleID: "   ", appName: "Old"),
            // Slot 5: blank resolved name -> MUST SKIP
            .init(slotID: 5, bundleID: "com.example.blank", appName: "com.example.blank"),
            // Slot 6: nil current appName -> valid resolved name -> MUST UPDATE
            .init(slotID: 6, bundleID: "com.example.music", appName: nil),
            // Slot 7: padded bundleID -> changed resolved name -> MUST UPDATE
            .init(slotID: 7, bundleID: " com.example.mail ", appName: "Old Mail"),
        ]

        let resolvedNames: [String: String] = [
            "com.example.safari": "  Safari  ",
            "com.example.notes": " Notes \n",
            "com.example.blank": "  \t\n ",
            "com.example.music": "Music",
            "com.example.mail": "Mail",
        ]

        let updates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSlots,
            resolvedNames: resolvedNames
        )

        XCTAssertEqual(updates.count, 3)
        XCTAssertEqual(updates[0], "Safari")
        XCTAssertEqual(updates[6], "Music")
        XCTAssertEqual(updates[7], "Mail")
        XCTAssertNil(updates[1])
        XCTAssertNil(updates[2])
        XCTAssertNil(updates[3])
        XCTAssertNil(updates[4])
        XCTAssertNil(updates[5])
    }

    func test_nameWarmupPolicy_fallbackBundleIDSlots_detectsMissingDeduplicatesAndPatchesOnlyStillMatchingSlots() {
        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 6,
            slots: [
                WheelResolvedSlot(
                    index: 0,
                    app: AppRef(bundleID: "com.apple.Safari", name: "com.apple.Safari"),
                    isPinned: true,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 1,
                    app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
                    isPinned: true,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 2,
                    app: AppRef(bundleID: " com.apple.Safari ", name: "com.apple.Safari"),
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 3,
                    app: AppRef(bundleID: "com.apple.mail", name: "com.apple.mail"),
                    isPinned: true,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 4,
                    app: nil,
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 5,
                    app: AppRef(bundleID: " com.apple.Terminal\n", name: "com.apple.Terminal"),
                    isPinned: true,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
            ]
        )

        let cached: Set<String> = ["com.apple.Notes"]
        let missing = WheelSlotNameWarmupPolicy.missingNameBundleIDs(
            in: snapshot,
            hasCachedName: { cached.contains($0) }
        )
        XCTAssertEqual(
            missing,
            ["com.apple.Safari", "com.apple.mail", "com.apple.Terminal"]
        )

        // Simulate slot 3 changing to a different app before warmup completes,
        // while slots 0 and 2 still hold fallback `appName == bundleID`.
        let currentSlots: [WheelSlotNameWarmupPolicy.SlotNameState] = [
            .init(slotID: 0, bundleID: "com.apple.Safari", appName: "com.apple.Safari"),
            .init(slotID: 1, bundleID: "com.apple.Notes", appName: "Notes"),
            .init(slotID: 2, bundleID: " com.apple.Safari ", appName: "com.apple.Safari"),
            .init(slotID: 3, bundleID: "com.apple.Calendar", appName: "Calendar"),
            .init(slotID: 4, bundleID: nil, appName: nil),
            .init(slotID: 5, bundleID: "com.apple.Terminal", appName: "com.apple.Terminal"),
        ]
        let resolvedNames: [String: String] = [
            "com.apple.Safari": "  Safari  ",
            "com.apple.mail": "Mail",
            "com.apple.Terminal": "  Terminal\n",
        ]

        let updates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSlots,
            resolvedNames: resolvedNames
        )

        XCTAssertEqual(updates, [
            0: "Safari",
            2: "Safari",
            5: "Terminal",
        ])
        XCTAssertNil(updates[1])
        XCTAssertNil(updates[3])
        XCTAssertNil(updates[4])
    }

    func test_nameWarmupPolicy_normalizedDisplayName_rejectsBlankAndRawBundleIDPlaceholders() {
        // Blank key or nil/blank candidate values -> nil
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("Safari", for: ""))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("Safari", for: "  \n\t "))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName(nil, for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("", for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("  \n\t ", for: "com.apple.Safari"))

        // Exact, whitespace-padded, and case-variant raw bundleID placeholders -> nil
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("com.apple.Safari", for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("  com.apple.Safari \n", for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("com.apple.Safari", for: " com.apple.Safari\t"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("\tcom.apple.Safari ", for: " com.apple.Safari\n"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("com.apple.safari", for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("COM.APPLE.SAFARI", for: "com.apple.Safari"))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("  Com.Apple.SAFARI \n", for: " com.apple.Safari "))

        // Normal localized names (trimmed and CJK) -> accepted
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.normalizedDisplayName("  Safari  ", for: " com.apple.Safari "),
            "Safari"
        )
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.normalizedDisplayName(" 微信 \n", for: "com.tencent.xinWeChat"),
            "微信"
        )
    }

    func test_nameWarmupPolicy_resolvedCachedName_skipsRawBundleIDPlaceholderAndFallsThrough() {
        let nameCache = [
            "com.apple.Safari": "  com.apple.Safari  ",
            "com.apple.Notes": "com.apple.Notes",
            "com.apple.Mail": "com.apple.Mail",
        ]
        let runningNames = [
            "com.apple.Safari": "  Safari  ",
            "com.apple.Notes": " \tcom.apple.Notes\n ",
            "com.apple.Mail": "com.apple.Mail",
        ]
        let usageNames = [
            "com.apple.Safari": "Usage Safari",
            "com.apple.Notes": " Notes ",
            "com.apple.Mail": " com.apple.Mail ",
        ]

        // nameCache placeholder -> falls through to runningNames
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.apple.Safari",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Safari"
        )

        // nameCache + runningNames placeholders -> falls through to usageNames
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: " com.apple.Notes ",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            ),
            "Notes"
        )

        // All layers hold placeholders -> nil
        XCTAssertNil(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: "com.apple.Mail",
                nameCache: nameCache,
                runningNames: runningNames,
                usageNames: usageNames
            )
        )
    }

    func test_nameWarmupPolicy_resolvedNameUpdates_ignoresRawBundleIDPlaceholdersAndPreservesRealNames() {
        let currentSlots: [WheelSlotNameWarmupPolicy.SlotNameState] = [
            // Existing localized name must not be overwritten by a raw bundleID placeholder
            .init(slotID: 0, bundleID: "com.apple.Safari", appName: "Safari"),
            // Nil appName must not be populated with a raw bundleID placeholder
            .init(slotID: 1, bundleID: " com.apple.Safari ", appName: nil),
            // Exact unpadded placeholder also ignored
            .init(slotID: 2, bundleID: "com.apple.Mail", appName: "Mail"),
            // Real localized name still patches placeholder slot
            .init(slotID: 3, bundleID: "com.apple.Notes", appName: "com.apple.Notes"),
        ]

        let resolvedNames: [String: String] = [
            "com.apple.Safari": " com.apple.Safari ",
            "com.apple.Mail": "com.apple.Mail",
            "com.apple.Notes": "  Notes  ",
        ]

        let updates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSlots,
            resolvedNames: resolvedNames
        )

        XCTAssertEqual(updates, [3: "Notes"])
        XCTAssertNil(updates[0])
        XCTAssertNil(updates[1])
        XCTAssertNil(updates[2])
    }

    func test_nameWarmupPolicy_hasNewNormalizedName_rejectsPlaceholdersBlanksAndCachedKeys() {
        let cached: Set<String> = ["com.apple.Safari", "com.apple.Notes"]

        // Raw bundleID placeholders, padded placeholders, blank keys, blank values, and already-cached keys -> false.
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    "com.apple.Mail": "com.apple.Mail",
                    " com.apple.Calendar ": "  com.apple.Calendar\n",
                    "com.apple.Terminal": "   \t\n ",
                    "   ": "Finder",
                    "com.apple.Safari": "Safari",
                    " com.apple.Notes\n": "  Notes  ",
                ],
                hasCachedName: { cached.contains($0) }
            )
        )

        // Empty dictionary -> false.
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [:],
                hasCachedName: { cached.contains($0) }
            )
        )

        // At least one uncached key with a valid trimmed localized name -> true.
        XCTAssertTrue(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    "com.apple.Safari": "Safari",
                    "com.apple.Mail": "com.apple.Mail",
                    " com.apple.Music \n": "  Music  ",
                ],
                hasCachedName: { cached.contains($0) }
            )
        )
    }

    func test_nameWarmupPolicy_mergeNormalizedNames_upgradesPlaceholdersPreservesValidAndReportsChanges() {
        var cache: [String: String] = [
            "com.apple.Safari": "Safari",
            "com.apple.Mail": "com.apple.Mail",
            "com.apple.Notes": "  \t ",
        ]

        // Incoming containing only placeholders, blanks, or keys that already have valid names -> false, cache unchanged.
        let noChange = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            [
                "com.apple.Safari": "Safari Technology Preview",
                "com.apple.Calendar": "com.apple.Calendar",
                " com.apple.Music ": "  com.apple.Music\n",
                "com.apple.Terminal": "   ",
                "  ": "Ghost",
            ],
            into: &cache
        )
        XCTAssertFalse(noChange)
        XCTAssertEqual(cache, [
            "com.apple.Safari": "Safari",
            "com.apple.Mail": "com.apple.Mail",
            "com.apple.Notes": "  \t ",
        ])

        // Incoming upgrades existing placeholder & blank entries, inserts new trimmed keys, and still preserves valid cached names.
        let didChange = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            [
                "com.apple.Safari": "Should Not Overwrite",
                " com.apple.Mail\n": "  Mail  ",
                "com.apple.Notes": " Notes ",
                " com.apple.Finder ": " Finder \n",
                "com.apple.Calendar": "com.apple.Calendar",
            ],
            into: &cache
        )
        XCTAssertTrue(didChange)
        XCTAssertEqual(cache, [
            "com.apple.Safari": "Safari",
            "com.apple.Mail": "Mail",
            "com.apple.Notes": "Notes",
            "com.apple.Finder": "Finder",
        ])

        // Re-running with the same incoming payload reports false (idempotent).
        let secondRun = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            [
                "com.apple.Mail": "Mail",
                "com.apple.Notes": "Notes",
                "com.apple.Finder": "Finder",
            ],
            into: &cache
        )
        XCTAssertFalse(secondRun)
    }

    func test_nameWarmupPolicy_caseVariantRawBundleIDPlaceholders_rejectedAndUpgradedAcrossAllHelpers() {
        let bundleID = "com.example.App"

        // 1. normalizedDisplayName rejects lowercase/uppercase/mixed-case raw bundleIDs.
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("com.example.app", for: bundleID))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("COM.EXAMPLE.APP", for: bundleID))
        XCTAssertNil(WheelSlotNameWarmupPolicy.normalizedDisplayName("  Com.Example.App \n", for: " \(bundleID) "))
        XCTAssertEqual(WheelSlotNameWarmupPolicy.normalizedDisplayName("  Example App  ", for: bundleID), "Example App")

        // 2. resolvedCachedName skips case-variant placeholders across layers.
        XCTAssertEqual(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: bundleID,
                nameCache: [bundleID: "com.example.app"],
                runningNames: [bundleID: "COM.EXAMPLE.APP"],
                usageNames: [bundleID: "  Example App  "]
            ),
            "Example App"
        )
        XCTAssertNil(
            WheelSlotNameWarmupPolicy.resolvedCachedName(
                for: bundleID,
                nameCache: [bundleID: "com.example.app"],
                runningNames: [bundleID: "COM.EXAMPLE.APP"],
                usageNames: [bundleID: " Com.Example.App "]
            )
        )

        // 3. resolvedNameUpdates ignores case-variant placeholders and upgrades existing case-variant slots.
        let currentSlots: [WheelSlotNameWarmupPolicy.SlotNameState] = [
            .init(slotID: 0, bundleID: bundleID, appName: "Example App"),
            .init(slotID: 1, bundleID: "com.example.Beta", appName: "com.example.beta"),
            .init(slotID: 2, bundleID: "com.example.Gamma", appName: "COM.EXAMPLE.GAMMA"),
            .init(slotID: 3, bundleID: "com.example.Delta", appName: nil),
        ]
        let updates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSlots,
            resolvedNames: [
                bundleID: "COM.EXAMPLE.APP",
                "com.example.Beta": "  Beta  ",
                "com.example.Gamma": "Gamma",
                "com.example.Delta": "com.example.delta",
            ]
        )
        XCTAssertEqual(updates, [1: "Beta", 2: "Gamma"])
        XCTAssertNil(updates[0])
        XCTAssertNil(updates[3])

        // 4. hasNewNormalizedName ignores case-variant placeholders.
        XCTAssertFalse(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    bundleID: "com.example.app",
                    "com.example.Beta": "COM.EXAMPLE.BETA",
                ],
                hasCachedName: { _ in false }
            )
        )
        XCTAssertTrue(
            WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: [
                    bundleID: "com.example.app",
                    "com.example.Beta": "Beta",
                ],
                hasCachedName: { _ in false }
            )
        )

        // 5. mergeNormalizedNames rejects incoming case-variant placeholders and upgrades existing ones.
        var cache: [String: String] = [
            bundleID: "com.example.app",
            "com.example.Beta": "COM.EXAMPLE.BETA",
            "com.example.Valid": "Valid Name",
        ]
        let ignoredIncoming = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            [
                bundleID: "COM.EXAMPLE.APP",
                "com.example.New": "com.example.new",
                "com.example.Valid": "Should Not Overwrite",
            ],
            into: &cache
        )
        XCTAssertFalse(ignoredIncoming)
        XCTAssertEqual(cache, [
            bundleID: "com.example.app",
            "com.example.Beta": "COM.EXAMPLE.BETA",
            "com.example.Valid": "Valid Name",
        ])

        let upgraded = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
            [
                bundleID: "  Example App ",
                "com.example.Beta": "Beta",
                "com.example.New": "COM.EXAMPLE.NEW",
            ],
            into: &cache
        )
        XCTAssertTrue(upgraded)
        XCTAssertEqual(cache, [
            bundleID: "Example App",
            "com.example.Beta": "Beta",
            "com.example.Valid": "Valid Name",
        ])
    }
}
