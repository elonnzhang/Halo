import Combine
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

    @MainActor
    func test_setDisplayTrigger_enforcesExclusiveOwnership_andPersistsAcrossReload() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let profileA = prefs.addProfile(name: "Desk", cloning: nil)
        let profileB = prefs.addProfile(name: "Studio", cloning: nil)
        let profileC = prefs.addProfile(name: "Mobile", cloning: nil)

        prefs.setDisplayTrigger(.externalDisplay, for: profileA.id)
        prefs.setDisplayTrigger(.builtInOnly, for: profileC.id)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Assigning .externalDisplay to Profile B clears Profile A atomically
        // while leaving Profile C's .builtInOnly untouched.
        prefs.setDisplayTrigger(.externalDisplay, for: profileB.id)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.displayTrigger(for: profileA.id), .any)
        XCTAssertEqual(prefs.displayTrigger(for: profileB.id), .externalDisplay)
        XCTAssertEqual(prefs.displayTrigger(for: profileC.id), .builtInOnly)

        // Persists across reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.displayTrigger(for: profileA.id), .any)
        XCTAssertEqual(reloaded.displayTrigger(for: profileB.id), .externalDisplay)
        XCTAssertEqual(reloaded.displayTrigger(for: profileC.id), .builtInOnly)
    }

    @MainActor
    func test_setDisplayTrigger_anyLeavesOtherProfilesUntouched() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let profileA = prefs.addProfile(name: "Desk", cloning: nil)
        let profileB = prefs.addProfile(name: "Studio", cloning: nil)
        let profileC = prefs.addProfile(name: "Mobile", cloning: nil)

        prefs.setDisplayTrigger(.externalDisplay, for: profileB.id)
        prefs.setDisplayTrigger(.builtInOnly, for: profileC.id)

        prefs.setDisplayTrigger(.any, for: profileB.id)
        XCTAssertEqual(prefs.displayTrigger(for: profileA.id), .any)
        XCTAssertEqual(prefs.displayTrigger(for: profileB.id), .any)
        XCTAssertEqual(prefs.displayTrigger(for: profileC.id), .builtInOnly)
    }

    @MainActor
    func test_otherProfileNameOwningDisplayTrigger_respectsAnyConflictsAndExclusion() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let profileA = prefs.addProfile(name: "Desk", cloning: nil)
        let profileB = prefs.addProfile(name: "Studio", cloning: nil)

        prefs.setDisplayTrigger(.externalDisplay, for: profileA.id)

        // .any never reports an owner.
        XCTAssertNil(prefs.otherProfileNameOwningDisplayTrigger(.any, excluding: profileB.id))
        XCTAssertNil(prefs.otherProfileNameOwningDisplayTrigger(.any, excluding: profileA.id))

        // Unclaimed non-.any trigger reports nil.
        XCTAssertNil(prefs.otherProfileNameOwningDisplayTrigger(.builtInOnly, excluding: profileB.id))

        // Conflicting non-.any trigger reports the owner's name for another profile.
        XCTAssertEqual(
            prefs.otherProfileNameOwningDisplayTrigger(.externalDisplay, excluding: profileB.id),
            "Desk"
        )

        // Excludes the owning profile itself.
        XCTAssertNil(prefs.otherProfileNameOwningDisplayTrigger(.externalDisplay, excluding: profileA.id))
    }

    @MainActor
    func test_setDisplayTrigger_reselectingSameTriggerWithoutConflict_andMissingProfile_areNoOps() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let profileA = prefs.addProfile(name: "Desk", cloning: nil)

        prefs.setDisplayTrigger(.externalDisplay, for: profileA.id)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Re-selecting the same trigger on the owning profile when no other profile conflicts is a no-op.
        prefs.setDisplayTrigger(.externalDisplay, for: profileA.id)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.displayTrigger(for: profileA.id), .externalDisplay)

        // Missing profile ID is a no-op and does not clear existing owners.
        prefs.setDisplayTrigger(.externalDisplay, for: UUID())
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.displayTrigger(for: profileA.id), .externalDisplay)
    }

    @MainActor
    func test_importProfiles_deduplicatesConflictingDisplayTriggers() throws {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let existingID = prefs.activeProfileID
        prefs.setDisplayTrigger(.externalDisplay, for: existingID)

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Imported Desk",
                slotCount: 8,
                pinnedBundleIDs: [],
                displayTrigger: .externalDisplay
            ),
            ExportedProfile(
                name: "Imported Mobile 1",
                slotCount: 8,
                pinnedBundleIDs: [],
                displayTrigger: .builtInOnly
            ),
            ExportedProfile(
                name: "Imported Mobile 2",
                slotCount: 8,
                pinnedBundleIDs: [],
                displayTrigger: .builtInOnly
            ),
        ])

        let imported = prefs.importProfiles(from: doc)
        XCTAssertEqual(imported.count, 3)

        // Existing profile keeps .externalDisplay untouched; conflicting import resets to .any.
        XCTAssertEqual(prefs.displayTrigger(for: existingID), .externalDisplay)
        XCTAssertEqual(prefs.displayTrigger(for: imported[0].id), .any)
        // First imported .builtInOnly wins; second conflicting profile in same doc resets to .any.
        XCTAssertEqual(prefs.displayTrigger(for: imported[1].id), .builtInOnly)
        XCTAssertEqual(prefs.displayTrigger(for: imported[2].id), .any)
    }

    @MainActor
    func test_otherProfileNamesOwningDisplayTrigger_reportsAllLegacyOwners_andSetDisplayTriggerClearsAll() throws {
        let defaults = makeIsolatedDefaults()
        let legacyA = BindingProfile(name: "LegacyDesk1", displayTrigger: .externalDisplay)
        let legacyB = BindingProfile(name: "LegacyDesk2", displayTrigger: .externalDisplay)
        let fresh = BindingProfile(name: "Studio", displayTrigger: .any)
        let data = try JSONEncoder().encode([legacyA, legacyB, fresh])
        defaults.set(data, forKey: "halo.prefs.profiles.v1")
        defaults.set(fresh.id.uuidString, forKey: "halo.prefs.activeProfileID")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(
            prefs.otherProfileNamesOwningDisplayTrigger(.externalDisplay, excluding: fresh.id),
            ["LegacyDesk1", "LegacyDesk2"]
        )

        prefs.setDisplayTrigger(.externalDisplay, for: fresh.id)
        XCTAssertEqual(prefs.displayTrigger(for: legacyA.id), .any)
        XCTAssertEqual(prefs.displayTrigger(for: legacyB.id), .any)
        XCTAssertEqual(prefs.displayTrigger(for: fresh.id), .externalDisplay)
    }

    // MARK: - Boundary inputs

    func test_displayTopology_clampsNegativeScreenCountToZero() {
        let negative = DisplayTopology(screenCount: -3, hasExternalDisplay: false)
        XCTAssertEqual(negative.screenCount, 0)
        XCTAssertFalse(negative.hasExternalDisplay)
        XCTAssertFalse(negative.matches(.builtInOnly))
        XCTAssertFalse(negative.matches(.externalDisplay))
        XCTAssertFalse(negative.matches(.any))

        let minInt = DisplayTopology(screenCount: Int.min, hasExternalDisplay: true)
        XCTAssertEqual(minInt.screenCount, 0)
        XCTAssertFalse(minInt.matches(.externalDisplay))
        XCTAssertFalse(minInt.matches(.builtInOnly))
        XCTAssertFalse(minInt.matches(.any))

        // Negative screenCount normalizes to the same DisplayTopology as 0 for deduplication.
        XCTAssertEqual(negative, DisplayTopology(screenCount: 0, hasExternalDisplay: false))
    }

    func test_displayTopology_zeroScreenTransientSnapshot_doesNotSwitchOrMutateState() {
        let mobile = BindingProfile(name: "Mobile", displayTrigger: .builtInOnly)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)
        let profiles = [mobile, desk]

        let external = DisplayTopology(screenCount: 2, hasExternalDisplay: true)
        let builtIn = DisplayTopology(screenCount: 1, hasExternalDisplay: false)
        let transientZero = DisplayTopology(screenCount: 0, hasExternalDisplay: false)
        let transientZeroExternal = DisplayTopology(screenCount: 0, hasExternalDisplay: true)

        var switcher = ProfileAutoSwitcher(lastTopology: external)
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")

        // Transient zero-screen snapshot (e.g. lid close, sleep/wake, or HDMI
        // renegotiation) must NOT switch away from Desk to Mobile, must NOT
        // overwrite `lastTopology`, and must NOT clear `manualOverrideAppBundleID`.
        let duringGlitch = switcher.targetProfile(
            forDisplayTopology: transientZero,
            profiles: profiles,
            activeProfileID: desk.id,
            isEnabled: true
        )
        XCTAssertNil(duringGlitch)
        XCTAssertEqual(switcher.lastTopology, external)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Same guard holds if `hasExternalDisplay` is true while `screenCount == 0`.
        let duringExternalGlitch = switcher.targetProfile(
            forDisplayTopology: transientZeroExternal,
            profiles: profiles,
            activeProfileID: mobile.id,
            isEnabled: true
        )
        XCTAssertNil(duringExternalGlitch)
        XCTAssertEqual(switcher.lastTopology, external)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Returning to the same external topology after the transient glitch is
        // still deduplicated (no redundant switch, manual override stays intact).
        let backToExternal = switcher.targetProfile(
            forDisplayTopology: external,
            profiles: profiles,
            activeProfileID: mobile.id,
            isEnabled: true
        )
        XCTAssertNil(backToExternal)
        XCTAssertEqual(switcher.lastTopology, external)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Transitioning to a genuinely new built-in-only topology DOES switch
        // and clears the manual override.
        let toBuiltIn = switcher.targetProfile(
            forDisplayTopology: builtIn,
            profiles: profiles,
            activeProfileID: desk.id,
            isEnabled: true
        )
        XCTAssertEqual(toBuiltIn, mobile.id)
        XCTAssertEqual(switcher.lastTopology, builtIn)
        XCTAssertNil(switcher.manualOverrideAppBundleID)
    }

    func test_displayTopology_clamshellAndExtraExternalMonitorPreserveManualOverrideAndDoNotRetrigger() {
        let general = BindingProfile(name: "General", displayTrigger: .any)
        let mobile = BindingProfile(name: "Mobile", displayTrigger: .builtInOnly)
        let desk = BindingProfile(name: "Desk", displayTrigger: .externalDisplay)
        let profiles = [general, mobile, desk]

        let laptopPlusExternal = DisplayTopology(screenCount: 2, hasExternalDisplay: true)
        let clamshellExternal = DisplayTopology(screenCount: 1, hasExternalDisplay: true)
        let laptopPlusTwoExternals = DisplayTopology(screenCount: 3, hasExternalDisplay: true)
        let builtInOnly = DisplayTopology(screenCount: 1, hasExternalDisplay: false)

        // User is on an external display setup, manually switched to General while Xcode is frontmost.
        var switcher = ProfileAutoSwitcher(lastTopology: laptopPlusExternal)
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")

        // Entering clamshell mode (2 -> 1, still hasExternalDisplay: true) updates lastTopology
        // but must NOT clear the manual override or re-trigger Desk.
        let clamshellResult = switcher.targetProfile(
            forDisplayTopology: clamshellExternal,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertNil(clamshellResult)
        XCTAssertEqual(switcher.lastTopology, clamshellExternal)
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Opening lid back up (1 -> 2) and plugging/unplugging a 2nd external display (2 -> 3 -> 2),
        // all with hasExternalDisplay: true, preserve the manual override and return nil.
        for topology in [laptopPlusExternal, laptopPlusTwoExternals, laptopPlusExternal] {
            let result = switcher.targetProfile(
                forDisplayTopology: topology,
                profiles: profiles,
                activeProfileID: general.id,
                isEnabled: true
            )
            XCTAssertNil(result)
            XCTAssertEqual(switcher.lastTopology, topology)
            XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")
        }

        // Genuine transition from external display to built-in only DOES clear the manual
        // override and switches to Mobile.
        let unpluggedResult = switcher.targetProfile(
            forDisplayTopology: builtInOnly,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertEqual(unpluggedResult, mobile.id)
        XCTAssertEqual(switcher.lastTopology, builtInOnly)
        XCTAssertNil(switcher.manualOverrideAppBundleID)

        // First non-zero topology following a zero-screen lastTopology still triggers normally
        // even when hasExternalDisplay happens to match.
        var zeroSeeded = ProfileAutoSwitcher(
            manualOverrideAppBundleID: "com.apple.dt.Xcode",
            lastTopology: DisplayTopology(screenCount: 0, hasExternalDisplay: true)
        )
        let afterZero = zeroSeeded.targetProfile(
            forDisplayTopology: laptopPlusExternal,
            profiles: profiles,
            activeProfileID: general.id,
            isEnabled: true
        )
        XCTAssertEqual(afterZero, desk.id)
        XCTAssertEqual(zeroSeeded.lastTopology, laptopPlusExternal)
        XCTAssertNil(zeroSeeded.manualOverrideAppBundleID)
    }

    func test_profileAutoSwitcher_normalizesWhitespaceAndEmptyBundleIDs() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        let profiles = [defaultProfile, codingProfile]

        // Whitespace-only initial override normalizes to nil.
        var switcher = ProfileAutoSwitcher(manualOverrideAppBundleID: "   \n\t ")
        XCTAssertNil(switcher.manualOverrideAppBundleID)

        // Padded bundle ID matches and triggers auto-switch.
        let paddedTarget = switcher.targetProfile(
            forFrontmostBundleID: "  com.apple.dt.Xcode \n",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(paddedTarget, codingProfile.id)

        // Setting manual override with padded bundle ID trims cleanly.
        switcher.noteManualSwitch(whileFrontmost: " com.apple.dt.Xcode\t")
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Empty or whitespace-only frontmost notifications do not clear an active manual override.
        switcher.noteFrontmostApp("")
        switcher.noteFrontmostApp("   \n\t ")
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        XCTAssertNil(switcher.targetProfile(
            forFrontmostBundleID: "   ",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        ))
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Active override still suppresses padded or canonical Xcode activation.
        XCTAssertNil(switcher.targetProfile(
            forFrontmostBundleID: " com.apple.dt.Xcode ",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        ))
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // noteManualSwitch with empty/whitespace-only clears the override.
        switcher.noteManualSwitch(whileFrontmost: "  \n ")
        XCTAssertNil(switcher.manualOverrideAppBundleID)
    }

    func test_targetProfile_matchesTriggerBundleIDsWithSurroundingWhitespace() {
        let defaultProfile = BindingProfile(name: "Default")
        let webProfile = BindingProfile(
            name: "Web",
            triggerBundleIDs: ["  com.apple.Safari \n", "   ", "\tcom.apple.dt.Xcode "]
        )
        let profiles = [defaultProfile, webProfile]
        var switcher = ProfileAutoSwitcher()

        let matchedSafari = switcher.targetProfile(
            forFrontmostBundleID: "com.apple.Safari",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(matchedSafari, webProfile.id)

        let matchedPaddedXcode = switcher.targetProfile(
            forFrontmostBundleID: " com.apple.dt.Xcode ",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        )
        XCTAssertEqual(matchedPaddedXcode, webProfile.id)

        // Blank trigger entries never match empty or whitespace frontmost IDs.
        XCTAssertNil(switcher.targetProfile(
            forFrontmostBundleID: "",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        ))
        XCTAssertNil(switcher.targetProfile(
            forFrontmostBundleID: "   ",
            profiles: profiles,
            activeProfileID: defaultProfile.id,
            isEnabled: true
        ))
    }
}
