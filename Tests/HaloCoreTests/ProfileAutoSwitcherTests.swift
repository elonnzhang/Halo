import XCTest
@testable import HaloCore

final class ProfileAutoSwitcherTests: XCTestCase {
    // MARK: - ProfileAutoSwitcher state machine

    func test_targetProfile_matchesBoundProfile_whenEnabledAndDifferentFromActive() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        )
        var switcher = ProfileAutoSwitcher()

        let target = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.dt.Xcode",
            profiles: [defaultProfile, codingProfile],
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(target, codingProfile.id)
    }

    func test_targetProfile_returnsNil_whenAlreadyOnMatchingProfile() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        var switcher = ProfileAutoSwitcher()

        let target = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.dt.Xcode",
            profiles: [defaultProfile, codingProfile],
            activeProfileID: codingProfile.id,
            isEnabled: true
        )
        XCTAssertNil(target)
    }

    func test_targetProfile_returnsNil_whenDisabled() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        var switcher = ProfileAutoSwitcher()

        let target = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.dt.Xcode",
            profiles: [defaultProfile, codingProfile],
            activeProfileID: defaultProfile.id,
            isEnabled: false
        )
        XCTAssertNil(target)
    }

    func test_targetProfile_nonMatchingAppLeavesActiveProfileUntouched() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        var switcher = ProfileAutoSwitcher()

        let target = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.Safari",
            profiles: [defaultProfile, codingProfile],
            activeProfileID: codingProfile.id,
            isEnabled: true
        )
        XCTAssertNil(target)
    }

    func test_manualOverride_staysStickyInSameApp_andResetsOnSwitchingApps() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        let designProfile = BindingProfile(
            name: "Design",
            triggerBundleIDs: ["com.figma.Desktop"]
        )
        let profiles = [defaultProfile, codingProfile, designProfile]
        var switcher = ProfileAutoSwitcher()

        // User is in Xcode and manually switches back to Default.
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Staying in / re-activating Xcode does NOT auto-switch back to Coding.
        let suppressed = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.dt.Xcode",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertNil(suppressed)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Activating an unbound app clears the override while leaving active profile alone.
        let unbound = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.Safari",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertNil(unbound)
        XCTAssertNil(switcher.manualOverrideAppBundleID)

        // Returning to Xcode now auto-switches to Coding again.
        let resumed = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.dt.Xcode",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(resumed, codingProfile.id)

        // Manual override in Xcode also clears immediately when switching directly to Figma.
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")
        let directToDesign = switcher.targetProfile(
            forFrontmostBundleID: "com.figma.Desktop",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(directToDesign, designProfile.id)
        XCTAssertNil(switcher.manualOverrideAppBundleID)
    }

    // MARK: - AppPreferences trigger helpers & uniqueness

    @MainActor
    func test_autoSwitchProfileEnabled_defaultsToTrue_andPersists() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.autoSwitchProfileEnabled)

        prefs.autoSwitchProfileEnabled = false
        XCTAssertFalse(prefs.autoSwitchProfileEnabled)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.autoSwitchProfileEnabled)
    }

    @MainActor
    func test_addTriggerApp_movesBetweenProfiles_enforcingUniquenessAndDedup() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let defaultID = prefs.activeProfileID
        let coding = prefs.addProfile(name: "Coding", cloning: nil)
        let design = prefs.addProfile(name: "Design", cloning: nil)

        prefs.addTriggerApp("com.apple.dt.Xcode", to: coding.id)
        prefs.addTriggerApp("com.apple.dt.Xcode", to: coding.id) // duplicate ignored
        prefs.addTriggerApp("com.apple.Terminal", to: coding.id)
        XCTAssertEqual(
            prefs.triggerBundleIDs(for: coding.id),
            ["com.apple.dt.Xcode", "com.apple.Terminal"]
        )

        // Moving Xcode to Design cleanly removes it from Coding.
        prefs.addTriggerApp("com.apple.dt.Xcode", to: design.id)
        XCTAssertEqual(prefs.triggerBundleIDs(for: coding.id), ["com.apple.Terminal"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: design.id), ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), [])

        // Removal works cleanly.
        prefs.removeTriggerApp("com.apple.dt.Xcode", from: design.id)
        XCTAssertEqual(prefs.triggerBundleIDs(for: design.id), [])

        // setTriggerApps dedupes and strips conflicts from other profiles.
        prefs.setTriggerApps(
            ["com.apple.Terminal", "com.figma.Desktop", "com.figma.Desktop", "   "],
            for: design.id
        )
        XCTAssertEqual(prefs.triggerBundleIDs(for: design.id), ["com.apple.Terminal", "com.figma.Desktop"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: coding.id), [])

        // Persists across reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(
            reloaded.triggerBundleIDs(for: design.id),
            ["com.apple.Terminal", "com.figma.Desktop"]
        )
        XCTAssertEqual(reloaded.triggerBundleIDs(for: coding.id), [])
    }

    @MainActor
    func test_cloningProfile_startsWithEmptyTriggerBundleIDs() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let originalID = prefs.activeProfileID
        prefs.addTriggerApp("com.apple.dt.Xcode", to: originalID)

        let duplicate = prefs.addProfile(name: "Default copy", cloning: originalID)
        XCTAssertEqual(prefs.triggerBundleIDs(for: originalID), ["com.apple.dt.Xcode"])
        XCTAssertEqual(duplicate.triggerBundleIDs, [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: duplicate.id), [])
    }

    // MARK: - Backwards-compatible BindingProfile decoding

    func test_bindingProfile_legacyJSONWithoutTriggerBundleIDs_decodesEmpty() throws {
        let id = UUID()
        let legacyJSON = """
        {
          "id": "\(id.uuidString)",
          "name": "Legacy",
          "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
          "overflowPinnedBundleIDs": [],
          "identityOverrides": {},
          "slotCount": 4,
          "frequencyProfile": "balanced"
        }
        """
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.name, "Legacy")
        XCTAssertEqual(decoded.triggerBundleIDs, [])
    }

    func test_bindingProfile_roundTripPreservesTriggerBundleIDs() throws {
        let profile = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: Array(repeating: nil, count: 6),
            slotCount: 6,
            triggerBundleIDs: ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(BindingProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
        XCTAssertEqual(decoded.triggerBundleIDs, ["com.apple.dt.Xcode", "com.microsoft.VSCode"])
    }

    // MARK: - ProfileTransfer round-trip & conflict handling

    func test_profileTransfer_roundTripPreservesTriggerBundleIDs() throws {
        let coding = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode", "com.apple.Terminal"]
        )
        let plain = BindingProfile(
            name: "Plain",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4
        )

        let data = try ProfileTransfer.encode(profiles: [coding, plain], exportedAt: nil)
        let decoded = try ProfileTransfer.decode(data)

        XCTAssertEqual(decoded.profiles.count, 2)
        XCTAssertEqual(decoded.profiles[0].triggerBundleIDs, ["com.apple.dt.Xcode", "com.apple.Terminal"])
        XCTAssertNil(decoded.profiles[1].triggerBundleIDs)
    }

    func test_profileTransfer_legacyV1JSONWithoutTriggerBundleIDs_decodesCleanly() throws {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Legacy Export",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null]
            }
          ]
        }
        """
        let decoded = try ProfileTransfer.decode(Data(json.utf8))
        let exported = try XCTUnwrap(decoded.profiles.first)
        XCTAssertNil(exported.triggerBundleIDs)
        let materialized = exported.makeBindingProfile(name: exported.name)
        XCTAssertEqual(materialized.triggerBundleIDs, [])
    }

    @MainActor
    func test_importProfiles_skipsConflictingAndMissingTriggerBundleIDs() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let existingID = prefs.activeProfileID
        prefs.addTriggerApp("com.apple.dt.Xcode", to: existingID)

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Coding",
                slotCount: 4,
                pinnedBundleIDs: [nil, nil, nil, nil],
                triggerBundleIDs: ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.missing.App"]
            ),
            ExportedProfile(
                name: "DuplicateRule",
                slotCount: 4,
                pinnedBundleIDs: [nil, nil, nil, nil],
                triggerBundleIDs: ["com.microsoft.VSCode", "com.figma.Desktop"]
            ),
        ])

        let installed: Set<String> = [
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.figma.Desktop",
        ]
        let imported = prefs.importProfiles(from: doc, skipMissingApps: { installed.contains($0) })

        XCTAssertEqual(imported.count, 2)
        // Existing profile keeps Xcode untouched.
        XCTAssertEqual(prefs.triggerBundleIDs(for: existingID), ["com.apple.dt.Xcode"])
        // First imported profile skips Xcode (claimed by existing) and missing app; keeps VSCode.
        XCTAssertEqual(prefs.triggerBundleIDs(for: imported[0].id), ["com.microsoft.VSCode"])
        // Second imported profile skips VSCode (claimed by first imported profile); keeps Figma.
        XCTAssertEqual(prefs.triggerBundleIDs(for: imported[1].id), ["com.figma.Desktop"])
    }

    // MARK: - Display topology auto-switching

    func test_displayTopology_matchesRules() {
        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let desk = DisplayTopology(screenCount: 2, hasExternalDisplay: true)

        XCTAssertFalse(builtIn.matches(.any))
        XCTAssertTrue(builtIn.matches(.builtInOnly))
        XCTAssertFalse(builtIn.matches(.externalDisplay))

        XCTAssertFalse(desk.matches(.any))
        XCTAssertFalse(desk.matches(.builtInOnly))
        XCTAssertTrue(desk.matches(.externalDisplay))
    }

    func test_displayTopology_switchesBetweenBuiltInAndExternal_andDedupesUnchangedTopology() {
        let general = BindingProfile(name: "General", displayTrigger: .any)
        let mobile = BindingProfile(name: "Mobile", displayTrigger: .builtInOnly)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)
        let profiles = [general, mobile, desk]

        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let external = DisplayTopology(screenCount: 2, hasExternalDisplay: true)
        var switcher = ProfileAutoSwitcher()

        // First observation with external display switches from General to Desk.
        let toDesk = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertEqual(toDesk, desk.id)
        XCTAssertEqual(switcher.lastTopology, external)

        // Duplicate notification with the same topology is ignored (even if user switched away).
        let duplicate = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertNil(duplicate)

        // Unplugging external display switches to Mobile.
        let toMobile = switcher.targetProfile(
            forDisplayTopology: builtIn,
            profiles: profiles,
            activeProfileID: desk.id,
            isEnabled: true
        )
        XCTAssertEqual(toMobile, mobile.id)
        XCTAssertEqual(switcher.lastTopology, builtIn)

        // Re-plugging external display while already on Desk returns nil.
        let alreadyOnDesk = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: desk.id,
            isEnabled: true
        )
        XCTAssertNil(alreadyOnDesk)
        XCTAssertEqual(switcher.lastTopology, external)
    }

    func test_displayTopology_changeClearsManualOverride_whileDuplicatePreservesIt() {
        let general = BindingProfile(name: "General", displayTrigger: .any)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)
        let profiles = [general, desk]

        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let external = DisplayTopology(screenCount: 2, hasExternalDisplay: true)
        var switcher = ProfileAutoSwitcher(lastTopology: builtIn)
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")

        // Same topology does not clear the manual override.
        let dup = switcher.targetProfile(
            forDisplayTopology: builtIn,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertNil(dup)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Real topology change clears the manual override and matches Desk.
        let switched = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertEqual(switched, desk.id)
        XCTAssertNil(switcher.manualOverrideAppBundleID)
    }

    func test_displayTopology_deferredUntilHidden_stillSwitchesOnSameNewTopology() {
        let general = BindingProfile(name: "General", displayTrigger: .any)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)
        let profiles = [general, desk]

        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let external = DisplayTopology(screenCount: 2, hasExternalDisplay: true)
        var switcher = ProfileAutoSwitcher(lastTopology: builtIn)

        // The monitor is plugged in while the launcher is visible: AppDelegate
        // skips the query entirely, so the switcher must not have consumed it.
        XCTAssertEqual(switcher.lastTopology, builtIn)

        // Once hidden, the replayed check sees the same new topology and switches.
        let replayed = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertEqual(replayed, desk.id)
        XCTAssertEqual(switcher.lastTopology, external)

        // A late debounced notification for that topology is a duplicate.
        let duplicate = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: desk.id,
            isEnabled: true
        )
        XCTAssertNil(duplicate)
    }

    func test_displayTopology_returnsNilWhenDisabled_andAnyTriggerNeverTriggers() {
        let onlyAny = BindingProfile(name: "AnyA", displayTrigger: .any)
        let onlyAny2 = BindingProfile(name: "AnyB", displayTrigger: .any)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)

        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let external = DisplayTopology(screenCount: 2, hasExternalDisplay: true)

        var disabledSwitcher = ProfileAutoSwitcher(manualOverrideAppBundleID: "com.apple.Safari")
        let disabledResult = disabledSwitcher.targetProfile(
            forDisplayTopology: external,
            profiles: [onlyAny, desk],
            activeProfileID: onlyAny.id,
            isEnabled: false
        )
        XCTAssertNil(disabledResult)
        XCTAssertEqual(disabledSwitcher.lastTopology, external)
        XCTAssertNil(disabledSwitcher.manualOverrideAppBundleID)

        var anySwitcher = ProfileAutoSwitcher()
        XCTAssertNil(
            anySwitcher.targetProfile(
                forDisplayTopology: builtIn,
                profiles: [onlyAny, onlyAny2],
                activeProfileID: onlyAny.id,
                isEnabled: true
            )
        )
        XCTAssertNil(
            anySwitcher.targetProfile(
                forDisplayTopology: external,
                profiles: [onlyAny, onlyAny2],
                activeProfileID: onlyAny.id,
                isEnabled: true
            )
        )
    }

    @MainActor
    func test_appPreferences_displayTrigger_persistsAcrossReload() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let profileID = prefs.activeProfileID

        XCTAssertEqual(prefs.displayTrigger(for: profileID), .any)

        prefs.setDisplayTrigger(.externalDisplay, for: profileID)
        XCTAssertEqual(prefs.displayTrigger(for: profileID), .externalDisplay)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.displayTrigger(for: profileID), .externalDisplay)
    }
}
