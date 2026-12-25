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
}
