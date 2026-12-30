import Combine
import XCTest
@testable import HaloCore

@MainActor
final class AppPreferencesExternalSyncTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    // MARK: - Uncached Halo scalar keys emit objectWillChange while preserving loaded caches

    func test_externalScalarWrites_emitObjectWillChangeAndPreserveLoadedCaches() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Warm every in-memory cache family so we can verify scalar writes never wipe them.
        prefs.haloDiameter = 364
        prefs.iconSize = 52
        prefs.iconRadius = 112
        prefs.panelScale = 1.15
        prefs.whitelistedBundleIDs = ["com.example.cached"]
        let cachedAction = HaloAction(
            id: UUID(),
            label: "Cached",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "star"
        )
        prefs.setActions([cachedAction], forBundleID: "com.apple.Safari")
        _ = prefs.activeProfile

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        func assertExternalScalarChange(
            _ label: String,
            mutate: () -> Void,
            verify: () -> Bool,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            let before = emissionCount
            mutate()
            XCTAssertEqual(
                emissionCount,
                before + 1,
                "external write to \(label) must emit objectWillChange exactly once",
                file: file,
                line: line
            )
            XCTAssertTrue(verify(), "external write to \(label) must be readable immediately", file: file, line: line)
        }

        assertExternalScalarChange(
            "showAllProfile",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.showAllProfile) },
            verify: { prefs.showAllProfile == true }
        )
        assertExternalScalarChange(
            "appearanceMode",
            mutate: { defaults.set(AppearanceMode.dark.rawValue, forKey: AppPreferences.Keys.appearanceMode) },
            verify: { prefs.appearanceMode == .dark }
        )
        assertExternalScalarChange(
            "highContrastWheel",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.highContrastWheel) },
            verify: { prefs.highContrastWheel == true }
        )
        assertExternalScalarChange(
            "doubleTapTrigger",
            mutate: { defaults.set(DoubleTapTrigger.leftOption.rawValue, forKey: AppPreferences.Keys.doubleTapTrigger) },
            verify: { prefs.doubleTapTrigger == .leftOption }
        )
        assertExternalScalarChange(
            "hotkeyKeyCode",
            mutate: { defaults.set(96, forKey: AppPreferences.Keys.hotkeyKeyCode) },
            verify: { prefs.summonHotkey.keyCode == 96 }
        )
        assertExternalScalarChange(
            "hotkeyMods",
            mutate: { defaults.set(Int(HotkeyModifiers.shift.rawValue), forKey: AppPreferences.Keys.hotkeyMods) },
            verify: { prefs.summonHotkey.modifiers == [.shift] }
        )
        assertExternalScalarChange(
            "backdropOpacity",
            mutate: { defaults.set(0.45, forKey: AppPreferences.Keys.backdropOpacity) },
            verify: { abs(prefs.backdropOpacity - 0.45) < 0.001 }
        )
        assertExternalScalarChange(
            "presenterModeEnabled",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.presenterMode) },
            verify: { prefs.presenterModeEnabled == true }
        )
        assertExternalScalarChange(
            "scrollToSwitch",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.scrollToSwitch) },
            verify: { prefs.scrollToSwitch == false }
        )
        assertExternalScalarChange(
            "numberKeyCommit",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.numberKeyCommit) },
            verify: { prefs.numberKeyCommit == false }
        )
        assertExternalScalarChange(
            "alwaysShowSlotLabels",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.alwaysShowSlotLabels) },
            verify: { prefs.alwaysShowSlotLabels == true }
        )
        assertExternalScalarChange(
            "largeSlotNumbers",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.largeSlotNumbers) },
            verify: { prefs.largeSlotNumbers == true }
        )
        assertExternalScalarChange(
            "directionalBeamEnabled",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.directionalBeam) },
            verify: { prefs.directionalBeamEnabled == false }
        )
        assertExternalScalarChange(
            "autoSwitchProfile",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.autoSwitchProfile) },
            verify: { prefs.autoSwitchProfileEnabled == false }
        )
        assertExternalScalarChange(
            "lensTilt",
            mutate: { defaults.set(42.0, forKey: AppPreferences.Keys.lensTilt) },
            verify: { abs(prefs.lensTilt - 42.0) < 0.001 }
        )
        assertExternalScalarChange(
            "lensEllipseAuto",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.lensEllipseAuto) },
            verify: { prefs.lensEllipseAuto == false }
        )
        assertExternalScalarChange(
            "lensEllipseRatio",
            mutate: { defaults.set(1.9, forKey: AppPreferences.Keys.lensEllipse) },
            verify: { abs(prefs.lensEllipseRatio - 1.9) < 0.001 }
        )
        assertExternalScalarChange(
            "lensRimFade",
            mutate: { defaults.set(0.60, forKey: AppPreferences.Keys.lensRimFade) },
            verify: { abs(prefs.lensRimFade - 0.60) < 0.001 }
        )
        assertExternalScalarChange(
            "cmdHoldDuration",
            mutate: { defaults.set(2.2, forKey: AppPreferences.Keys.cmdHoldDuration) },
            verify: { abs(prefs.cmdHoldDuration - 2.2) < 0.001 }
        )
        assertExternalScalarChange(
            "cmdDoubleTapGap",
            mutate: { defaults.set(0.42, forKey: AppPreferences.Keys.cmdDoubleTapGap) },
            verify: { abs(prefs.cmdDoubleTapGap - 0.42) < 0.001 }
        )
        assertExternalScalarChange(
            "summonPosition",
            mutate: { defaults.set(SummonPosition.center.rawValue, forKey: AppPreferences.Keys.summonPosition) },
            verify: { prefs.summonPosition == .center }
        )
        assertExternalScalarChange(
            "autostart",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.autostart) },
            verify: { prefs.autostart == true }
        )
        assertExternalScalarChange(
            "languageOverride",
            mutate: { defaults.set("zh-Hans", forKey: AppPreferences.Keys.languageOverride) },
            verify: { prefs.appLanguageOverride == "zh-Hans" }
        )
        assertExternalScalarChange(
            "highlightFrontmostOnSummon",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.highlightFront) },
            verify: { prefs.highlightFrontmostOnSummon == false }
        )
        assertExternalScalarChange(
            "soundEffectsEnabled",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.soundEffects) },
            verify: { prefs.soundEffectsEnabled == false }
        )
        assertExternalScalarChange(
            "hapticFeedbackEnabled",
            mutate: { defaults.set(false, forKey: AppPreferences.Keys.hapticFeedback) },
            verify: { prefs.hapticFeedbackEnabled == false }
        )
        assertExternalScalarChange(
            "onboardingShown",
            mutate: { defaults.set(true, forKey: AppPreferences.Keys.onboardingShown) },
            verify: { defaults.bool(forKey: AppPreferences.Keys.onboardingShown) == true }
        )

        // All loaded caches must remain completely untouched by scalar changes.
        XCTAssertEqual(prefs._haloDiameterCache, 364)
        XCTAssertEqual(prefs._iconSizeCache, 52)
        XCTAssertEqual(prefs._iconRadiusRawCache, 112)
        XCTAssertEqual(prefs._panelScaleCache, 1.15)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.example.cached"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Safari"]?.map(\.label), ["Cached"])
        XCTAssertTrue(prefs._profilesLoaded)
    }

    // MARK: - Unread layout keys (before first read and after resetLayout)

    func test_externalLayoutWrites_beforeFirstReadAndAfterResetLayout_emitObjectWillChange() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Confirm lazy caches are still nil right after init.
        XCTAssertNil(prefs._haloDiameterCache)
        XCTAssertNil(prefs._iconSizeCache)
        XCTAssertNil(prefs._iconRadiusRawCache)
        XCTAssertNil(prefs._panelScaleCache)

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        // 1. External writes to all 4 layout keys BEFORE any of them have ever been read.
        defaults.set(1.30, forKey: AppPreferences.Keys.panelScale)
        XCTAssertEqual(emissionCount, 1)
        XCTAssertNil(prefs._panelScaleCache)

        defaults.set(340.0, forKey: AppPreferences.Keys.haloDiameter)
        XCTAssertEqual(emissionCount, 2)
        XCTAssertNil(prefs._haloDiameterCache)

        defaults.set(56.0, forKey: AppPreferences.Keys.iconSize)
        XCTAssertEqual(emissionCount, 3)
        XCTAssertNil(prefs._iconSizeCache)

        defaults.set(106.0, forKey: AppPreferences.Keys.iconRadius)
        XCTAssertEqual(emissionCount, 4)
        XCTAssertNil(prefs._iconRadiusRawCache)

        // Subsequent reads return the externally written values.
        XCTAssertEqual(prefs.panelScale, 1.30, accuracy: 0.001)
        XCTAssertEqual(prefs.haloDiameter, 340.0, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, 56.0, accuracy: 0.001)
        XCTAssertEqual(prefs.iconRadius, 106.0, accuracy: 0.001)

        // 2. resetLayout() emits once, keeps lazy caches nil, and refreshes snapshots so
        //    subsequent external writes are immediately detected without a prior read.
        prefs.resetLayout()
        XCTAssertEqual(emissionCount, 5)
        XCTAssertNil(prefs._haloDiameterCache)
        XCTAssertNil(prefs._iconSizeCache)
        XCTAssertNil(prefs._iconRadiusRawCache)
        XCTAssertNil(prefs._panelScaleCache)

        // Unrelated write right after resetLayout() must emit 0 events.
        defaults.set(Data("{\"usage\":1}".utf8), forKey: UsageStore.storageKey)
        XCTAssertEqual(emissionCount, 5)

        // External writes after resetLayout() (still unread!) must each emit once.
        defaults.set(1.22, forKey: AppPreferences.Keys.panelScale)
        XCTAssertEqual(emissionCount, 6)
        defaults.set(412.0, forKey: AppPreferences.Keys.haloDiameter)
        XCTAssertEqual(emissionCount, 7)
        defaults.set(40.0, forKey: AppPreferences.Keys.iconSize)
        XCTAssertEqual(emissionCount, 8)
        defaults.set(116.0, forKey: AppPreferences.Keys.iconRadius)
        XCTAssertEqual(emissionCount, 9)

        XCTAssertEqual(prefs.panelScale, 1.22, accuracy: 0.001)
        XCTAssertEqual(prefs.haloDiameter, 412.0, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, 40.0, accuracy: 0.001)
        XCTAssertEqual(prefs.iconRadius, 116.0, accuracy: 0.001)
    }

    // MARK: - Unrelated keys & same-value overwrites emit 0 objectWillChange

    func test_externalUnrelatedKeysAndSameValueOverwrites_emitZeroNotifications() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        prefs.haloDiameter = 352
        prefs.panelScale = 1.10
        prefs.showAllProfile = true
        prefs.appearanceMode = .light
        prefs.whitelistedBundleIDs = ["com.example.keep"]
        _ = prefs.activeProfile

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        // Unrelated keys.
        defaults.set(Data("{\"usage\":1}".utf8), forKey: UsageStore.storageKey)
        defaults.set(77, forKey: "halo.practice.stats.v1")
        defaults.set("100 200 600 400 0 0 1440 900 ", forKey: "NSWindow Frame Settings")
        defaults.removeObject(forKey: "halo.practice.stats.v1")

        // Same-value overwrites of tracked scalar and layout keys.
        defaults.set(true, forKey: AppPreferences.Keys.showAllProfile)
        defaults.set(AppearanceMode.light.rawValue, forKey: AppPreferences.Keys.appearanceMode)
        defaults.set(352.0, forKey: AppPreferences.Keys.haloDiameter)
        defaults.set(1.10, forKey: AppPreferences.Keys.panelScale)
        defaults.set(49, forKey: AppPreferences.Keys.hotkeyKeyCode)

        XCTAssertEqual(emissionCount, 0)
        XCTAssertEqual(prefs._haloDiameterCache, 352)
        XCTAssertEqual(prefs._panelScaleCache, 1.10)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.example.keep"])
        XCTAssertTrue(prefs._profilesLoaded)
    }

    // MARK: - Internal setters emit cleanly without duplicate didChangeNotification echoes

    func test_internalSetters_emitExactlyOnceWithoutDuplicateDefaultsEcho() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: AppPreferences.Keys.onboardingShown)
        let prefs = AppPreferences(defaults: defaults)

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        prefs.showAllProfile = true
        XCTAssertEqual(emissionCount, 1)

        prefs.appearanceMode = .dark
        XCTAssertEqual(emissionCount, 2)

        prefs.setSummonHotkey(keyCode: 96, modifiers: [.shift])
        XCTAssertEqual(emissionCount, 3)

        prefs.backdropOpacity = 0.55
        XCTAssertEqual(emissionCount, 4)

        prefs.lensTilt = 18
        XCTAssertEqual(emissionCount, 5)

        prefs.resetLens()
        XCTAssertEqual(emissionCount, 6)

        prefs.panelScale = 1.25
        XCTAssertEqual(emissionCount, 7)

        prefs.resetLayout()
        XCTAssertEqual(emissionCount, 8)

        prefs.resetOnboarding()
        XCTAssertEqual(emissionCount, 9)

        // Trailing unrelated write must not echo any prior internal setter.
        defaults.set(Data("{\"usage\":99}".utf8), forKey: UsageStore.storageKey)
        XCTAssertEqual(emissionCount, 9)
    }

    // MARK: - Cross-instance UserDefaults suite sync

    func test_secondAppPreferencesSharingSameSuite_notifiesFirstInstanceOnScalarAndUnreadLayoutWrites() {
        let defaults = freshDefaults()
        let primary = AppPreferences(defaults: defaults)
        let secondary = AppPreferences(defaults: defaults)

        var primaryEmissions = 0
        let token = primary.objectWillChange.sink { primaryEmissions += 1 }
        defer { token.cancel() }

        secondary.showAllProfile = true
        XCTAssertEqual(primaryEmissions, 1)
        XCTAssertTrue(primary.showAllProfile)

        secondary.panelScale = 1.35
        XCTAssertEqual(primaryEmissions, 2)
        XCTAssertEqual(primary.panelScale, 1.35, accuracy: 0.001)

        secondary.appearanceMode = .dark
        XCTAssertEqual(primaryEmissions, 3)
        XCTAssertEqual(primary.appearanceMode, .dark)
    }

    // MARK: - Unread & back-to-back external JSON writes (Wave-159 F3)

    private func makePreMigratedDefaults(
        initialProfile: BindingProfile,
        whitelist: [String]? = nil,
        actions: [String: [HaloAction]]? = nil
    ) throws -> UserDefaults {
        let defaults = freshDefaults()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        defaults.set(try encoder.encode([initialProfile]), forKey: AppPreferences.Keys.profilesV1)
        defaults.set(initialProfile.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        defaults.set(true, forKey: AppPreferences.Keys.profilesFrequencyMigrated)
        defaults.set(true, forKey: AppPreferences.Keys.dockDefaultPresetSeeded)
        if let whitelist {
            defaults.set(try encoder.encode(whitelist), forKey: AppPreferences.Keys.whitelist)
        }
        if let actions {
            defaults.set(try encoder.encode(actions), forKey: AppPreferences.Keys.actionBindings)
        }
        return defaults
    }

    func test_externalJSONWrites_beforeFirstRead_emitObjectWillChangeAndKeepLazyCachesNil() throws {
        let initialProfile = BindingProfile(
            name: "Initial",
            pinnedBundleIDs: ["com.apple.Finder", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .balanced,
            slotSource: .usageAndPins
        )
        let defaults = try makePreMigratedDefaults(initialProfile: initialProfile)
        let prefs = AppPreferences(defaults: defaults)

        // All 3 JSON caches start cold/lazy right after init.
        XCTAssertNil(prefs._whitelistCache)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertFalse(prefs._profilesLoaded)

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        // 1. External whitelist write before first read emits once and keeps cache lazy.
        let externalWhitelist = try JSONEncoder().encode(["com.external.beforeRead"])
        defaults.set(externalWhitelist, forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 1)
        XCTAssertNil(prefs._whitelistCache)

        // 2. External action bindings write before first read emits once and keeps cache lazy.
        let externalAction = HaloAction(
            id: UUID(),
            label: "Before Read",
            kind: .openURL,
            payload: "https://example.com/before-read",
            sfSymbol: "bolt"
        )
        let externalActions = try JSONEncoder().encode(["com.apple.Safari": [externalAction]])
        defaults.set(externalActions, forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 2)
        XCTAssertNil(prefs._actionMapCache)

        // 3. External profilesV1 write before first read emits once and keeps profiles lazy.
        let profileA = BindingProfile(
            name: "Alpha",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mruOnly,
            slotSource: .usageAndPins
        )
        let profileB = BindingProfile(
            name: "Beta",
            pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )
        defaults.set(try JSONEncoder().encode([profileA, profileB]), forKey: AppPreferences.Keys.profilesV1)
        XCTAssertEqual(emissionCount, 3)
        XCTAssertFalse(prefs._profilesLoaded)

        // 4. External activeProfile write before first read also emits once and stays lazy.
        defaults.set(profileB.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        XCTAssertEqual(emissionCount, 4)
        XCTAssertFalse(prefs._profilesLoaded)

        // Subsequent reads decode the latest external payloads cleanly.
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.external.beforeRead"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari").map(\.label), ["Before Read"])
        XCTAssertEqual(prefs.profiles.map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(prefs.activeProfileID, profileB.id)
        XCTAssertNotNil(prefs._whitelistCache)
        XCTAssertNotNil(prefs._actionMapCache)
        XCTAssertTrue(prefs._profilesLoaded)
    }

    func test_externalJSONWrites_backToBackWithoutInterveningRead_emitOnEveryChange() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Warm caches first, then perform consecutive external writes without reading between them.
        prefs.whitelistedBundleIDs = ["com.initial.wl"]
        let initialAction = HaloAction(
            id: UUID(),
            label: "Initial",
            kind: .openURL,
            payload: "https://example.com/initial",
            sfSymbol: "star"
        )
        prefs.setActions([initialAction], forBundleID: "com.apple.Safari")
        _ = prefs.activeProfile

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        // Back-to-back whitelist writes (plus removal and re-write) with zero intervening reads.
        defaults.set(try JSONEncoder().encode(["com.ext.wl1"]), forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 1)
        XCTAssertNil(prefs._whitelistCache)

        defaults.set(try JSONEncoder().encode(["com.ext.wl2"]), forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 2)
        XCTAssertNil(prefs._whitelistCache)

        defaults.removeObject(forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 3)
        XCTAssertNil(prefs._whitelistCache)

        defaults.set(try JSONEncoder().encode(["com.ext.wl3"]), forKey: AppPreferences.Keys.whitelist)
        XCTAssertEqual(emissionCount, 4)
        XCTAssertNil(prefs._whitelistCache)

        // Back-to-back actionBindings writes (plus removal and re-write) with zero intervening reads.
        let action1 = HaloAction(id: UUID(), label: "First", kind: .openURL, payload: "https://example.com/1", sfSymbol: "1.circle")
        let action2 = HaloAction(id: UUID(), label: "Second", kind: .openURL, payload: "https://example.com/2", sfSymbol: "2.circle")
        let action3 = HaloAction(id: UUID(), label: "Third", kind: .openURL, payload: "https://example.com/3", sfSymbol: "3.circle")

        defaults.set(try JSONEncoder().encode(["com.apple.Notes": [action1]]), forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 5)
        XCTAssertNil(prefs._actionMapCache)

        defaults.set(try JSONEncoder().encode(["com.apple.Notes": [action2]]), forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 6)
        XCTAssertNil(prefs._actionMapCache)

        defaults.removeObject(forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 7)
        XCTAssertNil(prefs._actionMapCache)

        defaults.set(try JSONEncoder().encode(["com.apple.Mail": [action3]]), forKey: AppPreferences.Keys.actionBindings)
        XCTAssertEqual(emissionCount, 8)
        XCTAssertNil(prefs._actionMapCache)

        // Back-to-back profiles.v1 then activeProfile writes without reading between them.
        let profileA = BindingProfile(
            name: "One",
            pinnedBundleIDs: ["com.apple.Finder", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .balanced,
            slotSource: .usageAndPins
        )
        let profileB = BindingProfile(
            name: "Two",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mruOnly,
            slotSource: .usageAndPins
        )
        let profileC = BindingProfile(
            name: "Three",
            pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            slotSource: .usageAndPins
        )

        defaults.set(try JSONEncoder().encode([profileA, profileB]), forKey: AppPreferences.Keys.profilesV1)
        XCTAssertEqual(emissionCount, 9)
        XCTAssertFalse(prefs._profilesLoaded)

        defaults.set(profileB.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        XCTAssertEqual(emissionCount, 10)
        XCTAssertFalse(prefs._profilesLoaded)

        defaults.set(try JSONEncoder().encode([profileA, profileB, profileC]), forKey: AppPreferences.Keys.profilesV1)
        XCTAssertEqual(emissionCount, 11)
        XCTAssertFalse(prefs._profilesLoaded)

        defaults.set(profileC.id.uuidString, forKey: AppPreferences.Keys.activeProfile)
        XCTAssertEqual(emissionCount, 12)
        XCTAssertFalse(prefs._profilesLoaded)

        // Final reads observe the last values in each sequence.
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.ext.wl3"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Mail").map(\.label), ["Third"])
        XCTAssertTrue(prefs.actions(forBundleID: "com.apple.Notes").isEmpty)
        XCTAssertEqual(prefs.profiles.map(\.name), ["One", "Two", "Three"])
        XCTAssertEqual(prefs.activeProfileID, profileC.id)
    }

    func test_externalJSONWrites_sameValueAndUnrelatedKeys_emitZeroNotifications() throws {
        let initialProfile = BindingProfile(
            name: "Stable",
            pinnedBundleIDs: ["com.apple.Finder", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .balanced,
            slotSource: .usageAndPins
        )
        let initialAction = HaloAction(
            id: UUID(),
            label: "Stable Action",
            kind: .openURL,
            payload: "https://example.com/stable",
            sfSymbol: "checkmark"
        )
        let defaults = try makePreMigratedDefaults(
            initialProfile: initialProfile,
            whitelist: ["com.example.stable"],
            actions: ["com.apple.Safari": [initialAction]]
        )
        let prefs = AppPreferences(defaults: defaults)

        XCTAssertNil(prefs._whitelistCache)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertFalse(prefs._profilesLoaded)

        var emissionCount = 0
        let token = prefs.objectWillChange.sink { emissionCount += 1 }
        defer { token.cancel() }

        // 1. Before first read: same-value overwrites & unrelated keys emit 0 notifications and keep caches cold.
        let storedWhitelist = try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.whitelist))
        let storedActions = try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.actionBindings))
        let storedProfiles = try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.profilesV1))
        let storedActiveID = try XCTUnwrap(defaults.string(forKey: AppPreferences.Keys.activeProfile))

        defaults.set(storedWhitelist, forKey: AppPreferences.Keys.whitelist)
        defaults.set(storedActions, forKey: AppPreferences.Keys.actionBindings)
        defaults.set(storedProfiles, forKey: AppPreferences.Keys.profilesV1)
        defaults.set(storedActiveID, forKey: AppPreferences.Keys.activeProfile)
        defaults.set(Data("{\"usage\":1}".utf8), forKey: UsageStore.storageKey)
        defaults.set(12, forKey: "halo.practice.stats.v1")
        defaults.set("0 0 600 400 0 0 1440 900 ", forKey: "NSWindow Frame Settings")
        XCTAssertEqual(emissionCount, 0)
        XCTAssertNil(prefs._whitelistCache)
        XCTAssertNil(prefs._actionMapCache)
        XCTAssertFalse(prefs._profilesLoaded)

        // 2. Internal JSON mutations emit exactly once each (no echo) and update snapshots.
        prefs.whitelistedBundleIDs = ["com.example.updated"]
        XCTAssertEqual(emissionCount, 1)

        let updatedAction = HaloAction(
            id: UUID(),
            label: "Updated",
            kind: .openURL,
            payload: "https://example.com/updated",
            sfSymbol: "pencil"
        )
        prefs.setActions([updatedAction], forBundleID: "com.apple.Notes")
        XCTAssertEqual(emissionCount, 2)

        let second = prefs.addProfile(name: "Second", cloning: nil)
        XCTAssertEqual(emissionCount, 3)

        prefs.switchToProfile(second.id)
        XCTAssertEqual(emissionCount, 4)

        // Re-writing exact current payloads & unrelated keys after internal writes emits 0 notifications
        // and preserves every loaded cache.
        defaults.set(try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.whitelist)), forKey: AppPreferences.Keys.whitelist)
        defaults.set(try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.actionBindings)), forKey: AppPreferences.Keys.actionBindings)
        defaults.set(try XCTUnwrap(defaults.data(forKey: AppPreferences.Keys.profilesV1)), forKey: AppPreferences.Keys.profilesV1)
        defaults.set(try XCTUnwrap(defaults.string(forKey: AppPreferences.Keys.activeProfile)), forKey: AppPreferences.Keys.activeProfile)
        defaults.set(Data("{\"usage\":2}".utf8), forKey: UsageStore.storageKey)
        XCTAssertEqual(emissionCount, 4)
        XCTAssertEqual(prefs._whitelistCache?.ordered, ["com.example.updated"])
        XCTAssertEqual(prefs._actionMapCache?["com.apple.Notes"]?.map(\.label), ["Updated"])
        XCTAssertTrue(prefs._profilesLoaded)

        // Clearing all actions internally sets snapshot to nil; removing already-absent key emits 0.
        prefs.setActions([], forBundleID: "com.apple.Safari")
        XCTAssertEqual(emissionCount, 5)
        prefs.setActions([], forBundleID: "com.apple.Notes")
        XCTAssertEqual(emissionCount, 6)
        defaults.removeObject(forKey: AppPreferences.Keys.actionBindings)
        defaults.set(Data("{\"usage\":3}".utf8), forKey: UsageStore.storageKey)
        XCTAssertEqual(emissionCount, 6)
    }
}
