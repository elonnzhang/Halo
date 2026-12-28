import XCTest
@testable import HaloCore

final class BindingProfileTests: XCTestCase {
    func test_freshDefault_hasEmptyBindings() {
        let p = BindingProfile.freshDefault()
        XCTAssertEqual(p.name, "Default")
        XCTAssertEqual(p.pinnedBundleIDs.count, 8)
        XCTAssertTrue(p.pinnedBundleIDs.allSatisfy { $0 == nil })
        XCTAssertTrue(p.overflowPinnedBundleIDs.isEmpty)
        XCTAssertTrue(p.identityOverrides.isEmpty)
    }

    func test_codable_roundTripPreservesAllFields() throws {
        var p = BindingProfile.freshDefault()
        p.name = "Coding"
        p.pinnedBundleIDs = Array(repeating: nil, count: 10)
        p.pinnedBundleIDs[0] = "com.apple.Terminal"
        p.pinnedBundleIDs[3] = "com.microsoft.VSCode"
        p.overflowPinnedBundleIDs = ["com.figma.Desktop"]
        p.identityOverrides = [
            "com.apple.Terminal": IdentityColor(lightness: 0.5, chroma: 0.4, hue: 200)
        ]
        p.displayTrigger = .externalDisplay

        let data = try JSONEncoder().encode(p)
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: data)
        XCTAssertEqual(decoded, p)
        XCTAssertEqual(decoded.displayTrigger, .externalDisplay)
    }

    func test_legacyJSONWithoutDisplayTrigger_decodesAsAny() throws {
        let id = UUID()
        let legacyJSON = """
        {
          "id": "\(id.uuidString)",
          "name": "Legacy",
          "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
          "overflowPinnedBundleIDs": [],
          "identityOverrides": {},
          "slotCount": 4,
          "frequencyProfile": "balanced",
          "triggerBundleIDs": [],
          "slotSource": "usageAndPins"
        }
        """
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.name, "Legacy")
        XCTAssertEqual(decoded.displayTrigger, .any)
    }

    func test_legacyJSONWithoutSpatialMemoryMode_decodesAsFalse() throws {
        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "name": "Legacy",
          "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
          "overflowPinnedBundleIDs": [],
          "identityOverrides": {}
        }
        """
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.spatialMemoryMode)
        XCTAssertFalse(decoded.isSpatialMemoryActive)
        XCTAssertFalse(BindingProfile(name: "Fresh").spatialMemoryMode)
    }

    func test_spatialMemoryMode_trueRoundTrips() throws {
        let profile = BindingProfile(
            name: "Muscle",
            pinnedBundleIDs: ["com.apple.Safari", nil, "com.apple.Terminal", nil],
            slotCount: 4,
            spatialMemoryMode: true
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
        XCTAssertTrue(decoded.spatialMemoryMode)
        XCTAssertTrue(decoded.isSpatialMemoryActive)
    }

    func test_spatialMemoryMode_inactiveForRunningDockApps() {
        var profile = BindingProfile.dockRunningDefault()
        profile.spatialMemoryMode = true
        XCTAssertFalse(profile.isSpatialMemoryActive)
    }

    @MainActor
    func test_appPreferences_spatialMemoryMode_persistsOnActiveProfileOnly() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let other = prefs.addProfile(name: "Other", slotSource: .usageAndPins)
        XCTAssertFalse(prefs.spatialMemoryMode)

        prefs.spatialMemoryMode = true
        XCTAssertTrue(prefs.activeProfile.spatialMemoryMode)
        XCTAssertFalse(prefs.profiles.first { $0.id == other.id }!.spatialMemoryMode)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.spatialMemoryMode)
    }

    func test_displayTrigger_roundTripAllCases() throws {
        for trigger in ProfileDisplayTrigger.allCases {
            let profile = BindingProfile(name: "Scene-\(trigger.rawValue)", displayTrigger: trigger)
            let data = try JSONEncoder().encode(profile)
            let decoded = try JSONDecoder().decode(BindingProfile.self, from: data)
            XCTAssertEqual(decoded.displayTrigger, trigger)
        }
    }

    func test_resizingSmaller_spillsTailPinsIntoOverflow() {
        var p = BindingProfile.freshDefault()
        p.pinnedBundleIDs[0] = "a"
        p.pinnedBundleIDs[5] = "f"
        p.pinnedBundleIDs[7] = "h"
        let smaller = p.resizing(slotCount: 6)
        XCTAssertEqual(smaller.pinnedBundleIDs.count, 6)
        XCTAssertEqual(smaller.pinnedBundleIDs[0], "a")
        XCTAssertEqual(smaller.pinnedBundleIDs[5], "f")
        XCTAssertEqual(smaller.overflowPinnedBundleIDs, ["h"])
    }

    func test_resizingLarger_replacesOverflowIntoLeadingEmptySlots() {
        var p = BindingProfile.freshDefault()
        p.pinnedBundleIDs = ["a", nil, "c", nil]
        p.overflowPinnedBundleIDs = ["e", "f"]
        let larger = p.resizing(slotCount: 8)
        XCTAssertEqual(larger.pinnedBundleIDs.count, 8)
        XCTAssertEqual(larger.pinnedBundleIDs[0], "a")
        XCTAssertEqual(larger.pinnedBundleIDs[1], "e")
        XCTAssertEqual(larger.pinnedBundleIDs[2], "c")
        XCTAssertEqual(larger.pinnedBundleIDs[3], "f")
        XCTAssertTrue(larger.pinnedBundleIDs[4..<8].allSatisfy { $0 == nil })
        XCTAssertTrue(larger.overflowPinnedBundleIDs.isEmpty)
    }

    func test_resizingToSameSize_isIdentity() {
        var p = BindingProfile.freshDefault()
        p.pinnedBundleIDs[3] = "x"
        let same = p.resizing(slotCount: 8)
        XCTAssertEqual(same, p)
    }

    func test_resizingClampsTo4Through12() {
        let p = BindingProfile.freshDefault()
        XCTAssertEqual(p.resizing(slotCount: 2).pinnedBundleIDs.count, 4)
        XCTAssertEqual(p.resizing(slotCount: 99).pinnedBundleIDs.count, 12)
    }

    @MainActor
    func test_cloneProfileInheritsSpatialMemoryMode_freshProfileDefaultsFalse() {
        let suite = "halo.test.clone.spatial.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = AppPreferences(defaults: defaults)
        let sourceID = prefs.activeProfileID
        prefs.spatialMemoryMode = true
        XCTAssertTrue(prefs.activeProfile.spatialMemoryMode)

        let cloned = prefs.addProfile(name: "Cloned", cloning: sourceID)
        XCTAssertTrue(cloned.spatialMemoryMode)

        let fresh = prefs.addProfile(name: "Fresh", cloning: nil)
        XCTAssertFalse(fresh.spatialMemoryMode)
    }

    // MARK: - Pin rotation & slot swap primitives

    func test_rotatingPins_clockwise_shiftsSlotsAndPreservesMetadata() {
        let tint = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 230)
        let overrides = ["com.apple.Safari": IdentityColor(lightness: 0.6, chroma: 0.2, hue: 210)]
        let profile = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", nil, "com.apple.Terminal", nil, nil, "com.microsoft.VSCode"],
            overflowPinnedBundleIDs: ["com.figma.Desktop"],
            identityOverrides: overrides,
            slotCount: 6,
            tint: tint,
            frequencyProfile: .mruOnly,
            triggerBundleIDs: ["com.apple.dt.Xcode"],
            slotSource: .usageAndPins,
            displayTrigger: .externalDisplay,
            spatialMemoryMode: true
        )

        let rotated = profile.rotatingPins(by: 1)
        XCTAssertEqual(rotated.pinnedBundleIDs, [
            "com.microsoft.VSCode",
            "com.apple.Safari",
            nil,
            "com.apple.Terminal",
            nil,
            nil,
        ])
        XCTAssertEqual(rotated.overflowPinnedBundleIDs, ["com.figma.Desktop"])
        XCTAssertEqual(rotated.identityOverrides, overrides)
        XCTAssertEqual(rotated.tint, tint)
        XCTAssertEqual(rotated.frequencyProfile, .mruOnly)
        XCTAssertEqual(rotated.triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(rotated.displayTrigger, .externalDisplay)
        XCTAssertTrue(rotated.spatialMemoryMode)
    }

    func test_rotatingPins_counterClockwise_wrapsSlot0ToLastSlot() {
        let profile = BindingProfile(
            name: "Compass",
            pinnedBundleIDs: ["a", nil, "c", "d"],
            overflowPinnedBundleIDs: ["overflow.app"],
            slotCount: 4
        )

        let rotated = profile.rotatingPins(by: -1)
        XCTAssertEqual(rotated.pinnedBundleIDs, [nil, "c", "d", "a"])
        XCTAssertEqual(rotated.overflowPinnedBundleIDs, ["overflow.app"])
    }

    func test_rotatingPins_wrapAroundAndArbitraryDeltas() {
        let profile = BindingProfile(
            name: "Eight",
            pinnedBundleIDs: ["a", nil, "c", nil, nil, "f", nil, nil],
            slotCount: 8
        )

        XCTAssertEqual(profile.rotatingPins(by: 0), profile)
        XCTAssertEqual(profile.rotatingPins(by: 8), profile)
        XCTAssertEqual(profile.rotatingPins(by: -8), profile)
        XCTAssertEqual(profile.rotatingPins(by: -10), profile.rotatingPins(by: -2))
        XCTAssertEqual(profile.rotatingPins(by: -10).pinnedBundleIDs, [
            "c", nil, nil, "f", nil, nil, "a", nil,
        ])
        XCTAssertEqual(profile.rotatingPins(by: 11), profile.rotatingPins(by: 3))
    }

    func test_rotatingPins_noOpWhenAllNil() {
        let empty = BindingProfile(
            name: "Empty",
            pinnedBundleIDs: Array(repeating: nil, count: 6),
            slotCount: 6
        )
        XCTAssertEqual(empty.rotatingPins(by: 1), empty)
        XCTAssertEqual(empty.rotatingPins(by: -1), empty)
    }

    func test_rotatingPins_andSwappingSlots_clampOutOfRangeSlotCountAndHandleExtremeDeltas() {
        var tiny = BindingProfile(name: "Tiny", pinnedBundleIDs: ["a"], slotCount: 4)
        tiny.slotCount = 1
        let rotatedTiny = tiny.rotatingPins(by: 1)
        XCTAssertEqual(rotatedTiny.slotCount, 4)
        XCTAssertEqual(rotatedTiny.pinnedBundleIDs, [nil, "a", nil, nil])

        var negative = BindingProfile(name: "Neg", pinnedBundleIDs: ["a", nil, "c"], slotCount: 4)
        negative.slotCount = -5
        let swappedNeg = negative.swappingSlots(0, 3)
        XCTAssertEqual(swappedNeg.slotCount, 4)
        XCTAssertEqual(swappedNeg.pinnedBundleIDs, [nil, nil, "c", "a"])

        var huge = BindingProfile(name: "Huge", pinnedBundleIDs: ["a", "b"], slotCount: 12)
        huge.slotCount = Int.max
        let rotatedHuge = huge.rotatingPins(by: 1)
        XCTAssertEqual(rotatedHuge.slotCount, 12)
        XCTAssertEqual(rotatedHuge.pinnedBundleIDs.count, 12)
        XCTAssertEqual(rotatedHuge.pinnedBundleIDs[1], "a")
        XCTAssertEqual(rotatedHuge.pinnedBundleIDs[2], "b")

        let swappedHuge = huge.swappingSlots(0, 11)
        XCTAssertEqual(swappedHuge.slotCount, 12)
        XCTAssertEqual(swappedHuge.pinnedBundleIDs.count, 12)
        XCTAssertEqual(swappedHuge.pinnedBundleIDs[0], nil)
        XCTAssertEqual(swappedHuge.pinnedBundleIDs[11], "a")
        // Index >= clamped max (12) is rejected even though raw slotCount was Int.max.
        XCTAssertEqual(huge.swappingSlots(0, 12), huge)

        // Extreme deltas (Int.max and Int.min) never overflow.
        let six = BindingProfile(
            name: "Six",
            pinnedBundleIDs: ["a", nil, "c", nil, nil, "f"],
            slotCount: 6
        )
        // Int.max % 6 == 1 -> shift +1
        XCTAssertEqual(six.rotatingPins(by: Int.max), six.rotatingPins(by: 1))
        // Int.min % 6 == -2 -> shift +4 (same as -2)
        XCTAssertEqual(six.rotatingPins(by: Int.min), six.rotatingPins(by: -2))

        let four = BindingProfile(
            name: "Four",
            pinnedBundleIDs: ["a", nil, "c", nil],
            slotCount: 4
        )
        // Int.max % 4 == 3 -> shift -1; Int.min % 4 == 0 -> no-op
        XCTAssertEqual(four.rotatingPins(by: Int.max), four.rotatingPins(by: -1))
        XCTAssertEqual(four.rotatingPins(by: Int.min), four)
    }

    func test_rotatingPins_normalizesPinLengthWithoutMutatingOverflow() {
        let shortPins = BindingProfile(
            name: "Short",
            pinnedBundleIDs: ["a", nil],
            overflowPinnedBundleIDs: ["x"],
            slotCount: 4
        )
        let rotatedShort = shortPins.rotatingPins(by: 1)
        XCTAssertEqual(rotatedShort.pinnedBundleIDs, [nil, "a", nil, nil])
        XCTAssertEqual(rotatedShort.overflowPinnedBundleIDs, ["x"])
    }

    func test_swappingSlots_validSwapAndGuards() {
        let profile = BindingProfile(
            name: "Swap",
            pinnedBundleIDs: ["a", nil, "c", nil],
            overflowPinnedBundleIDs: ["z"],
            slotCount: 4,
            spatialMemoryMode: true
        )

        let swappedTwo = profile.swappingSlots(0, 2)
        XCTAssertEqual(swappedTwo.pinnedBundleIDs, ["c", nil, "a", nil])
        XCTAssertEqual(swappedTwo.overflowPinnedBundleIDs, ["z"])
        XCTAssertTrue(swappedTwo.spatialMemoryMode)

        let swappedWithNil = profile.swappingSlots(0, 3)
        XCTAssertEqual(swappedWithNil.pinnedBundleIDs, [nil, nil, "c", "a"])

        // Out-of-bounds, same-index, and both-nil are no-ops.
        XCTAssertEqual(profile.swappingSlots(-1, 2), profile)
        XCTAssertEqual(profile.swappingSlots(0, 4), profile)
        XCTAssertEqual(profile.swappingSlots(2, 2), profile)
        XCTAssertEqual(profile.swappingSlots(1, 3), profile)
    }

    @MainActor
    func test_appPreferences_rotateActiveProfilePins_persistsAndGuardsRunningDockApps() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Default profile is .runningDockApps — even if a pin is set, rotate must no-op.
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        XCTAssertEqual(prefs.slotSource, .runningDockApps)
        prefs.rotateActiveProfilePins(by: 1)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertNil(prefs.pinnedBundleIDs[1])

        // Create two .usageAndPins profiles so we verify active-only scoping and persistence.
        let other = prefs.addProfile(name: "Other", slotSource: .usageAndPins)
        prefs.switchToProfile(other.id)
        prefs.setPinnedBundleID("com.apple.Notes", at: 0)

        let work = prefs.addProfile(name: "Work", slotSource: .usageAndPins)
        prefs.switchToProfile(work.id)
        prefs.slotCount = 4

        // All-nil pins is a no-op.
        prefs.rotateActiveProfilePins(by: 1)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, nil, nil])

        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 2)

        prefs.rotateActiveProfilePins(by: 1)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, "com.apple.Safari", nil, "com.apple.Terminal"])

        prefs.rotateActiveProfilePins(by: -2)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, "com.apple.Terminal", nil, "com.apple.Safari"])

        // Other profile stays untouched.
        let otherAfter = prefs.profiles.first { $0.id == other.id }
        XCTAssertEqual(otherAfter?.pinnedBundleIDs.first ?? nil, "com.apple.Notes")

        // Persists across reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, work.id)
        XCTAssertEqual(reloaded.pinnedBundleIDs, [nil, "com.apple.Terminal", nil, "com.apple.Safari"])
    }

    @MainActor
    func test_appPreferences_swapActiveProfileSlots_persistsAndGuardsRunningDockApps() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Default profile is .runningDockApps — swap must no-op.
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Finder", at: 2)
        prefs.swapActiveProfileSlots(0, 2)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertEqual(prefs.pinnedBundleIDs[2], "com.apple.Finder")

        let work = prefs.addProfile(name: "Work", slotSource: .usageAndPins)
        prefs.switchToProfile(work.id)
        prefs.slotCount = 4
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 2)

        // Out-of-bounds and same-index are no-ops.
        prefs.swapActiveProfileSlots(-1, 2)
        prefs.swapActiveProfileSlots(0, 9)
        prefs.swapActiveProfileSlots(2, 2)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, "com.apple.Terminal", nil])

        // Valid swap persists.
        prefs.swapActiveProfileSlots(0, 3)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, "com.apple.Terminal", "com.apple.Safari"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, work.id)
        XCTAssertEqual(reloaded.pinnedBundleIDs, [nil, nil, "com.apple.Terminal", "com.apple.Safari"])
    }

    func test_rotatingPins_andSwappingSlots_spillExcessPinsIntoOverflow() {
        let oversized = BindingProfile(
            name: "Oversized",
            pinnedBundleIDs: ["a", "b", "c", "d", "e", nil, "f"],
            overflowPinnedBundleIDs: ["old"],
            slotCount: 4
        )
        let rotated = oversized.rotatingPins(by: 1)
        XCTAssertEqual(rotated.pinnedBundleIDs, ["d", "a", "b", "c"])
        XCTAssertEqual(rotated.overflowPinnedBundleIDs, ["old", "e", "f"])

        let swapped = oversized.swappingSlots(0, 3)
        XCTAssertEqual(swapped.pinnedBundleIDs, ["d", "b", "c", "a"])
        XCTAssertEqual(swapped.overflowPinnedBundleIDs, ["old", "e", "f"])
    }

    // MARK: - resizing shrink/grow deduplication (Wave-12 P2 #7)

    func test_resizingSmaller_skipsSpilledPinsAlreadyVisibleOrInOverflow() {
        let profile = BindingProfile(
            name: "DedupShrink",
            pinnedBundleIDs: ["a", "b", "c", "d", "a", "e", "e", "f"],
            overflowPinnedBundleIDs: ["f"],
            slotCount: 8
        )
        let shrunk = profile.resizing(slotCount: 4)
        XCTAssertEqual(shrunk.pinnedBundleIDs, ["a", "b", "c", "d"])
        XCTAssertEqual(shrunk.overflowPinnedBundleIDs, ["f", "e"])
    }

    func test_resizingLarger_dropsStaleOverflowEntriesAlreadyInVisiblePinsAndDedupes() {
        let profile = BindingProfile(
            name: "DedupGrow",
            pinnedBundleIDs: ["a", nil, "c", nil],
            overflowPinnedBundleIDs: ["a", "e", "e", "c", "f", "g", "g"],
            slotCount: 4
        )
        let grown = profile.resizing(slotCount: 5)
        // Slots: ["a", "e", "c", "f", "g"] — no duplicate visible pins, stale "a"/"c" dropped.
        XCTAssertEqual(grown.pinnedBundleIDs, ["a", "e", "c", "f", "g"])
        XCTAssertTrue(grown.overflowPinnedBundleIDs.isEmpty)

        // When overflow exceeds available empty slots, remaining overflow is also deduped and excludes visible pins.
        let full = BindingProfile(
            name: "DedupGrowRemaining",
            pinnedBundleIDs: ["a", "b", "c", "d"],
            overflowPinnedBundleIDs: ["a", "e", "b", "f", "f", "g", "e"],
            slotCount: 4
        )
        let grownOne = full.resizing(slotCount: 5)
        XCTAssertEqual(grownOne.pinnedBundleIDs, ["a", "b", "c", "d", "e"])
        XCTAssertEqual(grownOne.overflowPinnedBundleIDs, ["f", "g"])
    }

    // MARK: - hasClearableBindings

    @MainActor
    func test_hasClearableBindings_tracksVisiblePinsOverflowPinsIdentityOverridesAndClearing() {
        // Completely empty profile -> false.
        let empty = BindingProfile.freshDefault()
        XCTAssertFalse(empty.hasClearableBindings)

        // Visible pin only -> true.
        var visibleOnly = BindingProfile.freshDefault()
        visibleOnly.pinnedBundleIDs[2] = "com.apple.Safari"
        XCTAssertTrue(visibleOnly.hasClearableBindings)

        // Overflow pin only (e.g. shrunk slotCount then visible slots cleared) -> true.
        var overflowOnly = BindingProfile.freshDefault()
        overflowOnly.overflowPinnedBundleIDs = ["com.figma.Desktop"]
        XCTAssertTrue(overflowOnly.hasClearableBindings)

        // Identity override only (e.g. on an auto-filled / Dock slot) -> true.
        var overrideOnly = BindingProfile.freshDefault()
        overrideOnly.identityOverrides = [
            "com.apple.Terminal": IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210),
        ]
        XCTAssertTrue(overrideOnly.hasClearableBindings)

        // End-to-end with AppPreferences.clearAllBindings(): false after clearing each state.
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        XCTAssertFalse(prefs.activeProfile.hasClearableBindings)

        // Overflow-only state cleared cleanly.
        prefs.mutateProfiles { profiles in
            profiles[0].overflowPinnedBundleIDs = ["com.apple.Notes"]
            return true
        }
        XCTAssertTrue(prefs.activeProfile.hasClearableBindings)
        prefs.clearAllBindings()
        XCTAssertFalse(prefs.activeProfile.hasClearableBindings)
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.isEmpty)

        // Identity-override-only state cleared cleanly.
        prefs.setIdentityOverride(IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210), for: "com.apple.Safari")
        XCTAssertTrue(prefs.activeProfile.hasClearableBindings)
        prefs.clearAllBindings()
        XCTAssertFalse(prefs.activeProfile.hasClearableBindings)
        XCTAssertTrue(prefs.activeProfile.identityOverrides.isEmpty)
    }

    // MARK: - launchablePinnedBundleIDs

    func test_launchablePinnedBundleIDs_capsTrimsDropsBlanksAndDeduplicatesInOrder() {
        // Empty / all-nil / all-blank returns [].
        XCTAssertEqual(BindingProfile.freshDefault().launchablePinnedBundleIDs, [])
        let blanksOnly = BindingProfile(
            name: "Blanks",
            pinnedBundleIDs: [nil, "", "   ", "\n\t "],
            slotCount: 4
        )
        XCTAssertEqual(blanksOnly.launchablePinnedBundleIDs, [])

        // Caps to slotCount, trims whitespace, skips nil/blanks, and deduplicates in slot order.
        let mixed = BindingProfile(
            name: "Mixed",
            pinnedBundleIDs: [
                " com.apple.Safari ",
                nil,
                "   ",
                "\tcom.apple.Notes\n",
                "com.apple.Safari",
                "com.apple.Terminal",
                "com.apple.Mail",      // beyond slotCount (6)
                "com.apple.Finder",    // beyond slotCount (6)
            ],
            slotCount: 6
        )
        XCTAssertEqual(mixed.launchablePinnedBundleIDs, [
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.Terminal",
        ])

        // Out-of-range mutated slotCount clamps to 4...12.
        var tiny = BindingProfile(
            name: "Tiny",
            pinnedBundleIDs: ["a", "b", "c", "d", "e"],
            slotCount: 4
        )
        tiny.slotCount = 1
        XCTAssertEqual(tiny.launchablePinnedBundleIDs, ["a", "b", "c", "d"])

        var huge = BindingProfile(
            name: "Huge",
            pinnedBundleIDs: (0..<15).map { "app.\($0)" },
            slotCount: 12
        )
        huge.slotCount = 99
        XCTAssertEqual(huge.launchablePinnedBundleIDs, (0..<12).map { "app.\($0)" })
    }

    func test_launchablePinnedBundleIDs_ignoresOverflowAndHandlesShortArraysAndWhitespaceDuplicates() {
        // Overflow pins are excluded; only visible wheel slots are launchable.
        let withOverflow = BindingProfile(
            name: "Overflow",
            pinnedBundleIDs: ["com.apple.Safari", "  com.apple.Safari\t", "com.apple.Notes", nil],
            overflowPinnedBundleIDs: ["com.figma.Desktop", "com.apple.Mail"],
            slotCount: 4
        )
        XCTAssertEqual(withOverflow.launchablePinnedBundleIDs, [
            "com.apple.Safari",
            "com.apple.Notes",
        ])

        // Short pin array (fewer entries than slotCount) succeeds cleanly without padding noise.
        let shortPins = BindingProfile(
            name: "Short",
            pinnedBundleIDs: [nil, " com.apple.Terminal "],
            slotCount: 8
        )
        XCTAssertEqual(shortPins.launchablePinnedBundleIDs, ["com.apple.Terminal"])
    }

    // MARK: - canPinEmptySlot

    func test_canPinEmptySlot_rejectsRunningDockAppsAndOutOfBoundsSlots() {
        let dockProfile = BindingProfile.dockRunningDefault(slotCount: 8)
        for slot in [-1, 0, 1, 3, 7, 8, 12] {
            XCTAssertFalse(
                dockProfile.canPinEmptySlot(at: slot),
                ".runningDockApps must reject slot \(slot)"
            )
        }

        let usageProfile = BindingProfile(
            name: "Work",
            pinnedBundleIDs: Array(repeating: nil, count: 6),
            slotCount: 6,
            slotSource: .usageAndPins
        )
        for slot in 0..<6 {
            XCTAssertTrue(
                usageProfile.canPinEmptySlot(at: slot),
                ".usageAndPins should allow slot \(slot) within slotCount 6"
            )
        }
        for slot in [-2, -1, 6, 7, 12] {
            XCTAssertFalse(
                usageProfile.canPinEmptySlot(at: slot),
                ".usageAndPins must reject out-of-bounds slot \(slot)"
            )
        }

        // Out-of-range slotCount clamps to 4...12.
        var tiny = BindingProfile(name: "Tiny", slotCount: 4, slotSource: .usageAndPins)
        tiny.slotCount = 3
        for slot in 0..<4 {
            XCTAssertTrue(tiny.canPinEmptySlot(at: slot))
        }
        XCTAssertFalse(tiny.canPinEmptySlot(at: -1))
        XCTAssertFalse(tiny.canPinEmptySlot(at: 4))

        var huge = BindingProfile(name: "Huge", slotCount: 12, slotSource: .usageAndPins)
        huge.slotCount = 20
        for slot in 0..<12 {
            XCTAssertTrue(huge.canPinEmptySlot(at: slot))
        }
        XCTAssertFalse(huge.canPinEmptySlot(at: -1))
        XCTAssertFalse(huge.canPinEmptySlot(at: 12))
    }

    // MARK: - Batch 207 / Wave-89: Whitespace/blank bundleID normalization

    @MainActor
    func test_hasClearableBindings_ignoresWhitespaceOnlyEntries_andClearAllBindingsStillClearsDirtyWhitespace() {
        let color = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210)

        let whitespacePinsOnly = BindingProfile(
            name: "BlankPins",
            pinnedBundleIDs: ["", "   ", "\t\n", nil],
            slotCount: 4
        )
        XCTAssertFalse(whitespacePinsOnly.hasClearableBindings)

        let whitespaceOverflowOnly = BindingProfile(
            name: "BlankOverflow",
            pinnedBundleIDs: [nil, nil, nil, nil],
            overflowPinnedBundleIDs: ["", "  \n\t "],
            slotCount: 4
        )
        XCTAssertFalse(whitespaceOverflowOnly.hasClearableBindings)

        let whitespaceOverridesOnly = BindingProfile(
            name: "BlankOverrides",
            pinnedBundleIDs: [nil, nil, nil, nil],
            identityOverrides: ["": color, "   \t": color],
            slotCount: 4
        )
        XCTAssertFalse(whitespaceOverridesOnly.hasClearableBindings)

        let allWhitespace = BindingProfile(
            name: "AllBlank",
            pinnedBundleIDs: [" ", "\n", nil, "\t"],
            overflowPinnedBundleIDs: ["  ", ""],
            identityOverrides: ["   ": color],
            slotCount: 4
        )
        XCTAssertFalse(allWhitespace.hasClearableBindings)

        // Any single non-empty trimmed entry across pins, overflow, or overrides reports true.
        var paddedPin = allWhitespace
        paddedPin.pinnedBundleIDs[1] = "  com.apple.Safari \n"
        XCTAssertTrue(paddedPin.hasClearableBindings)

        var paddedOverflow = allWhitespace
        paddedOverflow.overflowPinnedBundleIDs.append("\tcom.apple.Notes ")
        XCTAssertTrue(paddedOverflow.hasClearableBindings)

        var paddedOverride = allWhitespace
        paddedOverride.identityOverrides[" com.apple.Terminal "] = color
        XCTAssertTrue(paddedOverride.hasClearableBindings)

        // clearAllBindings() still clears dirty whitespace-only overflow/overrides unconditionally.
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = [nil, nil, nil, nil]
            profiles[0].overflowPinnedBundleIDs = ["   ", "\t"]
            profiles[0].identityOverrides = ["  ": color]
            return true
        }
        XCTAssertFalse(prefs.activeProfile.hasClearableBindings)
        prefs.clearAllBindings()
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs, [nil, nil, nil, nil])
        XCTAssertTrue(prefs.activeProfile.overflowPinnedBundleIDs.isEmpty)
        XCTAssertTrue(prefs.activeProfile.identityOverrides.isEmpty)
    }

    func test_resizing_normalizesWhitespaceBlanksAndDuplicatesAcrossSameShrinkAndGrow() {
        // Same-length resize normalizes dirty pins & overflow without pulling overflow into nil slots.
        let dirtySame = BindingProfile(
            name: "DirtySame",
            pinnedBundleIDs: [" com.a ", "   ", "com.a", "\tcom.b\n"],
            overflowPinnedBundleIDs: [" com.b ", "  ", "\tcom.c ", "com.c", ""],
            slotCount: 4
        )
        let normalizedSame = dirtySame.resizing(slotCount: 4)
        XCTAssertEqual(normalizedSame.slotCount, 4)
        XCTAssertEqual(normalizedSame.pinnedBundleIDs, ["com.a", nil, nil, "com.b"])
        XCTAssertEqual(normalizedSame.overflowPinnedBundleIDs, ["com.c"])

        // Shrink drops blank tail entries, trims padded IDs, deduplicates against visible & existing overflow,
        // and preserves existing overflow before spilled tail pins.
        let dirtyShrink = BindingProfile(
            name: "DirtyShrink",
            pinnedBundleIDs: [
                " com.a ",
                "   ",
                "com.a",
                " com.b\t",
                "   ",
                " com.b ",
                " com.e ",
                "\ncom.f ",
                "com.e",
            ],
            overflowPinnedBundleIDs: ["  ", " com.f ", "com.a", " com.g ", "com.g"],
            slotCount: 8
        )
        let shrunk = dirtyShrink.resizing(slotCount: 4)
        XCTAssertEqual(shrunk.slotCount, 4)
        XCTAssertEqual(shrunk.pinnedBundleIDs, ["com.a", nil, nil, "com.b"])
        XCTAssertEqual(shrunk.overflowPinnedBundleIDs, ["com.f", "com.g", "com.e"])

        // Grow converts blank/duplicate slots to nil so they backfill cleanly from normalized overflow.
        let dirtyGrow = BindingProfile(
            name: "DirtyGrow",
            pinnedBundleIDs: [" com.a ", "   ", "com.a", "\t\n"],
            overflowPinnedBundleIDs: ["", " com.a ", " com.d ", "com.d", " com.e ", "com.f", "com.g", " com.h "],
            slotCount: 4
        )
        let grown = dirtyGrow.resizing(slotCount: 6)
        XCTAssertEqual(grown.slotCount, 6)
        XCTAssertEqual(grown.pinnedBundleIDs, ["com.a", "com.d", "com.e", "com.f", "com.g", "com.h"])
        XCTAssertTrue(grown.overflowPinnedBundleIDs.isEmpty)
    }

    func test_rotatingPins_andSwappingSlots_normalizeWhitespaceBlanksAndIgnoreWhitespaceOnlySlots() {
        // Whitespace-only slots are treated as empty -> rotatingPins is a no-op.
        let blanksOnly = BindingProfile(
            name: "BlanksOnly",
            pinnedBundleIDs: ["", "   ", "\t\n", nil],
            slotCount: 4
        )
        XCTAssertEqual(blanksOnly.rotatingPins(by: 1), blanksOnly)
        XCTAssertEqual(blanksOnly.rotatingPins(by: -1), blanksOnly)

        // Swapping two effectively-empty slots (whitespace vs nil) is a no-op.
        let swapBlanks = BindingProfile(
            name: "SwapBlanks",
            pinnedBundleIDs: ["com.a", "   ", nil, "com.d"],
            slotCount: 4
        )
        XCTAssertEqual(swapBlanks.swappingSlots(1, 2), swapBlanks)

        // Rotating and swapping oversized dirty profiles normalize visible + overflow and never spill blanks.
        let dirtyOversized = BindingProfile(
            name: "DirtyOversized",
            pinnedBundleIDs: [" com.a ", "   ", "com.a", " com.d\t", "   ", " com.e ", "com.a", "com.e"],
            overflowPinnedBundleIDs: ["  ", "com.d", " com.z ", "com.z"],
            slotCount: 4
        )
        let rotated = dirtyOversized.rotatingPins(by: 1)
        XCTAssertEqual(rotated.pinnedBundleIDs, ["com.d", "com.a", nil, nil])
        XCTAssertEqual(rotated.overflowPinnedBundleIDs, ["com.z", "com.e"])

        let swapped = dirtyOversized.swappingSlots(0, 1)
        XCTAssertEqual(swapped.pinnedBundleIDs, [nil, "com.a", nil, "com.d"])
        XCTAssertEqual(swapped.overflowPinnedBundleIDs, ["com.z", "com.e"])
    }

    // MARK: - PinPickerSessionPolicy.reconcile (Wave-93 Batch 215)

    func test_pinPickerSessionPolicy_reconcile_tracksProfileLifecycleAndPinnability() {
        let workID = UUID()
        let personalID = UUID()
        var work = BindingProfile(
            id: workID,
            name: "Work",
            pinnedBundleIDs: Array(repeating: nil, count: 6),
            slotCount: 6,
            slotSource: .usageAndPins
        )
        let personal = BindingProfile(
            id: personalID,
            name: "Personal",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            slotSource: .usageAndPins
        )

        // 1. Single profile valid -> .keep(profileName: nil).
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [work]),
            .keep(profileName: nil)
        )

        // 2. Multi-profile valid -> .keep(profileName: profile.name).
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [work, personal]),
            .keep(profileName: "Work")
        )

        // 3. Profile renamed -> .keep(profileName: newName).
        work.name = "Deep Work"
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [work, personal]),
            .keep(profileName: "Deep Work")
        )

        // 4. Sibling deleted down to 1 -> .keep(profileName: nil).
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [work]),
            .keep(profileName: nil)
        )

        // 5. Target profile deleted -> .dismiss.
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [personal]),
            .dismiss
        )
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: []),
            .dismiss
        )

        // 6. Profile switched to .runningDockApps -> .dismiss.
        var dockWork = work
        dockWork.slotSource = .runningDockApps
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 2, profiles: [dockWork, personal]),
            .dismiss
        )

        // 7. Profile slotCount shrunk so slot >= slotCount (and negative slot) -> .dismiss.
        let shrunkWork = work.resizing(slotCount: 4)
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 3, profiles: [shrunkWork, personal]),
            .keep(profileName: "Deep Work")
        )
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 4, profiles: [shrunkWork, personal]),
            .dismiss
        )
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: 5, profiles: [shrunkWork, personal]),
            .dismiss
        )
        XCTAssertEqual(
            PinPickerSessionPolicy.reconcile(profileID: workID, slot: -1, profiles: [shrunkWork, personal]),
            .dismiss
        )
    }
}
