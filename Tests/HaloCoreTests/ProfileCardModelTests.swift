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

    func test_build_deduplicatesDuplicateAndWhitespacePaddedPinsMatchingLiveWheel() {
        // For N = 4, conflictThreshold = 54° and pushAmount = 36°.
        // Safari (100°) and Notes (165°) are 65° apart (no conflict).
        // If the duplicate Safari at slot 1 were not deduplicated, it would collide with
        // slot 0 and push to 136°, which would then spuriously shift Notes at slot 2.
        let safariColor = IdentityColor(lightness: 0.70, chroma: 0.20, hue: 100)
        let notesColor = IdentityColor(lightness: 0.70, chroma: 0.20, hue: 165)

        let profile = BindingProfile(
            name: "Dedup",
            pinnedBundleIDs: ["com.apple.Safari", " com.apple.Safari ", "com.apple.Notes"],
            slotCount: 4
        )
        let names = [
            "com.apple.Safari": "Safari",
            "com.apple.Notes": "Notes",
        ]
        let colors = [
            "com.apple.Safari": safariColor,
            "com.apple.Notes": notesColor,
        ]

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { names[$0] },
            extractedColorForBundleID: { colors[$0] }
        )

        XCTAssertEqual(model.slotCount, 4)
        XCTAssertEqual(model.pinnedCount, 2)
        XCTAssertEqual(model.populatedCount, 2)

        XCTAssertTrue(model.slots[0].isPinned)
        XCTAssertFalse(model.slots[0].isEmpty)
        XCTAssertEqual(model.slots[0].displayName, "Safari")
        XCTAssertEqual(model.slots[0].identityColor?.hue ?? -1, 100, accuracy: 0.01)

        XCTAssertFalse(model.slots[1].isPinned)
        XCTAssertTrue(model.slots[1].isEmpty)
        XCTAssertNil(model.slots[1].displayName)
        XCTAssertNil(model.slots[1].identityColor)

        XCTAssertTrue(model.slots[2].isPinned)
        XCTAssertFalse(model.slots[2].isEmpty)
        XCTAssertEqual(model.slots[2].displayName, "Notes")
        XCTAssertEqual(model.slots[2].identityColor?.hue ?? -1, 165, accuracy: 0.01,
                       "Duplicate pin must not trigger a spurious hue conflict shift")

        XCTAssertFalse(model.slots[3].isPinned)
        XCTAssertTrue(model.slots[3].isEmpty)

        // Matches live wheel snapshot slot assignment and hue resolution.
        let snapshot = liveSnapshot(for: profile, names: names, colors: colors)
        let snapshotModel = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        XCTAssertEqual(model.pinnedCount, snapshotModel.pinnedCount)
        XCTAssertEqual(model.slots.map(\.displayName), snapshotModel.slots.map(\.displayName))
        XCTAssertEqual(model.slots.map(\.isEmpty), snapshotModel.slots.map(\.isEmpty))
        XCTAssertEqual(model.slots[2].identityColor?.hue ?? -1, snapshotModel.slots[2].identityColor?.hue ?? -2, accuracy: 0.01)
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

    func test_sanitizeDisplayName_preservesCapitalizedTwoSegmentBrandNamesWhileStrippingLowercaseBundleIDs() {
        // Capitalized 2-segment human app names whose first segment matches a TLD are preserved verbatim.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Studio.fm", fallbackBundleID: "fm.studio.Desktop"),
            "Studio.fm"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Design.io", fallbackBundleID: "io.design.App"),
            "Design.io"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Cloud.co", fallbackBundleID: "co.cloud.Client"),
            "Cloud.co"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("App.dev", fallbackBundleID: "dev.app.Client"),
            "App.dev"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Dev.to", fallbackBundleID: "to.dev.Reader"),
            "Dev.to"
        )

        // Genuine lowercase 2-segment reverse-DNS bundle IDs still strip to their app component.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("com.spotify", fallbackBundleID: "com.spotify"),
            "spotify"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("io.tailscale", fallbackBundleID: "io.tailscale.ipn.macos"),
            "tailscale"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("dev.warp", fallbackBundleID: "dev.warp.Warp-Stable"),
            "warp"
        )
    }

    func test_sanitizeDisplayName_preservesNumericDottedBrandNamesWhileStillStrippingReverseDNS() {
        // Numeric dotted brand/version names must not be misclassified as reverse-DNS bundle IDs.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("1.1.1.1", fallbackBundleID: "com.cloudflare.1dot1dot1dot1.macos"),
            "1.1.1.1"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("2.0.1", fallbackBundleID: "com.example.App"),
            "2.0.1"
        )

        // Real 3+ segment reverse-DNS prefixes (including punycode TLDs) still extract the trailing segment.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "com.cloudflare.1dot1dot1dot1.macos",
                fallbackBundleID: "com.cloudflare.1dot1dot1dot1.macos"
            ),
            "macos"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "com.cloudflare.1dot1dot1dot1.macos",
                fallbackBundleID: "com.other.App"
            ),
            "macos"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "xn--bcher-kva.example.App",
                fallbackBundleID: "xn--bcher-kva.example.App"
            ),
            "App"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "xn--bcher-kva.example.App",
                fallbackBundleID: "com.other.Client"
            ),
            "App"
        )
    }

    func test_sanitizeDisplayName_stripsCaseVariantBundleIDEchoesAndCapitalizedReverseDNS() {
        // Case-variant bundle ID echoes fall back to the canonical bundle ID trailing component.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("COM.APPLE.SAFARI", fallbackBundleID: "com.apple.Safari"),
            "Safari"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Com.Spotify", fallbackBundleID: "com.Spotify"),
            "Spotify"
        )

        // Capitalized and mixed-case 3+ segment reverse-DNS strings with common TLDs are stripped.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Com.Company.InternalTool",
                fallbackBundleID: "com.other.App"
            ),
            "InternalTool"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "ORG.EXAMPLE.MYAPP",
                fallbackBundleID: "com.other.App"
            ),
            "MYAPP"
        )
        // Reverse-DNS ending in `.App` keeps `"App"` instead of stripping `.App` as a file extension.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Com.Company.App",
                fallbackBundleID: "com.other.Client"
            ),
            "App"
        )
        // Ordinary `.app` filename still strips its extension cleanly.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Studio.app",
                fallbackBundleID: "com.example.Studio"
            ),
            "Studio"
        )

        // Zero regression on 2-segment capitalized brand names and numeric dotted names.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Studio.fm", fallbackBundleID: "fm.studio.Desktop"),
            "Studio.fm"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Design.io", fallbackBundleID: "io.design.App"),
            "Design.io"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Cloud.co", fallbackBundleID: "co.cloud.Client"),
            "Cloud.co"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("App.dev", fallbackBundleID: "dev.app.Client"),
            "App.dev"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("Dev.to", fallbackBundleID: "to.dev.Reader"),
            "Dev.to"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("1.1.1.1", fallbackBundleID: "com.cloudflare.1dot1dot1dot1.macos"),
            "1.1.1.1"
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

    // MARK: - Live Wheel Snapshot

    private func liveSnapshot(
        for profile: BindingProfile,
        usage: [String] = [],
        running: [String] = [],
        names: [String: String] = [:],
        colors: [String: IdentityColor] = [:]
    ) -> WheelSlotSnapshot {
        let now = Date()
        let records = usage.enumerated().map { offset, bundleID in
            UsageRecord(
                app: AppRef(bundleID: bundleID, name: names[bundleID] ?? bundleID),
                activations: 100 - offset,
                lastUsed: now.addingTimeInterval(-Double(offset))
            )
        }
        return WheelSlotResolver.resolve(
            slotCount: profile.slotCount,
            frequencyProfile: profile.frequencyProfile,
            pinnedBundleIDs: profile.pinnedBundleIDs,
            usageRecords: records,
            identityOverride: { profile.identityOverrides[$0] },
            appRef: { AppRef(bundleID: $0, name: names[$0] ?? $0) },
            extractColor: { colors[$0] },
            blocklist: [],
            slotSource: profile.slotSource,
            runningBundleIDs: running,
            spatialMemoryMode: profile.isSpatialMemoryActive
        )
    }

    func test_buildFromSnapshot_usageAutoFilledSlotsArePopulatedButNotPinned() {
        let profile = BindingProfile(
            name: "Daily",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        let names = ["com.apple.Safari": "Safari", "com.apple.mail": "Mail", "com.apple.Notes": "Notes"]
        let safariColor = IdentityColor(lightness: 0.66, chroma: 0.15, hue: 230)
        let snapshot = liveSnapshot(
            for: profile,
            usage: ["com.apple.Safari", "com.apple.mail", "com.apple.Notes"],
            names: names,
            colors: ["com.apple.Safari": safariColor]
        )

        let model = ProfileCardModel.build(profile: profile, snapshot: snapshot)

        XCTAssertEqual(model.slotCount, snapshot.displaySlotCount)
        XCTAssertEqual(model.slots.count, snapshot.slots.count)
        XCTAssertEqual(model.pinnedCount, 0)
        XCTAssertEqual(model.populatedCount, 3)
        XCTAssertFalse(model.isMultiRing)
        XCTAssertEqual(model.slots.prefix(3).map(\.displayName), ["Safari", "Mail", "Notes"])
        XCTAssertTrue(model.slots.allSatisfy { !$0.isPinned })
        XCTAssertNotNil(model.slots[0].identityColor)
        XCTAssertEqual(model.slots[0].identityColor, snapshot.slots[0].identityColor)
        XCTAssertNil(model.slots[1].identityColor, "Apps without a candidate colour must not carry the neutral fallback")
        XCTAssertTrue(model.slots[3].isEmpty)
    }

    func test_buildFromSnapshot_marksOnlyProfilePinsAsPinned() {
        let profile = BindingProfile(
            name: "Mixed",
            pinnedBundleIDs: [nil, "com.apple.Safari", nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins
        )
        let snapshot = liveSnapshot(
            for: profile,
            usage: ["com.apple.mail", "com.apple.Safari", "com.apple.Notes"],
            names: ["com.apple.Safari": "Safari", "com.apple.mail": "Mail", "com.apple.Notes": "Notes"]
        )

        let model = ProfileCardModel.build(profile: profile, snapshot: snapshot)

        XCTAssertEqual(model.slotCount, 4)
        XCTAssertEqual(model.pinnedCount, 1)
        XCTAssertEqual(model.populatedCount, 3)
        XCTAssertEqual(model.slots[1].displayName, "Safari")
        XCTAssertTrue(model.slots[1].isPinned)
        XCTAssertEqual(model.slots[0].displayName, "Mail")
        XCTAssertFalse(model.slots[0].isPinned)
        XCTAssertEqual(model.slots[2].displayName, "Notes")
        XCTAssertFalse(model.slots[2].isPinned)
    }

    func test_buildFromSnapshot_eighteenOpenDockAppsProduceMultiRingCard() {
        let profile = BindingProfile(
            name: "Open Apps",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            slotSource: .runningDockApps
        )
        let running = (1...18).map { "com.example.app\($0)" }
        var names: [String: String] = [:]
        for (offset, bundleID) in running.enumerated() {
            names[bundleID] = "App \(offset + 1)"
        }
        let snapshot = liveSnapshot(for: profile, running: running, names: names)

        let model = ProfileCardModel.build(profile: profile, snapshot: snapshot)

        XCTAssertEqual(model.slotCount, 18)
        XCTAssertTrue(model.isMultiRing)
        XCTAssertEqual(model.populatedCount, 18)
        XCTAssertEqual(model.pinnedCount, 0)
        XCTAssertEqual(model.slots.map(\.index), Array(0..<18))
        XCTAssertEqual(model.slots.map(\.displayName), (1...18).map { "App \($0)" })
    }

    func test_buildFromSnapshot_sanitizesPathAndReverseDNSNames() {
        let profile = BindingProfile(
            name: "Private",
            pinnedBundleIDs: ["com.secret.internal.Tool", nil, nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins
        )
        let names = [
            "com.secret.internal.Tool": "/Users/alice/Applications/Secret Tool.app",
            "com.acme.private.Agent": "com.acme.private.Agent",
            "org.example.Helper": "org.example.Helper",
        ]
        let snapshot = liveSnapshot(
            for: profile,
            usage: ["com.acme.private.Agent", "org.example.Helper"],
            names: names
        )

        let model = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        let displayed = model.slots.compactMap(\.displayName)

        XCTAssertEqual(displayed, ["Secret Tool", "Agent", "Helper"])
        for name in displayed {
            XCTAssertFalse(name.contains("/"), "Card must not leak local paths: \(name)")
            XCTAssertFalse(name.contains("com."), "Card must not leak bundle IDs: \(name)")
            XCTAssertFalse(name.contains("org."), "Card must not leak bundle IDs: \(name)")
            XCTAssertFalse(name.contains(".app"), "Card must not leak app bundle names: \(name)")
        }
    }

    // MARK: - Slot Source & Spatial Memory Mode Metadata

    func test_init_defaultsSlotSourceAndSpatialMemory() {
        let model = ProfileCardModel(
            profileName: "Default",
            slotCount: 4,
            pinnedCount: 0,
            frequencyProfile: .balanced,
            ambientTint: nil,
            slots: []
        )

        XCTAssertEqual(model.slotSource, .usageAndPins)
        XCTAssertFalse(model.isSpatialMemoryActive)
    }

    func test_buildOverloads_defaultToUsageAndPinsWithSpatialMemoryInactive() {
        let profile = BindingProfile(
            name: "Daily",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4
        )

        let directModel = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in "Safari" },
            extractedColorForBundleID: { _ in nil }
        )
        XCTAssertEqual(directModel.slotSource, .usageAndPins)
        XCTAssertFalse(directModel.isSpatialMemoryActive)

        let snapshot = liveSnapshot(
            for: profile,
            names: ["com.apple.Safari": "Safari"]
        )
        let snapshotModel = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        XCTAssertEqual(snapshotModel.slotSource, .usageAndPins)
        XCTAssertFalse(snapshotModel.isSpatialMemoryActive)
    }

    func test_buildOverloads_usageAndPinsWithSpatialMemoryEnabledSetsSpatialMemoryActive() {
        let profile = BindingProfile(
            name: "Muscle Memory",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins,
            spatialMemoryMode: true
        )

        let directModel = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in "Safari" },
            extractedColorForBundleID: { _ in nil }
        )
        XCTAssertEqual(directModel.slotSource, .usageAndPins)
        XCTAssertTrue(directModel.isSpatialMemoryActive)

        let snapshot = liveSnapshot(
            for: profile,
            usage: ["com.apple.mail", "com.apple.Notes"],
            names: [
                "com.apple.Safari": "Safari",
                "com.apple.mail": "Mail",
                "com.apple.Notes": "Notes",
            ]
        )
        let snapshotModel = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        XCTAssertEqual(snapshotModel.slotSource, .usageAndPins)
        XCTAssertTrue(snapshotModel.isSpatialMemoryActive)
        XCTAssertEqual(snapshotModel.populatedCount, 1)
    }

    func test_buildOverloads_runningDockAppsWithSpatialMemoryFlagKeepsSpatialMemoryInactive() {
        let profile = BindingProfile(
            name: "Open Apps",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            frequencyProfile: .balanced,
            slotSource: .runningDockApps,
            spatialMemoryMode: true
        )

        let directModel = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in nil },
            extractedColorForBundleID: { _ in nil }
        )
        XCTAssertEqual(directModel.slotSource, .runningDockApps)
        XCTAssertFalse(directModel.isSpatialMemoryActive)

        let snapshot = liveSnapshot(
            for: profile,
            running: ["com.apple.Safari", "com.apple.mail"],
            names: [
                "com.apple.Safari": "Safari",
                "com.apple.mail": "Mail",
            ]
        )
        let snapshotModel = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        XCTAssertEqual(snapshotModel.slotSource, .runningDockApps)
        XCTAssertFalse(snapshotModel.isSpatialMemoryActive)
    }

    func test_sanitizeDisplayName_slashOnlyStringsFallBackToBundleIDOrApp() {
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("///", fallbackBundleID: "com.apple.Safari"),
            "Safari"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("\\\\\\", fallbackBundleID: "com.figma.Desktop"),
            "Desktop"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(" / \\ / ", fallbackBundleID: "com.apple.Notes"),
            "Notes"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName("///", fallbackBundleID: "///"),
            "App"
        )
    }

    func test_build_sanitizesNonFiniteAndOutOfRangeTintAndSlotColors() throws {
        var mutatedTint = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        mutatedTint.lightness = .nan
        mutatedTint.chroma = .infinity
        mutatedTint.hue = -.infinity

        var mutatedOverride = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 40)
        mutatedOverride.lightness = .infinity
        mutatedOverride.chroma = .nan

        var extremeExtracted = IdentityColor(lightness: 9.0, chroma: 5.0, hue: -30)
        extremeExtracted.lightness = -4.0

        let profile = BindingProfile(
            name: "Sanitized",
            pinnedBundleIDs: ["com.example.One", "com.example.Two", nil, nil],
            identityOverrides: ["com.example.One": mutatedOverride],
            slotCount: 4,
            tint: mutatedTint
        )

        let model = ProfileCardModel.build(
            profile: profile,
            displayNameForBundleID: { _ in nil },
            extractedColorForBundleID: { _ in extremeExtracted }
        )

        let tint = try XCTUnwrap(model.ambientTint)
        XCTAssertEqual(tint, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0))

        let slot0Color = try XCTUnwrap(model.slots[0].identityColor)
        XCTAssertEqual(slot0Color, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 40.0))

        let slot1Color = try XCTUnwrap(model.slots[1].identityColor)
        XCTAssertEqual(slot1Color.lightness, 0.0)
        XCTAssertEqual(slot1Color.chroma, 0.5)
        XCTAssertEqual(slot1Color.hue, 330.0, accuracy: 1e-12)

        // Snapshot overload also sanitizes mutated non-finite colors and ambient tint.
        let badSlot = WheelResolvedSlot(
            index: 0,
            app: AppRef(bundleID: "com.example.One", name: "One"),
            isPinned: true,
            identityColor: mutatedOverride,
            hasCandidateColor: true
        )
        let snapshot = WheelSlotSnapshot(configuredSlotCount: 4, slots: [badSlot])
        let snapModel = ProfileCardModel.build(profile: profile, snapshot: snapshot)
        XCTAssertEqual(snapModel.ambientTint, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0))
        XCTAssertEqual(snapModel.slots[0].identityColor, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 40.0))
    }

    // MARK: - Live Running Dock Refresh Policy

    func test_shouldRefreshRunningDockSnapshot_allSlotSourcesAndVisibilityStates() {
        for slotSource in ProfileSlotSource.allCases {
            for isVisible in [false, true] {
                let expected = isVisible && slotSource == .runningDockApps
                XCTAssertEqual(
                    ProfileCardModel.shouldRefreshRunningDockSnapshot(
                        slotSource: slotSource,
                        isVisible: isVisible
                    ),
                    expected,
                    "slotSource=\(slotSource) isVisible=\(isVisible)"
                )
            }
        }
    }

    func test_shouldRefreshRunningDockSnapshot_allSlotSourcesVisibilityAndPausedStates() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for isVisible in [false, true] {
                for isPaused in [false, true] {
                    combinationsChecked += 1
                    let expected = isVisible && !isPaused && slotSource == .runningDockApps
                    XCTAssertEqual(
                        ProfileCardModel.shouldRefreshRunningDockSnapshot(
                            slotSource: slotSource,
                            isVisible: isVisible,
                            isPaused: isPaused
                        ),
                        expected,
                        "slotSource=\(slotSource) isVisible=\(isVisible) isPaused=\(isPaused)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 4)
    }

    func test_shouldRefreshUsageSnapshot_allSlotSourcesAndVisibilityStates() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for isVisible in [false, true] {
                combinationsChecked += 1
                let expected = isVisible && slotSource == .usageAndPins
                XCTAssertEqual(
                    ProfileCardModel.shouldRefreshUsageSnapshot(
                        slotSource: slotSource,
                        isVisible: isVisible
                    ),
                    expected,
                    "slotSource=\(slotSource) isVisible=\(isVisible)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 2)
    }

    func test_shouldRefreshUsageSnapshot_allSlotSourcesVisibilityAndPausedStates() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for isVisible in [false, true] {
                for isPaused in [false, true] {
                    combinationsChecked += 1
                    let expected = isVisible && !isPaused && slotSource == .usageAndPins
                    XCTAssertEqual(
                        ProfileCardModel.shouldRefreshUsageSnapshot(
                            slotSource: slotSource,
                            isVisible: isVisible,
                            isPaused: isPaused
                        ),
                        expected,
                        "slotSource=\(slotSource) isVisible=\(isVisible) isPaused=\(isPaused)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 4)
    }

    func test_shouldKeepSheetOpen_exhaustiveCombinations() {
        let targetID = UUID()
        let otherID1 = UUID()
        let otherID2 = UUID()

        let listCases: [(label: String, profileIDs: [UUID], containsTarget: Bool)] = [
            ("empty list", [], false),
            ("single missing ID", [otherID1], false),
            ("multiple missing IDs", [otherID1, otherID2], false),
            ("single matching ID", [targetID], true),
            ("multiple IDs including target", [otherID1, targetID, otherID2], true),
        ]

        var casesChecked = 0
        for listCase in listCases {
            for isWindowOpen in [false, true] {
                casesChecked += 1
                let expected = isWindowOpen && listCase.containsTarget
                XCTAssertEqual(
                    ProfileCardModel.shouldKeepSheetOpen(
                        profileID: targetID,
                        in: listCase.profileIDs,
                        isWindowOpen: isWindowOpen
                    ),
                    expected,
                    "Mismatch for \(listCase.label) with isWindowOpen=\(isWindowOpen)"
                )
            }
        }
        XCTAssertEqual(casesChecked, 10)
    }

    func test_shouldApplyExportSideEffect_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isTaskCancelled in [false, true] {
            for isMatchingTaskID in [false, true] {
                for isWindowOpen in [false, true] {
                    combinationsChecked += 1
                    let expected = !isTaskCancelled && isMatchingTaskID && isWindowOpen
                    XCTAssertEqual(
                        ProfileCardModel.shouldApplyExportSideEffect(
                            isTaskCancelled: isTaskCancelled,
                            isMatchingTaskID: isMatchingTaskID,
                            isWindowOpen: isWindowOpen
                        ),
                        expected,
                        "Mismatch for isTaskCancelled=\(isTaskCancelled), isMatchingTaskID=\(isMatchingTaskID), isWindowOpen=\(isWindowOpen)"
                    )
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 8)
    }

    func test_canInitiateClipboardCopy_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for isExportBusy in [false, true] {
                            combinationsChecked += 1
                            let expected = isWindowOpen
                                && isSheetVisible
                                && !isMiniaturized
                                && !isSystemSuspended
                                && !isExportBusy
                            XCTAssertEqual(
                                ProfileCardModel.canInitiateClipboardCopy(
                                    isWindowOpen: isWindowOpen,
                                    isSheetVisible: isSheetVisible,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended,
                                    isExportBusy: isExportBusy
                                ),
                                expected,
                                "Mismatch for isWindowOpen=\(isWindowOpen), isSheetVisible=\(isSheetVisible), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended), isExportBusy=\(isExportBusy)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 32)
    }

    func test_shouldApplyClipboardCopySideEffect_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isTaskCancelled in [false, true] {
            for isMatchingTaskID in [false, true] {
                for isWindowOpen in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            combinationsChecked += 1
                            let expected = !isTaskCancelled
                                && isMatchingTaskID
                                && isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                            XCTAssertEqual(
                                ProfileCardModel.shouldApplyClipboardCopySideEffect(
                                    isTaskCancelled: isTaskCancelled,
                                    isMatchingTaskID: isMatchingTaskID,
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                ),
                                expected,
                                "Mismatch for isTaskCancelled=\(isTaskCancelled), isMatchingTaskID=\(isMatchingTaskID), isWindowOpen=\(isWindowOpen), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 32)
    }

    func test_buildFromSnapshot_updatesSlotsAndCountsWhenRunningDockAppsChange() {
        let profile = BindingProfile(
            name: "Open Apps",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            slotSource: .runningDockApps
        )
        let names = [
            "com.apple.Safari": "Safari",
            "com.apple.Notes": "Notes",
            "com.apple.Terminal": "Terminal",
        ]

        let initialSnapshot = liveSnapshot(
            for: profile,
            running: ["com.apple.Safari", "com.apple.Notes"],
            names: names
        )
        let initialModel = ProfileCardModel.build(profile: profile, snapshot: initialSnapshot)
        XCTAssertEqual(initialModel.slotCount, 2)
        XCTAssertEqual(initialModel.populatedCount, 2)
        XCTAssertEqual(initialModel.slots.compactMap(\.displayName), ["Safari", "Notes"])

        // Launching Terminal and quitting Safari updates the rebuilt card model accurately.
        let updatedSnapshot = liveSnapshot(
            for: profile,
            running: ["com.apple.Notes", "com.apple.Terminal"],
            names: names
        )
        let updatedModel = ProfileCardModel.build(profile: profile, snapshot: updatedSnapshot)
        XCTAssertEqual(updatedModel.slotCount, 2)
        XCTAssertEqual(updatedModel.populatedCount, 2)
        XCTAssertEqual(updatedModel.slots.compactMap(\.displayName), ["Notes", "Terminal"])

        // Launching a third app expands the dynamic slot count cleanly.
        let expandedSnapshot = liveSnapshot(
            for: profile,
            running: ["com.apple.Safari", "com.apple.Notes", "com.apple.Terminal"],
            names: names
        )
        let expandedModel = ProfileCardModel.build(profile: profile, snapshot: expandedSnapshot)
        XCTAssertEqual(expandedModel.slotCount, 3)
        XCTAssertEqual(expandedModel.populatedCount, 3)
        XCTAssertEqual(expandedModel.slots.compactMap(\.displayName), ["Safari", "Notes", "Terminal"])
    }

    // MARK: - Sheet Modal & Export Initiation Policies

    func test_canDismissSheet_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isPresentingSavePanel in [false, true] {
            combinationsChecked += 1
            let expected = !isPresentingSavePanel
            XCTAssertEqual(
                ProfileCardModel.canDismissSheet(isPresentingSavePanel: isPresentingSavePanel),
                expected,
                "Mismatch for isPresentingSavePanel=\(isPresentingSavePanel)"
            )
        }
        XCTAssertEqual(combinationsChecked, 2)
    }

    func test_canMutatePreviewOptions_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isPresentingSavePanel in [false, true] {
            combinationsChecked += 1
            let expected = !isPresentingSavePanel
            XCTAssertEqual(
                ProfileCardModel.canMutatePreviewOptions(isPresentingSavePanel: isPresentingSavePanel),
                expected,
                "Mismatch for isPresentingSavePanel=\(isPresentingSavePanel)"
            )
        }
        XCTAssertEqual(combinationsChecked, 2)
    }

    func test_canInitiateSavePNG_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            for isPresentingSavePanel in [false, true] {
                                for isExportBusy in [false, true] {
                                    combinationsChecked += 1
                                    let expected = isWindowOpen
                                        && isSheetVisible
                                        && !isMiniaturized
                                        && !isSystemSuspended
                                        && !hasActiveModalWindow
                                        && !isPresentingSavePanel
                                        && !isExportBusy
                                    XCTAssertEqual(
                                        ProfileCardModel.canInitiateSavePNG(
                                            isWindowOpen: isWindowOpen,
                                            isSheetVisible: isSheetVisible,
                                            isMiniaturized: isMiniaturized,
                                            isSystemSuspended: isSystemSuspended,
                                            hasActiveModalWindow: hasActiveModalWindow,
                                            isPresentingSavePanel: isPresentingSavePanel,
                                            isExportBusy: isExportBusy
                                        ),
                                        expected,
                                        "Mismatch for isWindowOpen=\(isWindowOpen), isSheetVisible=\(isSheetVisible), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended), hasActiveModalWindow=\(hasActiveModalWindow), isPresentingSavePanel=\(isPresentingSavePanel), isExportBusy=\(isExportBusy)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 128)
    }
}
