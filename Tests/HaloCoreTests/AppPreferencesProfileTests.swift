import Combine
import XCTest
@testable import HaloCore

@MainActor
final class AppPreferencesProfileTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    /// Seed v1.1.x legacy keys directly to simulate an upgrade.
    private func seedLegacyKeys(into defaults: UserDefaults) {
        defaults.set(10, forKey: "halo.prefs.slotCount")
        let pins: [String?] = ["com.apple.Terminal", nil, "com.microsoft.VSCode",
                               nil, nil, nil, nil, nil, nil, nil]
        defaults.set(try? JSONEncoder().encode(pins), forKey: "halo.prefs.pinnedSlots.v1")
        defaults.set(try? JSONEncoder().encode(["com.figma.Desktop"]),
                     forKey: "halo.prefs.overflowPins.v1")
    }

    // MARK: - Migration / first launch

    func test_firstLaunchFromBlankDefaults_createsOneDefaultProfile() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.name, "Default")
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 8)
        XCTAssertTrue(prefs.pinnedBundleIDs.allSatisfy { $0 == nil })
    }

    func test_legacyKeysMigrateIntoSingleDefaultProfile() {
        let defaults = freshDefaults()
        seedLegacyKeys(into: defaults)

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 1)
        let p = prefs.activeProfile
        XCTAssertEqual(p.name, "Default")
        XCTAssertEqual(p.pinnedBundleIDs.count, 10)
        XCTAssertEqual(p.pinnedBundleIDs[0], "com.apple.Terminal")
        XCTAssertEqual(p.pinnedBundleIDs[2], "com.microsoft.VSCode")
        XCTAssertEqual(p.overflowPinnedBundleIDs, ["com.figma.Desktop"])

        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Terminal")
        XCTAssertEqual(prefs.slotCount, 10)
    }

    func test_migrationIsIdempotent() {
        let defaults = freshDefaults()
        seedLegacyKeys(into: defaults)
        let firstID = AppPreferences(defaults: defaults).activeProfile.id
        let again = AppPreferences(defaults: defaults)
        XCTAssertEqual(again.profiles.count, 1)
        XCTAssertEqual(again.activeProfile.id, firstID)
    }

    // MARK: - Per-profile fields write through

    func test_setPinnedBundleID_writesThroughToActiveProfile() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 2)
        XCTAssertEqual(prefs.pinnedBundleIDs[2], "com.apple.Safari")
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs[2], "com.apple.Safari")
    }

    func test_setIdentityOverride_writesActiveProfileOverrides() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let color = IdentityColor(lightness: 0.6, chroma: 0.5, hue: 30)
        prefs.setIdentityOverride(color, for: "com.apple.Safari")
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari"), color)
        XCTAssertEqual(prefs.activeProfile.identityOverrides["com.apple.Safari"], color)

        prefs.setIdentityOverride(nil, for: "com.apple.Safari")
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari"))
    }

    func test_clearAllBindings_clearsActiveProfileBindings() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("a", at: 0)
        prefs.setIdentityOverride(IdentityColor(lightness: 0.5, chroma: 0.1, hue: 1),
                                  for: "a")
        prefs.clearAllBindings()
        XCTAssertTrue(prefs.activeProfile.pinnedBundleIDs.allSatisfy { $0 == nil })
        XCTAssertTrue(prefs.activeProfile.identityOverrides.isEmpty)
    }

    // MARK: - slotCount is per-profile (v1.3 handoff alignment)

    func test_slotCountSet_writesToActiveProfile_andResizesPins() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.slotCount = 12
        XCTAssertEqual(prefs.slotCount, 12)
        XCTAssertEqual(prefs.activeProfile.slotCount, 12)
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs.count, 12)

        // Setting again to a different value resizes again.
        prefs.slotCount = 6
        XCTAssertEqual(prefs.activeProfile.slotCount, 6)
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs.count, 6)
    }

    func test_slotCountFollowsActiveProfile_acrossSwitches() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        prefs.slotCount = 10
        // Fresh profile inherits the current slot count so users don't
        // get yanked to a different wheel width on first creation.
        let work = prefs.addProfile(name: "Work", cloning: nil)
        XCTAssertEqual(work.slotCount, 10)
        // Edit Work to a different count.
        prefs.switchToProfile(work.id)
        prefs.slotCount = 6
        XCTAssertEqual(prefs.slotCount, 6)
        XCTAssertEqual(prefs.activeProfile.slotCount, 6)
        // Switching back to Default restores Default's slotCount, NOT
        // Work's — that's the new per-profile contract.
        prefs.switchToProfile(defaultID)
        XCTAssertEqual(prefs.slotCount, 10)
        XCTAssertEqual(prefs.activeProfile.slotCount, 10)
    }

    func test_cycleActiveProfile_wrapsAround() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        let b = prefs.addProfile(name: "B", cloning: nil)
        prefs.switchToProfile(defaultID)
        prefs.cycleActiveProfile(by: 1)
        XCTAssertEqual(prefs.activeProfileID, a.id)
        prefs.cycleActiveProfile(by: 1)
        XCTAssertEqual(prefs.activeProfileID, b.id)
        // Wrap forward.
        prefs.cycleActiveProfile(by: 1)
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        // Wrap backward.
        prefs.cycleActiveProfile(by: -1)
        XCTAssertEqual(prefs.activeProfileID, b.id)
    }

    func test_setSlotCount_forNonActiveProfile_doesNotMutateActiveSlotCount() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        prefs.slotCount = 8
        let work = prefs.addProfile(name: "Work", cloning: nil)
        prefs.setSlotCount(12, for: work.id)
        // Default (still active) is unchanged.
        XCTAssertEqual(prefs.slotCount, 8)
        XCTAssertEqual(prefs.activeProfile.slotCount, 8)
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        // Switching to Work shows the new size.
        prefs.switchToProfile(work.id)
        XCTAssertEqual(prefs.slotCount, 12)
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs.count, 12)
    }

    func test_setTint_updatesProfileTint_andNilClears() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let id = prefs.activeProfileID
        let blue = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 240)
        prefs.setTint(blue, for: id)
        XCTAssertEqual(prefs.activeProfile.tint, blue)
        prefs.setTint(nil, for: id)
        XCTAssertNil(prefs.activeProfile.tint)
    }

    // MARK: - whitelist / ranking stay global

    func test_whitelistStaysGlobalAcrossProfileSwitches() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.whitelistedBundleIDs = ["com.valvesoftware.steam"]
        let work = prefs.addProfile(name: "Work", cloning: nil)
        prefs.switchToProfile(work.id)
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.valvesoftware.steam"])
    }

    /// v1.3.0 reversal of the v1.2 §3 contract: `frequencyProfile` is
    /// now per-profile. Blank profiles inherit the active profile's
    /// ranking (mirrors the `slotCount` inheritance pattern), then
    /// diverge once the user edits them.
    func test_frequencyProfilePerProfile_acrossSwitches() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        prefs.frequencyProfile = .mfuOnly
        let work = prefs.addProfile(name: "Work", cloning: nil)
        // Blank profile inherits current frequency.
        XCTAssertEqual(work.frequencyProfile, .mfuOnly)
        prefs.switchToProfile(work.id)
        prefs.frequencyProfile = .mruOnly
        XCTAssertEqual(prefs.frequencyProfile, .mruOnly)
        // Switching back keeps Default at MFU — distinct per-profile state.
        prefs.switchToProfile(defaultID)
        XCTAssertEqual(prefs.frequencyProfile, .mfuOnly)
        XCTAssertEqual(prefs.activeProfile.frequencyProfile, .mfuOnly)
    }

    func test_setFrequencyProfile_forNonActiveProfile_doesNotMutateActiveValue() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        prefs.frequencyProfile = .balanced
        let work = prefs.addProfile(name: "Work", cloning: nil)
        prefs.setFrequencyProfile(.mruOnly, for: work.id)
        // Default (still active) is unchanged.
        XCTAssertEqual(prefs.frequencyProfile, .balanced)
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        // Switching to Work picks up the change.
        prefs.switchToProfile(work.id)
        XCTAssertEqual(prefs.frequencyProfile, .mruOnly)
    }

    func test_cloneProfile_inheritsFrequency() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.frequencyProfile = .mruOnly
        let clone = prefs.addProfile(name: "Clone", cloning: prefs.activeProfileID)
        XCTAssertEqual(clone.frequencyProfile, .mruOnly)
    }

    // MARK: - Frequency migration sentinel

    func test_frequencyMigration_backfillsLegacyGlobalIntoProfile() {
        let defaults = freshDefaults()
        defaults.set(FrequencyProfile.mfuOnly.rawValue, forKey: "halo.prefs.frequencyProfile")
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.activeProfile.frequencyProfile, .mfuOnly)
        XCTAssertEqual(prefs.frequencyProfile, .mfuOnly)
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.profilesFrequencyMigrated.v1"))
    }

    func test_frequencyMigration_runsOnceViaSentinel() {
        let defaults = freshDefaults()
        defaults.set(FrequencyProfile.mfuOnly.rawValue, forKey: "halo.prefs.frequencyProfile")
        // First init runs migration → MFU.
        _ = AppPreferences(defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.profilesFrequencyMigrated.v1"))
        // Pretend a v1.2 rollback wrote a different value to the legacy
        // global. Without the sentinel, a re-init would re-overwrite
        // every profile and clobber the user's choice; with the sentinel
        // it must no-op.
        defaults.set(FrequencyProfile.mruOnly.rawValue, forKey: "halo.prefs.frequencyProfile")
        let prefs2 = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.activeProfile.frequencyProfile, .mfuOnly,
                       "sentinel should prevent re-migration after first run")
    }

    // MARK: - Profile management API

    func test_addProfileBlank_appendsFresh() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let p = prefs.addProfile(name: "Coding", cloning: nil)
        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(p.name, "Coding")
        XCTAssertTrue(p.pinnedBundleIDs.allSatisfy { $0 == nil })
    }

    func test_addProfileCloningActive_deepCopiesBindings() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        let original = prefs.activeProfile
        let clone = prefs.addProfile(name: "Work", cloning: original.id)
        XCTAssertNotEqual(clone.id, original.id)
        XCTAssertEqual(clone.pinnedBundleIDs, original.pinnedBundleIDs)
    }

    func test_renameProfile_updatesName() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let id = prefs.activeProfile.id
        prefs.renameProfile(id, to: "Home")
        XCTAssertEqual(prefs.activeProfile.name, "Home")
    }

    func test_switchToProfile_swapsPinProjection() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        let work = prefs.addProfile(name: "Work", cloning: nil)
        prefs.switchToProfile(work.id)
        XCTAssertEqual(prefs.activeProfileID, work.id)
        XCTAssertNil(prefs.pinnedBundleIDs[0])
    }

    func test_deleteActiveProfile_fallsBackToFirstRemaining() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let secondID = prefs.addProfile(name: "Work", cloning: nil).id
        prefs.switchToProfile(secondID)
        prefs.deleteProfile(secondID)
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.name, "Default")
    }

    func test_deleteLastProfile_refusesAndLeavesStateIntact() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let onlyID = prefs.activeProfile.id
        prefs.deleteProfile(onlyID)
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.id, onlyID)
    }

    // MARK: - swapPins

    func test_swapPins_twoPinned_swapsBundleIDs() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Notes", at: 5)
        prefs.swapPins(at: 0, and: 5)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Notes")
        XCTAssertEqual(prefs.pinnedBundleIDs[5], "com.apple.Safari")
    }

    func test_swapPins_pinnedAndEmpty_movesAndLeavesEmpty() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 2)
        prefs.swapPins(at: 2, and: 6)
        XCTAssertNil(prefs.pinnedBundleIDs[2])
        XCTAssertEqual(prefs.pinnedBundleIDs[6], "com.apple.Safari")
    }

    func test_swapPins_sameSlot_isNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 3)
        prefs.swapPins(at: 3, and: 3)
        XCTAssertEqual(prefs.pinnedBundleIDs[3], "com.apple.Safari")
    }

    func test_swapPins_outOfRange_isNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.swapPins(at: 0, and: 99)
        prefs.swapPins(at: -1, and: 0)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Safari")
    }

    func test_swapPins_isScopedToActiveProfile() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        let workID = prefs.addProfile(name: "Work", cloning: nil).id
        prefs.switchToProfile(workID)
        prefs.setPinnedBundleID("com.apple.Notes", at: 0)
        prefs.swapPins(at: 0, and: 3)
        // Active Work: swap took effect.
        XCTAssertNil(prefs.pinnedBundleIDs[0])
        XCTAssertEqual(prefs.pinnedBundleIDs[3], "com.apple.Notes")
        // Inactive Default: untouched.
        prefs.switchToProfile(prefs.profiles[0].id)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertNil(prefs.pinnedBundleIDs[3])
    }

    // MARK: - reorderProfile

    func test_reorderProfile_movesPillWithoutChangingActive() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        let b = prefs.addProfile(name: "B", cloning: nil)
        prefs.reorderProfile(b.id, to: 0)
        XCTAssertEqual(prefs.profiles.map { $0.id }, [b.id, defaultID, a.id])
        XCTAssertEqual(prefs.activeProfileID, defaultID)
    }

    func test_reorderProfile_clampsOutOfBoundsTarget() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        prefs.reorderProfile(defaultID, to: 99)
        XCTAssertEqual(prefs.profiles.map { $0.id }, [a.id, defaultID])
        prefs.reorderProfile(defaultID, to: -5)
        XCTAssertEqual(prefs.profiles.map { $0.id }, [defaultID, a.id])
    }

    func test_reorderProfile_unknownIDIsNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let beforeIDs = prefs.profiles.map { $0.id }
        prefs.reorderProfile(UUID(), to: 0)
        XCTAssertEqual(prefs.profiles.map { $0.id }, beforeIDs)
    }

    func test_reorderProfile_persistsAcrossRecreate() {
        let defaults = freshDefaults()
        do {
            let prefs = AppPreferences(defaults: defaults)
            _ = prefs.addProfile(name: "A", cloning: nil)
            let b = prefs.addProfile(name: "B", cloning: nil)
            prefs.reorderProfile(b.id, to: 0)
        }
        let prefs2 = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.profiles.map { $0.name }, ["B", "Default", "A"])
    }

    func test_reorderProfile_oneStepLeftAndRight_preservesActiveProfile() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        let b = prefs.addProfile(name: "B", cloning: nil)
        prefs.switchToProfile(a.id)

        // Move active profile one step left: [Default, A, B] -> [A, Default, B]
        prefs.reorderProfile(a.id, to: 0)
        XCTAssertEqual(prefs.profiles.map(\.id), [a.id, defaultID, b.id])
        XCTAssertEqual(prefs.activeProfileID, a.id)

        // Move active profile one step right: [A, Default, B] -> [Default, A, B]
        prefs.reorderProfile(a.id, to: 1)
        XCTAssertEqual(prefs.profiles.map(\.id), [defaultID, a.id, b.id])
        XCTAssertEqual(prefs.activeProfileID, a.id)

        // Move active profile one step right to the end: [Default, A, B] -> [Default, B, A]
        prefs.reorderProfile(a.id, to: 2)
        XCTAssertEqual(prefs.profiles.map(\.id), [defaultID, b.id, a.id])
        XCTAssertEqual(prefs.activeProfileID, a.id)

        // Move non-active profile one step left: [Default, B, A] -> [B, Default, A]
        prefs.reorderProfile(b.id, to: 0)
        XCTAssertEqual(prefs.profiles.map(\.id), [b.id, defaultID, a.id])
        XCTAssertEqual(prefs.activeProfileID, a.id)
    }

    func test_reorderProfile_boundaryStepsAtZeroAndEnd_areNoOps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        let b = prefs.addProfile(name: "B", cloning: nil)
        prefs.switchToProfile(a.id)

        let expected = [defaultID, a.id, b.id]
        // Moving first profile left (index - 1) or to 0 is a no-op.
        prefs.reorderProfile(defaultID, to: -1)
        prefs.reorderProfile(defaultID, to: 0)
        XCTAssertEqual(prefs.profiles.map(\.id), expected)
        XCTAssertEqual(prefs.activeProfileID, a.id)

        // Moving last profile right (count) or to count - 1 is a no-op.
        let lastIndex = prefs.profiles.count - 1
        prefs.reorderProfile(b.id, to: lastIndex + 1)
        prefs.reorderProfile(b.id, to: lastIndex)
        XCTAssertEqual(prefs.profiles.map(\.id), expected)
        XCTAssertEqual(prefs.activeProfileID, a.id)
    }

    func test_reorderProfile_stepMovePersistsAcrossReloadWithoutChangingActive() {
        let defaults = freshDefaults()
        let defaultID: UUID
        let aID: UUID
        let bID: UUID
        do {
            let prefs = AppPreferences(defaults: defaults)
            defaultID = prefs.activeProfileID
            let a = prefs.addProfile(name: "A", cloning: nil)
            let b = prefs.addProfile(name: "B", cloning: nil)
            aID = a.id
            bID = b.id
            prefs.switchToProfile(aID)
            // Move active profile one step right: [Default, A, B] -> [Default, B, A]
            prefs.reorderProfile(aID, to: 2)
            XCTAssertEqual(prefs.activeProfileID, aID)
        }
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.map(\.id), [defaultID, bID, aID])
        XCTAssertEqual(reloaded.activeProfileID, aID)
    }

    func test_persistedProfilesSurviveRecreate() {
        let defaults = freshDefaults()
        do {
            let prefs = AppPreferences(defaults: defaults)
            _ = prefs.addProfile(name: "Coding", cloning: nil)
            _ = prefs.addProfile(name: "Meeting", cloning: nil)
            prefs.switchToProfile(prefs.profiles[1].id)
        }
        let prefs2 = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.profiles.map { $0.name },
                       ["Default", "Coding", "Meeting"])
        XCTAssertEqual(prefs2.activeProfile.name, "Coding")
    }

    // MARK: - Live curation: togglePinInActiveProfile

    /// Fresh defaults start on a `.runningDockApps` profile; switch the
    /// active profile to usage + pins with a 4-slot wheel.
    private func pinnablePrefs() -> AppPreferences {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        return prefs
    }

    func test_togglePin_fillsFirstEmptySlotWithoutMovingOtherPins() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Notes", at: 0)
        prefs.setPinnedBundleID("com.apple.Mail", at: 2)

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .pinned(slotIndex: 1))
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Notes", "com.apple.Safari", "com.apple.Mail", nil])
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Safari"))
    }

    func test_togglePin_unpinsVisibleSlotInPlace() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Notes", at: 0)
        prefs.setPinnedBundleID("com.apple.Safari", at: 1)
        prefs.setPinnedBundleID("com.apple.Mail", at: 2)

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .unpinned)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Notes", nil, "com.apple.Mail", nil])
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Safari"))
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs, prefs.pinnedBundleIDs, "persisted on the profile")
    }

    func test_togglePin_fullWheelGoesToOverflow_andUnpinRemovesIt() {
        let prefs = pinnablePrefs()
        let ids = ["a.one", "a.two", "a.three", "a.four"]
        for (idx, id) in ids.enumerated() { prefs.setPinnedBundleID(id, at: idx) }

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "a.five"), .pinnedToOverflow)
        XCTAssertEqual(prefs.pinnedBundleIDs, ids)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["a.five"])
        XCTAssertTrue(prefs.isPinnedInActiveProfile("a.five"))

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "a.five"), .unpinned)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, [])
        XCTAssertEqual(prefs.pinnedBundleIDs, ids)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("a.five"))
    }

    func test_togglePin_runningDockAppsProfileIsUnsupportedAndUntouched() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.activeProfile.slotSource, .runningDockApps)
        let before = prefs.activeProfile

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .unsupportedSlotSource)
        XCTAssertEqual(prefs.activeProfile, before)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Safari"))
    }

    func test_togglePin_onlyTouchesActiveProfile() {
        let prefs = pinnablePrefs()
        let other = prefs.addProfile(name: "Other", cloning: nil)

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .pinned(slotIndex: 0))
        XCTAssertTrue(prefs.profiles.first { $0.id == other.id }!.pinnedBundleIDs.allSatisfy { $0 == nil })
    }

    func test_isPinnedInActiveProfile_falseForUnknownApp() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Notes", at: 3)
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Notes"))
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Mail"))
    }

    // MARK: - Cold-launch slotCount / frequencyProfile & legacy key mirroring (Wave-12 P1 #1)

    func test_coldLaunch_slotCountAndFrequencyProfile_readActiveProfileAfterSwitch() {
        let defaults = freshDefaults()
        let workID: UUID
        do {
            let prefs = AppPreferences(defaults: defaults)
            prefs.slotCount = 10
            prefs.frequencyProfile = .mfuOnly
            let work = prefs.addProfile(name: "Work", cloning: nil)
            workID = work.id
            prefs.setSlotCount(6, for: workID)
            prefs.setFrequencyProfile(.mruOnly, for: workID)
            prefs.switchToProfile(workID)

            // Legacy keys should be mirrored on switch.
            XCTAssertEqual(defaults.integer(forKey: "halo.prefs.slotCount"), 6)
            XCTAssertEqual(defaults.string(forKey: "halo.prefs.frequencyProfile"), FrequencyProfile.mruOnly.rawValue)
        }

        // Cold launch reading slotCount & frequencyProfile FIRST (before activeProfile/profiles).
        let cold1 = AppPreferences(defaults: defaults)
        XCTAssertEqual(cold1.slotCount, 6)
        XCTAssertEqual(cold1.frequencyProfile, .mruOnly)
        XCTAssertEqual(cold1.activeProfileID, workID)

        // Even if legacy global keys are stale, cold launch must still use activeProfile.
        defaults.set(12, forKey: "halo.prefs.slotCount")
        defaults.set(FrequencyProfile.balanced.rawValue, forKey: "halo.prefs.frequencyProfile")
        let cold2 = AppPreferences(defaults: defaults)
        XCTAssertEqual(cold2.slotCount, 6)
        XCTAssertEqual(cold2.frequencyProfile, .mruOnly)
    }

    func test_coldLaunch_slotCountAndFrequencyProfile_syncAfterDeletingActiveProfile() {
        let defaults = freshDefaults()
        let defaultID: UUID
        do {
            let prefs = AppPreferences(defaults: defaults)
            defaultID = prefs.activeProfileID
            prefs.slotCount = 11
            prefs.frequencyProfile = .mfuOnly

            let work = prefs.addProfile(name: "Work", cloning: nil)
            prefs.switchToProfile(work.id)
            prefs.slotCount = 5
            prefs.frequencyProfile = .mruOnly

            // Deleting active Work falls back to Default (11 slots, .mfuOnly).
            prefs.deleteProfile(work.id)
            XCTAssertEqual(prefs.activeProfileID, defaultID)
            XCTAssertEqual(defaults.integer(forKey: "halo.prefs.slotCount"), 11)
            XCTAssertEqual(defaults.string(forKey: "halo.prefs.frequencyProfile"), FrequencyProfile.mfuOnly.rawValue)
        }

        let cold = AppPreferences(defaults: defaults)
        XCTAssertEqual(cold.slotCount, 11)
        XCTAssertEqual(cold.frequencyProfile, .mfuOnly)
        XCTAssertEqual(cold.activeProfileID, defaultID)
    }

    // MARK: - Duplicate BindingProfile.id deduplication on decode (Wave-12 P2 #6)

    func test_loadProfiles_deduplicatesCollidingProfileIDsPreservingFirstAndActiveID() throws {
        let defaults = freshDefaults()
        let sharedID = UUID()
        let first = BindingProfile(
            id: sharedID,
            name: "First",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins
        )
        let second = BindingProfile(
            id: sharedID,
            name: "Second",
            pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins
        )

        let data = try JSONEncoder().encode([first, second])
        defaults.set(data, forKey: "halo.prefs.profiles.v1")
        defaults.set(sharedID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(prefs.profiles[0].id, sharedID)
        XCTAssertEqual(prefs.profiles[0].name, "First")
        XCTAssertNotEqual(prefs.profiles[1].id, sharedID)
        XCTAssertEqual(prefs.profiles[1].name, "Second")
        XCTAssertEqual(prefs.activeProfileID, sharedID)
        XCTAssertEqual(prefs.activeProfile.name, "First")

        // Repaired unique IDs persist cleanly across reload.
        let repairedSecondID = prefs.profiles[1].id
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.map(\.id), [sharedID, repairedSecondID])
    }

    // MARK: - renameProfile whitespace & no-op guard (Wave-12 P3 #8)

    func test_renameProfile_trimsWhitespace_andIgnoresEmptyOrIdenticalNameWithoutNotifying() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let id = prefs.activeProfileID

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")

        // Empty / whitespace-only names are no-ops.
        prefs.renameProfile(id, to: "")
        prefs.renameProfile(id, to: "   \t\n  ")
        // Same name (with or without surrounding whitespace) is a no-op.
        prefs.renameProfile(id, to: "Default")
        prefs.renameProfile(id, to: "  Default \n")

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.activeProfile.name, "Default")
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)

        // Valid name with surrounding whitespace trims and notifies once.
        prefs.renameProfile(id, to: "  Studio \n")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.activeProfile.name, "Studio")

        // Renaming again to the same trimmed name is a no-op.
        prefs.renameProfile(id, to: "Studio")
        XCTAssertEqual(changes, 1)
    }

    // MARK: - Wave-14 Track A regressions

    func test_cycleActiveProfile_extremeIntMaxAndIntMin_neverOverflows() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let a = prefs.addProfile(name: "A", cloning: nil)
        let b = prefs.addProfile(name: "B", cloning: nil)
        let ordered = [defaultID, a.id, b.id]

        // Start at idx = 1 (> 0) so naive `idx + Int.max` would trap.
        prefs.switchToProfile(a.id)
        let expectedAfterMax = ordered[(1 + (Int.max % 3)) % 3]
        prefs.cycleActiveProfile(by: Int.max)
        XCTAssertEqual(prefs.activeProfileID, expectedAfterMax)

        // Cycle by Int.min from idx = 2 and idx = 1 without overflow.
        prefs.switchToProfile(b.id)
        let rawFrom2 = 2 + (Int.min % 3)
        let expectedFrom2 = ordered[rawFrom2 < 0 ? rawFrom2 + 3 : rawFrom2]
        prefs.cycleActiveProfile(by: Int.min)
        XCTAssertEqual(prefs.activeProfileID, expectedFrom2)

        prefs.switchToProfile(a.id)
        let rawFrom1 = 1 + (Int.min % 3)
        let expectedFrom1 = ordered[rawFrom1 < 0 ? rawFrom1 + 3 : rawFrom1]
        prefs.cycleActiveProfile(by: Int.min)
        XCTAssertEqual(prefs.activeProfileID, expectedFrom1)
    }

    func test_writeProfiles_persistsDeterministicSortedKeysJSON() throws {
        let profileID = UUID()
        let color = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)

        func persistData(overrideOrder: [String]) throws -> Data {
            let defaults = freshDefaults()
            let prefs = AppPreferences(defaults: defaults)
            prefs.slotSource = .usageAndPins
            // Overwrite with a known profile ID so JSON payloads can be compared byte-for-byte.
            let base = BindingProfile(
                id: profileID,
                name: "Determinism",
                pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
                slotCount: 4,
                slotSource: .usageAndPins
            )
            defaults.set(try JSONEncoder().encode([base]), forKey: "halo.prefs.profiles.v1")
            defaults.set(profileID.uuidString, forKey: "halo.prefs.activeProfileID")
            defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
            defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

            let reloaded = AppPreferences(defaults: defaults)
            for bundleID in overrideOrder {
                reloaded.setIdentityOverride(color, for: bundleID)
            }
            return try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        }

        let first = try persistData(overrideOrder: ["com.example.z", "com.example.a", "com.example.m"])
        let second = try persistData(overrideOrder: ["com.example.m", "com.example.z", "com.example.a"])
        XCTAssertEqual(first, second)

        let json = try XCTUnwrap(String(data: first, encoding: .utf8))
        let aIdx = try XCTUnwrap(json.range(of: "\"com.example.a\"")).lowerBound
        let mIdx = try XCTUnwrap(json.range(of: "\"com.example.m\"")).lowerBound
        let zIdx = try XCTUnwrap(json.range(of: "\"com.example.z\"")).lowerBound
        XCTAssertLessThan(aIdx, mIdx)
        XCTAssertLessThan(mIdx, zIdx)
    }

    func test_setPinnedBundleID_trimsWhitespaceAndCoercesBlankToNil() {
        let prefs = pinnablePrefs()

        prefs.setPinnedBundleID("  com.apple.Safari \n\t", at: 1)
        XCTAssertEqual(prefs.pinnedBundleIDs[1], "com.apple.Safari")
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs[1], "com.apple.Safari")

        // Blank / whitespace-only strings coerce to nil and clear the slot.
        prefs.setPinnedBundleID("   \t\n ", at: 1)
        XCTAssertNil(prefs.pinnedBundleIDs[1])
        XCTAssertNil(prefs.activeProfile.pinnedBundleIDs[1])

        prefs.setPinnedBundleID("com.apple.Notes", at: 2)
        prefs.setPinnedBundleID("", at: 2)
        XCTAssertNil(prefs.pinnedBundleIDs[2])
    }

    func test_togglePinInActiveProfile_trimsWhitespaceAndRejectsBlankWithoutMutating() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Notes", at: 0)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let beforePins = prefs.pinnedBundleIDs
        let beforeOverflow = prefs.overflowPinnedBundleIDs

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: ""), .unpinned)
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "   \n\t  "), .unpinned)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.pinnedBundleIDs, beforePins)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, beforeOverflow)

        // Whitespace-padded bundle ID is trimmed when pinning, checking, and unpinning.
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "  com.apple.Safari \n"), .pinned(slotIndex: 1))
        XCTAssertEqual(prefs.pinnedBundleIDs[1], "com.apple.Safari")
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Safari"))
        XCTAssertTrue(prefs.isPinnedInActiveProfile("  com.apple.Safari\t"))
        XCTAssertFalse(prefs.isPinnedInActiveProfile("   "))

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "\tcom.apple.Safari  "), .unpinned)
        XCTAssertNil(prefs.pinnedBundleIDs[1])
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Safari"))
    }

    // MARK: - Wave-16 load-time triggerBundleIDs normalization (P1-3)

    func test_loadProfiles_normalizesTriggerBundleIDsPerProfile_allowsRemoval_andPreservesCrossProfileConflicts() throws {
        let defaults = freshDefaults()
        let first = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            triggerBundleIDs: [
                "  com.apple.dt.Xcode \n",
                "",
                "   \t  ",
                "com.apple.Terminal",
                "com.apple.dt.Xcode",
                "\tcom.apple.Terminal ",
            ],
            slotSource: .usageAndPins
        )
        let second = BindingProfile(
            name: "Review",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            triggerBundleIDs: [
                " com.apple.dt.Xcode\t",
                "   ",
                "com.apple.Safari",
                "com.apple.dt.Xcode",
            ],
            slotSource: .usageAndPins
        )

        let data = try JSONEncoder().encode([first, second])
        defaults.set(data, forKey: "halo.prefs.profiles.v1")
        defaults.set(first.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)

        // Trimmed, blanks dropped, within-profile duplicates collapsed in first-seen order.
        XCTAssertEqual(prefs.triggerBundleIDs(for: first.id), ["com.apple.dt.Xcode", "com.apple.Terminal"])
        // Cross-profile duplicate ("com.apple.dt.Xcode") is preserved so ConfigDoctor still flags it.
        XCTAssertEqual(prefs.triggerBundleIDs(for: second.id), ["com.apple.dt.Xcode", "com.apple.Safari"])

        let installed: Set<String> = ["com.apple.dt.Xcode", "com.apple.Terminal", "com.apple.Safari"]
        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.findings(in: .conflictingTriggers), [
            .conflictingAppTrigger(
                profileID: second.id,
                profileName: "Review",
                ownerProfileName: "Coding",
                bundleID: "com.apple.dt.Xcode"
            ),
        ])

        // Repaired triggers persist cleanly across a fresh reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.triggerBundleIDs(for: first.id), ["com.apple.dt.Xcode", "com.apple.Terminal"])
        XCTAssertEqual(reloaded.triggerBundleIDs(for: second.id), ["com.apple.dt.Xcode", "com.apple.Safari"])

        // Removing a previously whitespace-padded trigger succeeds with trimmed or padded input.
        reloaded.removeTriggerApp("com.apple.dt.Xcode", from: first.id)
        XCTAssertEqual(reloaded.triggerBundleIDs(for: first.id), ["com.apple.Terminal"])
        reloaded.removeTriggerApp("  com.apple.Terminal\n", from: first.id)
        XCTAssertEqual(reloaded.triggerBundleIDs(for: first.id), [])
    }

    // MARK: - Wave-22: setPinnedBundleID cleans ghost overflow entries

    func test_setPinnedBundleID_removesMatchingEntryFromOverflowPinnedBundleIDs() {
        let prefs = pinnablePrefs()
        prefs.slotCount = 6
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 1)
        prefs.setPinnedBundleID("com.apple.Mail", at: 2)
        prefs.setPinnedBundleID("com.apple.Finder", at: 3)
        prefs.setPinnedBundleID("com.apple.Notes", at: 4)
        prefs.setPinnedBundleID("com.apple.Preview", at: 5)

        // Shrink to 4 slots so Notes and Preview spill into overflow.
        prefs.slotCount = 4
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Notes", "com.apple.Preview"])

        // Re-pinning an overflowed app into a visible slot (even with surrounding whitespace)
        // removes its ghost entry from overflow while leaving other overflow pins intact.
        prefs.setPinnedBundleID("  com.apple.Notes \n", at: 1)
        XCTAssertEqual(prefs.pinnedBundleIDs[1], "com.apple.Notes")
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Preview"])

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)

        // Clearing a slot with nil does not disturb remaining overflow entries.
        prefs.setPinnedBundleID(nil, at: 1)
        XCTAssertNil(prefs.pinnedBundleIDs[1])
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Preview"])
    }

    // MARK: - Wave-30: in-place Wheel ⌘P pinning via preferredSlot

    func test_togglePin_preferredSlotEmpty_pinsInPlace() {
        let prefs = pinnablePrefs()

        // Slot 0 is empty, but preferredSlot = 2 pins directly at slot 2.
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari", preferredSlot: 2),
            .pinned(slotIndex: 2)
        )
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, "com.apple.Safari", nil])
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs, [nil, nil, "com.apple.Safari", nil])
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Safari"))
    }

    func test_togglePin_preferredSlotOccupied_fallsBackToFirstEmptySlotOrOverflow() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Notes", at: 2)

        // Slot 2 is occupied; falls back to first empty slot (0).
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari", preferredSlot: 2),
            .pinned(slotIndex: 0)
        )
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, "com.apple.Notes", nil])

        // Fill remaining visible slots, then verify preferredSlot still falls back to overflow.
        prefs.setPinnedBundleID("com.apple.Mail", at: 1)
        prefs.setPinnedBundleID("com.apple.Finder", at: 3)
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Preview", preferredSlot: 2),
            .pinnedToOverflow
        )
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Preview"])
    }

    func test_togglePin_preferredSlotOutOfBounds_fallsBackToFirstEmptySlot() {
        let prefs = pinnablePrefs()

        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari", preferredSlot: -1),
            .pinned(slotIndex: 0)
        )
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Notes", preferredSlot: prefs.slotCount),
            .pinned(slotIndex: 1)
        )
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", "com.apple.Notes", nil, nil])
    }

    func test_togglePin_unpinningIgnoresPreferredSlot() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Safari", at: 1)

        // Passing a different empty preferredSlot still unpins the existing pin cleanly.
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari", preferredSlot: 3),
            .unpinned
        )
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, nil, nil])
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Safari"))

        // An overflow pin also unpins cleanly when an empty preferredSlot is passed.
        let ids = ["a.one", "a.two", "a.three", "a.four"]
        for (idx, id) in ids.enumerated() { prefs.setPinnedBundleID(id, at: idx) }
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "a.five"), .pinnedToOverflow)
        prefs.setPinnedBundleID(nil, at: 2)
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "a.five", preferredSlot: 2),
            .unpinned
        )
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, [])
        XCTAssertNil(prefs.pinnedBundleIDs[2])
        XCTAssertFalse(prefs.isPinnedInActiveProfile("a.five"))
    }

    // MARK: - Wave-34: setPinnedBundleID moves existing pin cleanly without duplicates

    func test_setPinnedBundleID_movesAlreadyPinnedAppWithoutCreatingDuplicates() {
        let prefs = pinnablePrefs()
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Notes", at: 2)

        // Pinning an already-pinned app to another slot moves it cleanly (clearing old slot 0).
        prefs.setPinnedBundleID("  com.apple.Safari \n", at: 3)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, "com.apple.Notes", "com.apple.Safari"])
        XCTAssertEqual(prefs.activeProfile.pinnedBundleIDs, [nil, nil, "com.apple.Notes", "com.apple.Safari"])

        // Moving onto an occupied slot replaces the target slot and clears the old slot.
        prefs.setPinnedBundleID("com.apple.Safari", at: 2)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, "com.apple.Safari", nil])

        // Re-pinning to the same slot keeps it intact and leaves no duplicates.
        prefs.setPinnedBundleID("com.apple.Safari", at: 2)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, nil, "com.apple.Safari", nil])

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .duplicatePins).isEmpty)
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)
    }

    func test_setPinnedBundleID_clearsLegacyUntrimmedDuplicatesAndOverflowOnMove() {
        let prefs = pinnablePrefs()
        // Seed a corrupt profile with an untrimmed duplicate visible pin and an untrimmed overflow duplicate.
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = ["  com.apple.Safari ", "com.apple.Notes", "com.apple.Safari", nil]
            profiles[0].overflowPinnedBundleIDs = ["  com.apple.Safari\n", "com.apple.Mail"]
            return true
        }

        prefs.setPinnedBundleID("com.apple.Safari", at: 3)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, "com.apple.Notes", nil, "com.apple.Safari"])
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Mail"])

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .duplicatePins).isEmpty)
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)
    }

    // MARK: - Batch 104 / Wave-37: Profile-locked setPinnedBundleID(_:at:for:)

    func test_setPinnedBundleIDForProfile_mutatesNonActiveProfileWithoutModifyingActiveProfile() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let defaultID = prefs.activeProfileID
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)

        let work = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        prefs.setSlotCount(6, for: work.id)
        // Active profile remains Default.
        XCTAssertEqual(prefs.activeProfileID, defaultID)

        // Pin to slot 5 of non-active Work (which is even beyond Default's 4-slot count).
        prefs.setPinnedBundleID("  com.apple.Terminal \n", at: 5, for: work.id)

        // Active Default is completely untouched.
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        let updatedWork = prefs.profiles.first { $0.id == work.id }
        XCTAssertEqual(updatedWork?.pinnedBundleIDs, [nil, nil, nil, nil, nil, "com.apple.Terminal"])

        // Clearing via nil / whitespace only clears the target profile's slot.
        prefs.setPinnedBundleID("   ", at: 5, for: work.id)
        XCTAssertEqual(prefs.profiles.first { $0.id == work.id }?.pinnedBundleIDs[5], nil)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])

        // Re-pin and verify persistence across reload.
        prefs.setPinnedBundleID("com.apple.Notes", at: 2, for: work.id)
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, defaultID)
        XCTAssertEqual(reloaded.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(
            reloaded.profiles.first { $0.id == work.id }?.pinnedBundleIDs,
            [nil, nil, "com.apple.Notes", nil, nil, nil]
        )
    }

    func test_setPinnedBundleIDForProfile_deduplicatesVisibleSlotsAndOverflowInTargetProfile() {
        let prefs = pinnablePrefs()
        let defaultID = prefs.activeProfileID
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)

        let work = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        prefs.mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == work.id }) else { return false }
            profiles[idx].pinnedBundleIDs = ["  com.apple.Safari ", "com.apple.Notes", "com.apple.Safari", nil]
            profiles[idx].overflowPinnedBundleIDs = ["  com.apple.Safari\n", "com.apple.Mail"]
            return true
        }

        // Move Safari to slot 3 inside non-active Work.
        prefs.setPinnedBundleID("com.apple.Safari", at: 3, for: work.id)

        // Active Default still has its own Safari pin untouched.
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])

        // Target Work profile is cleanly deduplicated across visible slots and overflow.
        let updatedWork = prefs.profiles.first { $0.id == work.id }
        XCTAssertEqual(updatedWork?.pinnedBundleIDs, [nil, "com.apple.Notes", nil, "com.apple.Safari"])
        XCTAssertEqual(updatedWork?.overflowPinnedBundleIDs, ["com.apple.Mail"])

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .duplicatePins).isEmpty)
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)
    }

    func test_setPinnedBundleIDForProfile_unknownProfileAndOutOfRangeSlotAreCleanNoOps() {
        let prefs = pinnablePrefs()
        let activeID = prefs.activeProfileID
        let work = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: activeID)
        prefs.deleteProfile(work.id)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let beforeProfiles = prefs.profiles

        // Deleted and random unknown profile IDs are clean no-ops.
        prefs.setPinnedBundleID("com.apple.Notes", at: 1, for: work.id)
        prefs.setPinnedBundleID("com.apple.Notes", at: 1, for: UUID())

        // Negative and >= slotCount indices are clean no-ops.
        prefs.setPinnedBundleID("com.apple.Notes", at: -1, for: activeID)
        prefs.setPinnedBundleID("com.apple.Notes", at: prefs.slotCount, for: activeID)
        prefs.setPinnedBundleID("com.apple.Notes", at: 99, for: activeID)

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.profiles, beforeProfiles)
    }

    // MARK: - Batch 119 / Wave-45: Dangling activeProfileID self-heal on load

    func test_loadProfiles_selfHealsDanglingActiveProfileIDImmediatelyOnActiveProfileIDRead() throws {
        let defaults = freshDefaults()
        let first = BindingProfile(
            id: UUID(),
            name: "Primary",
            pinnedBundleIDs: Array(repeating: nil, count: 10),
            slotCount: 10,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        let second = BindingProfile(
            id: UUID(),
            name: "Secondary",
            pinnedBundleIDs: Array(repeating: nil, count: 6),
            slotCount: 6,
            frequencyProfile: .mruOnly,
            slotSource: .usageAndPins
        )
        let danglingID = UUID()

        defaults.set(try JSONEncoder().encode([first, second]), forKey: "halo.prefs.profiles.v1")
        defaults.set(danglingID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")
        // Seed contrasting legacy keys to confirm self-heal mirrors normalized[0].
        defaults.set(4, forKey: "halo.prefs.slotCount")
        defaults.set(FrequencyProfile.mruOnly.rawValue, forKey: "halo.prefs.frequencyProfile")

        let prefs = AppPreferences(defaults: defaults)
        // Reading activeProfileID directly (without reading activeProfile first) must self-heal.
        XCTAssertEqual(prefs.activeProfileID, first.id)
        XCTAssertNotEqual(prefs.activeProfileID, danglingID)
        XCTAssertEqual(defaults.string(forKey: "halo.prefs.activeProfileID"), first.id.uuidString)
        XCTAssertEqual(defaults.integer(forKey: "halo.prefs.slotCount"), 10)
        XCTAssertEqual(defaults.string(forKey: "halo.prefs.frequencyProfile"), FrequencyProfile.mfuOnly.rawValue)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, first.id)
    }

    func test_loadProfiles_selfHealsDanglingActiveProfileIDWhenDidRepairIsTrue() throws {
        let defaults = freshDefaults()
        let sharedID = UUID()
        let first = BindingProfile(
            id: sharedID,
            name: "Primary",
            pinnedBundleIDs: ["  com.apple.Safari  ", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        // Duplicate profile ID + untrimmed pin force didRepair == true on load.
        let duplicateIDProfile = BindingProfile(
            id: sharedID,
            name: "Duplicate",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            frequencyProfile: .balanced,
            slotSource: .usageAndPins
        )
        let danglingID = UUID()

        defaults.set(try JSONEncoder().encode([first, duplicateIDProfile]), forKey: "halo.prefs.profiles.v1")
        defaults.set(danglingID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        // Must self-heal activeProfileID before writeProfiles persists the repaired snapshot.
        XCTAssertEqual(prefs.activeProfileID, sharedID)
        XCTAssertNotEqual(prefs.activeProfileID, danglingID)
        XCTAssertEqual(defaults.string(forKey: "halo.prefs.activeProfileID"), sharedID.uuidString)
        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertNotEqual(prefs.profiles[0].id, prefs.profiles[1].id)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, sharedID)
        XCTAssertEqual(reloaded.profiles[0].pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertNotEqual(reloaded.profiles[0].id, reloaded.profiles[1].id)
    }

    // MARK: - Batch 128 / Wave-49: objectWillChange ordering & no-op churn guards

    func test_triggerAppMutations_emitObjectWillChangeBeforeUpdatingState_andSkipNoOps() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let defaultID = prefs.activeProfileID
        let work = prefs.addProfile(name: "Work", cloning: nil)

        var seenDefaultTriggers: [[String]] = []
        var seenWorkTriggers: [[String]] = []
        let token = prefs.objectWillChange.sink {
            seenDefaultTriggers.append(prefs.triggerBundleIDs(for: defaultID))
            seenWorkTriggers.append(prefs.triggerBundleIDs(for: work.id))
        }
        defer { token.cancel() }

        // 1. addTriggerApp: sink must see pre-change [] before mutation takes effect.
        prefs.addTriggerApp("com.apple.dt.Xcode", to: defaultID)
        XCTAssertEqual(seenDefaultTriggers, [[]])
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.dt.Xcode"])

        // No-op duplicate addTriggerApp emits nothing.
        prefs.addTriggerApp("  com.apple.dt.Xcode  ", to: defaultID)
        XCTAssertEqual(seenDefaultTriggers.count, 1)

        // Reassigning trigger app from Default to Work: sink sees pre-change on both profiles.
        prefs.addTriggerApp("com.apple.dt.Xcode", to: work.id)
        XCTAssertEqual(seenDefaultTriggers.count, 2)
        XCTAssertEqual(seenDefaultTriggers[1], ["com.apple.dt.Xcode"])
        XCTAssertEqual(seenWorkTriggers[1], [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: work.id), ["com.apple.dt.Xcode"])

        // 2. removeTriggerApp: sink sees pre-change ["com.apple.dt.Xcode"].
        prefs.removeTriggerApp("com.apple.dt.Xcode", from: work.id)
        XCTAssertEqual(seenWorkTriggers.count, 3)
        XCTAssertEqual(seenWorkTriggers[2], ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: work.id), [])

        // No-op removeTriggerApp emits nothing.
        prefs.removeTriggerApp("com.apple.dt.Xcode", from: work.id)
        XCTAssertEqual(seenWorkTriggers.count, 3)

        // 3. setTriggerApps: sink sees pre-change [].
        prefs.setTriggerApps(["com.apple.Safari", "com.apple.Notes"], for: defaultID)
        XCTAssertEqual(seenDefaultTriggers.count, 4)
        XCTAssertEqual(seenDefaultTriggers[3], [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.Safari", "com.apple.Notes"])

        // No-op identical setTriggerApps emits nothing.
        prefs.setTriggerApps(["  com.apple.Safari ", "com.apple.Notes"], for: defaultID)
        XCTAssertEqual(seenDefaultTriggers.count, 4)

        // setTriggerApps claiming an app from another profile sees pre-change state on both.
        prefs.setTriggerApps(["com.apple.Safari"], for: work.id)
        XCTAssertEqual(seenDefaultTriggers.count, 5)
        XCTAssertEqual(seenDefaultTriggers[4], ["com.apple.Safari", "com.apple.Notes"])
        XCTAssertEqual(seenWorkTriggers[4], [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.Notes"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: work.id), ["com.apple.Safari"])
    }

    func test_setIdentityOverrideAndClearAllBindings_noOpsEmitZeroNotificationsAndSkipWrites() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        _ = prefs.profiles

        let blue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 220)
        var changes = 0
        var seenOverrides: [IdentityColor?] = []
        let token = prefs.objectWillChange.sink {
            changes += 1
            seenOverrides.append(prefs.identityOverride(for: "com.apple.Safari"))
        }
        defer { token.cancel() }

        let initialData = defaults.data(forKey: "halo.prefs.profiles.v1")

        // Clearing an absent override is a no-op.
        prefs.setIdentityOverride(nil, for: "com.apple.Safari")
        // Clearing bindings on an already-empty profile is a no-op.
        prefs.clearAllBindings()
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), initialData)

        // Setting a new override emits once (seeing nil pre-change).
        prefs.setIdentityOverride(blue, for: "com.apple.Safari")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(seenOverrides, [nil])
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari"), blue)

        let afterSetData = defaults.data(forKey: "halo.prefs.profiles.v1")
        // Setting the identical color again is a no-op.
        prefs.setIdentityOverride(blue, for: "  com.apple.Safari  ")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), afterSetData)

        // Clearing bindings when only an override exists emits once and clears it.
        prefs.clearAllBindings()
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(seenOverrides[1], blue)
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari"))

        // Second clearAllBindings is now a no-op.
        let afterClearData = defaults.data(forKey: "halo.prefs.profiles.v1")
        prefs.clearAllBindings()
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), afterClearData)

        // Clearing when only overflowPinnedBundleIDs is non-empty still clears and notifies once.
        prefs.mutateProfiles { profiles in
            profiles[0].overflowPinnedBundleIDs = ["com.apple.Notes"]
            return true
        }
        changes = 0
        prefs.clearAllBindings()
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.isEmpty)
        prefs.clearAllBindings()
        XCTAssertEqual(changes, 1)
    }

    // MARK: - Blank / padded profile name trimming & load-time self-healing

    func test_addProfile_trimsPaddedNameAndRepairsBlankNameToUniqueNonEmpty() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let defaultID = prefs.activeProfileID

        let padded = prefs.addProfile(name: "  Coding \n\t ", cloning: nil)
        XCTAssertEqual(padded.name, "Coding")

        let blank1 = prefs.addProfile(name: "", cloning: nil)
        XCTAssertEqual(blank1.name, "Profile")

        let blank2 = prefs.addProfile(name: "   \t\n ", cloning: nil)
        XCTAssertEqual(blank2.name, "Profile (2)")

        let blankClone = prefs.addProfile(name: "   ", cloning: defaultID)
        XCTAssertEqual(blankClone.name, "Profile (3)")

        let paddedClone = prefs.addProfile(name: "\tDesign  ", cloning: defaultID)
        XCTAssertEqual(paddedClone.name, "Design")

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(
            reloaded.profiles.map(\.name),
            ["Default", "Coding", "Profile", "Profile (2)", "Profile (3)", "Design"]
        )
    }

    func test_loadProfiles_trimsPaddedAndRepairsBlankNamesWithoutCollisionAndPersists() throws {
        let defaults = freshDefaults()
        let p0 = BindingProfile(name: "  Default \n", slotCount: 4, slotSource: .usageAndPins)
        let p1 = BindingProfile(name: "   ", slotCount: 4, slotSource: .usageAndPins)
        let p2 = BindingProfile(name: "Profile", slotCount: 4, slotSource: .usageAndPins)
        let p3 = BindingProfile(name: "\t\n", slotCount: 4, slotSource: .usageAndPins)

        let raw = try JSONEncoder().encode([p0, p1, p2, p3])
        defaults.set(raw, forKey: "halo.prefs.profiles.v1")
        defaults.set(p0.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        let expectedNames = ["Default", "Profile (2)", "Profile", "Profile (3)"]
        XCTAssertEqual(prefs.profiles.map(\.name), expectedNames)

        // Verify the repaired names were persisted back to UserDefaults.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedProfiles = try JSONDecoder().decode([BindingProfile].self, from: persistedData)
        XCTAssertEqual(persistedProfiles.map(\.name), expectedNames)

        // Reloading again stays stable and idempotent.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.map(\.name), expectedNames)
    }

    // MARK: - Batch 132 / Wave-51: Canonical identityOverrides precedence on load

    func test_loadProfiles_identityOverrides_prefersCanonicalKeyOverWhitespaceDuplicatesAndPersistsRepair() throws {
        let defaults = freshDefaults()
        let profileID = UUID()
        let c1 = IdentityColor(lightness: 0.55, chroma: 0.14, hue: 30)
        let c2 = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 150)
        let c3 = IdentityColor(lightness: 0.75, chroma: 0.12, hue: 270)

        let rawJSON = """
        [
          {
            "id": "\(profileID.uuidString)",
            "name": "Overrides",
            "pinnedBundleIDs": [null, null, null, null],
            "overflowPinnedBundleIDs": [],
            "identityOverrides": {
              " com.a ": {"lightness": 0.55, "chroma": 0.14, "hue": 30},
              "com.a": {"lightness": 0.65, "chroma": 0.18, "hue": 150},
              "com.a ": {"lightness": 0.75, "chroma": 0.12, "hue": 270},
              "   ": {"lightness": 0.55, "chroma": 0.14, "hue": 30}
            },
            "slotCount": 4,
            "frequencyProfile": "balanced",
            "triggerBundleIDs": [],
            "slotSource": "usageAndPins",
            "displayTrigger": "any",
            "spatialMemoryMode": false
          }
        ]
        """
        defaults.set(Data(rawJSON.utf8), forKey: "halo.prefs.profiles.v1")
        defaults.set(profileID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.activeProfile.identityOverrides, ["com.a": c2])
        XCTAssertEqual(prefs.identityOverride(for: "com.a"), c2)
        XCTAssertNotEqual(prefs.identityOverride(for: "com.a"), c1)
        XCTAssertNotEqual(prefs.identityOverride(for: "com.a"), c3)

        // Verify the repaired canonical map was persisted back to UserDefaults.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedProfiles = try JSONDecoder().decode([BindingProfile].self, from: persistedData)
        XCTAssertEqual(persistedProfiles.count, 1)
        XCTAssertEqual(persistedProfiles[0].identityOverrides, ["com.a": c2])

        // Reloading from repaired storage stays stable.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfile.identityOverrides, ["com.a": c2])
    }

    // MARK: - Batch 133 / Wave-52: Profile-scoped identityOverride & swapPins

    func test_profileScopedIdentityOverrideAndSwapPins_mutateInactiveProfileWithoutTouchingActiveProfile() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let defaultID = prefs.activeProfileID

        let red = IdentityColor(lightness: 0.60, chroma: 0.18, hue: 20)
        let green = IdentityColor(lightness: 0.64, chroma: 0.16, hue: 140)
        let blue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 220)

        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: defaultID)
        prefs.setPinnedBundleID("com.apple.Notes", at: 1, for: defaultID)
        prefs.setIdentityOverride(red, for: "com.apple.Safari", in: defaultID)

        let work = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        prefs.setSlotCount(6, for: work.id)
        prefs.setPinnedBundleID("com.apple.Mail", at: 0, for: work.id)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 5, for: work.id)
        prefs.setIdentityOverride(green, for: "com.apple.Mail", in: work.id)

        // Active profile remains Default.
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Mail", in: work.id), green)
        XCTAssertEqual(prefs.identityOverride(for: "  com.apple.Mail \n", in: work.id), green)
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari", in: work.id))
        XCTAssertNil(prefs.identityOverride(for: "   ", in: work.id))

        // Set override on inactive Work profile (must not touch active Default's Safari override).
        prefs.setIdentityOverride(blue, for: "  com.apple.Safari ", in: work.id)
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari"), red)
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari", in: defaultID), red)
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari", in: work.id), blue)

        // Clear override on inactive Work profile.
        prefs.setIdentityOverride(nil, for: "com.apple.Mail", in: work.id)
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Mail", in: work.id))
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari", in: defaultID), red)

        // Swap slots on inactive Work profile (including slot 5 beyond Default's 4-slot width).
        prefs.swapPins(at: 0, and: 5, for: work.id)
        XCTAssertEqual(prefs.activeProfileID, defaultID)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", "com.apple.Notes", nil, nil])
        XCTAssertEqual(
            prefs.profiles.first { $0.id == work.id }?.pinnedBundleIDs,
            ["com.apple.Terminal", nil, nil, nil, nil, "com.apple.Mail"]
        )

        // Verify persistence across reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfileID, defaultID)
        XCTAssertEqual(reloaded.pinnedBundleIDs, ["com.apple.Safari", "com.apple.Notes", nil, nil])
        XCTAssertEqual(reloaded.identityOverride(for: "com.apple.Safari", in: defaultID), red)
        XCTAssertEqual(reloaded.identityOverride(for: "com.apple.Safari", in: work.id), blue)
        XCTAssertNil(reloaded.identityOverride(for: "com.apple.Mail", in: work.id))
        XCTAssertEqual(
            reloaded.profiles.first { $0.id == work.id }?.pinnedBundleIDs,
            ["com.apple.Terminal", nil, nil, nil, nil, "com.apple.Mail"]
        )
    }

    func test_profileScopedIdentityOverrideAndSwapPins_noOpsAndUnknownProfileEmitZeroNotifications() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let defaultID = prefs.activeProfileID

        let work = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        let deleted = prefs.addProfile(name: "Deleted", cloning: nil, slotSource: .usageAndPins)
        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: work.id)
        let blue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 220)
        prefs.setIdentityOverride(blue, for: "com.apple.Safari", in: work.id)
        prefs.deleteProfile(deleted.id)

        var changes = 0
        var seenWorkOverrides: [IdentityColor?] = []
        var seenWorkPins: [[String?]] = []
        let token = prefs.objectWillChange.sink {
            changes += 1
            seenWorkOverrides.append(prefs.identityOverride(for: "com.apple.Safari", in: work.id))
            seenWorkPins.append(prefs.profiles.first { $0.id == work.id }?.pinnedBundleIDs ?? [])
        }
        defer { token.cancel() }

        let beforeProfiles = prefs.profiles
        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")

        // Unchanged override, blank bundleID, and clearing absent override are strict no-ops.
        prefs.setIdentityOverride(blue, for: "  com.apple.Safari ", in: work.id)
        prefs.setIdentityOverride(blue, for: "   ", in: work.id)
        prefs.setIdentityOverride(nil, for: "com.apple.Notes", in: work.id)

        // Unknown / deleted profileIDs are strict no-ops (and reads return nil).
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari", in: deleted.id))
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari", in: UUID()))
        prefs.setIdentityOverride(blue, for: "com.apple.Safari", in: deleted.id)
        prefs.setIdentityOverride(blue, for: "com.apple.Safari", in: UUID())
        prefs.swapPins(at: 0, and: 1, for: deleted.id)
        prefs.swapPins(at: 0, and: 1, for: UUID())

        // Equal or out-of-range swap indices are strict no-ops.
        prefs.swapPins(at: 0, and: 0, for: work.id)
        prefs.swapPins(at: -1, and: 1, for: work.id)
        prefs.swapPins(at: 0, and: 99, for: work.id)

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.profiles, beforeProfiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)

        // Valid mutations emit objectWillChange BEFORE mutating state.
        let green = IdentityColor(lightness: 0.64, chroma: 0.16, hue: 140)
        prefs.setIdentityOverride(green, for: "com.apple.Safari", in: work.id)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(seenWorkOverrides, [blue])
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari", in: work.id), green)

        prefs.swapPins(at: 0, and: 2, for: work.id)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(seenWorkPins[1], ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(
            prefs.profiles.first { $0.id == work.id }?.pinnedBundleIDs,
            [nil, nil, "com.apple.Safari", nil]
        )
        XCTAssertEqual(prefs.activeProfileID, defaultID)
    }

    // MARK: - Batch 138 / Wave-54: otherProfileNamesOwningTriggerApp

    func test_otherProfileNamesOwningTriggerApp_returnsAllConflictingOwnersInOrderWithTrimming() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let defaultID = prefs.activeProfileID
        let design = prefs.addProfile(name: "Design", cloning: nil)
        let coding = prefs.addProfile(name: "Coding", cloning: nil)
        let review = prefs.addProfile(name: "Review", cloning: nil)

        // Seed multiple conflicting owners (including whitespace-padded stored entries)
        // directly to mirror legacy/imported multi-owner states before reassignment.
        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = ["  com.apple.dt.Xcode \n"]
            if let idx = profiles.firstIndex(where: { $0.id == design.id }) {
                profiles[idx].triggerBundleIDs = ["com.figma.Desktop", "\tcom.apple.dt.Xcode "]
            }
            if let idx = profiles.firstIndex(where: { $0.id == coding.id }) {
                profiles[idx].triggerBundleIDs = ["com.apple.dt.Xcode"]
            }
            return true
        }

        // Excluding Review returns all three conflicting owners in profile order,
        // even when the query itself is whitespace-padded.
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("  com.apple.dt.Xcode\t", excluding: review.id),
            ["Default", "Design", "Coding"]
        )

        // Excluding an existing owner omits that profile while keeping the remaining owners in order.
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.apple.dt.Xcode", excluding: design.id),
            ["Default", "Coding"]
        )
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.apple.dt.Xcode", excluding: defaultID),
            ["Design", "Coding"]
        )

        // Single owner excluded -> returns [].
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.figma.Desktop", excluding: design.id),
            []
        )

        // Blank / whitespace-only and unclaimed queries return [].
        XCTAssertEqual(prefs.otherProfileNamesOwningTriggerApp("", excluding: review.id), [])
        XCTAssertEqual(prefs.otherProfileNamesOwningTriggerApp("   \n\t ", excluding: review.id), [])
        XCTAssertEqual(prefs.otherProfileNamesOwningTriggerApp("com.apple.Safari", excluding: review.id), [])

        // After addTriggerApp moves the trigger to Review, no other profile owns it.
        prefs.addTriggerApp("com.apple.dt.Xcode", to: review.id)
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.apple.dt.Xcode", excluding: review.id),
            []
        )
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.apple.dt.Xcode", excluding: coding.id),
            ["Review"]
        )
    }

    // MARK: - Batch 160 / Wave-65: setPinnedBundleID no-op guard & isPinnedInActiveProfile parity

    func test_setPinnedBundleID_noOpEmitsZeroNotificationsAndWritesNothing() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let activeID = prefs.activeProfileID

        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: activeID)

        var changeCount = 0
        let token = prefs.objectWillChange.sink {
            changeCount += 1
        }
        defer { token.cancel() }

        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")

        // Clearing an already-empty slot (nil or blank whitespace) is a strict no-op.
        prefs.setPinnedBundleID(nil, at: 1, for: activeID)
        prefs.setPinnedBundleID("   \n ", at: 2, for: activeID)

        // Re-setting the exact same bundle ID (canonical or whitespace-padded) is a strict no-op.
        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: activeID)
        prefs.setPinnedBundleID("  com.apple.Safari \t", at: 0, for: activeID)

        XCTAssertEqual(changeCount, 0)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)

        // Real changes still notify once per mutation.
        prefs.setPinnedBundleID("com.apple.Notes", at: 0, for: activeID)
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Notes")

        prefs.setPinnedBundleID(nil, at: 0, for: activeID)
        XCTAssertEqual(changeCount, 2)
        XCTAssertNil(prefs.pinnedBundleIDs[0])
    }

    func test_isPinnedInActiveProfile_matchesTogglePinForUnalignedAndWhitespacePaddedPins() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4

        // Seed an unaligned profile whose pinnedBundleIDs has entries beyond slotCount (4)
        // plus whitespace-padded entries in both pinnedBundleIDs and overflowPinnedBundleIDs.
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = [
                "  com.apple.Safari ",
                nil,
                nil,
                nil,
                "com.apple.Terminal",
                "  com.apple.Mail\t"
            ]
            profiles[0].overflowPinnedBundleIDs = ["  com.apple.Notes\n"]
            return true
        }

        // Unaligned trailing slot beyond slotCount (index 4) must report pinned and unpin cleanly.
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Terminal"))
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Terminal"), .unpinned)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Terminal"))

        // Whitespace-padded visible pin (index 0) must report pinned and unpin cleanly.
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Safari"))
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .unpinned)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Safari"))

        // Whitespace-padded trailing pin (now moved into overflow after resize) must report pinned and unpin cleanly.
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Mail"))
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Mail"), .unpinned)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Mail"))

        // Whitespace-padded overflow pin must report pinned and unpin cleanly.
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.apple.Notes"))
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Notes"), .unpinned)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.apple.Notes"))
    }

    // MARK: - Batch 174 / Wave-72: clearAllBindings(for:)

    func test_clearAllBindingsForProfileID_clearsOnlyTargetProfileAfterActiveSwitch() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let profileAID = prefs.activeProfileID

        let blue = IdentityColor(lightness: 0.60, chroma: 0.18, hue: 250)
        let green = IdentityColor(lightness: 0.64, chroma: 0.16, hue: 140)

        // Seed profile A with visible pins, overflow pins, and identity overrides.
        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: profileAID)
        prefs.setPinnedBundleID("com.apple.Notes", at: 2, for: profileAID)
        prefs.setIdentityOverride(blue, for: "com.apple.Safari", in: profileAID)
        prefs.mutateProfiles { profiles in
            if let idx = profiles.firstIndex(where: { $0.id == profileAID }) {
                profiles[idx].overflowPinnedBundleIDs = ["com.apple.Mail"]
                return true
            }
            return false
        }

        // Seed profile B with its own pins, overflow pins, and identity overrides, then switch active to B.
        let profileB = prefs.addProfile(name: "Work", cloning: nil, slotSource: .usageAndPins)
        prefs.setSlotCount(6, for: profileB.id)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 1, for: profileB.id)
        prefs.setIdentityOverride(green, for: "com.apple.Terminal", in: profileB.id)
        prefs.mutateProfiles { profiles in
            if let idx = profiles.firstIndex(where: { $0.id == profileB.id }) {
                profiles[idx].overflowPinnedBundleIDs = ["com.figma.Desktop"]
                return true
            }
            return false
        }
        prefs.switchToProfile(profileB.id)
        XCTAssertEqual(prefs.activeProfileID, profileB.id)

        var changes = 0
        var seenAPinsPreChange: [[String?]] = []
        let token = prefs.objectWillChange.sink {
            changes += 1
            seenAPinsPreChange.append(prefs.profiles.first { $0.id == profileAID }?.pinnedBundleIDs ?? [])
        }
        defer { token.cancel() }

        // Clear profile A while profile B is active.
        prefs.clearAllBindings(for: profileAID)

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(seenAPinsPreChange, [["com.apple.Safari", nil, "com.apple.Notes", nil]])

        // Profile A is completely cleared; profile B and activeProfileID are untouched.
        let clearedA = prefs.profiles.first { $0.id == profileAID }
        XCTAssertEqual(clearedA?.pinnedBundleIDs, [nil, nil, nil, nil])
        XCTAssertEqual(clearedA?.overflowPinnedBundleIDs, [])
        XCTAssertEqual(clearedA?.identityOverrides, [:])
        XCTAssertEqual(clearedA?.hasClearableBindings, false)

        XCTAssertEqual(prefs.activeProfileID, profileB.id)
        let untouchedB = prefs.profiles.first { $0.id == profileB.id }
        XCTAssertEqual(untouchedB?.pinnedBundleIDs, [nil, "com.apple.Terminal", nil, nil, nil, nil])
        XCTAssertEqual(untouchedB?.overflowPinnedBundleIDs, ["com.figma.Desktop"])
        XCTAssertEqual(untouchedB?.identityOverrides, ["com.apple.Terminal": green])
    }

    func test_clearAllBindingsForProfileID_unknownAndAlreadyEmptyProfilesAreZeroNotificationNoOps() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        let activeID = prefs.activeProfileID
        let emptyOther = prefs.addProfile(name: "Empty", cloning: nil, slotSource: .usageAndPins)
        let deleted = prefs.addProfile(name: "Deleted", cloning: nil, slotSource: .usageAndPins)
        prefs.setPinnedBundleID("com.apple.Safari", at: 0, for: deleted.id)
        prefs.deleteProfile(deleted.id)

        var changes = 0
        let token = prefs.objectWillChange.sink {
            changes += 1
        }
        defer { token.cancel() }

        let beforeProfiles = prefs.profiles
        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")

        // Unknown / deleted profile IDs are strict no-ops.
        prefs.clearAllBindings(for: UUID())
        prefs.clearAllBindings(for: deleted.id)
        // Already-empty active and non-active profiles are strict no-ops.
        prefs.clearAllBindings(for: activeID)
        prefs.clearAllBindings(for: emptyOther.id)

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.profiles, beforeProfiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)
    }

    // MARK: - Batch 191 / Wave-81: Load-time intra-profile duplicate pin & visible+overflow repair

    func test_loadProfiles_repairsIntraProfileDuplicateVisibleAndOverflowPins_whilePreservingCrossProfileTriggers() throws {
        let defaults = freshDefaults()
        let first = BindingProfile(
            name: "Work",
            pinnedBundleIDs: [
                "  com.apple.Safari ",
                "com.apple.Notes",
                "com.apple.Safari",
                "\tcom.apple.Notes\n",
                "   ",
                "com.apple.Terminal",
            ],
            overflowPinnedBundleIDs: [
                "com.apple.Safari",
                "  com.apple.Terminal\t",
                "com.apple.Mail",
                "  com.apple.Mail ",
                "   ",
                "com.apple.Preview",
            ],
            slotCount: 6,
            triggerBundleIDs: ["com.apple.dt.Xcode"],
            slotSource: .usageAndPins,
            displayTrigger: .externalDisplay
        )
        let second = BindingProfile(
            name: "Studio",
            pinnedBundleIDs: [
                "com.apple.Safari", // same app in a different profile must stay intact
                nil,
                "com.apple.Safari",
                nil,
            ],
            overflowPinnedBundleIDs: [
                "com.apple.Safari",
                "com.apple.Finder",
            ],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode"],
            slotSource: .usageAndPins,
            displayTrigger: .externalDisplay
        )

        let raw = try JSONEncoder().encode([first, second])
        defaults.set(raw, forKey: "halo.prefs.profiles.v1")
        defaults.set(first.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 2)

        // First visible pin wins; duplicate visible slots become nil; overflow duplicates of visible pins are stripped.
        XCTAssertEqual(
            prefs.profiles[0].pinnedBundleIDs,
            ["com.apple.Safari", "com.apple.Notes", nil, nil, nil, "com.apple.Terminal"]
        )
        XCTAssertEqual(
            prefs.profiles[0].overflowPinnedBundleIDs,
            ["com.apple.Mail", "com.apple.Preview"]
        )
        XCTAssertEqual(
            prefs.profiles[1].pinnedBundleIDs,
            ["com.apple.Safari", nil, nil, nil]
        )
        XCTAssertEqual(
            prefs.profiles[1].overflowPinnedBundleIDs,
            ["com.apple.Finder"]
        )

        // Cross-profile trigger conflicts remain preserved so ConfigDoctor can surface them.
        XCTAssertEqual(prefs.profiles[0].triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.profiles[1].triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.profiles[0].displayTrigger, .externalDisplay)
        XCTAssertEqual(prefs.profiles[1].displayTrigger, .externalDisplay)

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .duplicatePins).isEmpty)
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)
        XCTAssertEqual(report.findings(in: .conflictingTriggers), [
            .conflictingAppTrigger(
                profileID: second.id,
                profileName: "Studio",
                ownerProfileName: "Work",
                bundleID: "com.apple.dt.Xcode"
            ),
            .conflictingDisplayTrigger(
                profileID: second.id,
                profileName: "Studio",
                ownerProfileName: "Work",
                trigger: .externalDisplay
            ),
        ])

        // Repaired profiles were persisted back to UserDefaults and reload idempotently.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedProfiles = try JSONDecoder().decode([BindingProfile].self, from: persistedData)
        XCTAssertEqual(
            persistedProfiles[0].pinnedBundleIDs,
            ["com.apple.Safari", "com.apple.Notes", nil, nil, nil, "com.apple.Terminal"]
        )
        XCTAssertEqual(
            persistedProfiles[0].overflowPinnedBundleIDs,
            ["com.apple.Mail", "com.apple.Preview"]
        )
        XCTAssertEqual(persistedProfiles[1].pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(persistedProfiles[1].overflowPinnedBundleIDs, ["com.apple.Finder"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), persistedData)
    }

    // MARK: - Batch 207 / Wave-89: Whitespace-only slot handling in live pin toggle & rotation

    func test_togglePinInActiveProfile_usesWhitespaceOnlyPreferredAndFirstBlankSlotInsteadOfOverflow() {
        let prefs = pinnablePrefs()
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = ["  com.apple.Notes ", "   ", "com.apple.Mail", "\t\n"]
            profiles[0].overflowPinnedBundleIDs = ["  "]
            return true
        }

        // preferredSlot = 3 holds whitespace only -> pins in place at slot 3 and cleans blank placeholders.
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari", preferredSlot: 3),
            .pinned(slotIndex: 3)
        )
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Notes", nil, "com.apple.Mail", "com.apple.Safari"])
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.isEmpty)

        // Seed another whitespace-only slot at index 1 and pin without a free preferredSlot -> fills slot 1, not overflow.
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs[1] = "  \n "
            return true
        }
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Terminal", preferredSlot: 0),
            .pinned(slotIndex: 1)
        )
        XCTAssertEqual(
            prefs.pinnedBundleIDs,
            ["com.apple.Notes", "com.apple.Terminal", "com.apple.Mail", "com.apple.Safari"]
        )
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.isEmpty)

        // Now all 4 slots hold real bundle IDs -> next pin goes to overflow.
        XCTAssertEqual(
            prefs.togglePinInActiveProfile(bundleID: "com.apple.Finder"),
            .pinnedToOverflow
        )
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Finder"])
    }

    func test_rotateActiveProfilePins_ignoresWhitespaceOnlySlotsWithoutNotifying_andNormalizesPaddedPins() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4

        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = ["", "   ", "\t\n", nil]
            return true
        }

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }
        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")

        prefs.rotateActiveProfilePins(by: 1)
        prefs.rotateActiveProfilePins(by: -1)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)

        // With a padded real pin alongside whitespace placeholders, rotation trims and cleans blanks.
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = ["  com.apple.Safari \n", "   ", nil, "\t"]
            return true
        }
        changes = 0
        prefs.rotateActiveProfilePins(by: 1)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, "com.apple.Safari", nil, nil])
    }

    // MARK: - Batch 247 / Wave-109: Load-time slotCount clamping & pinnedBundleIDs length normalization

    func test_loadProfiles_oversizedPinnedArray_spillsExcessIntoOverflowWithoutDroppingAndRepairsPersistence() throws {
        let defaults = freshDefaults()
        let overlapProfile = BindingProfile(
            name: "Overlap",
            pinnedBundleIDs: ["com.app.A", "com.app.B", "com.app.C", "com.app.D", "com.app.E"],
            overflowPinnedBundleIDs: ["com.app.E", "com.app.F"],
            slotCount: 4,
            slotSource: .usageAndPins
        )
        let disjointProfile = BindingProfile(
            name: "Disjoint",
            pinnedBundleIDs: ["com.app.A", "com.app.B", "com.app.C", "com.app.D", "com.app.E"],
            overflowPinnedBundleIDs: ["com.app.F"],
            slotCount: 4,
            slotSource: .usageAndPins
        )

        let raw = try JSONEncoder().encode([overlapProfile, disjointProfile])
        defaults.set(raw, forKey: "halo.prefs.profiles.v1")
        defaults.set(overlapProfile.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 2)

        // Slot 5 ("com.app.E") spills into overflow instead of being dropped or stripping "com.app.E" from overflow.
        XCTAssertEqual(prefs.profiles[0].slotCount, 4)
        XCTAssertEqual(
            prefs.profiles[0].pinnedBundleIDs,
            ["com.app.A", "com.app.B", "com.app.C", "com.app.D"]
        )
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.app.E", "com.app.F"])

        // Disjoint spilled pin is appended after existing overflow without loss.
        XCTAssertEqual(prefs.profiles[1].slotCount, 4)
        XCTAssertEqual(
            prefs.profiles[1].pinnedBundleIDs,
            ["com.app.A", "com.app.B", "com.app.C", "com.app.D"]
        )
        XCTAssertEqual(prefs.profiles[1].overflowPinnedBundleIDs, ["com.app.F", "com.app.E"])

        // ConfigDoctor sees no phantom Slot 5 issues, duplicate pins, or stale overflow pins.
        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings.isEmpty)

        // Repaired profiles were persisted back to UserDefaults and reload idempotently.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedProfiles = try JSONDecoder().decode([BindingProfile].self, from: persistedData)
        XCTAssertEqual(persistedProfiles[0].pinnedBundleIDs, ["com.app.A", "com.app.B", "com.app.C", "com.app.D"])
        XCTAssertEqual(persistedProfiles[0].overflowPinnedBundleIDs, ["com.app.E", "com.app.F"])
        XCTAssertEqual(persistedProfiles[1].pinnedBundleIDs, ["com.app.A", "com.app.B", "com.app.C", "com.app.D"])
        XCTAssertEqual(persistedProfiles[1].overflowPinnedBundleIDs, ["com.app.F", "com.app.E"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), persistedData)
    }

    func test_loadProfiles_shortPinnedArray_padsWithNilWithoutPullingOverflowAndPersists() throws {
        let defaults = freshDefaults()
        let shortProfile = BindingProfile(
            name: "Short",
            pinnedBundleIDs: ["com.app.A", nil, "com.app.B"],
            overflowPinnedBundleIDs: ["com.app.C"],
            slotCount: 6,
            slotSource: .usageAndPins
        )

        let raw = try JSONEncoder().encode([shortProfile])
        defaults.set(raw, forKey: "halo.prefs.profiles.v1")
        defaults.set(shortProfile.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.activeProfile.slotCount, 6)
        XCTAssertEqual(
            prefs.activeProfile.pinnedBundleIDs,
            ["com.app.A", nil, "com.app.B", nil, nil, nil]
        )
        XCTAssertEqual(prefs.activeProfile.overflowPinnedBundleIDs, ["com.app.C"])

        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persisted = try JSONDecoder().decode([BindingProfile].self, from: persistedData)
        XCTAssertEqual(persisted[0].pinnedBundleIDs, ["com.app.A", nil, "com.app.B", nil, nil, nil])
        XCTAssertEqual(persisted[0].overflowPinnedBundleIDs, ["com.app.C"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), persistedData)
    }

    func test_loadProfiles_outOfRangeSlotCount_clampsNormalizesPinnedLengthAndSpillsOverflow() throws {
        let defaults = freshDefaults()
        let lowID = UUID()
        let highID = UUID()
        let fourteenPins = (1...14).map { String(format: "\"com.app.%02d\"", $0) }.joined(separator: ", ")

        let rawJSON = """
        [
          {
            "id": "\(lowID.uuidString)",
            "name": "TooSmall",
            "pinnedBundleIDs": ["com.app.A", "com.app.B"],
            "overflowPinnedBundleIDs": ["com.app.Z"],
            "identityOverrides": {},
            "slotCount": 2,
            "frequencyProfile": "balanced",
            "triggerBundleIDs": [],
            "slotSource": "usageAndPins",
            "displayTrigger": "any",
            "spatialMemoryMode": false
          },
          {
            "id": "\(highID.uuidString)",
            "name": "TooLarge",
            "pinnedBundleIDs": [\(fourteenPins)],
            "overflowPinnedBundleIDs": ["com.app.13", "com.app.15"],
            "identityOverrides": {},
            "slotCount": 20,
            "frequencyProfile": "balanced",
            "triggerBundleIDs": [],
            "slotSource": "usageAndPins",
            "displayTrigger": "any",
            "spatialMemoryMode": false
          }
        ]
        """

        defaults.set(Data(rawJSON.utf8), forKey: "halo.prefs.profiles.v1")
        defaults.set(lowID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles.count, 2)

        // slotCount 2 clamps to 4 and pads short pin array to 4 without pulling overflow.
        XCTAssertEqual(prefs.profiles[0].slotCount, 4)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, ["com.app.A", "com.app.B", nil, nil])
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.app.Z"])

        // slotCount 20 clamps to 12 and spills indices 12...13 cleanly into overflow without duplicates.
        let expectedVisibleHigh: [String?] = (1...12).map { String(format: "com.app.%02d", $0) }
        XCTAssertEqual(prefs.profiles[1].slotCount, 12)
        XCTAssertEqual(prefs.profiles[1].pinnedBundleIDs, expectedVisibleHigh)
        XCTAssertEqual(prefs.profiles[1].overflowPinnedBundleIDs, ["com.app.13", "com.app.15", "com.app.14"])

        // Verify persisted storage contains clamped slot counts and normalized arrays.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: persistedData) as? [[String: Any]]
        )
        XCTAssertEqual(persistedJSON[0]["slotCount"] as? Int, 4)
        XCTAssertEqual(persistedJSON[1]["slotCount"] as? Int, 12)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), persistedData)
    }

    func test_loadProfiles_outOfRangeRawSlotCountWithMatchingCleanPins_repairsPersistedSlotCountOnDisk() throws {
        let defaults = freshDefaults()
        let lowID = UUID()
        let highID = UUID()
        let twelveCleanPins = (1...12).map { String(format: "\"com.app.%02d\"", $0) }.joined(separator: ", ")

        let rawJSON = """
        [
          {
            "id": "\(lowID.uuidString)",
            "name": "CleanFourButRawTwo",
            "pinnedBundleIDs": ["com.app.A", "com.app.B", "com.app.C", "com.app.D"],
            "overflowPinnedBundleIDs": [],
            "identityOverrides": {},
            "slotCount": 2,
            "frequencyProfile": "balanced",
            "triggerBundleIDs": [],
            "slotSource": "usageAndPins",
            "displayTrigger": "any",
            "spatialMemoryMode": false
          },
          {
            "id": "\(highID.uuidString)",
            "name": "CleanTwelveButRawTwenty",
            "pinnedBundleIDs": [\(twelveCleanPins)],
            "overflowPinnedBundleIDs": [],
            "identityOverrides": {},
            "slotCount": 20,
            "frequencyProfile": "balanced",
            "triggerBundleIDs": [],
            "slotSource": "usageAndPins",
            "displayTrigger": "any",
            "spatialMemoryMode": false
          }
        ]
        """

        defaults.set(Data(rawJSON.utf8), forKey: "halo.prefs.profiles.v1")
        defaults.set(lowID.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles[0].slotCount, 4)
        XCTAssertEqual(prefs.profiles[1].slotCount, 12)

        // Even though pin lengths already matched 4 and 12, the out-of-range raw slotCount must be rewritten on disk.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.profiles.v1"))
        let persistedJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: persistedData) as? [[String: Any]]
        )
        XCTAssertEqual(persistedJSON[0]["slotCount"] as? Int, 4)
        XCTAssertEqual(persistedJSON[1]["slotCount"] as? Int, 12)

        // Reloading again is idempotent (no further writes).
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), persistedData)
    }

    func test_loadProfiles_oversizedDirtyPinsAndWhitespace_repairsWhileKeepingCrossProfileTriggersIntact() throws {
        let defaults = freshDefaults()
        let first = BindingProfile(
            name: "Primary",
            pinnedBundleIDs: [
                "  com.app.A ",
                "com.app.B",
                "com.app.A",
                "   ",
                "\tcom.app.E\n",
                "  ",
                "com.app.F",
            ],
            overflowPinnedBundleIDs: ["com.app.B", "  ", " com.app.E ", "com.app.G"],
            slotCount: 4,
            triggerBundleIDs: ["  com.apple.dt.Xcode ", "com.apple.dt.Xcode"],
            slotSource: .usageAndPins,
            displayTrigger: .externalDisplay
        )
        let second = BindingProfile(
            name: "Secondary",
            pinnedBundleIDs: ["com.app.A"],
            overflowPinnedBundleIDs: [],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode"],
            slotSource: .usageAndPins,
            displayTrigger: .externalDisplay
        )

        let raw = try JSONEncoder().encode([first, second])
        defaults.set(raw, forKey: "halo.prefs.profiles.v1")
        defaults.set(first.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, ["com.app.A", "com.app.B", nil, nil])
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.app.E", "com.app.G", "com.app.F"])
        XCTAssertEqual(prefs.profiles[1].pinnedBundleIDs, ["com.app.A", nil, nil, nil])
        XCTAssertEqual(prefs.profiles[1].overflowPinnedBundleIDs, [])

        // Cross-profile triggers remain preserved for ConfigDoctor.
        XCTAssertEqual(prefs.profiles[0].triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.profiles[1].triggerBundleIDs, ["com.apple.dt.Xcode"])
        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertTrue(report.findings(in: .duplicatePins).isEmpty)
        XCTAssertTrue(report.findings(in: .staleOverflowPins).isEmpty)
        XCTAssertEqual(report.findings(in: .conflictingTriggers).count, 2)
    }

    // MARK: - Wave-146 F3: Individual overflow pin removal

    func test_removeOverflowPinnedBundleID_removesNormalizedMatchPreservingOrderVisiblePinsOverridesAndPersists() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4

        let visiblePins = ["com.app.one", "com.app.two", "com.app.three", "com.app.four"]
        for (idx, id) in visiblePins.enumerated() {
            prefs.setPinnedBundleID(id, at: idx)
        }
        let overrideColor = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210)
        prefs.setIdentityOverride(overrideColor, for: "com.app.one")
        prefs.setIdentityOverride(overrideColor, for: "com.app.overflowB")

        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.app.overflowA"), .pinnedToOverflow)
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.app.overflowB"), .pinnedToOverflow)
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.app.overflowC"), .pinnedToOverflow)
        XCTAssertEqual(
            prefs.overflowPinnedBundleIDs,
            ["com.app.overflowA", "com.app.overflowB", "com.app.overflowC"]
        )

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let removed = prefs.removeOverflowPinnedBundleID("  com.app.overflowB \n\t")
        XCTAssertTrue(removed)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.app.overflowA", "com.app.overflowC"])
        XCTAssertEqual(prefs.pinnedBundleIDs, visiblePins)
        XCTAssertEqual(prefs.identityOverride(for: "com.app.one"), overrideColor)
        XCTAssertEqual(prefs.identityOverride(for: "com.app.overflowB"), overrideColor)

        // Persists across reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.overflowPinnedBundleIDs, ["com.app.overflowA", "com.app.overflowC"])
        XCTAssertEqual(reloaded.pinnedBundleIDs, visiblePins)
        XCTAssertEqual(reloaded.identityOverride(for: "com.app.overflowB"), overrideColor)
    }

    func test_removeOverflowPinnedBundleID_forNonActiveProfile_doesNotMutateActiveProfile() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        for idx in 0..<4 {
            prefs.setPinnedBundleID("com.active.\(idx)", at: idx)
        }
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.shared.overflow"), .pinnedToOverflow)
        let activeID = prefs.activeProfileID

        let other = prefs.addProfile(name: "Other", cloning: activeID)
        XCTAssertEqual(prefs.activeProfileID, activeID)

        let removed = prefs.removeOverflowPinnedBundleID("com.shared.overflow", for: other.id)
        XCTAssertTrue(removed)

        // Active profile remains untouched.
        XCTAssertEqual(prefs.activeProfileID, activeID)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.shared.overflow"])
        XCTAssertEqual(
            prefs.pinnedBundleIDs,
            ["com.active.0", "com.active.1", "com.active.2", "com.active.3"]
        )

        // Non-active profile had its overflow pin removed while keeping visible pins.
        let updatedOther = prefs.profiles.first { $0.id == other.id }
        XCTAssertEqual(updatedOther?.overflowPinnedBundleIDs, [])
        XCTAssertEqual(
            updatedOther?.pinnedBundleIDs,
            ["com.active.0", "com.active.1", "com.active.2", "com.active.3"]
        )
    }

    func test_removeOverflowPinnedBundleID_missingProfileUnmatchedOrBlank_areStrictNoOps() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4
        for idx in 0..<4 {
            prefs.setPinnedBundleID("com.app.\(idx)", at: idx)
        }
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.app.overflow"), .pinnedToOverflow)

        let beforeData = defaults.data(forKey: "halo.prefs.profiles.v1")
        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        XCTAssertFalse(prefs.removeOverflowPinnedBundleID(""))
        XCTAssertFalse(prefs.removeOverflowPinnedBundleID("   \t\n "))
        XCTAssertFalse(prefs.removeOverflowPinnedBundleID("com.app.nonexistent"))
        // Visible pin (not in overflow) is unmatched and must not be touched.
        XCTAssertFalse(prefs.removeOverflowPinnedBundleID("com.app.0"))
        // Unknown profile ID is a strict no-op.
        XCTAssertFalse(prefs.removeOverflowPinnedBundleID("com.app.overflow", for: UUID()))

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(defaults.data(forKey: "halo.prefs.profiles.v1"), beforeData)
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.app.overflow"])
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.app.0")
    }

    func test_removeOverflowPinnedBundleID_worksUnderSpatialMemoryMode_andUpdatesHasClearableBindings() throws {
        let defaults = freshDefaults()
        let profile = BindingProfile(
            name: "SpatialOverflowOnly",
            pinnedBundleIDs: [nil, nil, nil, nil],
            overflowPinnedBundleIDs: ["com.app.hidden1", "com.app.hidden2"],
            identityOverrides: [:],
            slotCount: 4,
            slotSource: .usageAndPins,
            spatialMemoryMode: true
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "halo.prefs.profiles.v1")
        defaults.set(profile.id.uuidString, forKey: "halo.prefs.activeProfileID")
        defaults.set(true, forKey: "halo.prefs.profilesFrequencyMigrated.v1")
        defaults.set(true, forKey: "halo.prefs.dockDefaultPresetSeeded.v1")

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.spatialMemoryMode)
        XCTAssertTrue(prefs.activeProfile.hasClearableBindings)

        XCTAssertTrue(prefs.removeOverflowPinnedBundleID("com.app.hidden1"))
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.app.hidden2"])
        XCTAssertTrue(prefs.activeProfile.hasClearableBindings)
        XCTAssertTrue(prefs.spatialMemoryMode)

        XCTAssertTrue(prefs.removeOverflowPinnedBundleID("com.app.hidden2"))
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, [])
        XCTAssertFalse(prefs.activeProfile.hasClearableBindings)
        XCTAssertTrue(prefs.spatialMemoryMode)
    }
}
