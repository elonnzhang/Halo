import Combine
import XCTest
@testable import HaloCore

@MainActor
final class AppPreferencesTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    func test_defaultsMatchSpec_whenNothingPersisted() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.slotCount, 8)
        XCTAssertEqual(prefs.frequencyProfile, .balanced)
        XCTAssertEqual(prefs.summonPosition, .mouse)
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 8)
        XCTAssertTrue(prefs.pinnedBundleIDs.allSatisfy { $0 == nil })
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)         // Space
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])
        XCTAssertFalse(prefs.autostart)
    }

    func test_slotCount_clampedTo_4through12() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.slotCount = 3
        XCTAssertEqual(prefs.slotCount, 4)
        prefs.slotCount = 15
        XCTAssertEqual(prefs.slotCount, 12)
        prefs.slotCount = 6
        XCTAssertEqual(prefs.slotCount, 6)
    }

    func test_changingSlotCount_resizesPinArray_preservingLeadingPins() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("a.b.c", at: 0)
        prefs.setPinnedBundleID("d.e.f", at: 5)
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 8)

        prefs.slotCount = 4
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 4)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "a.b.c")
        // slot 5 drops off when we shrink to 4 — spec: "超出部分 Pin 保留但暂不显示"
        // We track these in overflowPinnedBundleIDs.
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.contains("d.e.f"))

        prefs.slotCount = 8
        // Restored to first empty slot or to its original index when possible.
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 8)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "a.b.c")
        XCTAssertTrue(prefs.pinnedBundleIDs.contains("d.e.f"))
    }

    func test_persistence_roundTripsAcrossInstances() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotCount = 6
        prefs.frequencyProfile = .mfuOnly
        prefs.summonPosition = .center
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.autostart = true
        prefs.hotkeyKeyCode = 36   // Return — arbitrary
        prefs.hotkeyModifiers = [.control]

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.slotCount, 6)
        XCTAssertEqual(reloaded.frequencyProfile, .mfuOnly)
        XCTAssertEqual(reloaded.summonPosition, .center)
        XCTAssertEqual(reloaded.pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertTrue(reloaded.autostart)
        XCTAssertEqual(reloaded.hotkeyKeyCode, 36)
        XCTAssertEqual(reloaded.hotkeyModifiers, [.control])
    }

    func test_identityColorOverride_persists() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let teal = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 180)
        prefs.setIdentityOverride(teal, for: "com.example.app")

        let reloaded = AppPreferences(defaults: defaults)
        let restored = try XCTUnwrap(reloaded.identityOverride(for: "com.example.app"))
        XCTAssertEqual(restored.hue, 180, accuracy: 0.01)
        XCTAssertEqual(restored.chroma, 0.2, accuracy: 0.01)
    }

    func test_resetOnboarding_clearsFlag() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "halo.onboarding.shown")
        let prefs = AppPreferences(defaults: defaults)
        prefs.resetOnboarding()
        XCTAssertFalse(defaults.bool(forKey: "halo.onboarding.shown"))
    }

    // MARK: - v1.1 fields

    func test_navigationToggles_defaultToOn() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertTrue(prefs.scrollToSwitch)
        XCTAssertTrue(prefs.numberKeyCommit)
        XCTAssertTrue(prefs.highlightFrontmostOnSummon)
        XCTAssertTrue(prefs.soundEffectsEnabled)
    }

    func test_soundEffectsEnabled_persistsOffAcrossInstances() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.soundEffectsEnabled = false
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.soundEffectsEnabled)
    }

    func test_hapticAndBeamToggles_defaultOn_andPersist() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.hapticFeedbackEnabled)
        XCTAssertTrue(prefs.directionalBeamEnabled)

        prefs.hapticFeedbackEnabled = false
        prefs.directionalBeamEnabled = false

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.hapticFeedbackEnabled)
        XCTAssertFalse(reloaded.directionalBeamEnabled)
    }

    func test_hapticAndBeamToggles_useStableUserDefaultsKeys() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.hapticFeedbackEnabled"))
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.directionalBeamEnabled"))

        defaults.set(false, forKey: "halo.prefs.hapticFeedbackEnabled")
        defaults.set(false, forKey: "halo.prefs.directionalBeamEnabled")
        XCTAssertFalse(prefs.hapticFeedbackEnabled)
        XCTAssertFalse(prefs.directionalBeamEnabled)
    }

    func test_navigationToggles_persist() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.scrollToSwitch = false
        prefs.numberKeyCommit = false
        prefs.highlightFrontmostOnSummon = false

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.scrollToSwitch)
        XCTAssertFalse(reloaded.numberKeyCommit)
        XCTAssertFalse(reloaded.highlightFrontmostOnSummon)
    }

    func test_panelScale_defaultsToOne_andClamps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001)
        prefs.panelScale = 0.5
        XCTAssertEqual(prefs.panelScale, 0.80, accuracy: 0.001)
        prefs.panelScale = 2.0
        XCTAssertEqual(prefs.panelScale, 1.50, accuracy: 0.001)
        prefs.panelScale = 1.25
        XCTAssertEqual(prefs.panelScale, 1.25, accuracy: 0.001)
    }

    func test_lensSettings_defaultsClampAndReset() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.lensTilt, 27, accuracy: 0.001)
        XCTAssertTrue(prefs.lensEllipseAuto)
        XCTAssertEqual(prefs.lensEllipseRatio, 1.6, accuracy: 0.001)
        XCTAssertEqual(prefs.lensRimFade, 0.36, accuracy: 0.001)
        prefs.lensRimFade = 2
        XCTAssertEqual(prefs.lensRimFade, 0.8, accuracy: 0.001)
        prefs.lensTilt = 90
        XCTAssertEqual(prefs.lensTilt, 60, accuracy: 0.001)
        prefs.lensTilt = -5
        XCTAssertEqual(prefs.lensTilt, 0, accuracy: 0.001)
        prefs.lensEllipseRatio = 0.5
        XCTAssertEqual(prefs.lensEllipseRatio, 1, accuracy: 0.001)
        prefs.lensEllipseRatio = 3
        XCTAssertEqual(prefs.lensEllipseRatio, 2.2, accuracy: 0.001)
        prefs.lensEllipseAuto = false
        prefs.resetLens()
        XCTAssertEqual(prefs.lensRimFade, 0.36, accuracy: 0.001)
        XCTAssertEqual(prefs.lensTilt, 27, accuracy: 0.001)
        XCTAssertTrue(prefs.lensEllipseAuto)
        XCTAssertEqual(prefs.lensEllipseRatio, 1.6, accuracy: 0.001)
    }

    func test_resetLayout_clearsPanelScale() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.panelScale = 1.40
        prefs.resetLayout()
        XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001)
    }

    func test_doubleTapTrigger_defaultsToCommand_andPersists() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.doubleTapTrigger, .command)
        prefs.doubleTapTrigger = .leftOption
        XCTAssertEqual(AppPreferences(defaults: defaults).doubleTapTrigger, .leftOption)
    }

    func test_readabilityOptions_defaultOff_andPersist() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertFalse(prefs.alwaysShowSlotLabels)
        XCTAssertFalse(prefs.largeSlotNumbers)
        XCTAssertFalse(prefs.highContrastWheel)

        prefs.alwaysShowSlotLabels = true
        prefs.largeSlotNumbers = true
        prefs.highContrastWheel = true

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.alwaysShowSlotLabels)
        XCTAssertTrue(reloaded.largeSlotNumbers)
        XCTAssertTrue(reloaded.highContrastWheel)
    }

    func test_presenterMode_defaultsOff_andPersistsWithStableKey() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertFalse(prefs.presenterModeEnabled)
        XCTAssertFalse(defaults.bool(forKey: "halo.prefs.presenterModeEnabled"))

        prefs.presenterModeEnabled = true
        XCTAssertTrue(defaults.bool(forKey: "halo.prefs.presenterModeEnabled"))

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.presenterModeEnabled)

        defaults.set(false, forKey: "halo.prefs.presenterModeEnabled")
        XCTAssertFalse(reloaded.presenterModeEnabled)
    }

    func test_presenterMode_elevatesEffectiveProperties_andRestoresOriginalOnDisable() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // All underlying preferences turned off.
        prefs.alwaysShowSlotLabels = false
        prefs.largeSlotNumbers = false
        prefs.directionalBeamEnabled = false

        XCTAssertFalse(prefs.effectiveAlwaysShowSlotLabels)
        XCTAssertFalse(prefs.effectiveLargeSlotNumbers)
        XCTAssertFalse(prefs.effectiveDirectionalBeamEnabled)

        // Enabling Presenter Mode elevates all three effective flags without
        // mutating the user's persisted preferences.
        prefs.presenterModeEnabled = true
        XCTAssertTrue(prefs.effectiveAlwaysShowSlotLabels)
        XCTAssertTrue(prefs.effectiveLargeSlotNumbers)
        XCTAssertTrue(prefs.effectiveDirectionalBeamEnabled)
        XCTAssertFalse(prefs.alwaysShowSlotLabels)
        XCTAssertFalse(prefs.largeSlotNumbers)
        XCTAssertFalse(prefs.directionalBeamEnabled)

        // Turning Presenter Mode off restores the exact original values.
        prefs.presenterModeEnabled = false
        XCTAssertFalse(prefs.effectiveAlwaysShowSlotLabels)
        XCTAssertFalse(prefs.effectiveLargeSlotNumbers)
        XCTAssertFalse(prefs.effectiveDirectionalBeamEnabled)

        // Mixed underlying preferences also round-trip without loss.
        prefs.alwaysShowSlotLabels = true
        prefs.largeSlotNumbers = false
        prefs.directionalBeamEnabled = true

        prefs.presenterModeEnabled = true
        XCTAssertTrue(prefs.effectiveAlwaysShowSlotLabels)
        XCTAssertTrue(prefs.effectiveLargeSlotNumbers)
        XCTAssertTrue(prefs.effectiveDirectionalBeamEnabled)

        prefs.presenterModeEnabled = false
        XCTAssertTrue(prefs.effectiveAlwaysShowSlotLabels)
        XCTAssertFalse(prefs.effectiveLargeSlotNumbers)
        XCTAssertTrue(prefs.effectiveDirectionalBeamEnabled)
    }

    // MARK: - Corrupt hotkey defaults & language override hardening

    func test_corruptHotkeyValues_returnSafeDefaultsWithoutTrapping() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        defaults.set(-1, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(-42, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        defaults.set(Int.min, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int.min, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        // Overflow beyond UInt32.max on 64-bit also falls back safely.
        defaults.set(Int(UInt32.max) + 1, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(UInt32.max) + 1, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])
    }

    func test_hotkeySanitization_masksInvalidModifiersAndClampsKeyCodeOnReadAndWrite() {
        // Direct HotkeyModifiers.sanitized() checks.
        XCTAssertEqual(HotkeyModifiers.allValid, [.command, .option, .control, .shift])
        XCTAssertEqual(HotkeyModifiers(rawValue: 0).sanitized(), [.command, .option])
        XCTAssertEqual(HotkeyModifiers(rawValue: 0x10).sanitized(), [.command, .option])
        XCTAssertEqual(HotkeyModifiers(rawValue: 0x103).sanitized(), [.command, .option])
        XCTAssertEqual(HotkeyModifiers(rawValue: 0x104).sanitized(), [.control])
        XCTAssertEqual(HotkeyModifiers(rawValue: 0).sanitized(fallback: [.shift]), [.shift])

        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Setter sanitization for hotkeyModifiers.
        prefs.hotkeyModifiers = [.control]
        XCTAssertEqual(prefs.hotkeyModifiers, [.control])

        prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyMods), Int(HotkeyModifiers([.command, .option]).rawValue))

        prefs.hotkeyModifiers = [.shift]
        prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0x10)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyMods), Int(HotkeyModifiers([.command, .option]).rawValue))

        prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0x103)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyMods), Int(HotkeyModifiers([.command, .option]).rawValue))

        prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0x104)
        XCTAssertEqual(prefs.hotkeyModifiers, [.control])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyMods), Int(HotkeyModifiers([.control]).rawValue))

        // Setter sanitization for hotkeyKeyCode.
        prefs.hotkeyKeyCode = 0
        XCTAssertEqual(prefs.hotkeyKeyCode, 0)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 0)

        prefs.hotkeyKeyCode = 127
        XCTAssertEqual(prefs.hotkeyKeyCode, 127)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 127)

        prefs.hotkeyKeyCode = 128
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 49)

        prefs.hotkeyKeyCode = 36
        prefs.hotkeyKeyCode = UInt32.max
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 49)

        // Raw corrupted UserDefaults reads.
        defaults.set(0, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        defaults.set(0x10, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        defaults.set(0x103, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        defaults.set(0x108, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyModifiers, [.shift])

        defaults.set(128, forKey: AppPreferences.Keys.hotkeyKeyCode)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)

        defaults.set(Int(UInt32.max), forKey: AppPreferences.Keys.hotkeyKeyCode)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)

        defaults.set(0, forKey: AppPreferences.Keys.hotkeyKeyCode)
        XCTAssertEqual(prefs.hotkeyKeyCode, 0)

        defaults.set(127, forKey: AppPreferences.Keys.hotkeyKeyCode)
        XCTAssertEqual(prefs.hotkeyKeyCode, 127)
    }

    func test_hotkeyKeyCode_rejectsModifierVirtualKeyCodesOnDirectSetAndExternalRead() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Direct programmatic sets of modifier virtual keycodes (54...63) must fall back to 49 (Space).
        for modifierCode: UInt32 in 54...63 {
            prefs.hotkeyKeyCode = 36
            XCTAssertEqual(prefs.hotkeyKeyCode, 36)

            prefs.hotkeyKeyCode = modifierCode
            XCTAssertEqual(
                prefs.hotkeyKeyCode,
                49,
                "Direct set of modifier keyCode \(modifierCode) must fall back to 49"
            )
            XCTAssertEqual(
                defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode),
                49,
                "Direct set of modifier keyCode \(modifierCode) must persist 49"
            )
        }

        // External UserDefaults writes of modifier virtual keycodes (including 55 / Command) must fall back to 49.
        defaults.set(55, forKey: AppPreferences.Keys.hotkeyKeyCode)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)

        for modifierCode in 54...63 {
            defaults.set(modifierCode, forKey: AppPreferences.Keys.hotkeyKeyCode)
            XCTAssertEqual(
                prefs.hotkeyKeyCode,
                49,
                "External defaults read of modifier keyCode \(modifierCode) must fall back to 49"
            )
        }

        // Boundary and ordinary non-modifier keycodes persist cleanly on both write and external read.
        for validCode: UInt32 in [0, 49, 53, 64, 127] {
            prefs.hotkeyKeyCode = validCode
            XCTAssertEqual(prefs.hotkeyKeyCode, validCode)
            XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), Int(validCode))

            defaults.set(Int(validCode), forKey: AppPreferences.Keys.hotkeyKeyCode)
            XCTAssertEqual(prefs.hotkeyKeyCode, validCode)
        }
    }

    func test_appLanguageOverride_trimsAndClearsWhitespaceToNil() {
        let defaults = freshDefaults()
        let baselineAppleLanguages = defaults.array(forKey: "AppleLanguages") as? [String]
        let prefs = AppPreferences(defaults: defaults)

        // Setting with surrounding whitespace/newlines stores the trimmed value.
        prefs.appLanguageOverride = "  zh-Hans \n\t "
        XCTAssertEqual(prefs.appLanguageOverride, "zh-Hans")
        XCTAssertEqual(defaults.string(forKey: AppPreferences.Keys.languageOverride), "zh-Hans")
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], ["zh-Hans"])

        // Setting whitespace-only clears both keys instead of persisting [""].
        prefs.appLanguageOverride = "   \t\n  "
        XCTAssertNil(prefs.appLanguageOverride)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.languageOverride))
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], baselineAppleLanguages)
        XCTAssertNotEqual(defaults.array(forKey: "AppleLanguages") as? [String], [""])

        // Empty string also clears cleanly.
        prefs.appLanguageOverride = "en"
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], ["en"])
        prefs.appLanguageOverride = ""
        XCTAssertNil(prefs.appLanguageOverride)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.languageOverride))
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], baselineAppleLanguages)

        // Corrupt UserDefaults with whitespace-only or padded value is sanitized on read.
        defaults.set("   \n ", forKey: AppPreferences.Keys.languageOverride)
        XCTAssertNil(prefs.appLanguageOverride)

        defaults.set("  ja \n", forKey: AppPreferences.Keys.languageOverride)
        XCTAssertEqual(prefs.appLanguageOverride, "ja")
    }

    // MARK: - Unified external UserDefaults cache invalidation

    func test_externalUserDefaultsMutation_invalidatesWhitelistActionsAndProfilesCaches() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Warm all four in-memory cache families (layout, whitelist, actions, profiles).
        prefs.haloDiameter = 360
        prefs.whitelistedBundleIDs = ["com.initial.app"]
        let initialAction = HaloAction(
            id: UUID(),
            label: "Initial",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "star"
        )
        prefs.setActions([initialAction], forBundleID: "com.apple.Safari")
        let initialProfile = prefs.activeProfile
        XCTAssertNotNil(prefs._haloDiameterCache)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)

        // Internal writes (general setters and resetLayout) must NOT wipe unrelated caches.
        prefs.soundEffectsEnabled = false
        prefs.resetLayout()
        XCTAssertNil(prefs._haloDiameterCache)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.initial.app"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Safari"]?.map(\.label), ["Initial"])
        XCTAssertTrue(prefs._profilesLoaded)

        // 1. External whitelist mutation immediately invalidates and reflects new list.
        let externalWhitelist = try JSONEncoder().encode(["com.external.one", "com.external.two"])
        defaults.set(externalWhitelist, forKey: AppPreferences.Keys.whitelist)
        XCTAssertNil(prefs._whitelistCache)
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.external.one", "com.external.two"])
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.external.two"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "com.initial.app"))

        // 2. External custom action bindings mutation immediately invalidates and reflects new map.
        let externalAction = HaloAction(
            id: UUID(),
            label: "External Action",
            kind: .openURL,
            payload: "raycast://extensions",
            sfSymbol: "bolt"
        )
        let externalActionsData = try JSONEncoder().encode(["com.apple.Notes": [externalAction]])
        defaults.set(externalActionsData, forKey: AppPreferences.Keys.actionBindings)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertTrue(prefs.actions(forBundleID: "com.apple.Safari").isEmpty)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Notes").map(\.label), ["External Action"])
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Notes"])

        // 3. External profiles mutation immediately invalidates _profilesLoaded and reloads cleanly.
        let externalProfileA = BindingProfile(
            name: "External A",
            pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil, nil, nil],
            slotCount: 6,
            frequencyProfile: .mruOnly,
            slotSource: .usageAndPins
        )
        let externalProfileB = BindingProfile(
            name: "External B",
            pinnedBundleIDs: ["com.apple.Finder", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        let externalProfilesData = try JSONEncoder().encode([externalProfileA, externalProfileB])
        defaults.set(externalProfilesData, forKey: AppPreferences.Keys.profilesV1)
        defaults.set(externalProfileB.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        XCTAssertFalse(prefs._profilesLoaded)
        XCTAssertEqual(prefs.profiles.map(\.name), ["External A", "External B"])
        XCTAssertEqual(prefs.activeProfileID, externalProfileB.id)
        XCTAssertNotEqual(prefs.activeProfileID, initialProfile.id)
        XCTAssertEqual(prefs.slotCount, 4)
        XCTAssertEqual(prefs.frequencyProfile, .mfuOnly)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Finder")
        XCTAssertTrue(prefs._profilesLoaded)

        // 4. External removal of profiles key self-heals cleanly on next read without crashing.
        defaults.removeObject(forKey: AppPreferences.Keys.profilesV1)
        XCTAssertFalse(prefs._profilesLoaded)
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertEqual(prefs.activeProfile.id, prefs.profiles[0].id)
        XCTAssertTrue(prefs._profilesLoaded)
    }

    // MARK: - Selective per-group external cache invalidation

    func test_externalUnrelatedUserDefaultsWrite_preservesAllLoadedCaches() async {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Warm all 4 cache families (all 4 layout keys, whitelist, actions, profiles).
        prefs.haloDiameter = 356
        prefs.iconSize = 52
        prefs.iconRadius = 114
        prefs.panelScale = 1.15
        prefs.whitelistedBundleIDs = ["com.valvesoftware.steam"]
        let action = HaloAction(
            id: UUID(),
            label: "Docs",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "book"
        )
        prefs.setActions([action], forBundleID: "com.apple.Safari")
        _ = prefs.activeProfile

        XCTAssertEqual(prefs._haloDiameterCache, 356)
        XCTAssertEqual(prefs._iconSizeCache, 52)
        XCTAssertEqual(prefs._iconRadiusRawCache, 114)
        XCTAssertEqual(prefs._panelScaleCache, 1.15)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.valvesoftware.steam"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Safari"]?.map(\.label), ["Docs"])
        XCTAssertTrue(prefs._profilesLoaded)

        // Unrelated main-thread writes (UsageStore, PracticeStatsStore, AppKit window frames).
        defaults.set(Data("{\"usage\":1}".utf8), forKey: UsageStore.storageKey)
        defaults.set(42, forKey: "halo.practice.stats.v1")
        defaults.set("100 200 600 400 0 0 1440 900 ", forKey: "NSWindow Frame Settings")
        defaults.removeObject(forKey: "halo.practice.stats.v1")

        XCTAssertEqual(prefs._haloDiameterCache, 356)
        XCTAssertEqual(prefs._iconSizeCache, 52)
        XCTAssertEqual(prefs._iconRadiusRawCache, 114)
        XCTAssertEqual(prefs._panelScaleCache, 1.15)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.valvesoftware.steam"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Safari"]?.map(\.label), ["Docs"])
        XCTAssertTrue(prefs._profilesLoaded)

        // Unrelated background-thread write (matching UsageStore.saveQueue) must also keep caches hot.
        nonisolated(unsafe) let suiteDefaults = defaults
        await Task.detached(priority: .utility) {
            suiteDefaults.set(Data("{\"usage\":2}".utf8), forKey: UsageStore.storageKey)
        }.value
        // Allow any Task { @MainActor in ... } dispatched by the notification observer to drain.
        await Task.yield()

        XCTAssertEqual(prefs._haloDiameterCache, 356)
        XCTAssertEqual(prefs._iconSizeCache, 52)
        XCTAssertEqual(prefs._iconRadiusRawCache, 114)
        XCTAssertEqual(prefs._panelScaleCache, 1.15)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.valvesoftware.steam"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Safari"]?.map(\.label), ["Docs"])
        XCTAssertTrue(prefs._profilesLoaded)
    }

    func test_selectiveExternalInvalidation_invalidatesOnlyChangedGroupAndHandlesRemovals() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        let second = prefs.addProfile(name: "Work", cloning: nil)
        let firstID = prefs.activeProfileID

        prefs.haloDiameter = 364
        prefs.iconSize = 50
        prefs.iconRadius = 112
        prefs.panelScale = 1.20
        prefs.whitelistedBundleIDs = ["com.initial.wl"]
        let initialAction = HaloAction(
            id: UUID(),
            label: "Initial",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "star"
        )
        prefs.setActions([initialAction], forBundleID: "com.apple.Safari")
        _ = prefs.activeProfile

        // 1. Mutate only haloDiameter → invalidates only _haloDiameterCache.
        defaults.set(324.0, forKey: AppPreferences.Keys.haloDiameter)
        XCTAssertNil(prefs._haloDiameterCache)
        XCTAssertEqual(prefs._iconSizeCache, 50)
        XCTAssertEqual(prefs._iconRadiusRawCache, 112)
        XCTAssertEqual(prefs._panelScaleCache, 1.20)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertEqual(prefs.haloDiameter, 324, accuracy: 0.001)
        XCTAssertEqual(prefs._haloDiameterCache, 324)

        // Remove panelScale externally → invalidates only _panelScaleCache and reverts to 1.0.
        defaults.removeObject(forKey: AppPreferences.Keys.panelScale)
        XCTAssertNil(prefs._panelScaleCache)
        XCTAssertEqual(prefs._haloDiameterCache, 324)
        XCTAssertEqual(prefs._iconSizeCache, 50)
        XCTAssertEqual(prefs._iconRadiusRawCache, 112)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001)

        // 2. Mutate and remove whitelist externally → invalidates only _whitelistCache.
        let newWL = try JSONEncoder().encode(["com.external.wl"])
        defaults.set(newWL, forKey: AppPreferences.Keys.whitelist)
        XCTAssertNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._haloDiameterCache)
        XCTAssertNotNil(prefs._panelScaleCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.external.wl"])

        defaults.removeObject(forKey: AppPreferences.Keys.whitelist)
        XCTAssertNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertTrue(prefs.whitelistedBundleIDs.isEmpty)
        XCTAssertNotNil(prefs._whitelistCache)

        // 3. Mutate and remove actionBindings externally → invalidates only _actionMapCache.
        let replacementAction = HaloAction(
            id: UUID(),
            label: "Replaced",
            kind: .openURL,
            payload: "https://halo.test",
            sfSymbol: "bolt"
        )
        let newActions = try JSONEncoder().encode(["com.apple.Notes": [replacementAction]])
        defaults.set(newActions, forKey: AppPreferences.Keys.actionBindings)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertNotNil(prefs._haloDiameterCache)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Notes").map(\.label), ["Replaced"])

        defaults.removeObject(forKey: AppPreferences.Keys.actionBindings)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertTrue(prefs.allActionBindings.isEmpty)
        XCTAssertNotNil(prefs._actionMapCache)

        // 4. Mutate only activeProfileID (including lowercase UUID string) → invalidates only profiles.
        defaults.set(second.id.uuidString.lowercased(), forKey: AppPreferences.Keys.activeProfile)
        XCTAssertFalse(prefs._profilesLoaded)
        XCTAssertNotNil(prefs._haloDiameterCache)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertEqual(prefs.activeProfileID, second.id)
        XCTAssertTrue(prefs._profilesLoaded)

        // Subsequent unrelated write must NOT invalidate profiles even when activeProfileID was lowercase.
        defaults.set(Data("{\"usage\":3}".utf8), forKey: UsageStore.storageKey)
        XCTAssertTrue(prefs._profilesLoaded)
        XCTAssertEqual(prefs.activeProfileID, second.id)

        // 5. External removal of profilesV1 invalidates only profiles and self-heals snapshot cleanly.
        defaults.removeObject(forKey: AppPreferences.Keys.profilesV1)
        XCTAssertFalse(prefs._profilesLoaded)
        XCTAssertNotNil(prefs._haloDiameterCache)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertEqual(prefs.profiles.count, 1)
        XCTAssertNotEqual(prefs.activeProfileID, firstID)
        XCTAssertTrue(prefs._profilesLoaded)

        // Unrelated write after self-heal preserves the newly self-healed profiles cache.
        defaults.set(Data("{\"usage\":4}".utf8), forKey: UsageStore.storageKey)
        XCTAssertTrue(prefs._profilesLoaded)
    }

    func test_externalUserDefaultsMutation_emitsObjectWillChangeWithFreshValuesAndSkipsUnrelatedKeys() async throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Warm all 7 selectively tracked cache slots.
        prefs.haloDiameter = 360
        prefs.iconSize = 48
        prefs.iconRadius = 112
        prefs.panelScale = 1.10
        prefs.whitelistedBundleIDs = ["com.initial.app"]
        let initialAction = HaloAction(
            id: UUID(),
            label: "Initial",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "star"
        )
        prefs.setActions([initialAction], forBundleID: "com.apple.Safari")
        _ = prefs.activeProfile

        var emissionCount = 0
        var onWillChange: (() -> Void)?
        let cancellable = prefs.objectWillChange.sink {
            emissionCount += 1
            onWillChange?()
        }
        defer { cancellable.cancel() }

        // Unrelated external writes (main thread & background queue) must emit 0 events.
        defaults.set(Data("{\"usage\":1}".utf8), forKey: UsageStore.storageKey)
        defaults.set(99, forKey: "halo.practice.stats.v1")
        defaults.set("100 200 600 400 0 0 1440 900 ", forKey: "NSWindow Frame Settings")
        defaults.removeObject(forKey: "halo.practice.stats.v1")
        XCTAssertEqual(emissionCount, 0)

        nonisolated(unsafe) let suiteDefaults = defaults
        await Task.detached(priority: .utility) {
            suiteDefaults.set(Data("{\"usage\":2}".utf8), forKey: UsageStore.storageKey)
        }.value
        await Task.yield()
        XCTAssertEqual(emissionCount, 0)

        // 1. Layout external mutations each emit objectWillChange AFTER invalidation,
        // so reading `prefs` synchronously inside the sink observes the fresh value.
        var observedDiameter: CGFloat?
        onWillChange = { observedDiameter = prefs.haloDiameter }
        defaults.set(332.0, forKey: AppPreferences.Keys.haloDiameter)
        XCTAssertEqual(emissionCount, 1)
        XCTAssertEqual(observedDiameter ?? 0, 332, accuracy: 0.001)

        var observedIconSize: CGFloat?
        onWillChange = { observedIconSize = prefs.iconSize }
        defaults.set(56.0, forKey: AppPreferences.Keys.iconSize)
        XCTAssertEqual(emissionCount, 2)
        XCTAssertEqual(observedIconSize ?? 0, 56, accuracy: 0.001)

        var observedIconRadius: CGFloat?
        onWillChange = { observedIconRadius = prefs.iconRadius }
        defaults.set(104.0, forKey: AppPreferences.Keys.iconRadius)
        XCTAssertEqual(emissionCount, 3)
        XCTAssertEqual(observedIconRadius ?? 0, 104, accuracy: 0.001)

        var observedPanelScale: CGFloat?
        onWillChange = { observedPanelScale = prefs.panelScale }
        defaults.set(1.35, forKey: AppPreferences.Keys.panelScale)
        XCTAssertEqual(emissionCount, 4)
        XCTAssertEqual(observedPanelScale ?? 0, 1.35, accuracy: 0.001)

        // Removing a cached layout key also emits and reflects the default inside the sink.
        observedPanelScale = nil
        defaults.removeObject(forKey: AppPreferences.Keys.panelScale)
        XCTAssertEqual(emissionCount, 5)
        XCTAssertEqual(observedPanelScale ?? 0, 1.0, accuracy: 0.001)

        // 2. External whitelist mutation emits and returns fresh whitelist inside sink.
        var observedWhitelist: [String]?
        onWillChange = { observedWhitelist = prefs.whitelistedBundleIDs }
        let encodedWhitelist = try JSONEncoder().encode(["com.external.sink"])
        defaults.set(encodedWhitelist, forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 6)
        XCTAssertEqual(observedWhitelist, ["com.external.sink"])

        // 3. External action bindings mutation emits and returns fresh actions inside sink.
        var observedActionLabels: [String]?
        onWillChange = {
            observedActionLabels = prefs.actions(forBundleID: "com.apple.Notes").map(\.label)
        }
        let externalAction = HaloAction(
            id: UUID(),
            label: "External Sink Action",
            kind: .openURL,
            payload: "https://halo.test",
            sfSymbol: "bolt"
        )
        let encodedActions = try JSONEncoder().encode(["com.apple.Notes": [externalAction]])
        defaults.set(encodedActions, forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 7)
        XCTAssertEqual(observedActionLabels, ["External Sink Action"])

        // 4. External profiles & activeProfileID mutations emit and reflect fresh profiles inside sink.
        let externalA = BindingProfile(
            name: "Sink Profile A",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mruOnly,
            slotSource: .usageAndPins
        )
        let externalB = BindingProfile(
            name: "Sink Profile B",
            pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil, nil, nil],
            slotCount: 6,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        var observedProfileNames: [String]?
        onWillChange = { observedProfileNames = prefs.profiles.map(\.name) }
        let encodedProfiles = try JSONEncoder().encode([externalA, externalB])
        defaults.set(encodedProfiles, forKey: AppPreferences.Keys.profilesV1)
        XCTAssertEqual(emissionCount, 8)
        XCTAssertEqual(observedProfileNames, ["Sink Profile A", "Sink Profile B"])

        var observedActiveID: UUID?
        onWillChange = { observedActiveID = prefs.activeProfileID }
        defaults.set(externalB.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        XCTAssertEqual(emissionCount, 9)
        XCTAssertEqual(observedActiveID, externalB.id)

        // Trailing unrelated write still emits zero extra events.
        onWillChange = nil
        defaults.set(Data("{\"usage\":3}".utf8), forKey: UsageStore.storageKey)
        XCTAssertEqual(emissionCount, 9)
    }

    func test_summonHotkey_returnsValidCombosAndFallsBackOnInvalidCombinations() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Fresh default is ⌥⌘Space.
        let initial = prefs.summonHotkey
        XCTAssertEqual(initial.keyCode, 49)
        XCTAssertEqual(initial.modifiers, [.command, .option])

        // Valid Shift-only function key combo: ⇧F5 (keyCode 96).
        defaults.set(96, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(HotkeyModifiers.shift.rawValue), forKey: AppPreferences.Keys.hotkeyMods)
        let shiftF5 = prefs.summonHotkey
        XCTAssertEqual(shiftF5.keyCode, 96)
        XCTAssertEqual(shiftF5.modifiers, [.shift])

        // Valid Control+Option+A combo (keyCode 0).
        defaults.set(0, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(HotkeyModifiers([.control, .option]).rawValue), forKey: AppPreferences.Keys.hotkeyMods)
        let ctrlOptA = prefs.summonHotkey
        XCTAssertEqual(ctrlOptA.keyCode, 0)
        XCTAssertEqual(ctrlOptA.modifiers, [.control, .option])

        // Individually valid properties that form an unsafe combination must
        // safely fall back to (49, [.command, .option]) when read as a pair.
        defaults.set(49, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(HotkeyModifiers.shift.rawValue), forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(prefs.hotkeyModifiers, [.shift])
        let shiftSpaceFallback = prefs.summonHotkey
        XCTAssertEqual(shiftSpaceFallback.keyCode, 49)
        XCTAssertEqual(shiftSpaceFallback.modifiers, [.command, .option])

        defaults.set(0, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(HotkeyModifiers.shift.rawValue), forKey: AppPreferences.Keys.hotkeyMods)
        let shiftAFallback = prefs.summonHotkey
        XCTAssertEqual(shiftAFallback.keyCode, 49)
        XCTAssertEqual(shiftAFallback.modifiers, [.command, .option])
    }

    func test_setSummonHotkey_persistsAtomicallyRepairsCorruptDefaultsAndNoOpsWhenClean() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        @MainActor final class Counter { var value = 0 }
        let defaultsDidChangeCounter = Counter()
        var willChangeCount = 0
        var observedDuringWillChange: [(UInt32, HotkeyModifiers)] = []
        let willChangeCancellable = prefs.objectWillChange.sink {
            willChangeCount += 1
            observedDuringWillChange.append((prefs.hotkeyKeyCode, prefs.hotkeyModifiers))
        }
        let defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                defaultsDidChangeCounter.value += 1
            }
        }
        defer {
            willChangeCancellable.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // Strict no-op when fresh defaults already match (49, [.command, .option]).
        prefs.setSummonHotkey(keyCode: 49, modifiers: [.command, .option])
        XCTAssertEqual(willChangeCount, 0)
        XCTAssertEqual(defaultsDidChangeCounter.value, 0)

        // Persist valid ⇧F5 atomically with exactly 1 objectWillChange emission.
        prefs.setSummonHotkey(keyCode: 96, modifiers: [.shift])
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(prefs.summonHotkey.keyCode, 96)
        XCTAssertEqual(prefs.summonHotkey.modifiers, [.shift])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 96)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyMods), Int(HotkeyModifiers.shift.rawValue))

        // Repeat identical write is a strict 0-notification, 0-write no-op.
        let defaultsCountBeforeNoOp = defaultsDidChangeCounter.value
        prefs.setSummonHotkey(keyCode: 96, modifiers: [.shift])
        XCTAssertEqual(willChangeCount, 1)
        XCTAssertEqual(defaultsDidChangeCounter.value, defaultsCountBeforeNoOp)

        // Reset ⇧F5 -> ⌥⌘Space atomically with exactly 1 emission and no
        // intermediate invalid (49, [.shift]) state.
        observedDuringWillChange.removeAll()
        prefs.setSummonHotkey(keyCode: 49, modifiers: [.command, .option])
        XCTAssertEqual(willChangeCount, 2)
        XCTAssertEqual(observedDuringWillChange.count, 1)
        XCTAssertEqual(observedDuringWillChange.first?.0, 96)
        XCTAssertEqual(observedDuringWillChange.first?.1, [.shift])
        XCTAssertEqual(prefs.summonHotkey.keyCode, 49)
        XCTAssertEqual(prefs.summonHotkey.modifiers, [.command, .option])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 49)
        XCTAssertEqual(
            defaults.integer(forKey: AppPreferences.Keys.hotkeyMods),
            Int(HotkeyModifiers([.command, .option]).rawValue)
        )

        // Setting an unacceptable combination from a custom valid combo falls
        // back atomically to the canonical default (49, [.command, .option]).
        prefs.setSummonHotkey(keyCode: 0, modifiers: [.control, .option])
        XCTAssertEqual(willChangeCount, 3)
        XCTAssertEqual(prefs.summonHotkey.keyCode, 0)
        XCTAssertEqual(prefs.summonHotkey.modifiers, [.control, .option])

        prefs.setSummonHotkey(keyCode: 0, modifiers: [.shift])
        XCTAssertEqual(willChangeCount, 4)
        XCTAssertEqual(prefs.summonHotkey.keyCode, 49)
        XCTAssertEqual(prefs.summonHotkey.modifiers, [.command, .option])
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 49)
        XCTAssertEqual(
            defaults.integer(forKey: AppPreferences.Keys.hotkeyMods),
            Int(HotkeyModifiers([.command, .option]).rawValue)
        )

        // Unacceptable bare key (empty modifiers) also falls back to default,
        // and no-ops when default is already cleanly persisted.
        let defaultsCountBeforeInvalidNoOp = defaultsDidChangeCounter.value
        prefs.setSummonHotkey(keyCode: 0, modifiers: [])
        XCTAssertEqual(willChangeCount, 4)
        XCTAssertEqual(defaultsDidChangeCounter.value, defaultsCountBeforeInvalidNoOp)

        // Corrupt stored (49, [.shift]) is repaired when setSummonHotkey writes
        // the default (even though summonHotkey already returns the fallback).
        defaults.set(49, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(Int(HotkeyModifiers.shift.rawValue), forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.summonHotkey.keyCode, 49)
        XCTAssertEqual(prefs.summonHotkey.modifiers, [.command, .option])

        prefs.setSummonHotkey(keyCode: 49, modifiers: [.command, .option])
        XCTAssertEqual(willChangeCount, 5)
        XCTAssertEqual(defaults.integer(forKey: AppPreferences.Keys.hotkeyKeyCode), 49)
        XCTAssertEqual(
            defaults.integer(forKey: AppPreferences.Keys.hotkeyMods),
            Int(HotkeyModifiers([.command, .option]).rawValue)
        )

        // Subsequent clean write is again a strict no-op.
        let defaultsCountAfterRepair = defaultsDidChangeCounter.value
        prefs.setSummonHotkey(keyCode: 49, modifiers: [.command, .option])
        XCTAssertEqual(willChangeCount, 5)
        XCTAssertEqual(defaultsDidChangeCounter.value, defaultsCountAfterRepair)
    }
}
