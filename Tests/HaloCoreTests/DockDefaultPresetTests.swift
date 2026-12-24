import XCTest
@testable import HaloCore

final class DockDefaultPresetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.68) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    private func record(_ id: String, name: String, activations: Int) -> UsageRecord {
        UsageRecord(
            app: AppRef(bundleID: id, name: name),
            activations: activations,
            lastUsed: now
        )
    }

    // MARK: - 1. BindingProfile Codable & factories

    func test_legacyJSONWithoutSlotSource_decodesAsUsageAndPins() throws {
        let id = UUID()
        let legacyJSON = """
        {
          "id": "\(id.uuidString)",
          "name": "Default",
          "pinnedBundleIDs": ["com.apple.Safari", null, null, null, null, null, null, null],
          "overflowPinnedBundleIDs": [],
          "identityOverrides": {},
          "slotCount": 8,
          "frequencyProfile": "balanced",
          "triggerBundleIDs": []
        }
        """

        let decoded = try JSONDecoder().decode(BindingProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.name, "Default")
        XCTAssertEqual(decoded.slotSource, .usageAndPins)
        XCTAssertEqual(decoded.pinnedBundleIDs[0], "com.apple.Safari")
    }

    func test_runningDockApps_codableRoundTrip_andFactories() throws {
        let preset = BindingProfile.dockRunningDefault(slotCount: 10)
        XCTAssertEqual(preset.name, "Default")
        XCTAssertEqual(preset.slotCount, 10)
        XCTAssertEqual(preset.pinnedBundleIDs.count, 10)
        XCTAssertTrue(preset.pinnedBundleIDs.allSatisfy { $0 == nil })
        XCTAssertEqual(preset.slotSource, .runningDockApps)

        let data = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: data)
        XCTAssertEqual(decoded, preset)
        XCTAssertEqual(decoded.slotSource, .runningDockApps)

        let fresh = BindingProfile.freshDefault()
        XCTAssertEqual(fresh.name, "Default")
        XCTAssertEqual(fresh.slotCount, 8)
        XCTAssertEqual(fresh.slotSource, .runningDockApps)

        let resized = preset.resizing(slotCount: 6)
        XCTAssertEqual(resized.slotCount, 6)
        XCTAssertEqual(resized.slotSource, .runningDockApps)
    }

    func test_profileTransfer_roundTripsRunningDockApps_andLegacyDefaultsToUsageAndPins() throws {
        let dockPreset = BindingProfile.dockRunningDefault(slotCount: 6)
        let encoded = try ProfileTransfer.encode(profiles: [dockPreset], exportedAt: nil)
        let decoded = try ProfileTransfer.decode(encoded)
        let materialized = try XCTUnwrap(decoded.profiles.first).makeBindingProfile(name: "Imported")
        XCTAssertEqual(materialized.slotSource, .runningDockApps)

        let legacyTransferJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Legacy",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null]
            }
          ]
        }
        """
        let legacyDoc = try ProfileTransfer.decode(Data(legacyTransferJSON.utf8))
        let legacyMaterialized = try XCTUnwrap(legacyDoc.profiles.first).makeBindingProfile(name: "Legacy")
        XCTAssertEqual(legacyMaterialized.slotSource, .usageAndPins)
    }

    // MARK: - 2. WheelSlotResolver with .runningDockApps

    func test_runningDockApps_zeroOpenApps_producesSingleEmptySlot() {
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: [record("com.apple.Safari", name: "Safari", activations: 50)],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 200) },
            slotSource: .runningDockApps,
            runningBundleIDs: []
        )

        XCTAssertEqual(snapshot.configuredSlotCount, 8)
        XCTAssertEqual(snapshot.displaySlotCount, 1)
        XCTAssertNil(snapshot.slots[0].app)
        XCTAssertFalse(snapshot.slots[0].isPinned)
    }

    func test_runningDockApps_threeOpenApps_showsExactCountWithDedupeAndBlocklist() {
        let running = [
            "com.apple.finder",
            "com.apple.dock",          // system blocklist -> excluded
            "com.apple.Safari",
            "com.apple.Safari",        // duplicate -> deduped preserving first occurrence
            "com.apple.loginwindow",   // system blocklist -> excluded
            "com.apple.Terminal",
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 180) },
            slotSource: .runningDockApps,
            runningBundleIDs: running
        )

        XCTAssertEqual(snapshot.displaySlotCount, 3)
        XCTAssertEqual(
            snapshot.slots.map { $0.app?.bundleID },
            ["com.apple.finder", "com.apple.Safari", "com.apple.Terminal"]
        )
        XCTAssertTrue(snapshot.slots.allSatisfy { !$0.isPinned })
    }

    func test_runningDockApps_tenOpenApps_expandsDynamicallyPastConfiguredSlotCount() {
        let running = (0..<10).map { "com.example.App\($0)" }

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 120) },
            slotSource: .runningDockApps,
            runningBundleIDs: running
        )

        XCTAssertEqual(snapshot.displaySlotCount, 10)
        XCTAssertEqual(
            snapshot.slots.map { $0.app?.bundleID },
            (0..<10).map { "com.example.App\($0)" }
        )
    }

    func test_runningDockApps_multiRingCounts_18_25_36_andCapAt36() {
        for (inputCount, expectedCount) in [(18, 18), (25, 25), (36, 36), (45, 36)] {
            let running = (0..<inputCount).map { "com.example.App\($0)" }
            let snapshot = WheelSlotResolver.resolve(
                slotCount: 8,
                frequencyProfile: .balanced,
                pinnedBundleIDs: Array(repeating: nil, count: 8),
                usageRecords: [],
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { _ in color(hue: 150) },
                slotSource: .runningDockApps,
                runningBundleIDs: running
            )

            XCTAssertEqual(WheelSlotResolver.maxDynamicSlotCount, 36)
            XCTAssertEqual(snapshot.displaySlotCount, expectedCount, "inputCount=\(inputCount)")
            XCTAssertEqual(
                snapshot.slots.map { $0.app?.bundleID },
                (0..<expectedCount).map { "com.example.App\($0)" },
                "inputCount=\(inputCount)"
            )
            XCTAssertEqual(snapshot.slots.map(\.index), Array(0..<expectedCount))
        }
    }

    func test_runningDockApps_mixedPinsAndManyOpenApps_appendsOverflowUpToMax() {
        let pins: [String?] = [nil, "com.apple.Safari", nil, "com.apple.Notes", nil, nil]
        let running = (0..<15).map { "com.example.Open\($0)" } + ["com.apple.Safari"]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 6,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 220) },
            slotSource: .runningDockApps,
            runningBundleIDs: running
        )

        // 2 explicit pins + 15 distinct non-pinned open apps = 17 slots
        XCTAssertEqual(snapshot.displaySlotCount, 17)
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.apple.Safari")
        XCTAssertTrue(snapshot.slots[1].isPinned)
        XCTAssertEqual(snapshot.slots[3].app?.bundleID, "com.apple.Notes")
        XCTAssertTrue(snapshot.slots[3].isPinned)
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.example.Open0")
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.example.Open1")
        XCTAssertEqual(snapshot.slots[4].app?.bundleID, "com.example.Open2")
        XCTAssertEqual(snapshot.slots[5].app?.bundleID, "com.example.Open3")
        XCTAssertEqual(snapshot.slots[6].app?.bundleID, "com.example.Open4")
        XCTAssertEqual(snapshot.slots[16].app?.bundleID, "com.example.Open14")
        XCTAssertFalse(snapshot.slots[16].isPinned)

        // With 40 open apps + 2 pins, safely caps at maxDynamicSlotCount (36).
        let manyRunning = (0..<40).map { "com.example.Many\($0)" }
        let capped = WheelSlotResolver.resolve(
            slotCount: 6,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 220) },
            slotSource: .runningDockApps,
            runningBundleIDs: manyRunning
        )
        XCTAssertEqual(capped.displaySlotCount, WheelSlotResolver.maxDynamicSlotCount)
        XCTAssertTrue(capped.slots[1].isPinned)
        XCTAssertTrue(capped.slots[3].isPinned)
    }

    func test_usageAndPins_remainsCappedAtConfiguredSlotCount() {
        let records = (0..<20).map { i in
            record("com.example.Usage\(i)", name: "Usage\(i)", activations: 100 - i)
        }
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 200) },
            slotSource: .usageAndPins,
            runningBundleIDs: (0..<20).map { "com.example.Open\($0)" }
        )

        XCTAssertEqual(snapshot.displaySlotCount, 8)
    }

    func test_runningDockApps_mixedPinsAndOpenApps_keepsPinIndicesAndFillsRemaining() {
        let pins: [String?] = [nil, "com.apple.Safari", nil, "com.apple.Notes", nil, nil]
        let running = [
            "com.apple.finder",
            "com.apple.Safari",   // already pinned -> excluded from auto-fill
            "com.apple.Terminal",
            "com.apple.dock",     // blocklisted -> excluded
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 6,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 220) },
            slotSource: .runningDockApps,
            runningBundleIDs: running
        )

        XCTAssertEqual(snapshot.displaySlotCount, 6)
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.apple.finder")
        XCTAssertFalse(snapshot.slots[0].isPinned)
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.apple.Safari")
        XCTAssertTrue(snapshot.slots[1].isPinned)
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.apple.Terminal")
        XCTAssertFalse(snapshot.slots[2].isPinned)
        XCTAssertEqual(snapshot.slots[3].app?.bundleID, "com.apple.Notes")
        XCTAssertTrue(snapshot.slots[3].isPinned)
        XCTAssertNil(snapshot.slots[4].app)
        XCTAssertNil(snapshot.slots[5].app)
    }

    func test_runningDockApps_oklchConflictResolutionUsesUsageRanking() {
        // Slot 0: com.example.low (not in usageRecords) with hue 210°
        // Slot 1: com.example.high (top usage record) with near-identical hue 212°
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            usageRecords: [record("com.example.high", name: "High", activations: 100)],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { bid in
                bid == "com.example.high" ? color(hue: 212) : color(hue: 210)
            },
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.low", "com.example.high"]
        )

        XCTAssertEqual(snapshot.displaySlotCount, 2)
        // High-usage app locks its hue first; low-usage app shifts away.
        XCTAssertEqual(snapshot.slots[1].identityColor.hue, 212, accuracy: 0.001)
        XCTAssertNotEqual(snapshot.slots[0].identityColor.hue, 210, accuracy: 1.0)
    }

    // MARK: - 3. AppPreferences migration & API

    @MainActor
    func test_freshDefaults_startsWithSingleRunningDockAppsDefaultProfile() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.name, "Default")
        XCTAssertEqual(prefs.slotSource, .runningDockApps)
        XCTAssertEqual(prefs.activeProfile.slotSource, .runningDockApps)
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.dockDefaultPresetSeeded.v1"))
    }

    @MainActor
    func test_migration_emptyLegacyDefault_upgradesInPlaceToRunningDockApps() throws {
        let defaults = makeIsolatedDefaults()
        let legacyDefault = BindingProfile(
            name: "Default",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            slotSource: .usageAndPins
        )
        defaults.set(try JSONEncoder().encode([legacyDefault]), forKey: "halo.prefs.profiles.v1")
        defaults.set(legacyDefault.id.uuidString, forKey: "halo.prefs.activeProfileID")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.id, legacyDefault.id)
        XCTAssertEqual(prefs.activeProfile.name, "Default")
        XCTAssertEqual(prefs.activeProfile.slotSource, .runningDockApps)

        // Idempotent across reloads.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.count, 1)
        XCTAssertEqual(reloaded.activeProfile.id, legacyDefault.id)
        XCTAssertEqual(reloaded.activeProfile.slotSource, .runningDockApps)
    }

    @MainActor
    func test_migration_pinnedLegacyDefault_preservesPinsAndInsertsLiveDockPreset() throws {
        let defaults = makeIsolatedDefaults()
        var pinnedDefault = BindingProfile(
            name: "Default",
            pinnedBundleIDs: ["com.apple.Safari", nil, "com.apple.Terminal", nil, nil, nil, nil, nil],
            slotCount: 8,
            slotSource: .usageAndPins
        )
        pinnedDefault.overflowPinnedBundleIDs = ["com.figma.Desktop"]
        defaults.set(try JSONEncoder().encode([pinnedDefault]), forKey: "halo.prefs.profiles.v1")
        defaults.set(pinnedDefault.id.uuidString, forKey: "halo.prefs.activeProfileID")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 2)
        // New live Dock preset inserted at index 0.
        XCTAssertEqual(prefs.profiles[0].name, "Dock Apps")
        XCTAssertEqual(prefs.profiles[0].slotSource, .runningDockApps)
        XCTAssertTrue(prefs.profiles[0].pinnedBundleIDs.allSatisfy { $0 == nil })
        // Existing pinned Default stays intact and remains active.
        XCTAssertEqual(prefs.activeProfileID, pinnedDefault.id)
        XCTAssertEqual(prefs.profiles[1].id, pinnedDefault.id)
        XCTAssertEqual(prefs.profiles[1].slotSource, .usageAndPins)
        XCTAssertEqual(prefs.profiles[1].pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertEqual(prefs.profiles[1].pinnedBundleIDs[2], "com.apple.Terminal")
        XCTAssertEqual(prefs.profiles[1].overflowPinnedBundleIDs, ["com.figma.Desktop"])

        // Idempotent across reloads.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.count, 2)
        XCTAssertEqual(reloaded.activeProfileID, pinnedDefault.id)
        XCTAssertEqual(reloaded.profiles.map(\.name), ["Dock Apps", "Default"])
    }

    @MainActor
    func test_migration_renamedLegacyProfiles_insertsDefaultAtIndexZeroWithoutClobberingActive() throws {
        let defaults = makeIsolatedDefaults()
        let work = BindingProfile(name: "Work", slotCount: 6, slotSource: .usageAndPins)
        let design = BindingProfile(name: "Design", slotCount: 10, slotSource: .usageAndPins)
        defaults.set(try JSONEncoder().encode([work, design]), forKey: "halo.prefs.profiles.v1")
        defaults.set(design.id.uuidString, forKey: "halo.prefs.activeProfileID")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 3)
        XCTAssertEqual(prefs.profiles[0].name, "Default")
        XCTAssertEqual(prefs.profiles[0].slotSource, .runningDockApps)
        XCTAssertEqual(prefs.profiles[1].id, work.id)
        XCTAssertEqual(prefs.profiles[2].id, design.id)
        XCTAssertEqual(prefs.activeProfileID, design.id)

        // Idempotent across reloads.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.count, 3)
        XCTAssertEqual(reloaded.activeProfileID, design.id)
        XCTAssertEqual(reloaded.profiles.map(\.name), ["Default", "Work", "Design"])
    }

    @MainActor
    func test_slotSourceAccessors_andAddProfilePreserveSlotSource() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let defaultID = prefs.activeProfileID
        XCTAssertEqual(prefs.slotSource, .runningDockApps)

        let usageProfile = prefs.addProfile(name: "Usage", slotSource: .usageAndPins)
        XCTAssertEqual(usageProfile.slotSource, .usageAndPins)

        let dockClone = prefs.addProfile(name: "Dock Copy", cloning: defaultID)
        XCTAssertEqual(dockClone.slotSource, .runningDockApps)

        prefs.setSlotSource(.runningDockApps, for: usageProfile.id)
        XCTAssertEqual(prefs.profiles.first(where: { $0.id == usageProfile.id })?.slotSource, .runningDockApps)

        prefs.slotSource = .usageAndPins
        XCTAssertEqual(prefs.activeProfile.slotSource, .usageAndPins)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfile.slotSource, .usageAndPins)
        XCTAssertEqual(
            reloaded.profiles.first(where: { $0.id == usageProfile.id })?.slotSource,
            .runningDockApps
        )
    }
}
