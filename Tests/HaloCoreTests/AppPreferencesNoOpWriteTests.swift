import Combine
import XCTest
@testable import HaloCore

@MainActor
final class AppPreferencesNoOpWriteTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    @MainActor
    private final class WriteCounter {
        var value = 0
    }

    private func observeDefaultsWrites(
        on defaults: UserDefaults,
        counter: WriteCounter
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                counter.value += 1
            }
        }
    }

    // MARK: - 1. Scalar setters + resetOnboarding no-op & real-change behavior

    func test_scalarSettersAndResetOnboarding_noOpEmitsZeroAndSkipsDefaultsWrites() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        func assertNoOp(
            _ label: String,
            file: StaticString = #filePath,
            line: UInt = #line,
            _ action: () -> Void
        ) {
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            action()
            XCTAssertEqual(willChangeCount, beforeWill, "\(label) should emit 0 objectWillChange", file: file, line: line)
            XCTAssertEqual(defaultsWriteCounter.value, beforeWrites, "\(label) should skip UserDefaults writes", file: file, line: line)
        }

        func assertChangesOnce(
            _ label: String,
            file: StaticString = #filePath,
            line: UInt = #line,
            _ action: () -> Void
        ) {
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            action()
            XCTAssertEqual(willChangeCount, beforeWill + 1, "\(label) should emit 1 objectWillChange", file: file, line: line)
            XCTAssertGreaterThan(defaultsWriteCounter.value, beforeWrites, "\(label) should write to UserDefaults", file: file, line: line)
        }

        // All 21 scalar properties + resetOnboarding() at fresh defaults are strict no-ops.
        assertNoOp("summonPosition default") { prefs.summonPosition = .mouse }
        assertNoOp("hotkeyKeyCode default") { prefs.hotkeyKeyCode = 49 }
        assertNoOp("hotkeyKeyCode invalid falls back to default") { prefs.hotkeyKeyCode = 999 }
        assertNoOp("hotkeyKeyCode modifier keyCode falls back to default") { prefs.hotkeyKeyCode = 55 }
        assertNoOp("hotkeyModifiers default") { prefs.hotkeyModifiers = [.command, .option] }
        assertNoOp("hotkeyModifiers empty falls back to default") { prefs.hotkeyModifiers = [] }
        assertNoOp("hotkeyModifiers high bits masked to default") { prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0x103) }
        assertNoOp("cmdHoldDuration default") { prefs.cmdHoldDuration = 1.5 }
        assertNoOp("cmdHoldDuration NaN -> default") { prefs.cmdHoldDuration = .nan }
        assertNoOp("cmdDoubleTapGap default") { prefs.cmdDoubleTapGap = 0.30 }
        assertNoOp("cmdDoubleTapGap NaN -> default") { prefs.cmdDoubleTapGap = .nan }
        assertNoOp("appLanguageOverride nil") { prefs.appLanguageOverride = nil }
        assertNoOp("appLanguageOverride empty") { prefs.appLanguageOverride = "" }
        assertNoOp("appLanguageOverride whitespace") { prefs.appLanguageOverride = "  \n\t " }
        assertNoOp("autostart default") { prefs.autostart = false }
        assertNoOp("doubleTapTrigger default") { prefs.doubleTapTrigger = .command }
        assertNoOp("scrollToSwitch default") { prefs.scrollToSwitch = true }
        assertNoOp("numberKeyCommit default") { prefs.numberKeyCommit = true }
        assertNoOp("highlightFrontmostOnSummon default") { prefs.highlightFrontmostOnSummon = true }
        assertNoOp("soundEffectsEnabled default") { prefs.soundEffectsEnabled = true }
        assertNoOp("hapticFeedbackEnabled default") { prefs.hapticFeedbackEnabled = true }
        assertNoOp("directionalBeamEnabled default") { prefs.directionalBeamEnabled = true }
        assertNoOp("alwaysShowSlotLabels default") { prefs.alwaysShowSlotLabels = false }
        assertNoOp("largeSlotNumbers default") { prefs.largeSlotNumbers = false }
        assertNoOp("highContrastWheel default") { prefs.highContrastWheel = false }
        assertNoOp("presenterModeEnabled default") { prefs.presenterModeEnabled = false }
        assertNoOp("showAllProfile default") { prefs.showAllProfile = false }
        assertNoOp("autoSwitchProfileEnabled default") { prefs.autoSwitchProfileEnabled = true }
        assertNoOp("appearanceMode default") { prefs.appearanceMode = .system }
        assertNoOp("resetOnboarding when absent") { prefs.resetOnboarding() }

        // Real changes emit once, and subsequent identical / clamped-equivalent writes are no-ops.
        assertChangesOnce("summonPosition -> center") { prefs.summonPosition = .center }
        assertNoOp("summonPosition repeat center") { prefs.summonPosition = .center }

        assertChangesOnce("hotkeyKeyCode -> 36") { prefs.hotkeyKeyCode = 36 }
        assertNoOp("hotkeyKeyCode repeat 36") { prefs.hotkeyKeyCode = 36 }

        assertChangesOnce("hotkeyModifiers -> control") { prefs.hotkeyModifiers = [.control] }
        assertNoOp("hotkeyModifiers repeat control") { prefs.hotkeyModifiers = [.control] }
        assertNoOp("hotkeyModifiers high bits masked to control") { prefs.hotkeyModifiers = HotkeyModifiers(rawValue: 0x104) }

        assertChangesOnce("cmdHoldDuration clamp low") { prefs.cmdHoldDuration = 0.1 }
        XCTAssertEqual(prefs.cmdHoldDuration, 0.5, accuracy: 0.0001)
        assertNoOp("cmdHoldDuration repeat 0.5") { prefs.cmdHoldDuration = 0.5 }
        assertNoOp("cmdHoldDuration repeat below min") { prefs.cmdHoldDuration = 0.01 }
        assertNoOp("cmdHoldDuration repeat -inf") { prefs.cmdHoldDuration = -.infinity }
        assertChangesOnce("cmdHoldDuration clamp high") { prefs.cmdHoldDuration = 9.0 }
        XCTAssertEqual(prefs.cmdHoldDuration, 3.0, accuracy: 0.0001)
        assertNoOp("cmdHoldDuration repeat +inf") { prefs.cmdHoldDuration = .infinity }

        assertChangesOnce("cmdDoubleTapGap clamp low") { prefs.cmdDoubleTapGap = 0.02 }
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.15, accuracy: 0.0001)
        assertNoOp("cmdDoubleTapGap repeat 0.15") { prefs.cmdDoubleTapGap = 0.15 }
        assertNoOp("cmdDoubleTapGap repeat -inf") { prefs.cmdDoubleTapGap = -.infinity }
        assertChangesOnce("cmdDoubleTapGap clamp high") { prefs.cmdDoubleTapGap = 2.0 }
        XCTAssertEqual(prefs.cmdDoubleTapGap, 0.50, accuracy: 0.0001)
        assertNoOp("cmdDoubleTapGap repeat +inf") { prefs.cmdDoubleTapGap = .infinity }

        assertChangesOnce("appLanguageOverride -> zh-Hans") { prefs.appLanguageOverride = "  zh-Hans \n" }
        XCTAssertEqual(prefs.appLanguageOverride, "zh-Hans")
        assertNoOp("appLanguageOverride repeat exact") { prefs.appLanguageOverride = "zh-Hans" }
        assertNoOp("appLanguageOverride repeat whitespace-padded") { prefs.appLanguageOverride = "\t zh-Hans  " }
        assertChangesOnce("appLanguageOverride -> nil") { prefs.appLanguageOverride = "   " }
        XCTAssertNil(prefs.appLanguageOverride)
        assertNoOp("appLanguageOverride repeat nil") { prefs.appLanguageOverride = nil }
        assertNoOp("appLanguageOverride repeat empty") { prefs.appLanguageOverride = "" }

        assertChangesOnce("autostart -> true") { prefs.autostart = true }
        assertNoOp("autostart repeat true") { prefs.autostart = true }

        assertChangesOnce("doubleTapTrigger -> leftOption") { prefs.doubleTapTrigger = .leftOption }
        assertNoOp("doubleTapTrigger repeat leftOption") { prefs.doubleTapTrigger = .leftOption }

        assertChangesOnce("scrollToSwitch -> false") { prefs.scrollToSwitch = false }
        assertNoOp("scrollToSwitch repeat false") { prefs.scrollToSwitch = false }

        assertChangesOnce("numberKeyCommit -> false") { prefs.numberKeyCommit = false }
        assertNoOp("numberKeyCommit repeat false") { prefs.numberKeyCommit = false }

        assertChangesOnce("highlightFrontmostOnSummon -> false") { prefs.highlightFrontmostOnSummon = false }
        assertNoOp("highlightFrontmostOnSummon repeat false") { prefs.highlightFrontmostOnSummon = false }

        assertChangesOnce("soundEffectsEnabled -> false") { prefs.soundEffectsEnabled = false }
        assertNoOp("soundEffectsEnabled repeat false") { prefs.soundEffectsEnabled = false }

        assertChangesOnce("hapticFeedbackEnabled -> false") { prefs.hapticFeedbackEnabled = false }
        assertNoOp("hapticFeedbackEnabled repeat false") { prefs.hapticFeedbackEnabled = false }

        assertChangesOnce("directionalBeamEnabled -> false") { prefs.directionalBeamEnabled = false }
        assertNoOp("directionalBeamEnabled repeat false") { prefs.directionalBeamEnabled = false }

        assertChangesOnce("alwaysShowSlotLabels -> true") { prefs.alwaysShowSlotLabels = true }
        assertNoOp("alwaysShowSlotLabels repeat true") { prefs.alwaysShowSlotLabels = true }

        assertChangesOnce("largeSlotNumbers -> true") { prefs.largeSlotNumbers = true }
        assertNoOp("largeSlotNumbers repeat true") { prefs.largeSlotNumbers = true }

        assertChangesOnce("highContrastWheel -> true") { prefs.highContrastWheel = true }
        assertNoOp("highContrastWheel repeat true") { prefs.highContrastWheel = true }

        assertChangesOnce("presenterModeEnabled -> true") { prefs.presenterModeEnabled = true }
        assertNoOp("presenterModeEnabled repeat true") { prefs.presenterModeEnabled = true }

        assertChangesOnce("showAllProfile -> true") { prefs.showAllProfile = true }
        assertNoOp("showAllProfile repeat true") { prefs.showAllProfile = true }

        assertChangesOnce("autoSwitchProfileEnabled -> false") { prefs.autoSwitchProfileEnabled = false }
        assertNoOp("autoSwitchProfileEnabled repeat false") { prefs.autoSwitchProfileEnabled = false }

        assertChangesOnce("appearanceMode -> dark") { prefs.appearanceMode = .dark }
        assertNoOp("appearanceMode repeat dark") { prefs.appearanceMode = .dark }

        // resetOnboarding emits once when key is present, then no-ops on repeat.
        defaults.set(true, forKey: AppPreferences.Keys.onboardingShown)
        assertChangesOnce("resetOnboarding when true") { prefs.resetOnboarding() }
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.onboardingShown))
        assertNoOp("resetOnboarding repeat after clear") { prefs.resetOnboarding() }
    }

    // MARK: - 2. Corrupt persisted scalar storage is repaired even when resolved value matches default

    func test_scalarSetters_repairCorruptPersistedValuesEvenWhenResolvedValueMatchesDefault() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        func assertRepairs(
            _ label: String,
            corrupt: () -> Void,
            repair: () -> Void,
            verify: () -> Bool,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            corrupt()
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            repair()
            XCTAssertEqual(willChangeCount, beforeWill + 1, "\(label) must emit 1 when repairing corrupt storage", file: file, line: line)
            XCTAssertGreaterThan(defaultsWriteCounter.value, beforeWrites, "\(label) must write to UserDefaults when repairing", file: file, line: line)
            XCTAssertTrue(verify(), "\(label) storage was not repaired", file: file, line: line)

            // Subsequent identical write after repair is a strict no-op.
            let afterRepairWill = willChangeCount
            let afterRepairWrites = defaultsWriteCounter.value
            repair()
            XCTAssertEqual(willChangeCount, afterRepairWill, "\(label) repeat after repair must emit 0", file: file, line: line)
            XCTAssertEqual(defaultsWriteCounter.value, afterRepairWrites, "\(label) repeat after repair must skip write", file: file, line: line)
        }

        // Bool keys corrupted with non-CFBoolean values ("maybe", Int(2), Int(0), Int(1)).
        let boolKeyPairs: [(String, String, Bool, (Bool) -> Void)] = [
            ("autostart", AppPreferences.Keys.autostart, false, { prefs.autostart = $0 }),
            ("scrollToSwitch", AppPreferences.Keys.scrollToSwitch, true, { prefs.scrollToSwitch = $0 }),
            ("numberKeyCommit", AppPreferences.Keys.numberKeyCommit, true, { prefs.numberKeyCommit = $0 }),
            ("highlightFrontmostOnSummon", AppPreferences.Keys.highlightFront, true, { prefs.highlightFrontmostOnSummon = $0 }),
            ("soundEffectsEnabled", AppPreferences.Keys.soundEffects, true, { prefs.soundEffectsEnabled = $0 }),
            ("hapticFeedbackEnabled", AppPreferences.Keys.hapticFeedback, true, { prefs.hapticFeedbackEnabled = $0 }),
            ("directionalBeamEnabled", AppPreferences.Keys.directionalBeam, true, { prefs.directionalBeamEnabled = $0 }),
            ("alwaysShowSlotLabels", AppPreferences.Keys.alwaysShowSlotLabels, false, { prefs.alwaysShowSlotLabels = $0 }),
            ("largeSlotNumbers", AppPreferences.Keys.largeSlotNumbers, false, { prefs.largeSlotNumbers = $0 }),
            ("highContrastWheel", AppPreferences.Keys.highContrastWheel, false, { prefs.highContrastWheel = $0 }),
            ("presenterModeEnabled", AppPreferences.Keys.presenterMode, false, { prefs.presenterModeEnabled = $0 }),
            ("showAllProfile", AppPreferences.Keys.showAllProfile, false, { prefs.showAllProfile = $0 }),
            ("autoSwitchProfileEnabled", AppPreferences.Keys.autoSwitchProfile, true, { prefs.autoSwitchProfileEnabled = $0 }),
        ]

        for (name, key, defaultBool, setter) in boolKeyPairs {
            assertRepairs(
                "\(name) string 'maybe'",
                corrupt: { defaults.set("maybe", forKey: key) },
                repair: { setter(defaultBool) },
                verify: { prefs.hasPersistedBool(defaultBool, forKey: key) }
            )
            assertRepairs(
                "\(name) Int(2)",
                corrupt: {
                    defaults.removeObject(forKey: key)
                    defaults.set(2, forKey: key)
                },
                repair: { setter(defaultBool) },
                verify: { prefs.hasPersistedBool(defaultBool, forKey: key) }
            )
            assertRepairs(
                "\(name) Int(1)",
                corrupt: {
                    defaults.removeObject(forKey: key)
                    defaults.set(1, forKey: key)
                },
                repair: { setter(defaultBool) },
                verify: { prefs.hasPersistedBool(defaultBool, forKey: key) }
            )
            assertRepairs(
                "\(name) Int(0)",
                corrupt: {
                    defaults.removeObject(forKey: key)
                    defaults.set(0, forKey: key)
                },
                repair: { setter(defaultBool) },
                verify: { prefs.hasPersistedBool(defaultBool, forKey: key) }
            )
        }

        // String enum keys corrupted with bogus string or wrong type.
        assertRepairs(
            "summonPosition bogus string",
            corrupt: { defaults.set("bogus", forKey: AppPreferences.Keys.summonPosition) },
            repair: { prefs.summonPosition = .mouse },
            verify: { (defaults.object(forKey: AppPreferences.Keys.summonPosition) as? String) == SummonPosition.mouse.rawValue }
        )
        assertRepairs(
            "doubleTapTrigger wrong type",
            corrupt: { defaults.set(123, forKey: AppPreferences.Keys.doubleTapTrigger) },
            repair: { prefs.doubleTapTrigger = .command },
            verify: { (defaults.object(forKey: AppPreferences.Keys.doubleTapTrigger) as? String) == DoubleTapTrigger.command.rawValue }
        )
        assertRepairs(
            "appearanceMode bogus string",
            corrupt: { defaults.set("bogus", forKey: AppPreferences.Keys.appearanceMode) },
            repair: { prefs.appearanceMode = .system },
            verify: { (defaults.object(forKey: AppPreferences.Keys.appearanceMode) as? String) == AppearanceMode.system.rawValue }
        )

        // Int hotkey keys corrupted with -1, "bogus", boolean, and out-of-range values.
        for badValue in [-1 as Any, "bogus" as Any, true as Any, 200 as Any] {
            assertRepairs(
                "hotkeyKeyCode corrupt \(badValue)",
                corrupt: { defaults.set(badValue, forKey: AppPreferences.Keys.hotkeyKeyCode) },
                repair: { prefs.hotkeyKeyCode = 49 },
                verify: { prefs.readNumericInt(forKey: AppPreferences.Keys.hotkeyKeyCode) == 49 }
            )
        }
        for badValue in [-1 as Any, 0 as Any, 0x103 as Any, "bogus" as Any, false as Any] {
            assertRepairs(
                "hotkeyModifiers corrupt \(badValue)",
                corrupt: { defaults.set(badValue, forKey: AppPreferences.Keys.hotkeyMods) },
                repair: { prefs.hotkeyModifiers = [.command, .option] },
                verify: {
                    prefs.readNumericInt(forKey: AppPreferences.Keys.hotkeyMods)
                        == Int(HotkeyModifiers([.command, .option]).rawValue)
                }
            )
        }

        // setSummonHotkey repairs CFBoolean(false/true) stored at keyCode=0 / modifiers=[.command] (1).
        assertRepairs(
            "setSummonHotkey CFBoolean false/true",
            corrupt: {
                defaults.removeObject(forKey: AppPreferences.Keys.hotkeyKeyCode)
                defaults.removeObject(forKey: AppPreferences.Keys.hotkeyMods)
                defaults.set(false, forKey: AppPreferences.Keys.hotkeyKeyCode)
                defaults.set(true, forKey: AppPreferences.Keys.hotkeyMods)
            },
            repair: { prefs.setSummonHotkey(keyCode: 0, modifiers: [.command]) },
            verify: {
                prefs.readNumericInt(forKey: AppPreferences.Keys.hotkeyKeyCode) == 0
                    && prefs.readNumericInt(forKey: AppPreferences.Keys.hotkeyMods) == Int(HotkeyModifiers.command.rawValue)
            }
        )

        // Clamped Double keys corrupted with NaN, ±infinity, -1, 0, "bogus", boolean.
        let badDoubles: [Any] = [Double.nan, Double.infinity, -Double.infinity, -1.0, 0.0, "bogus", true]
        for bad in badDoubles {
            assertRepairs(
                "cmdHoldDuration corrupt \(bad)",
                corrupt: { defaults.set(bad, forKey: AppPreferences.Keys.cmdHoldDuration) },
                repair: { prefs.cmdHoldDuration = 1.5 },
                verify: { prefs.hasPersistedDouble(1.5, forKey: AppPreferences.Keys.cmdHoldDuration) }
            )
            assertRepairs(
                "cmdDoubleTapGap corrupt \(bad)",
                corrupt: { defaults.set(bad, forKey: AppPreferences.Keys.cmdDoubleTapGap) },
                repair: { prefs.cmdDoubleTapGap = 0.30 },
                verify: { prefs.hasPersistedDouble(0.30, forKey: AppPreferences.Keys.cmdDoubleTapGap) }
            )
        }

        // appLanguageOverride corrupted with whitespace-only string, stray AppleLanguages, or mismatched AppleLanguages.
        assertRepairs(
            "appLanguageOverride whitespace-only",
            corrupt: { defaults.set("   \n ", forKey: AppPreferences.Keys.languageOverride) },
            repair: { prefs.appLanguageOverride = nil },
            verify: { defaults.object(forKey: AppPreferences.Keys.languageOverride) == nil }
        )
        assertRepairs(
            "appLanguageOverride stray AppleLanguages override",
            corrupt: { defaults.set(["zz-HaloTest"], forKey: "AppleLanguages") },
            repair: { prefs.appLanguageOverride = nil },
            verify: {
                defaults.object(forKey: AppPreferences.Keys.languageOverride) == nil
                    && (defaults.array(forKey: "AppleLanguages") as? [String]) != ["zz-HaloTest"]
            }
        )
        assertRepairs(
            "appLanguageOverride mismatched AppleLanguages",
            corrupt: {
                defaults.set("zh-Hans", forKey: AppPreferences.Keys.languageOverride)
                defaults.set(["en"], forKey: "AppleLanguages")
            },
            repair: { prefs.appLanguageOverride = "zh-Hans" },
            verify: {
                (defaults.object(forKey: AppPreferences.Keys.languageOverride) as? String) == "zh-Hans"
                    && (defaults.array(forKey: "AppleLanguages") as? [String]) == ["zh-Hans"]
            }
        )

        // resetOnboarding repairs corrupt / false persisted values at onboardingShown.
        assertRepairs(
            "resetOnboarding corrupt string",
            corrupt: { defaults.set("bogus", forKey: AppPreferences.Keys.onboardingShown) },
            repair: { prefs.resetOnboarding() },
            verify: { defaults.object(forKey: AppPreferences.Keys.onboardingShown) == nil }
        )
        assertRepairs(
            "resetOnboarding explicit false",
            corrupt: { defaults.set(false, forKey: AppPreferences.Keys.onboardingShown) },
            repair: { prefs.resetOnboarding() },
            verify: { defaults.object(forKey: AppPreferences.Keys.onboardingShown) == nil }
        )
    }

    // MARK: - 3. Layout, backdrop, and lens setters + resetLayout / resetLens no-op behavior

    func test_layoutBackdropAndLensSetters_noOpEmitsZeroAndSkipsDefaultsWrites() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        func assertNoOp(
            _ label: String,
            file: StaticString = #filePath,
            line: UInt = #line,
            _ action: () -> Void
        ) {
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            action()
            XCTAssertEqual(willChangeCount, beforeWill, "\(label) should emit 0 objectWillChange", file: file, line: line)
            XCTAssertEqual(defaultsWriteCounter.value, beforeWrites, "\(label) should skip UserDefaults writes", file: file, line: line)
        }

        func assertChangesOnce(
            _ label: String,
            file: StaticString = #filePath,
            line: UInt = #line,
            _ action: () -> Void
        ) {
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            action()
            XCTAssertEqual(willChangeCount, beforeWill + 1, "\(label) should emit 1 objectWillChange", file: file, line: line)
            XCTAssertGreaterThan(defaultsWriteCounter.value, beforeWrites, "\(label) should write to UserDefaults", file: file, line: line)
        }

        // All 9 layout/backdrop/lens setters + resetLayout + resetLens at defaults are strict no-ops.
        assertNoOp("haloDiameter default") { prefs.haloDiameter = AppPreferences.defaultHaloDiameter }
        assertNoOp("haloDiameter NaN -> default") { prefs.haloDiameter = .nan }
        assertNoOp("iconSize default") { prefs.iconSize = AppPreferences.defaultIconSize }
        assertNoOp("iconSize NaN -> default") { prefs.iconSize = .nan }
        assertNoOp("iconRadius default") { prefs.iconRadius = prefs.defaultIconRadius }
        assertNoOp("iconRadius NaN -> default") { prefs.iconRadius = .nan }
        assertNoOp("panelScale default") { prefs.panelScale = 1.0 }
        assertNoOp("panelScale NaN -> default") { prefs.panelScale = .nan }
        assertNoOp("resetLayout at fresh defaults") { prefs.resetLayout() }
        assertNoOp("backdropOpacity default") { prefs.backdropOpacity = AppPreferences.backdropOpacityDefault }
        assertNoOp("backdropOpacity NaN -> default") { prefs.backdropOpacity = .nan }
        assertNoOp("lensRimFade default") { prefs.lensRimFade = AppPreferences.lensRimFadeDefault }
        assertNoOp("lensTilt default") { prefs.lensTilt = AppPreferences.lensTiltDefault }
        assertNoOp("lensEllipseAuto default") { prefs.lensEllipseAuto = true }
        assertNoOp("lensEllipseRatio default") { prefs.lensEllipseRatio = AppPreferences.lensEllipseDefault }
        assertNoOp("resetLens at fresh defaults") { prefs.resetLens() }

        // Tight-clamped layout (haloDiameter == 280, iconSize == 64 -> bounds (92, 92) > defaultIconRadius 86.8):
        // writing the effective clamped default when Keys.iconRadius is absent no-ops and preserves auto-tracking.
        assertChangesOnce("haloDiameter -> 280 for tight clamp") { prefs.haloDiameter = 280 }
        assertChangesOnce("iconSize -> 64 for tight clamp") { prefs.iconSize = 64 }
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))
        assertNoOp("iconRadius tight-clamped effective default") { prefs.iconRadius = prefs.iconRadius }
        assertNoOp("iconRadius tight-clamped NaN") { prefs.iconRadius = .nan }
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))
        assertChangesOnce("resetLayout after tight clamp") { prefs.resetLayout() }

        // Real changes emit once, and subsequent identical / clamped-equivalent writes are strict no-ops.
        assertChangesOnce("haloDiameter -> clamp low 280") { prefs.haloDiameter = 120 }
        XCTAssertEqual(prefs.haloDiameter, 280, accuracy: 0.001)
        assertNoOp("haloDiameter repeat 280") { prefs.haloDiameter = 280 }
        assertNoOp("haloDiameter repeat below floor") { prefs.haloDiameter = 50 }
        assertNoOp("haloDiameter repeat -inf") { prefs.haloDiameter = -.infinity }
        assertChangesOnce("haloDiameter -> clamp high 440") { prefs.haloDiameter = 900 }
        assertNoOp("haloDiameter repeat +inf") { prefs.haloDiameter = .infinity }

        assertChangesOnce("iconSize -> clamp low 36") { prefs.iconSize = 10 }
        XCTAssertEqual(prefs.iconSize, 36, accuracy: 0.001)
        assertNoOp("iconSize repeat 36") { prefs.iconSize = 36 }
        assertNoOp("iconSize repeat -inf") { prefs.iconSize = -.infinity }
        assertChangesOnce("iconSize -> clamp high 64") { prefs.iconSize = 200 }
        assertNoOp("iconSize repeat +inf") { prefs.iconSize = .infinity }

        let bounds = prefs.iconRadiusBounds
        assertChangesOnce("iconRadius -> clamp low") { prefs.iconRadius = bounds.min - 50 }
        assertNoOp("iconRadius repeat min") { prefs.iconRadius = bounds.min }
        assertNoOp("iconRadius repeat -inf") { prefs.iconRadius = -.infinity }
        assertChangesOnce("iconRadius -> clamp high") { prefs.iconRadius = bounds.max + 50 }
        assertNoOp("iconRadius repeat max") { prefs.iconRadius = bounds.max }
        assertNoOp("iconRadius repeat +inf") { prefs.iconRadius = .infinity }

        assertChangesOnce("panelScale -> clamp low 0.80") { prefs.panelScale = 0.2 }
        assertNoOp("panelScale repeat 0.80") { prefs.panelScale = 0.80 }
        assertNoOp("panelScale repeat -inf") { prefs.panelScale = -.infinity }
        assertChangesOnce("panelScale -> clamp high 1.50") { prefs.panelScale = 3.0 }
        assertNoOp("panelScale repeat +inf") { prefs.panelScale = .infinity }

        assertChangesOnce("resetLayout after changes") { prefs.resetLayout() }
        assertNoOp("resetLayout repeat") { prefs.resetLayout() }

        assertChangesOnce("backdropOpacity -> clamp low") { prefs.backdropOpacity = 0.0 }
        assertNoOp("backdropOpacity repeat lowerBound") { prefs.backdropOpacity = AppPreferences.backdropOpacityRange.lowerBound }
        assertChangesOnce("backdropOpacity -> clamp high") { prefs.backdropOpacity = 5.0 }
        assertNoOp("backdropOpacity repeat upperBound") { prefs.backdropOpacity = AppPreferences.backdropOpacityRange.upperBound }

        assertChangesOnce("lensRimFade -> 0") { prefs.lensRimFade = 0 }
        assertNoOp("lensRimFade repeat -0.0") { prefs.lensRimFade = -0.0 }
        assertNoOp("lensRimFade repeat below 0") { prefs.lensRimFade = -1.0 }
        assertChangesOnce("lensRimFade -> clamp high") { prefs.lensRimFade = 5.0 }
        assertNoOp("lensRimFade repeat upperBound") { prefs.lensRimFade = AppPreferences.lensRimFadeRange.upperBound }

        assertChangesOnce("lensTilt -> 0") { prefs.lensTilt = 0 }
        assertNoOp("lensTilt repeat -0.0") { prefs.lensTilt = -0.0 }
        assertNoOp("lensTilt repeat -inf") { prefs.lensTilt = -.infinity }
        assertChangesOnce("lensTilt -> clamp high") { prefs.lensTilt = 120 }
        assertNoOp("lensTilt repeat upperBound") { prefs.lensTilt = AppPreferences.lensTiltRange.upperBound }

        assertChangesOnce("lensEllipseAuto -> false") { prefs.lensEllipseAuto = false }
        assertNoOp("lensEllipseAuto repeat false") { prefs.lensEllipseAuto = false }

        assertChangesOnce("lensEllipseRatio -> clamp low") { prefs.lensEllipseRatio = 0.1 }
        assertNoOp("lensEllipseRatio repeat lowerBound") { prefs.lensEllipseRatio = AppPreferences.lensEllipseRange.lowerBound }
        assertChangesOnce("lensEllipseRatio -> clamp high") { prefs.lensEllipseRatio = 9.0 }
        assertNoOp("lensEllipseRatio repeat upperBound") { prefs.lensEllipseRatio = AppPreferences.lensEllipseRange.upperBound }

        assertChangesOnce("resetLens after changes") { prefs.resetLens() }
        assertNoOp("resetLens repeat") { prefs.resetLens() }
    }

    // MARK: - 4. resetLayout preserves iconRadius auto-tracking & repairs corrupt layout/lens storage

    func test_resetLayout_clearsExplicitIconRadiusEvenWhenEqualToDefault_andRepairsCorruptValues() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // Explicitly persist iconRadius equal to defaultIconRadius (e.g., moved away then back to default).
        let initialDefaultRadius = prefs.defaultIconRadius
        prefs.iconRadius = initialDefaultRadius + 10
        prefs.iconRadius = initialDefaultRadius
        XCTAssertNotNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))

        // While explicitly persisted, changing haloDiameter does NOT auto-track defaultIconRadius.
        prefs.haloDiameter = 440
        XCTAssertEqual(prefs.iconRadius, initialDefaultRadius, accuracy: 0.001)
        XCTAssertNotEqual(prefs.iconRadius, prefs.defaultIconRadius)

        // Reset back to default diameter, then persist explicit iconRadius == defaultIconRadius directly.
        prefs.resetLayout()
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))
        defaults.set(Double(prefs.defaultIconRadius), forKey: AppPreferences.Keys.iconRadius)
        XCTAssertNotNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))

        // resetLayout() MUST NOT skip when Keys.iconRadius is explicitly persisted even at defaultIconRadius.
        let beforeResetWill = willChangeCount
        let beforeResetWrites = defaultsWriteCounter.value
        prefs.resetLayout()
        XCTAssertEqual(willChangeCount, beforeResetWill + 1)
        XCTAssertGreaterThan(defaultsWriteCounter.value, beforeResetWrites)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.iconRadius))

        // After resetLayout(), changing haloDiameter resumes auto-tracking defaultIconRadius.
        prefs.haloDiameter = 440
        XCTAssertEqual(prefs.iconRadius, prefs.defaultIconRadius, accuracy: 0.001)
        prefs.resetLayout()

        // Helper for verifying corrupt layout & lens repair.
        func assertRepairs(
            _ label: String,
            corrupt: () -> Void,
            repair: () -> Void,
            verify: () -> Bool,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            corrupt()
            let beforeWill = willChangeCount
            let beforeWrites = defaultsWriteCounter.value
            repair()
            XCTAssertEqual(willChangeCount, beforeWill + 1, "\(label) must emit 1 when repairing corrupt storage", file: file, line: line)
            XCTAssertGreaterThan(defaultsWriteCounter.value, beforeWrites, "\(label) must write when repairing corrupt storage", file: file, line: line)
            XCTAssertTrue(verify(), "\(label) storage was not repaired", file: file, line: line)
        }

        let badNumbers: [Any] = [Double.nan, Double.infinity, -Double.infinity, -1.0, "bogus", true]

        // Clear key before injecting corrupt value so CFPreferences does not skip
        // overwriting NSNumber(1.0) with CFBoolean(true) due to NSNumber equality.
        func injectCorrupt(_ value: Any, forKey key: String) {
            defaults.removeObject(forKey: key)
            defaults.set(value, forKey: key)
        }

        // Layout setters repair corrupt storage even when setting the default value.
        for bad in badNumbers {
            assertRepairs(
                "haloDiameter setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.haloDiameter) },
                repair: { prefs.haloDiameter = AppPreferences.defaultHaloDiameter },
                verify: { prefs.hasPersistedDouble(Double(AppPreferences.defaultHaloDiameter), forKey: AppPreferences.Keys.haloDiameter) }
            )
            assertRepairs(
                "iconSize setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.iconSize) },
                repair: { prefs.iconSize = AppPreferences.defaultIconSize },
                verify: { prefs.hasPersistedDouble(Double(AppPreferences.defaultIconSize), forKey: AppPreferences.Keys.iconSize) }
            )
            assertRepairs(
                "iconRadius setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.iconRadius) },
                repair: { prefs.iconRadius = prefs.defaultIconRadius },
                verify: { prefs.hasPersistedDouble(Double(prefs.defaultIconRadius), forKey: AppPreferences.Keys.iconRadius) }
            )
            assertRepairs(
                "panelScale setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.panelScale) },
                repair: { prefs.panelScale = 1.0 },
                verify: { prefs.hasPersistedDouble(1.0, forKey: AppPreferences.Keys.panelScale) }
            )
            assertRepairs(
                "backdropOpacity setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.backdropOpacity) },
                repair: { prefs.backdropOpacity = AppPreferences.backdropOpacityDefault },
                verify: { prefs.hasPersistedDouble(AppPreferences.backdropOpacityDefault, forKey: AppPreferences.Keys.backdropOpacity) }
            )
            assertRepairs(
                "lensRimFade setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.lensRimFade) },
                repair: { prefs.lensRimFade = AppPreferences.lensRimFadeDefault },
                verify: { prefs.hasPersistedDouble(Double(AppPreferences.lensRimFadeDefault), forKey: AppPreferences.Keys.lensRimFade) }
            )
            assertRepairs(
                "lensTilt setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.lensTilt) },
                repair: { prefs.lensTilt = AppPreferences.lensTiltDefault },
                verify: { prefs.hasPersistedDouble(Double(AppPreferences.lensTiltDefault), forKey: AppPreferences.Keys.lensTilt) }
            )
            assertRepairs(
                "lensEllipseRatio setter repairs \(bad)",
                corrupt: { injectCorrupt(bad, forKey: AppPreferences.Keys.lensEllipse) },
                repair: { prefs.lensEllipseRatio = AppPreferences.lensEllipseDefault },
                verify: { prefs.hasPersistedDouble(Double(AppPreferences.lensEllipseDefault), forKey: AppPreferences.Keys.lensEllipse) }
            )
        }

        // lensEllipseAuto setter repairs non-CFBoolean values ("maybe", Int(2), Int(1)).
        for badBool in ["maybe" as Any, 2 as Any, 1 as Any] {
            assertRepairs(
                "lensEllipseAuto setter repairs \(badBool)",
                corrupt: { injectCorrupt(badBool, forKey: AppPreferences.Keys.lensEllipseAuto) },
                repair: { prefs.lensEllipseAuto = true },
                verify: { prefs.hasPersistedBool(true, forKey: AppPreferences.Keys.lensEllipseAuto) }
            )
        }

        // resetLayout() repairs corrupt values on any of the 4 layout keys.
        prefs.resetLayout()
        for (name, key) in [
            ("haloDiameter", AppPreferences.Keys.haloDiameter),
            ("iconSize", AppPreferences.Keys.iconSize),
            ("iconRadius", AppPreferences.Keys.iconRadius),
            ("panelScale", AppPreferences.Keys.panelScale),
        ] {
            for bad in [Double.nan as Any, "bogus" as Any, true as Any] {
                assertRepairs(
                    "resetLayout repairs corrupt \(name) \(bad)",
                    corrupt: { defaults.set(bad, forKey: key) },
                    repair: { prefs.resetLayout() },
                    verify: {
                        defaults.object(forKey: AppPreferences.Keys.haloDiameter) == nil
                            && defaults.object(forKey: AppPreferences.Keys.iconSize) == nil
                            && defaults.object(forKey: AppPreferences.Keys.iconRadius) == nil
                            && prefs.hasPersistedDouble(1.0, forKey: AppPreferences.Keys.panelScale)
                    }
                )
            }
        }

        // resetLens() repairs corrupt values on any of the 4 lens keys.
        prefs.resetLens()
        for (name, key, bad) in [
            ("lensTilt", AppPreferences.Keys.lensTilt, Double.nan as Any),
            ("lensTilt string", AppPreferences.Keys.lensTilt, "bogus" as Any),
            ("lensEllipseAuto string", AppPreferences.Keys.lensEllipseAuto, "maybe" as Any),
            ("lensEllipseAuto int", AppPreferences.Keys.lensEllipseAuto, 2 as Any),
            ("lensEllipseRatio inf", AppPreferences.Keys.lensEllipse, Double.infinity as Any),
            ("lensRimFade -1", AppPreferences.Keys.lensRimFade, -1.0 as Any),
        ] {
            assertRepairs(
                "resetLens repairs corrupt \(name)",
                corrupt: { defaults.set(bad, forKey: key) },
                repair: { prefs.resetLens() },
                verify: {
                    prefs.hasPersistedDouble(Double(AppPreferences.lensTiltDefault), forKey: AppPreferences.Keys.lensTilt)
                        && prefs.hasPersistedBool(true, forKey: AppPreferences.Keys.lensEllipseAuto)
                        && prefs.hasPersistedDouble(Double(AppPreferences.lensEllipseDefault), forKey: AppPreferences.Keys.lensEllipse)
                        && prefs.hasPersistedDouble(Double(AppPreferences.lensRimFadeDefault), forKey: AppPreferences.Keys.lensRimFade)
                }
            )
        }
    }

    // MARK: - 5. onboardingShown tracks persisted state, external writes, and clean reset

    func test_onboardingShown_tracksPersistedStateExternalWritesAndResetCleanly() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)

        var willChangeCount = 0
        let willChangeToken = prefs.objectWillChange.sink { willChangeCount += 1 }
        let defaultsWriteCounter = WriteCounter()
        let defaultsObserver = observeDefaultsWrites(on: defaults, counter: defaultsWriteCounter)
        defer {
            willChangeToken.cancel()
            NotificationCenter.default.removeObserver(defaultsObserver)
        }

        // Fresh state: onboardingShown is false and key is absent.
        XCTAssertFalse(prefs.onboardingShown)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.onboardingShown))

        // External write (e.g. OnboardingOverlay writing directly to UserDefaults) flips state and emits objectWillChange.
        defaults.set(true, forKey: AppPreferences.Keys.onboardingShown)
        XCTAssertTrue(prefs.onboardingShown)
        XCTAssertEqual(willChangeCount, 1)

        // resetOnboarding() flips onboardingShown to false, removes the key (nil, not false), and emits once.
        let beforeResetWill = willChangeCount
        let beforeResetWrites = defaultsWriteCounter.value
        prefs.resetOnboarding()
        XCTAssertFalse(prefs.onboardingShown)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.onboardingShown))
        XCTAssertEqual(willChangeCount, beforeResetWill + 1)
        XCTAssertGreaterThan(defaultsWriteCounter.value, beforeResetWrites)

        // Second resetOnboarding() is a strict 0-emit / 0-write no-op.
        let afterResetWill = willChangeCount
        let afterResetWrites = defaultsWriteCounter.value
        prefs.resetOnboarding()
        XCTAssertFalse(prefs.onboardingShown)
        XCTAssertNil(defaults.object(forKey: AppPreferences.Keys.onboardingShown))
        XCTAssertEqual(willChangeCount, afterResetWill)
        XCTAssertEqual(defaultsWriteCounter.value, afterResetWrites)
    }
}
