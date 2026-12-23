import XCTest
@testable import HaloCore

final class ProfileCardModelTests: XCTestCase {

    // MARK: - Slot Count & Pinned Count

    func test_build_countsSlotsAndPinnedAppsAccurately() {
        let tint = IdentityColor(lightness: 0.68, chroma: 0.16, hue: 210)
        let profile = BindingProfile(
            name: "Design",
            pinnedBundleIDs: [
                "com.figma.Desktop",
                nil,
                "com.apple.Safari",
                "   ",
                "com.tinyspeck.slackmacgap",
                nil,
            ],
            slotCount: 6,
            tint: tint,
            frequencyProfile: .mfuOnly
        )

        let names: [String: String] = [
            "com.figma.Desktop": "Figma",
            "com.apple.Safari": "Safari",
            "com.tinyspeck.slackmacgap": "Slack",
        ]

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { names[$0] },
            extractedColorForBundleID: { _ in nil }
        )

        XCTAssertEqual(model.profileName, "Design")
        XCTAssertEqual(model.slotCount, 6)
        XCTAssertEqual(model.pinnedCount, 3)
        XCTAssertEqual(model.frequencyProfile, .mfuOnly)
        XCTAssertEqual(model.ambientTint, tint)
        XCTAssertEqual(model.slots.count, 6)
        XCTAssertEqual(model.footerTagline, ProfileCardModel.defaultFooterTagline)

        XCTAssertTrue(model.slots[0].isPinned)
        XCTAssertFalse(model.slots[0].isEmpty)
        XCTAssertEqual(model.slots[0].displayName, "Figma")

        XCTAssertFalse(model.slots[1].isPinned)
        XCTAssertTrue(model.slots[1].isEmpty)
        XCTAssertNil(model.slots[1].displayName)
        XCTAssertNil(model.slots[1].identityColor)

        XCTAssertTrue(model.slots[2].isPinned)
        XCTAssertEqual(model.slots[2].displayName, "Safari")

        // Whitespace-only bundle ID is treated as empty.
        XCTAssertFalse(model.slots[3].isPinned)
        XCTAssertTrue(model.slots[3].isEmpty)

        XCTAssertTrue(model.slots[4].isPinned)
        XCTAssertEqual(model.slots[4].displayName, "Slack")

