import XCTest
@testable import HaloCore

/// Layout-related clamp + bounds tests for `AppPreferences`. The base
/// test file `AppPreferencesTests.swift` covers happy-path persistence;
/// these focus on the auto-clamp-on-read behaviour that protects the
/// renderer from stored values that would draw off-screen.
@MainActor
final class AppPreferencesBoundsTests: XCTestCase {

    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    // MARK: haloDiameter

    func test_haloDiameter_defaults_andClamps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.haloDiameter, AppPreferences.defaultHaloDiameter)
        prefs.haloDiameter = 100   // below 280 floor
        XCTAssertEqual(prefs.haloDiameter, 280)
        prefs.haloDiameter = 1000  // above 440 ceiling
        XCTAssertEqual(prefs.haloDiameter, 440)
        prefs.haloDiameter = 320
        XCTAssertEqual(prefs.haloDiameter, 320)
    }

    // MARK: iconSize

    func test_iconSize_defaults_andClamps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.iconSize, AppPreferences.defaultIconSize)
        prefs.iconSize = 0
        XCTAssertEqual(prefs.iconSize, 36)
        prefs.iconSize = 200
        XCTAssertEqual(prefs.iconSize, 64)
    }

    // MARK: iconRadius / iconRadiusBounds

    func test_iconRadius_clampedToBoundsOnRead() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let bounds = prefs.iconRadiusBounds
        prefs.iconRadius = bounds.min - 50
        XCTAssertEqual(prefs.iconRadius, bounds.min, accuracy: 0.01)
        prefs.iconRadius = bounds.max + 50
        XCTAssertEqual(prefs.iconRadius, bounds.max, accuracy: 0.01)
    }

    func test_iconRadiusBounds_shrinkWhenHaloShrinks() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.haloDiameter = 440
        let wideBounds = prefs.iconRadiusBounds
        prefs.haloDiameter = 280
        let narrowBounds = prefs.iconRadiusBounds
        XCTAssertLessThan(narrowBounds.max, wideBounds.max)
    }

    func test_iconRadiusBounds_degenerateAtMinDiameterAndMaxIconSize() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.haloDiameter = 280
        prefs.iconSize = 64

        let bounds = prefs.iconRadiusBounds
        XCTAssertEqual(bounds.min, 92, accuracy: 0.01)
        XCTAssertEqual(bounds.max, 92, accuracy: 0.01)
        XCTAssertEqual(bounds.min, bounds.max, accuracy: 0.001)

        prefs.iconRadius = 60
        XCTAssertEqual(prefs.iconRadius, 92, accuracy: 0.01)
        prefs.iconRadius = 140
        XCTAssertEqual(prefs.iconRadius, 92, accuracy: 0.01)
    }

    // MARK: cmdDoubleTapGap clamp

    func test_cmdDoubleTapGap_clamps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.cmdDoubleTapGap = 0.05
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.15, accuracy: 0.001)
        prefs.cmdDoubleTapGap = 1.50
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.50, accuracy: 0.001)
        prefs.cmdDoubleTapGap = 0.32
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.32, accuracy: 0.001)
    }

    // MARK: clearAllBindings

    func test_clearAllBindings_resetsPinsAndOverrides() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.apple.Notes", at: 1)
        let teal = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 180)
        prefs.setIdentityOverride(teal, for: "com.apple.Safari")

        prefs.clearAllBindings()

        XCTAssertTrue(prefs.pinnedBundleIDs.allSatisfy { $0 == nil })
        XCTAssertNil(prefs.identityOverride(for: "com.apple.Safari"))
    }

    // MARK: appLanguageOverride mirrors AppleLanguages

    func test_appLanguageOverride_mirrorsAppleLanguages() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.appLanguageOverride = "zh-Hans"
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], ["zh-Hans"])

        prefs.appLanguageOverride = nil
        // After clearing the override the prefs accessor itself should
        // be nil. NB: `defaults.array(forKey: "AppleLanguages")` can
        // still return system inheritance fallback, so we test the
        // prefs surface (not the raw default) here.
        XCTAssertNil(prefs.appLanguageOverride)
    }

    // MARK: identity override deletion

    func test_setIdentityOverride_nil_removesEntry() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let teal = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 180)
        prefs.setIdentityOverride(teal, for: "com.example.app")
        XCTAssertNotNil(prefs.identityOverride(for: "com.example.app"))
        prefs.setIdentityOverride(nil, for: "com.example.app")
        XCTAssertNil(prefs.identityOverride(for: "com.example.app"))
    }

    // MARK: resizePinned position preservation

    func test_resizePinned_restoresOverflowToFirstEmpty() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.setPinnedBundleID("a", at: 0)
        prefs.setPinnedBundleID("b", at: 3)
        prefs.setPinnedBundleID("c", at: 7)

        prefs.slotCount = 4   // c overflows
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 4)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "a")
        XCTAssertEqual(prefs.pinnedBundleIDs[3], "b")
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.contains("c"))

        prefs.slotCount = 8   // c flows back to first empty (1)
        XCTAssertEqual(prefs.pinnedBundleIDs.count, 8)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "a")
        XCTAssertEqual(prefs.pinnedBundleIDs[3], "b")
        XCTAssertEqual(prefs.pinnedBundleIDs[1], "c", "first empty should adopt overflowed pin")
    }

    // MARK: backdropOpacity

    func test_backdropOpacity_defaultsAndClamps() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.backdropOpacity, AppPreferences.backdropOpacityDefault, accuracy: 0.001)
        XCTAssertLessThan(prefs.backdropOpacity, 1.0, "theme backdrop should be slightly translucent by default")

        prefs.backdropOpacity = 0.0
        XCTAssertEqual(prefs.backdropOpacity, AppPreferences.backdropOpacityRange.lowerBound, accuracy: 0.001)
        prefs.backdropOpacity = 2.0
        XCTAssertEqual(prefs.backdropOpacity, AppPreferences.backdropOpacityRange.upperBound, accuracy: 0.001)
        prefs.backdropOpacity = 0.65
        XCTAssertEqual(prefs.backdropOpacity, 0.65, accuracy: 0.001)
    }

    // MARK: Non-finite (NaN / ±infinity) hardening on getters & setters

    func test_layoutAndLensProperties_handleNonFiniteValuesInGettersAndSetters() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        func verifyCGFloat(
            key: String,
            defaultValue: CGFloat,
            lower: CGFloat,
            upper: CGFloat,
            get: () -> CGFloat,
            set: (CGFloat) -> Void,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            // Corrupt getter values in UserDefaults
            defaults.set(Double.nan, forKey: key)
            XCTAssertEqual(get(), defaultValue, accuracy: 0.001, "NaN getter for \(key)", file: file, line: line)

            defaults.set(Double.infinity, forKey: key)
            XCTAssertEqual(get(), upper, accuracy: 0.001, "+inf getter for \(key)", file: file, line: line)

            defaults.set(-Double.infinity, forKey: key)
            XCTAssertEqual(get(), lower, accuracy: 0.001, "-inf getter for \(key)", file: file, line: line)

            // Non-finite setter values must sanitize and never persist NaN/inf
            set(.nan)
            XCTAssertEqual(get(), defaultValue, accuracy: 0.001, "NaN setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "NaN persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), Double(defaultValue), accuracy: 0.001, file: file, line: line)

            set(.infinity)
            XCTAssertEqual(get(), upper, accuracy: 0.001, "+inf setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "+inf persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), Double(upper), accuracy: 0.001, file: file, line: line)

            set(-.infinity)
            XCTAssertEqual(get(), lower, accuracy: 0.001, "-inf setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "-inf persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), Double(lower), accuracy: 0.001, file: file, line: line)
        }

        func verifyDouble(
            key: String,
            defaultValue: Double,
            lower: Double,
            upper: Double,
            get: () -> Double,
            set: (Double) -> Void,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            defaults.set(Double.nan, forKey: key)
            XCTAssertEqual(get(), defaultValue, accuracy: 0.001, "NaN getter for \(key)", file: file, line: line)

            defaults.set(Double.infinity, forKey: key)
            XCTAssertEqual(get(), upper, accuracy: 0.001, "+inf getter for \(key)", file: file, line: line)

            defaults.set(-Double.infinity, forKey: key)
            XCTAssertEqual(get(), lower, accuracy: 0.001, "-inf getter for \(key)", file: file, line: line)

            set(.nan)
            XCTAssertEqual(get(), defaultValue, accuracy: 0.001, "NaN setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "NaN persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), defaultValue, accuracy: 0.001, file: file, line: line)

            set(.infinity)
            XCTAssertEqual(get(), upper, accuracy: 0.001, "+inf setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "+inf persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), upper, accuracy: 0.001, file: file, line: line)

            set(-.infinity)
            XCTAssertEqual(get(), lower, accuracy: 0.001, "-inf setter for \(key)", file: file, line: line)
            XCTAssertTrue(defaults.double(forKey: key).isFinite, "-inf persisted for \(key)", file: file, line: line)
            XCTAssertEqual(defaults.double(forKey: key), lower, accuracy: 0.001, file: file, line: line)
        }

        verifyCGFloat(
            key: AppPreferences.Keys.haloDiameter,
            defaultValue: AppPreferences.defaultHaloDiameter,
            lower: 280,
            upper: 440,
            get: { prefs.haloDiameter },
            set: { prefs.haloDiameter = $0 }
        )

        verifyCGFloat(
            key: AppPreferences.Keys.iconSize,
            defaultValue: AppPreferences.defaultIconSize,
            lower: 36,
            upper: 64,
            get: { prefs.iconSize },
            set: { prefs.iconSize = $0 }
        )

        // Reset layout before testing iconRadius so defaultIconRadius & bounds are deterministic.
        prefs.resetLayout()
        let radiusBounds = prefs.iconRadiusBounds
        let defaultRadius = prefs.defaultIconRadius
        verifyCGFloat(
            key: AppPreferences.Keys.iconRadius,
            defaultValue: defaultRadius,
            lower: radiusBounds.min,
            upper: radiusBounds.max,
            get: { prefs.iconRadius },
            set: { prefs.iconRadius = $0 }
        )

        verifyCGFloat(
            key: AppPreferences.Keys.panelScale,
            defaultValue: 1.0,
            lower: 0.80,
            upper: 1.50,
            get: { prefs.panelScale },
            set: { prefs.panelScale = $0 }
        )

        verifyDouble(
            key: AppPreferences.Keys.backdropOpacity,
            defaultValue: AppPreferences.backdropOpacityDefault,
            lower: AppPreferences.backdropOpacityRange.lowerBound,
            upper: AppPreferences.backdropOpacityRange.upperBound,
            get: { prefs.backdropOpacity },
            set: { prefs.backdropOpacity = $0 }
        )

        verifyCGFloat(
            key: AppPreferences.Keys.lensTilt,
            defaultValue: AppPreferences.lensTiltDefault,
            lower: AppPreferences.lensTiltRange.lowerBound,
            upper: AppPreferences.lensTiltRange.upperBound,
            get: { prefs.lensTilt },
            set: { prefs.lensTilt = $0 }
        )

        verifyCGFloat(
            key: AppPreferences.Keys.lensEllipse,
            defaultValue: AppPreferences.lensEllipseDefault,
            lower: AppPreferences.lensEllipseRange.lowerBound,
            upper: AppPreferences.lensEllipseRange.upperBound,
            get: { prefs.lensEllipseRatio },
            set: { prefs.lensEllipseRatio = $0 }
        )

        verifyCGFloat(
            key: AppPreferences.Keys.lensRimFade,
            defaultValue: AppPreferences.lensRimFadeDefault,
            lower: AppPreferences.lensRimFadeRange.lowerBound,
            upper: AppPreferences.lensRimFadeRange.upperBound,
            get: { prefs.lensRimFade },
            set: { prefs.lensRimFade = $0 }
        )

        verifyDouble(
            key: AppPreferences.Keys.cmdHoldDuration,
            defaultValue: 1.5,
            lower: 0.5,
            upper: 3.0,
            get: { prefs.cmdHoldDuration },
            set: { prefs.cmdHoldDuration = $0 }
        )

        verifyDouble(
            key: AppPreferences.Keys.cmdDoubleTapGap,
            defaultValue: 0.30,
            lower: 0.15,
            upper: 0.50,
            get: { prefs.cmdDoubleTapGap },
            set: { prefs.cmdDoubleTapGap = $0 }
        )

        // Explicit zero semantics preserved for lensTilt & lensRimFade
        prefs.lensTilt = 0
        XCTAssertEqual(prefs.lensTilt, 0, accuracy: 0.001)
        prefs.lensRimFade = 0
        XCTAssertEqual(prefs.lensRimFade, 0, accuracy: 0.001)
    }

    // MARK: In-memory write-through layout cache consistency

    func test_layoutCache_staysInSyncAcrossSettersClampingResetAndFreshReload() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        // Initial lazy population matches defaults.
        XCTAssertEqual(prefs.haloDiameter, AppPreferences.defaultHaloDiameter, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, AppPreferences.defaultIconSize, accuracy: 0.001)
        XCTAssertEqual(prefs.iconRadius, prefs.defaultIconRadius, accuracy: 0.001)
        XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(prefs._haloDiameterCache, AppPreferences.defaultHaloDiameter)
        XCTAssertEqual(prefs._iconSizeCache, AppPreferences.defaultIconSize)
        XCTAssertEqual(prefs._iconRadiusRawCache, 0)
        XCTAssertEqual(prefs._panelScaleCache, 1.0)

        // Write-through setters clamp out-of-range values and keep cache & storage aligned.
        prefs.haloDiameter = 999 // clamps to 440
        prefs.iconSize = 12      // clamps to 36
        prefs.panelScale = 2.5   // clamps to 1.50
        let wideBounds = prefs.iconRadiusBounds
        prefs.iconRadius = wideBounds.max + 40 // clamps to wideBounds.max

        XCTAssertEqual(prefs.haloDiameter, 440, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, 36, accuracy: 0.001)
        XCTAssertEqual(prefs.panelScale, 1.50, accuracy: 0.001)
        XCTAssertEqual(prefs.iconRadius, wideBounds.max, accuracy: 0.001)

        // Shrinking haloDiameter auto-clamps iconRadius on read; expanding back restores stored radius.
        prefs.haloDiameter = 280
        let narrowBounds = prefs.iconRadiusBounds
        XCTAssertLessThan(narrowBounds.max, wideBounds.max)
        XCTAssertEqual(prefs.iconRadius, narrowBounds.max, accuracy: 0.001)

        prefs.haloDiameter = 440
        XCTAssertEqual(prefs.iconRadius, wideBounds.max, accuracy: 0.001)

        // Fresh reload from the same UserDefaults must match every cached value.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.haloDiameter, 440, accuracy: 0.001)
        XCTAssertEqual(reloaded.iconSize, 36, accuracy: 0.001)
        XCTAssertEqual(reloaded.iconRadius, wideBounds.max, accuracy: 0.001)
        XCTAssertEqual(reloaded.panelScale, 1.50, accuracy: 0.001)

        // External UserDefaults mutation invalidates the layout cache immediately.
        defaults.set(332.0, forKey: AppPreferences.Keys.haloDiameter)
        XCTAssertEqual(prefs.haloDiameter, 332, accuracy: 0.001)

        // resetLayout clears both caches and persisted keys.
        prefs.resetLayout()
        XCTAssertNil(prefs._haloDiameterCache)
        XCTAssertNil(prefs._iconSizeCache)
        XCTAssertNil(prefs._iconRadiusRawCache)
        XCTAssertNil(prefs._panelScaleCache)
        XCTAssertEqual(prefs.haloDiameter, AppPreferences.defaultHaloDiameter, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, AppPreferences.defaultIconSize, accuracy: 0.001)
        XCTAssertEqual(prefs.iconRadius, prefs.defaultIconRadius, accuracy: 0.001)
        XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001)

        let afterReset = AppPreferences(defaults: defaults)
        XCTAssertEqual(afterReset.haloDiameter, AppPreferences.defaultHaloDiameter, accuracy: 0.001)
        XCTAssertEqual(afterReset.iconSize, AppPreferences.defaultIconSize, accuracy: 0.001)
        XCTAssertEqual(afterReset.iconRadius, afterReset.defaultIconRadius, accuracy: 0.001)
        XCTAssertEqual(afterReset.panelScale, 1.0, accuracy: 0.001)
    }

    // MARK: Type-safe numeric UserDefaults readers (corrupted strings / booleans / non-numeric types)

    func test_readNumericHelpers_rejectBooleansNonNumericStringsAndForeignTypes() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let key = "halo.test.numericReader"

        // Absent key
        XCTAssertNil(prefs.readNumericDouble(forKey: key))
        XCTAssertNil(prefs.readNumericInt(forKey: key))

        // Booleans must be rejected (not coerced to 0 / 1)
        for boolVal in [true, false] {
            defaults.set(boolVal, forKey: key)
            XCTAssertNil(prefs.readNumericDouble(forKey: key), "Bool \(boolVal) should be rejected by readNumericDouble")
            XCTAssertNil(prefs.readNumericInt(forKey: key), "Bool \(boolVal) should be rejected by readNumericInt")
        }

        // Corrupted strings must be rejected
        for badString in ["Space", "abc", "true", "false", "", "   \n\t ", "nan", "inf", "-infinity"] {
            defaults.set(badString, forKey: key)
            XCTAssertNil(prefs.readNumericDouble(forKey: key), "String '\(badString)' should be rejected by readNumericDouble")
            XCTAssertNil(prefs.readNumericInt(forKey: key), "String '\(badString)' should be rejected by readNumericInt")
        }

        // Foreign plist types (Data, Array, Dictionary, Date) must be rejected
        let foreignValues: [Any] = [Data([0x01, 0x02]), [1, 2], ["k": 1], Date(timeIntervalSince1970: 100)]
        for foreign in foreignValues {
            defaults.set(foreign, forKey: key)
            XCTAssertNil(prefs.readNumericDouble(forKey: key))
            XCTAssertNil(prefs.readNumericInt(forKey: key))
        }

        // Fractional numbers are accepted by readNumericDouble but rejected by readNumericInt (no silent truncation)
        defaults.set(1.9, forKey: key)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 1.9, accuracy: 0.0001)
        XCTAssertNil(prefs.readNumericInt(forKey: key))

        defaults.set("1.9", forKey: key)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 1.9, accuracy: 0.0001)
        XCTAssertNil(prefs.readNumericInt(forKey: key))

        // Valid numbers & whitespace-padded numeric strings are accepted
        defaults.set(49, forKey: key)
        XCTAssertEqual(prefs.readNumericInt(forKey: key), 49)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 49.0, accuracy: 0.0001)

        defaults.set(0, forKey: key)
        XCTAssertEqual(prefs.readNumericInt(forKey: key), 0)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 0.0, accuracy: 0.0001)

        defaults.set("  49 \n", forKey: key)
        XCTAssertEqual(prefs.readNumericInt(forKey: key), 49)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 49.0, accuracy: 0.0001)

        defaults.set("  0.78 \t", forKey: key)
        XCTAssertEqual(prefs.readNumericDouble(forKey: key) ?? -1, 0.78, accuracy: 0.0001)
        XCTAssertNil(prefs.readNumericInt(forKey: key))
    }

    func test_numericProperties_fallBackToDefaultsOnCorruptedTypesAndAcceptValidStrings() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        let corruptedValues: [Any] = [
            "Space",
            "abc",
            "true",
            "",
            true,
            false,
            Data([0xFF]),
            ["bad"],
        ]

        // 1. Hotkey properties: corrupted strings/booleans/Data/Array never coerce to 0 (⌘⌥A) or 1 (⌘Space).
        for bad in corruptedValues {
            defaults.set(bad, forKey: AppPreferences.Keys.hotkeyKeyCode)
            defaults.set(bad, forKey: AppPreferences.Keys.hotkeyMods)
            XCTAssertEqual(prefs.hotkeyKeyCode, 49, "Corrupted hotkeyKeyCode \(bad) must fall back to 49")
            XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option], "Corrupted hotkeyMods \(bad) must fall back to [.command, .option]")
        }
        // Fractional floats must also fall back rather than silently truncating.
        defaults.set(1.9, forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set(1.9, forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 49)
        XCTAssertEqual(prefs.hotkeyModifiers, [.command, .option])

        // Valid numeric strings work.
        defaults.set("36", forKey: AppPreferences.Keys.hotkeyKeyCode)
        defaults.set("4", forKey: AppPreferences.Keys.hotkeyMods)
        XCTAssertEqual(prefs.hotkeyKeyCode, 36)
        XCTAssertEqual(prefs.hotkeyModifiers, [.control])

        // 2. Timing properties: cmdHoldDuration & cmdDoubleTapGap
        for bad in corruptedValues {
            defaults.set(bad, forKey: AppPreferences.Keys.cmdHoldDuration)
            defaults.set(bad, forKey: AppPreferences.Keys.cmdDoubleTapGap)
            XCTAssertEqual(prefs.cmdHoldDuration, 1.5, accuracy: 0.001, "Corrupted cmdHoldDuration \(bad)")
            XCTAssertEqual(prefs.cmdDoubleTapGap, 0.30, accuracy: 0.001, "Corrupted cmdDoubleTapGap \(bad)")
        }
        defaults.set("2.25", forKey: AppPreferences.Keys.cmdHoldDuration)
        defaults.set("0.35", forKey: AppPreferences.Keys.cmdDoubleTapGap)
        XCTAssertEqual(prefs.cmdHoldDuration, 2.25, accuracy: 0.001)
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.35, accuracy: 0.001)

        // 3. Layout properties (including cached write-through invalidation on corruption)
        prefs.haloDiameter = 340
        prefs.iconSize = 54
        prefs.iconRadius = 110
        prefs.panelScale = 1.25

        for bad in corruptedValues {
            defaults.set(bad, forKey: AppPreferences.Keys.haloDiameter)
            defaults.set(bad, forKey: AppPreferences.Keys.iconSize)
            defaults.set(bad, forKey: AppPreferences.Keys.iconRadius)
            defaults.set(bad, forKey: AppPreferences.Keys.panelScale)

            XCTAssertEqual(prefs.haloDiameter, AppPreferences.defaultHaloDiameter, accuracy: 0.001, "Corrupted haloDiameter \(bad)")
            XCTAssertEqual(prefs.iconSize, AppPreferences.defaultIconSize, accuracy: 0.001, "Corrupted iconSize \(bad)")
            XCTAssertEqual(prefs.iconRadius, prefs.defaultIconRadius, accuracy: 0.001, "Corrupted iconRadius \(bad)")
            XCTAssertEqual(prefs.panelScale, 1.0, accuracy: 0.001, "Corrupted panelScale \(bad)")
        }
        defaults.set("320", forKey: AppPreferences.Keys.haloDiameter)
        defaults.set("52", forKey: AppPreferences.Keys.iconSize)
        defaults.set("1.20", forKey: AppPreferences.Keys.panelScale)
        XCTAssertEqual(prefs.haloDiameter, 320, accuracy: 0.001)
        XCTAssertEqual(prefs.iconSize, 52, accuracy: 0.001)
        XCTAssertEqual(prefs.panelScale, 1.20, accuracy: 0.001)

        // 4. Backdrop & ALL lens properties
        for bad in corruptedValues {
            defaults.set(bad, forKey: AppPreferences.Keys.backdropOpacity)
            defaults.set(bad, forKey: AppPreferences.Keys.lensRimFade)
            defaults.set(bad, forKey: AppPreferences.Keys.lensTilt)
            defaults.set(bad, forKey: AppPreferences.Keys.lensEllipse)

            XCTAssertEqual(prefs.backdropOpacity, AppPreferences.backdropOpacityDefault, accuracy: 0.001, "Corrupted backdropOpacity \(bad)")
            XCTAssertEqual(prefs.lensRimFade, AppPreferences.lensRimFadeDefault, accuracy: 0.001, "Corrupted lensRimFade \(bad)")
            XCTAssertEqual(prefs.lensTilt, AppPreferences.lensTiltDefault, accuracy: 0.001, "Corrupted lensTilt \(bad)")
            XCTAssertEqual(prefs.lensEllipseRatio, AppPreferences.lensEllipseDefault, accuracy: 0.001, "Corrupted lensEllipseRatio \(bad)")
        }
        defaults.set("0.62", forKey: AppPreferences.Keys.backdropOpacity)
        defaults.set("0.50", forKey: AppPreferences.Keys.lensRimFade)
        defaults.set("18", forKey: AppPreferences.Keys.lensTilt)
        defaults.set("1.85", forKey: AppPreferences.Keys.lensEllipse)
        XCTAssertEqual(prefs.backdropOpacity, 0.62, accuracy: 0.001)
        XCTAssertEqual(prefs.lensRimFade, 0.50, accuracy: 0.001)
        XCTAssertEqual(prefs.lensTilt, 18, accuracy: 0.001)
        XCTAssertEqual(prefs.lensEllipseRatio, 1.85, accuracy: 0.001)
    }
}
