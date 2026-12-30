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
}