        XCTAssertTrue(model.slots[5].isEmpty)
    }

    func test_build_padsShortPinArrayAndTrimsLongPinArrayToSlotCount() {
        let shortProfile = BindingProfile(
            name: "Compact",
            pinnedBundleIDs: ["com.apple.Safari"],
            slotCount: 4
        )
        let shortModel = ProfileCardModel.build(
            profile: shortProfile,
            displayNameForBundleID: { _ in "Safari" },
            extractedColorForBundleID: { _ in nil }
        )
        XCTAssertEqual(shortModel.slotCount, 4)
        XCTAssertEqual(shortModel.slots.count, 4)
        XCTAssertEqual(shortModel.pinnedCount, 1)

        let twelvePins = (0..<12).map { "com.example.App\($0)" }
        let maxProfile = BindingProfile(
            name: "Full",
            pinnedBundleIDs: twelvePins,
            slotCount: 12
        )
        let maxModel = ProfileCardModel.build(
            profile: maxProfile,
            displayNameForBundleID: { _ in nil },
            extractedColorForBundleID: { _ in nil }
        )
        XCTAssertEqual(maxModel.slotCount, 12)
        XCTAssertEqual(maxModel.slots.count, 12)
        XCTAssertEqual(maxModel.pinnedCount, 12)
        XCTAssertEqual(maxModel.slots[11].displayName, "App11")
    }

    // MARK: - Conflict-Resolved Identity Colors

    func test_build_resolvesHueCollisionsInSlotOrder() {
        // N = 8 → conflictThreshold = 27°, pushAmount = 18°.
        let slot0Color = IdentityColor(lightness: 0.70, chroma: 0.20, hue: 45)
        let slot1Color = IdentityColor(lightness: 0.70, chroma: 0.20, hue: 55) // within 27° of slot 0
        let slot2Color = IdentityColor(lightness: 0.70, chroma: 0.20, hue: 200) // far away, untouched

        let profile = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: [
                "com.example.Alpha",
                "com.example.Beta",
                "com.example.Gamma",
                nil, nil, nil, nil, nil,
            ],
            slotCount: 8
        )

        let extracted: [String: IdentityColor] = [
            "com.example.Alpha": slot0Color,
            "com.example.Beta": slot1Color,
            "com.example.Gamma": slot2Color,
        ]

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in nil },
            extractedColorForBundleID: { extracted[$0] }
        )

        XCTAssertEqual(model.slots[0].identityColor?.hue ?? -1, 45, accuracy: 0.01,
                       "Earlier slot should keep its original hue")
        XCTAssertEqual(model.slots[1].identityColor?.hue ?? -1, 73, accuracy: 0.5,
                       "Later conflicting slot should be pushed by 360°/8 * 0.4 = 18°")
        XCTAssertEqual(model.slots[2].identityColor?.hue ?? -1, 200, accuracy: 0.01,
                       "Non-conflicting slot should keep its hue")
    }

    // MARK: - Identity Override Precedence

    func test_build_prefersIdentityOverrideOverExtractedColor() {
        let extractedBlue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 250)
        let overrideMagenta = IdentityColor(lightness: 0.66, chroma: 0.22, hue: 330)

        let profile = BindingProfile(
            name: "Studio",
            pinnedBundleIDs: [
                "com.figma.Desktop",
                nil, nil, nil,
            ],
            identityOverrides: [
                "com.figma.Desktop": overrideMagenta,
            ],
            slotCount: 4
        )

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in "Figma" },
            extractedColorForBundleID: { _ in extractedBlue }
        )

        XCTAssertEqual(model.slots[0].identityColor, overrideMagenta)
    }

    func test_build_fallsBackToNeutralWhenNoOverrideOrExtractedColor() {
        let profile = BindingProfile(
            name: "Minimal",
            pinnedBundleIDs: ["com.example.Mono", nil, nil, nil],
            slotCount: 4
        )

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in "Mono" },
            extractedColorForBundleID: { _ in nil }
        )

        XCTAssertEqual(model.slots[0].identityColor, IdentityConflictResolver.neutral)
        XCTAssertEqual(model.slots[0].identityColor?.chroma ?? -1, 0.0, accuracy: 0.0001)
    }

    // MARK: - Privacy-Safe Name Sanitization

    func test_sanitizeDisplayName_stripsReverseDNSWhenDisplayNameMissingOrEchoed() {
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(nil, fallbackBundleID: "com.figma.Desktop"),
            "Desktop"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("   ", fallbackBundleID: "com.apple.Safari"),
            "Safari"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("com.figma.Desktop", fallbackBundleID: "com.figma.Desktop"),
            "Desktop"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("org.mozilla.firefox", fallbackBundleID: "org.mozilla.firefox"),
            "firefox"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("com.foo.bar", fallbackBundleID: "com.other.App"),
            "bar"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("com.spotify", fallbackBundleID: "com.spotify"),
            "spotify"
        )
    }

    func test_sanitizeDisplayName_stripsFilePathsAndAppExtensions() {
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "/Applications/Visual Studio Code.app",
                fallbackBundleID: "com.microsoft.VSCode"
            ),
            "Visual Studio Code"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "~/Applications/Arc.app",
                fallbackBundleID: "company.thebrowser.Browser"
            ),
            "Arc"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Sketch.app", fallbackBundleID: "com.bohemiancoding.sketch3"),
            "Sketch"
        )
    }

    func test_sanitizeDisplayName_preservesLegitimateHumanAppNames() {
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Figma", fallbackBundleID: "com.figma.Desktop"),
            "Figma"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Dr. Cleaner", fallbackBundleID: "com.trendmicro.DrCleaner"),
            "Dr. Cleaner"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Node.js", fallbackBundleID: "org.nodejs.Node"),
            "Node.js"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("1Password", fallbackBundleID: "com.1password.1password"),
            "1Password"
        )
    }

    func test_build_neverLeaksRawBundleIDIntoSlotDisplayNames() throws {
        let profile = BindingProfile(
            name: "Work",
            pinnedBundleIDs: [
                "com.figma.Desktop",
                "com.linear.Linear",
                "company.thebrowser.Browser",
                nil,
            ],
            slotCount: 4
        )

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { id in
                // Simulate fallback callers returning nil or raw bundle ID.
                id == "com.linear.Linear" ? id : nil
            },
            extractedColorForBundleID: { _ in nil }
        )

        XCTAssertEqual(model.slots[0].displayName, "Desktop")
        XCTAssertEqual(model.slots[1].displayName, "Linear")
        XCTAssertEqual(model.slots[2].displayName, "Browser")

        for slot in model.slots where slot.isPinned {
            let name = try XCTUnwrap(slot.displayName)
            XCTAssertFalse(name.contains("com."), "Exported card name must never expose reverse-DNS prefix: \(name)")
            XCTAssertFalse(name.contains("company."), "Exported card name must never expose reverse-DNS prefix: \(name)")
        }
    }

    // MARK: - Empty Profile Handling

    func test_build_handlesEmptyProfileCleanly() {
        let empty = BindingProfile(
            name: "   ",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            tint: nil,
            frequencyProfile: .mruOnly
        )

        let model = ProfileCardModel.build(
            profile: empty,
            displayNameForBundleID: { _ in XCTFail("Should not resolve names for empty profile"); return nil },
            extractedColorForBundleID: { _ in XCTFail("Should not extract colors for empty profile"); return nil }
        )

        XCTAssertEqual(model.profileName, "Default")
        XCTAssertEqual(model.slotCount, 8)
        XCTAssertEqual(model.pinnedCount, 0)
        XCTAssertEqual(model.frequencyProfile, .mruOnly)
        XCTAssertNil(model.ambientTint)
        XCTAssertEqual(model.slots.count, 8)
        XCTAssertTrue(model.slots.allSatisfy { $0.isEmpty && !$0.isPinned && $0.displayName == nil && $0.identityColor == nil })
    }
}
