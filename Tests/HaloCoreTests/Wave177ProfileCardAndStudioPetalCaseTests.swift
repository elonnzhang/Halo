import Foundation
import XCTest
@testable import HaloCore

final class Wave177ProfileCardAndStudioPetalCaseTests: XCTestCase {

    // MARK: - ProfileCardModel.build(profile:...)

    func test_profileCardBuild_deduplicatesCaseVariantPinsWithoutSpuriousHueShift() {
        let safariColor = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 220)
        let notesColor = IdentityColor(lightness: 0.72, chroma: 0.14, hue: 95)

        let profile = BindingProfile(
            name: "Work",
            pinnedBundleIDs: [
                "  com.apple.Safari ",
                "com.apple.safari",
                "COM.APPLE.SAFARI",
                "com.apple.Notes",
            ],
            identityOverrides: [
                "com.apple.Safari": safariColor,
                "com.apple.Notes": notesColor,
            ],
            slotCount: 4
        )

        var requestedNames: [String] = []
        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { id in
                requestedNames.append(id)
                if id.caseInsensitiveCompare("com.apple.Safari") == .orderedSame { return "Safari" }
                if id.caseInsensitiveCompare("com.apple.Notes") == .orderedSame { return "Notes" }
                return nil
            },
            extractedColorForBundleID: { _ in
                XCTFail("Overrides should resolve without falling back to icon extraction")
                return nil
            }
        )

        XCTAssertEqual(model.slotCount, 4)
        XCTAssertEqual(model.pinnedCount, 2)
        // First-seen trimmed original casing is preserved in lookup callbacks.
        XCTAssertEqual(requestedNames, ["com.apple.Safari", "com.apple.Notes"])

        XCTAssertFalse(model.slots[0].isEmpty)
        XCTAssertTrue(model.slots[0].isPinned)
        XCTAssertEqual(model.slots[0].displayName, "Safari")
        // Duplicate case-variant pins were dropped before hue conflict resolution,
        // so Safari keeps its exact hue with zero spurious collision shift.
        XCTAssertEqual(model.slots[0].identityColor?.hue ?? -1, safariColor.hue, accuracy: 0.001)

        XCTAssertTrue(model.slots[1].isEmpty)
        XCTAssertFalse(model.slots[1].isPinned)
        XCTAssertTrue(model.slots[2].isEmpty)
        XCTAssertFalse(model.slots[2].isPinned)

        XCTAssertFalse(model.slots[3].isEmpty)
        XCTAssertTrue(model.slots[3].isPinned)
        XCTAssertEqual(model.slots[3].displayName, "Notes")
        XCTAssertEqual(model.slots[3].identityColor?.hue ?? -1, notesColor.hue, accuracy: 0.001)
    }

    func test_profileCardResolvedIdentityOverride_prefersExactThenCanonicalFirstCaseInsensitive() {
        let exactColor = IdentityColor(lightness: 0.62, chroma: 0.15, hue: 140)
        let upperCanonicalColor = IdentityColor(lightness: 0.64, chroma: 0.15, hue: 20)
        let lowerCanonicalColor = IdentityColor(lightness: 0.66, chroma: 0.15, hue: 260)
        let dirtyPaddedColor = IdentityColor(lightness: 0.68, chroma: 0.15, hue: 310)

        let overrides: [String: IdentityColor] = [
            " com.apple.safari ": dirtyPaddedColor,
            "com.apple.SAFARI": upperCanonicalColor,
            "com.apple.safari": lowerCanonicalColor,
            "com.apple.Safari": exactColor,
        ]

        // Blank bundle IDs always resolve to nil.
        XCTAssertNil(ProfileCardModel.resolvedIdentityOverride(for: "", in: overrides))
        XCTAssertNil(ProfileCardModel.resolvedIdentityOverride(for: "   \n\t ", in: overrides))

        // Exact trimmed match wins first.
        XCTAssertEqual(
            ProfileCardModel.resolvedIdentityOverride(for: "  com.apple.Safari\n", in: overrides),
            exactColor
        )
        XCTAssertEqual(
            ProfileCardModel.resolvedIdentityOverride(for: "com.apple.safari", in: overrides),
            lowerCanonicalColor
        )

        // When exact key is absent, deterministic canonical-first lexicographic order wins
        // ("com.apple.SAFARI" < "com.apple.safari" < dirty " com.apple.safari ").
        let fallbackOverrides: [String: IdentityColor] = [
            " com.apple.safari ": dirtyPaddedColor,
            "com.apple.safari": lowerCanonicalColor,
            "com.apple.SAFARI": upperCanonicalColor,
        ]
        XCTAssertEqual(
            ProfileCardModel.resolvedIdentityOverride(for: "com.apple.Safari", in: fallbackOverrides),
            upperCanonicalColor
        )

        // Dirty padded key still resolves when no canonical key exists.
        XCTAssertEqual(
            ProfileCardModel.resolvedIdentityOverride(
                for: "com.apple.Safari",
                in: [" com.apple.safari ": dirtyPaddedColor]
            ),
            dirtyPaddedColor
        )

        // End-to-end inside ProfileCardModel.build(profile:...)
        let profile = BindingProfile(
            name: "Override Case",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            identityOverrides: fallbackOverrides,
            slotCount: 4
        )
        var extractedCalled = false
        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in "Safari" },
            extractedColorForBundleID: { _ in
                extractedCalled = true
                return IdentityColor(lightness: 0.5, chroma: 0.1, hue: 180)
            }
        )
        XCTAssertFalse(extractedCalled)
        XCTAssertEqual(model.slots[0].identityColor, upperCanonicalColor.sanitized())
    }

    // MARK: - ProfileCardModel.build(profile:snapshot:...)

    func test_profileCardBuildFromSnapshot_preservesIsPinnedAcrossCaseVariants() {
        let profile = BindingProfile(
            name: "Live Snapshot",
            pinnedBundleIDs: [
                "  com.apple.Safari ",
                "com.apple.Notes",
                nil,
                nil,
            ],
            slotCount: 4
        )

        let safariColor = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 220)
        let notesColor = IdentityColor(lightness: 0.72, chroma: 0.14, hue: 95)
        let mailColor = IdentityColor(lightness: 0.60, chroma: 0.15, hue: 250)

        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 4,
            slots: [
                WheelResolvedSlot(
                    index: 0,
                    app: AppRef(bundleID: "com.apple.safari", name: "Safari"),
                    isPinned: true,
                    identityColor: safariColor,
                    hasCandidateColor: true
                ),
                WheelResolvedSlot(
                    index: 1,
                    app: AppRef(bundleID: " COM.APPLE.NOTES ", name: "Notes"),
                    isPinned: true,
                    identityColor: notesColor,
                    hasCandidateColor: true
                ),
                WheelResolvedSlot(
                    index: 2,
                    app: AppRef(bundleID: "com.apple.mail", name: "Mail"),
                    isPinned: false,
                    identityColor: mailColor,
                    hasCandidateColor: true
                ),
                WheelResolvedSlot(
                    index: 3,
                    app: nil,
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
            ]
        )

        let model = ProfileCardModel.build(profile: profile, snapshot: snapshot)

        XCTAssertEqual(model.slotCount, 4)
        XCTAssertEqual(model.pinnedCount, 2)
        XCTAssertTrue(model.slots[0].isPinned)
        XCTAssertEqual(model.slots[0].displayName, "Safari")
        XCTAssertTrue(model.slots[1].isPinned)
        XCTAssertEqual(model.slots[1].displayName, "Notes")
        XCTAssertFalse(model.slots[2].isPinned)
        XCTAssertEqual(model.slots[2].displayName, "Mail")
        XCTAssertTrue(model.slots[3].isEmpty)
        XCTAssertFalse(model.slots[3].isPinned)
    }

    // MARK: - StudioTheme Cross-Case Petal Read / Write / Reset

    func test_studioThemePetal_crossCaseReadUpdateConsolidationAndClear() throws {
        var theme = StudioTheme()

        var gold = StudioTheme.Petal()
        gold.color = "#EFC154"
        gold.mount = .drop

        var cobalt = StudioTheme.Petal()
        cobalt.color = "#4A90E2"
        cobalt.length = 0.94

        // Initial write stores canonical trimmed key.
        theme.setPetal(gold, for: "  com.apple.Safari\n")
        XCTAssertEqual(theme.petals.keys.sorted(), ["com.apple.Safari"])
        XCTAssertEqual(theme.petal(for: "com.apple.Safari"), gold)
        XCTAssertEqual(theme.petal(for: "com.apple.safari"), gold)
        XCTAssertEqual(theme.petal(for: " COM.APPLE.SAFARI "), gold)
        XCTAssertTrue(theme.hasCustomPetal(for: "com.apple.Safari"))
        XCTAssertTrue(theme.hasCustomPetal(for: "com.apple.safari"))
        XCTAssertTrue(theme.hasCustomPetal(for: "COM.APPLE.SAFARI"))
        XCTAssertNoThrow(try theme.validated())

        // Cross-case update reuses existing canonical key without splitting petals.
        theme.setPetal(cobalt, for: "com.apple.safari")
        XCTAssertEqual(theme.petals.count, 1)
        XCTAssertEqual(theme.petals.keys.sorted(), ["com.apple.Safari"])
        XCTAssertEqual(theme.petal(for: "com.apple.Safari"), cobalt)
        XCTAssertEqual(theme.petal(for: "com.apple.safari"), cobalt)
        XCTAssertEqual(theme.petal(for: "COM.APPLE.SAFARI"), cobalt)
        XCTAssertNoThrow(try theme.validated())

        // Exact match takes precedence over fallback when legacy duplicate case keys exist.
        var duplicateTheme = StudioTheme()
        duplicateTheme.petals["com.apple.SAFARI"] = gold
        duplicateTheme.petals["com.apple.safari"] = cobalt
        XCTAssertEqual(duplicateTheme.petal(for: "com.apple.safari"), cobalt)
        XCTAssertEqual(duplicateTheme.petal(for: "com.apple.SAFARI"), gold)
        // Deterministic fallback ("com.apple.SAFARI" < "com.apple.safari").
        XCTAssertEqual(duplicateTheme.petal(for: "com.apple.Safari"), gold)

        // Updating via another case consolidates all duplicates (including dirty keys) into 1 valid key.
        duplicateTheme.petals[" com.apple.Safari "] = gold
        var emerald = StudioTheme.Petal()
        emerald.color = "#50C878"
        duplicateTheme.setPetal(emerald, for: "Com.Apple.Safari")
        XCTAssertEqual(duplicateTheme.petals.count, 1)
        XCTAssertEqual(duplicateTheme.petals.keys.sorted(), ["com.apple.SAFARI"])
        XCTAssertEqual(duplicateTheme.petal(for: "com.apple.Safari"), emerald)
        XCTAssertEqual(duplicateTheme.petal(for: "com.apple.safari"), emerald)
        XCTAssertNoThrow(try duplicateTheme.validated())

        // Clearing via nil removes ALL case-variant and dirty keys.
        duplicateTheme.petals["com.apple.safari"] = cobalt
        duplicateTheme.petals[" com.apple.Safari "] = gold
        duplicateTheme.setPetal(nil, for: "com.apple.Safari")
        XCTAssertTrue(duplicateTheme.petals.isEmpty)
        XCTAssertFalse(duplicateTheme.hasCustomPetal(for: "com.apple.Safari"))
        XCTAssertFalse(duplicateTheme.hasCustomPetal(for: "com.apple.SAFARI"))
        XCTAssertFalse(duplicateTheme.hasCustomPetal(for: "com.apple.safari"))
        XCTAssertNoThrow(try duplicateTheme.validated())

        // Clearing via default Petal() also removes ALL case-variant keys cleanly.
        theme.petals["COM.APPLE.SAFARI"] = gold
        theme.setPetal(.init(), for: "com.apple.safari")
        XCTAssertTrue(theme.petals.isEmpty)
        XCTAssertFalse(theme.hasCustomPetal(for: "com.apple.Safari"))
        XCTAssertFalse(theme.hasCustomPetal(for: "COM.APPLE.SAFARI"))
        XCTAssertNoThrow(try theme.validated())
    }

    // MARK: - StudioThemePackage.encodeExportPackage Cross-Case Export

    func test_studioThemePackageExport_preservesCustomPetalsAcrossCaseVariants() throws {
        var theme = StudioTheme()
        var safariPetal = StudioTheme.Petal()
        safariPetal.color = "#EFC154"
        safariPetal.length = 0.96
        safariPetal.mount = .drop
        theme.setPetal(safariPetal, for: "com.apple.Safari")

        var notesPetal = StudioTheme.Petal()
        notesPetal.color = "#50C878"
        notesPetal.mount = .tile
        theme.setPetal(notesPetal, for: "COM.APPLE.NOTES")

        let data = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [
                "com.apple.safari",
                nil,
                "  com.apple.Notes ",
                "com.apple.Mail",
            ],
            includeImages: false
        )

        let imported = try StudioThemePackage.parseImportPackage(
            data,
            apps: [
                "com.target.Browser",
                nil,
                "com.target.Notes",
                "com.target.Mail",
            ]
        )

        XCTAssertEqual(imported.theme.petal(for: "com.target.Browser"), safariPetal)
        XCTAssertEqual(imported.theme.petal(for: "com.target.Notes"), notesPetal)
        XCTAssertNil(imported.theme.petal(for: "com.target.Mail"))
        XCTAssertNoThrow(try imported.theme.validated())
    }
}
