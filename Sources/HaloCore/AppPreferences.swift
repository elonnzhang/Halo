import Foundation
import CoreGraphics

public enum SummonPosition: String, Codable, Sendable, CaseIterable {
    case mouse
    case center
}

/// Light / dark / system-follow appearance preference. `system` mirrors the
/// macOS system setting (no override); `light` and `dark` force aqua /
/// darkAqua respectively. Applied at the `NSApp.appearance` level so every
/// window that doesn't override picks it up — Settings, Pin picker, alerts.
/// The Halo wheel and Welcome overlay remain pinned to `.darkAqua` (branded
/// HUD surfaces that don't follow this knob; see `HaloWindow.init` /
/// `WelcomeWindowController.present`).
public enum AppearanceMode: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark
}

/// Bitmask of supported hotkey modifiers, mirroring NSEvent.ModifierFlags / Carbon.
public struct HotkeyModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let command: HotkeyModifiers = .init(rawValue: 1 << 0)
    public static let option:  HotkeyModifiers = .init(rawValue: 1 << 1)
    public static let control: HotkeyModifiers = .init(rawValue: 1 << 2)
    public static let shift:   HotkeyModifiers = .init(rawValue: 1 << 3)
    public static let allValid: HotkeyModifiers = [.command, .option, .control, .shift]

    /// Strips unknown/high bits and falls back when no supported modifier remains.
    public func sanitized(fallback: HotkeyModifiers = [.command, .option]) -> HotkeyModifiers {
        let masked = intersection(.allValid)
        return masked.isEmpty ? fallback : masked
    }

    /// Translate this set into Carbon's modifier mask.
    public var carbonMask: UInt32 {
        var m: UInt32 = 0
        if contains(.command) { m |= 1 << 8 }   // cmdKey
        if contains(.option)  { m |= 1 << 11 }  // optionKey
        if contains(.control) { m |= 1 << 12 }  // controlKey
        if contains(.shift)   { m |= 1 << 9 }   // shiftKey
        return m
    }

    /// Display label, ⌘⌥⌃⇧-style.
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option)  { s += "⌥" }
        if contains(.shift)   { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// All user-tunable knobs, persisted in UserDefaults. ObservableObject so
/// SwiftUI views in HaloUI / HaloApp can bind directly.
///
/// All mutation goes through this single object so the AppDelegate can
/// react via `objectWillChange` and trigger a slot refresh.
@MainActor
public final class AppPreferences: ObservableObject {
    public static let shared = AppPreferences()

    internal enum Keys {
        static let slotCount       = "halo.prefs.slotCount"
        static let profile         = "halo.prefs.frequencyProfile"
        static let summonPosition  = "halo.prefs.summonPosition"
        static let pinnedSlots     = "halo.prefs.pinnedSlots.v1"
        static let overflowPins    = "halo.prefs.overflowPins.v1"
        static let identityOver    = "halo.prefs.identityOverride.v1"
        static let hotkeyKeyCode   = "halo.prefs.hotkey.keyCode"
        static let hotkeyMods      = "halo.prefs.hotkey.mods"
        static let cmdHoldDuration = "halo.prefs.cmdHoldDuration"
        static let cmdDoubleTapGap = "halo.prefs.cmdDoubleTapGap"
        static let autostart       = "halo.prefs.autostart"
        static let languageOverride = "halo.prefs.languageOverride"
        // Storage key keeps its legacy `hudDiameter` suffix so v1.0 user
        // prefs continue to load after the rename.
        static let haloDiameter    = "halo.prefs.layout.hudDiameter"
        static let iconSize        = "halo.prefs.layout.iconSize"
        static let iconRadius      = "halo.prefs.layout.iconRadius"
        static let panelScale      = "halo.prefs.layout.panelScale"
        static let scrollToSwitch  = "halo.prefs.scrollToSwitch"
        static let numberKeyCommit = "halo.prefs.numberKeyCommit"
        static let highlightFront  = "halo.prefs.highlightFrontmostOnSummon"
        static let doubleTapTrigger = "halo.prefs.doubleTapTrigger"
        static let whitelist       = "halo.prefs.whitelist.v1"
        static let soundEffects    = "halo.prefs.soundEffectsEnabled"
        static let hapticFeedback  = "halo.prefs.hapticFeedbackEnabled"
        static let directionalBeam = "halo.prefs.directionalBeamEnabled"
        static let alwaysShowSlotLabels = "halo.prefs.alwaysShowSlotLabels"
        static let largeSlotNumbers     = "halo.prefs.largeSlotNumbers"
        static let highContrastWheel    = "halo.prefs.highContrastWheel"
        static let presenterMode        = "halo.prefs.presenterModeEnabled"
        static let actionBindings  = "halo.prefs.actionBindings.v1"
        static let appearanceMode  = "halo.prefs.appearanceMode"
        static let onboardingShown = "halo.onboarding.shown"
        static let showAllProfile  = "halo.prefs.showAllProfile"
        static let lensTilt        = "halo.prefs.allNew.tilt"
        static let lensEllipseAuto = "halo.prefs.allNew.ellipseAuto"
        static let lensEllipse     = "halo.prefs.allNew.ellipseRatio"
        static let lensRimFade     = "halo.prefs.allNew.rimFade"
        static let backdropOpacity = "halo.prefs.backdropOpacity"
        // Multi-profile — owns pins / overflow / identity overrides.
        // As of v1.3.0 the three legacy keys above are only touched
        // by `migrateLegacyKeysIntoDefaultProfile()`, which exists
        // exclusively for direct v1.0 → v1.3.0 upgrades that never saw
        // the v1.1.2 multi-profile schema. The projection getters
        // (`pinnedBundleIDs`, `overflowPinnedBundleIDs`,
        // `identityOverride(for:)`) read from the active profile only.
        static let profilesV1      = "halo.prefs.profiles.v1"
        static let activeProfile   = "halo.prefs.activeProfileID"
        static let autoSwitchProfile = "halo.prefs.autoSwitchProfile"
        // v1.3.0 frequency-per-profile migration sentinel. Set once
        // after the legacy global `Keys.profile` value has been
        // backfilled into every existing profile's `frequencyProfile`
        // field; prevents subsequent launches from re-overwriting the
        // user's per-profile choices.
        static let profilesFrequencyMigrated = "halo.prefs.profilesFrequencyMigrated.v1"
        // One-shot sentinel for seeding/upgrading the live open-Dock-apps
        // Default preset without clobbering existing user pins.
        static let dockDefaultPresetSeeded = "halo.prefs.dockDefaultPresetSeeded.v1"
    }

    internal let defaults: UserDefaults

    internal struct ProfilesDefaultsSnapshot: Equatable {
        var profilesData: Data?
        var activeProfileID: String?
    }

    internal enum LayoutRawValueSnapshot: Equatable {
        case absent
        case number(UInt64)
    }

    internal struct ExternalScalarSnapshot: Equatable {
        var summonPosition: SummonPosition
        var summonHotkeyKeyCode: UInt32
        var summonHotkeyModifiers: HotkeyModifiers
        var cmdHoldDuration: TimeInterval
        var cmdDoubleTapGap: TimeInterval
        var autostart: Bool
        var appLanguageOverride: String?
        var doubleTapTrigger: DoubleTapTrigger
        var scrollToSwitch: Bool
        var numberKeyCommit: Bool
        var highlightFrontmostOnSummon: Bool
        var soundEffectsEnabled: Bool
        var hapticFeedbackEnabled: Bool
        var directionalBeamEnabled: Bool
        var alwaysShowSlotLabels: Bool
        var largeSlotNumbers: Bool
        var highContrastWheel: Bool
        var presenterModeEnabled: Bool
        var showAllProfile: Bool
        var appearanceMode: AppearanceMode
        var autoSwitchProfileEnabled: Bool
        var backdropOpacity: Double
        var lensTilt: CGFloat
        var lensEllipseAuto: Bool
        var lensEllipseRatio: CGFloat
        var lensRimFade: CGFloat
        var onboardingShown: Bool
    }

    // MARK: - Multi-profile backing storage

    internal var _profiles: [BindingProfile] = []
    internal var _activeProfileID: UUID = UUID()
    internal var _profilesLoaded = false
    internal var _profilesDefaultsSnapshot: ProfilesDefaultsSnapshot?
    /// In-memory action bindings cache. Action settings views query bindings
    /// during frequent SwiftUI body recomputations; decoding the same
    /// UserDefaults blob for every row adds avoidable main-actor work.
    internal var _actionMapCache: [String: [HaloAction]]?
    internal var _actionMapDefaultsSnapshot: Data?
    /// In-memory whitelist cache so `isHaloSuppressed(forFrontmost:)` stays O(1)
    /// on the hotkey / double-tap hot path without decoding UserDefaults JSON.
    internal var _whitelistCache: (ordered: [String], set: Set<String>)?
    internal var _whitelistDefaultsSnapshot: Data?
    /// In-memory write-through caches for layout UserDefaults keys read heavily
    /// during 60 Hz pointer polling and RadialView hover recomputations.
    internal var _haloDiameterCache: CGFloat?
    internal var _iconSizeCache: CGFloat?
    internal var _iconRadiusRawCache: CGFloat?
    internal var _panelScaleCache: CGFloat?
    internal var _haloDiameterSnapshot: LayoutRawValueSnapshot = .absent
    internal var _iconSizeSnapshot: LayoutRawValueSnapshot = .absent
    internal var _iconRadiusSnapshot: LayoutRawValueSnapshot = .absent
    internal var _panelScaleSnapshot: LayoutRawValueSnapshot = .absent
    internal var _externalScalarSnapshot: ExternalScalarSnapshot?
    internal var _internalWriteDepth = 0
    nonisolated(unsafe) private var _defaultsObserver: NSObjectProtocol?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        registerDefaults()
        if defaults.data(forKey: Keys.profilesV1) == nil {
            migrateLegacyKeysIntoDefaultProfile()
        }
        migrateFrequencyIntoProfilesIfNeeded()
        migrateDockDefaultPresetIfNeeded()
        refreshLayoutSnapshots()
        _whitelistDefaultsSnapshot = defaults.data(forKey: Keys.whitelist)
        _actionMapDefaultsSnapshot = defaults.data(forKey: Keys.actionBindings)
        _profilesDefaultsSnapshot = currentProfilesDefaultsSnapshot()
        _externalScalarSnapshot = captureExternalScalarSnapshot()
        _defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.invalidateCachesIfExternal()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.invalidateCachesIfExternal()
                }
            }
        }
    }

    deinit {
        if let observer = _defaultsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    internal func withInternalDefaultsWrite(_ body: () -> Void) {
        _internalWriteDepth += 1
        defer {
            _internalWriteDepth -= 1
            if _internalWriteDepth == 0 {
                _externalScalarSnapshot = captureExternalScalarSnapshot()
            }
        }
        body()
    }

    internal func invalidateLayoutCaches() {
        _haloDiameterCache = nil
        _iconSizeCache = nil
        _iconRadiusRawCache = nil
        _panelScaleCache = nil
    }

    internal func refreshLayoutSnapshots() {
        _haloDiameterSnapshot = readLayoutRaw(forKey: Keys.haloDiameter).snapshot
        _iconSizeSnapshot = readLayoutRaw(forKey: Keys.iconSize).snapshot
        _iconRadiusSnapshot = readLayoutRaw(forKey: Keys.iconRadius).snapshot
        _panelScaleSnapshot = readLayoutRaw(forKey: Keys.panelScale).snapshot
    }

    internal func captureExternalScalarSnapshot() -> ExternalScalarSnapshot {
        let hotkey = summonHotkey
        return ExternalScalarSnapshot(
            summonPosition: summonPosition,
            summonHotkeyKeyCode: hotkey.keyCode,
            summonHotkeyModifiers: hotkey.modifiers,
            cmdHoldDuration: cmdHoldDuration,
            cmdDoubleTapGap: cmdDoubleTapGap,
            autostart: autostart,
            appLanguageOverride: appLanguageOverride,
            doubleTapTrigger: doubleTapTrigger,
            scrollToSwitch: scrollToSwitch,
            numberKeyCommit: numberKeyCommit,
            highlightFrontmostOnSummon: highlightFrontmostOnSummon,
            soundEffectsEnabled: soundEffectsEnabled,
            hapticFeedbackEnabled: hapticFeedbackEnabled,
            directionalBeamEnabled: directionalBeamEnabled,
            alwaysShowSlotLabels: alwaysShowSlotLabels,
            largeSlotNumbers: largeSlotNumbers,
            highContrastWheel: highContrastWheel,
            presenterModeEnabled: presenterModeEnabled,
            showAllProfile: showAllProfile,
            appearanceMode: appearanceMode,
            autoSwitchProfileEnabled: autoSwitchProfileEnabled,
            backdropOpacity: backdropOpacity,
            lensTilt: lensTilt,
            lensEllipseAuto: lensEllipseAuto,
            lensEllipseRatio: lensEllipseRatio,
            lensRimFade: lensRimFade,
            onboardingShown: onboardingShown
        )
    }

    private func invalidateCachesIfExternal() {
        guard _internalWriteDepth == 0 else { return }

        var didInvalidate = false

        let nextHaloDiameter = readLayoutRaw(forKey: Keys.haloDiameter).snapshot
        if nextHaloDiameter != _haloDiameterSnapshot {
            _haloDiameterCache = nil
            _haloDiameterSnapshot = nextHaloDiameter
            didInvalidate = true
        }
        let nextIconSize = readLayoutRaw(forKey: Keys.iconSize).snapshot
        if nextIconSize != _iconSizeSnapshot {
            _iconSizeCache = nil
            _iconSizeSnapshot = nextIconSize
            didInvalidate = true
        }
        let nextIconRadius = readLayoutRaw(forKey: Keys.iconRadius).snapshot
        if nextIconRadius != _iconRadiusSnapshot {
            _iconRadiusRawCache = nil
            _iconRadiusSnapshot = nextIconRadius
            didInvalidate = true
        }
        let nextPanelScale = readLayoutRaw(forKey: Keys.panelScale).snapshot
        if nextPanelScale != _panelScaleSnapshot {
            _panelScaleCache = nil
            _panelScaleSnapshot = nextPanelScale
            didInvalidate = true
        }

        let nextWhitelist = defaults.data(forKey: Keys.whitelist)
        if nextWhitelist != _whitelistDefaultsSnapshot {
            _whitelistCache = nil
            _whitelistDefaultsSnapshot = nextWhitelist
            didInvalidate = true
        }

        let nextActionMap = defaults.data(forKey: Keys.actionBindings)
        if nextActionMap != _actionMapDefaultsSnapshot {
            _actionMapCache = nil
            _actionMapDefaultsSnapshot = nextActionMap
            didInvalidate = true
        }

        let nextProfiles = currentProfilesDefaultsSnapshot()
        if nextProfiles != _profilesDefaultsSnapshot {
            _profilesLoaded = false
            _profilesDefaultsSnapshot = nextProfiles
            didInvalidate = true
        }

        let nextScalars = captureExternalScalarSnapshot()
        if nextScalars != _externalScalarSnapshot {
            _externalScalarSnapshot = nextScalars
            didInvalidate = true
        }

        if didInvalidate {
            objectWillChange.send()
        }
    }

    private func registerDefaults() {
        defaults.register(defaults: [
            Keys.slotCount: 8,
            Keys.profile: FrequencyProfile.balanced.rawValue,
            Keys.summonPosition: SummonPosition.mouse.rawValue,
            Keys.hotkeyKeyCode: 49,                                    // Space
            Keys.hotkeyMods: Int(HotkeyModifiers([.command, .option]).rawValue),
            Keys.cmdHoldDuration: 1.5,
            Keys.cmdDoubleTapGap: 0.30,
            Keys.autostart: false,
            Keys.panelScale: 1.0,
            Keys.scrollToSwitch: true,
            Keys.numberKeyCommit: true,
            Keys.highlightFront: true,
            Keys.doubleTapTrigger: DoubleTapTrigger.command.rawValue,
            Keys.soundEffects: true,
            Keys.hapticFeedback: true,
            Keys.directionalBeam: true,
            Keys.alwaysShowSlotLabels: false,
            Keys.largeSlotNumbers: false,
            Keys.highContrastWheel: false,
            Keys.presenterMode: false,
            Keys.appearanceMode: AppearanceMode.system.rawValue,
            Keys.showAllProfile: false,
            Keys.autoSwitchProfile: true,
            Keys.lensTilt: Double(Self.lensTiltDefault),
            Keys.lensEllipseAuto: true,
            Keys.lensEllipse: Double(Self.lensEllipseDefault),
            Keys.lensRimFade: Double(Self.lensRimFadeDefault),
            Keys.backdropOpacity: Self.backdropOpacityDefault,
        ])
    }

    // MARK: - Type-safe numeric UserDefaults readers

    internal func readNumericDouble(forKey key: String) -> Double? {
        guard let raw = defaults.object(forKey: key) else { return nil }
        if let number = raw as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.doubleValue
        }
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
            return value
        }
        return nil
    }

    internal func readNumericInt(forKey key: String) -> Int? {
        guard let raw = defaults.object(forKey: key) else { return nil }
        if let number = raw as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite
            else { return nil }
            return Int(exactly: number)
        }
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return Int(trimmed)
        }
        return nil
    }

    internal func hasPersistedBool(_ expected: Bool, forKey key: String) -> Bool {
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID()
        else { return false }
        return number.boolValue == expected
    }

    internal func hasPersistedDouble(_ expected: Double, forKey key: String) -> Bool {
        guard let existing = readNumericDouble(forKey: key) else { return false }
        return Self.canonicalDoubleBitPattern(existing) == Self.canonicalDoubleBitPattern(expected)
    }

    internal func writeBoolDefault(_ value: Bool, forKey key: String) {
        withInternalDefaultsWrite {
            // NSNumber(0/1) compares equal to CFBoolean(false/true) in CFPreferences,
            // so remove a non-boolean NSNumber first to ensure storage type repair.
            if let existing = defaults.object(forKey: key) as? NSNumber,
               CFGetTypeID(existing) != CFBooleanGetTypeID() {
                defaults.removeObject(forKey: key)
            }
            defaults.set(value, forKey: key)
        }
    }

    internal func writeNumericDefault(_ value: Double, forKey key: String) {
        withInternalDefaultsWrite {
            // CFBoolean(false/true) compares equal to NSNumber(0/1) in CFPreferences,
            // so remove a stray boolean first to ensure storage type repair.
            if let existing = defaults.object(forKey: key) as? NSNumber,
               CFGetTypeID(existing) == CFBooleanGetTypeID() {
                defaults.removeObject(forKey: key)
            }
            defaults.set(value, forKey: key)
        }
    }

    internal func writeNumericDefault(_ value: Int, forKey key: String) {
        withInternalDefaultsWrite {
            if let existing = defaults.object(forKey: key) as? NSNumber,
               CFGetTypeID(existing) == CFBooleanGetTypeID() {
                defaults.removeObject(forKey: key)
            }
            defaults.set(value, forKey: key)
        }
    }

    private func hasExplicitAppleLanguagesOverride() -> Bool {
        if defaults === UserDefaults.standard,
           let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            return defaults.persistentDomain(forName: bundleID)?["AppleLanguages"] != nil
        }
        guard let current = defaults.object(forKey: "AppleLanguages") else {
            return false
        }
        if let argValue = defaults.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"] {
            return !(current as AnyObject).isEqual(argValue)
        }
        if let globalValue = CFPreferencesCopyAppValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication) {
            return !(current as AnyObject).isEqual(globalValue)
        }
        return true
    }

    private func hasMatchingAppleLanguagesOverride(_ expected: [String]) -> Bool {
        if defaults === UserDefaults.standard,
           let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            return (defaults.persistentDomain(forName: bundleID)?["AppleLanguages"] as? [String]) == expected
        }
        return (defaults.array(forKey: "AppleLanguages") as? [String]) == expected
    }

    // MARK: - General settings

    public var summonPosition: SummonPosition {
        get {
            let raw = defaults.string(forKey: Keys.summonPosition) ?? SummonPosition.mouse.rawValue
            return SummonPosition(rawValue: raw) ?? .mouse
        }
        set {
            guard (defaults.object(forKey: Keys.summonPosition) as? String) != newValue.rawValue else {
                return
            }
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(newValue.rawValue, forKey: Keys.summonPosition)
            }
        }
    }

    private static let defaultSummonHotkeyKeyCode: UInt32 = 49
    private static let defaultSummonHotkeyModifiers: HotkeyModifiers = [.command, .option]

    public var hotkeyKeyCode: UInt32 {
        get {
            guard let stored = readNumericInt(forKey: Keys.hotkeyKeyCode),
                  let raw = UInt32(exactly: stored),
                  KeyboardShortcut.isValidSummonKeyCode(raw)
            else { return 49 }
            return raw
        }
        set {
            let sanitized = KeyboardShortcut.isValidSummonKeyCode(newValue) ? newValue : 49
            guard readNumericInt(forKey: Keys.hotkeyKeyCode) != Int(sanitized) else {
                return
            }
            objectWillChange.send()
            writeNumericDefault(Int(sanitized), forKey: Keys.hotkeyKeyCode)
        }
    }

    public var hotkeyModifiers: HotkeyModifiers {
        get {
            guard let stored = readNumericInt(forKey: Keys.hotkeyMods),
                  let raw = UInt32(exactly: stored)
            else {
                return [.command, .option]
            }
            return HotkeyModifiers(rawValue: raw).sanitized()
        }
        set {
            let sanitized = newValue.sanitized()
            guard readNumericInt(forKey: Keys.hotkeyMods) != Int(sanitized.rawValue) else {
                return
            }
            objectWillChange.send()
            writeNumericDefault(Int(sanitized.rawValue), forKey: Keys.hotkeyMods)
        }
    }

    /// Combination-validated summon hotkey pair. Falls back to the canonical
    /// default (`⌥⌘Space`) when persisted values form an unsafe combination
    /// (for example `(49, [.shift])` or `(0, [.shift])`).
    public var summonHotkey: (keyCode: UInt32, modifiers: HotkeyModifiers) {
        let keyCode = hotkeyKeyCode
        let modifiers = hotkeyModifiers
        if let rawKeyCode = UInt16(exactly: keyCode),
           KeyboardShortcut.isAcceptableSummonHotkey(keyCode: rawKeyCode, modifiers: modifiers) {
            return (keyCode, modifiers)
        }
        return (Self.defaultSummonHotkeyKeyCode, Self.defaultSummonHotkeyModifiers)
    }

    /// Atomically validates and persists both summon hotkey keys with at most
    /// one `objectWillChange` emission. Unacceptable combinations fall back to
    /// the canonical default (`⌥⌘Space`). Strictly no-ops when the raw
    /// persisted defaults already match the resolved pair, while still
    /// repairing corrupt stored values such as `(49, [.shift])`.
    public func setSummonHotkey(keyCode: UInt32, modifiers: HotkeyModifiers) {
        let maskedModifiers = modifiers.intersection(.allValid)
        let resolvedKeyCode: UInt32
        let resolvedModifiers: HotkeyModifiers
        if let rawKeyCode = UInt16(exactly: keyCode),
           KeyboardShortcut.isAcceptableSummonHotkey(keyCode: rawKeyCode, modifiers: maskedModifiers) {
            resolvedKeyCode = keyCode
            resolvedModifiers = maskedModifiers
        } else {
            resolvedKeyCode = Self.defaultSummonHotkeyKeyCode
            resolvedModifiers = Self.defaultSummonHotkeyModifiers
        }

        let persistedKeyCode = readNumericInt(forKey: Keys.hotkeyKeyCode)
        let persistedMods = readNumericInt(forKey: Keys.hotkeyMods)
        if persistedKeyCode == Int(resolvedKeyCode)
            && persistedMods == Int(resolvedModifiers.rawValue) {
            return
        }

        objectWillChange.send()
        withInternalDefaultsWrite {
            writeNumericDefault(Int(resolvedKeyCode), forKey: Keys.hotkeyKeyCode)
            writeNumericDefault(Int(resolvedModifiers.rawValue), forKey: Keys.hotkeyMods)
        }
    }

    /// How long the user must hold ⌘ alone before Halo is summoned. Clamped
    /// to [0.5, 3.0] seconds so the second-hotkey can never be instant (which
    /// would fight with system ⌘ chords) or unreasonably long.
    ///
    /// Retained for migration; the active second-trigger gesture is now
    /// `cmdDoubleTapGap`. Reading this lets old plists carry their stored
    /// value forward without surfacing it in UI.
    public var cmdHoldDuration: TimeInterval {
        get {
            guard let raw = readNumericDouble(forKey: Keys.cmdHoldDuration) else {
                return 1.5
            }
            let value = raw == 0 ? 1.5 : raw
            return Self.sanitized(value, default: 1.5, range: 0.5...3.0)
        }
        set {
            let clamped = Self.sanitized(newValue, default: 1.5, range: 0.5...3.0)
            guard !hasPersistedDouble(clamped, forKey: Keys.cmdHoldDuration) else {
                return
            }
            objectWillChange.send()
            writeNumericDefault(clamped, forKey: Keys.cmdHoldDuration)
        }
    }

    /// Maximum allowed delay between releasing ⌘ after the first tap and
    /// pressing it again to register a double-tap. Clamped to [0.15, 0.50]
    /// seconds — tight enough that ⌘+c → ⌘+v in rapid succession only
    /// triggers if both presses are pure (no other key in between) AND
    /// happen within the window.
    public var cmdDoubleTapGap: TimeInterval {
        get {
            guard let raw = readNumericDouble(forKey: Keys.cmdDoubleTapGap) else {
                return 0.30
            }
            let value = raw == 0 ? 0.30 : raw
            return Self.sanitized(value, default: 0.30, range: 0.15...0.50)
        }
        set {
            let clamped = Self.sanitized(newValue, default: 0.30, range: 0.15...0.50)
            guard !hasPersistedDouble(clamped, forKey: Keys.cmdDoubleTapGap) else {
                return
            }
            objectWillChange.send()
            writeNumericDefault(clamped, forKey: Keys.cmdDoubleTapGap)
        }
    }

    /// User-facing language override. `nil` means follow the system locale.
    /// Writing also mirrors into `AppleLanguages` so the override survives
    /// across launches and is picked up by SwiftUI / Foundation localization.
    /// Takes effect on next launch — SwiftUI's `Text("key")` resolves at view
    /// build time against `Bundle.main`'s current localization, which only
    /// re-evaluates after process restart.
    public var appLanguageOverride: String? {
        get {
            guard let raw = defaults.string(forKey: Keys.languageOverride) else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        set {
            let trimmed: String? = {
                guard let candidate = newValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !candidate.isEmpty
                else { return nil }
                return candidate
            }()

            if let trimmed {
                if (defaults.object(forKey: Keys.languageOverride) as? String) == trimmed,
                   hasMatchingAppleLanguagesOverride([trimmed]) {
                    return
                }
            } else {
                if defaults.object(forKey: Keys.languageOverride) == nil,
                   !hasExplicitAppleLanguagesOverride() {
                    return
                }
            }

            objectWillChange.send()
            withInternalDefaultsWrite {
                if let trimmed {
                    defaults.set(trimmed, forKey: Keys.languageOverride)
                    defaults.set([trimmed], forKey: "AppleLanguages")
                } else {
                    defaults.removeObject(forKey: Keys.languageOverride)
                    defaults.removeObject(forKey: "AppleLanguages")
                }
            }
        }
    }

    public var autostart: Bool {
        get { defaults.bool(forKey: Keys.autostart) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.autostart) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.autostart)
        }
    }

    /// Which physical key (or button) drives the auxiliary double-tap
    /// trigger. The Carbon hotkey chord is independent of this; see
    /// `DoubleTapTrigger` for the available paths.
    public var doubleTapTrigger: DoubleTapTrigger {
        get {
            let raw = defaults.string(forKey: Keys.doubleTapTrigger) ?? DoubleTapTrigger.command.rawValue
            return DoubleTapTrigger(rawValue: raw) ?? .command
        }
        set {
            guard (defaults.object(forKey: Keys.doubleTapTrigger) as? String) != newValue.rawValue else {
                return
            }
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(newValue.rawValue, forKey: Keys.doubleTapTrigger)
            }
        }
    }

    /// When true, the scroll wheel / two-finger swipe rotates Halo's
    /// highlighted slot while Halo is summoned. Off makes scrolls inert.
    public var scrollToSwitch: Bool {
        get { defaults.bool(forKey: Keys.scrollToSwitch) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.scrollToSwitch) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.scrollToSwitch)
        }
    }

    /// When true, pressing a digit / `0` / `-` / `=` commits the matching
    /// slot directly.
    public var numberKeyCommit: Bool {
        get { defaults.bool(forKey: Keys.numberKeyCommit) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.numberKeyCommit) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.numberKeyCommit)
        }
    }

    /// When true, Halo seeds its highlight on summon to the slot index of
    /// the frontmost app (if pinned), so a "Halo → scroll once → switch
    /// back" gesture is one tick away. Falls back to slot 0.
    public var highlightFrontmostOnSummon: Bool {
        get { defaults.bool(forKey: Keys.highlightFront) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.highlightFront) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.highlightFront)
        }
    }

    /// Master switch for the three UX sound effects (summon / commit /
    /// slide). Defaults on so first-launch users hear feedback at least
    /// once and can discover the toggle in Settings → Sound.
    public var soundEffectsEnabled: Bool {
        get { defaults.bool(forKey: Keys.soundEffects) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.soundEffects) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.soundEffects)
        }
    }

    /// Master switch for zero-permission trackpad haptics (slot ticks,
    /// Action Arc toggles, commits, ALL-grid boundary bumps). Defaults on,
    /// mirroring `soundEffectsEnabled`; silently inert on Macs without a
    /// Force Touch trackpad.
    public var hapticFeedbackEnabled: Bool {
        get { defaults.bool(forKey: Keys.hapticFeedback) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.hapticFeedback) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.hapticFeedback)
        }
    }

    /// When true, hovering a populated slot projects a soft identity-coloured
    /// light beam from the centre hub toward that slot's icon. Defaults on.
    public var directionalBeamEnabled: Bool {
        get { defaults.bool(forKey: Keys.directionalBeam) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.directionalBeam) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.directionalBeam)
        }
    }

    /// When true, compact app name labels remain visible around the wheel
    /// without needing to hover a slot first. Off by default.
    public var alwaysShowSlotLabels: Bool {
        get { defaults.bool(forKey: Keys.alwaysShowSlotLabels) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.alwaysShowSlotLabels) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.alwaysShowSlotLabels)
        }
    }

    /// When true, outer-rim 1–9 shortcut numbers render larger with a crisp
    /// backing for faster scanning. Off by default.
    public var largeSlotNumbers: Bool {
        get { defaults.bool(forKey: Keys.largeSlotNumbers) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.largeSlotNumbers) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.largeSlotNumbers)
        }
    }

    /// When true, uses higher-contrast disc backing, crisp borders, and stronger
    /// typography. Also activates automatically under macOS Increase Contrast.
    public var highContrastWheel: Bool {
        get { defaults.bool(forKey: Keys.highContrastWheel) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.highContrastWheel) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.highContrastWheel)
        }
    }

    /// Temporary presentation boost for screen recordings and live demos.
    /// Elevates `effective*` readability/beam properties without mutating the
    /// user's underlying preferences, so turning it off restores them cleanly.
    public var presenterModeEnabled: Bool {
        get { defaults.bool(forKey: Keys.presenterMode) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.presenterMode) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.presenterMode)
        }
    }

    /// Effective slot-label visibility accounting for Presenter Mode.
    public var effectiveAlwaysShowSlotLabels: Bool {
        presenterModeEnabled || alwaysShowSlotLabels
    }

    /// Effective large rim-number rendering accounting for Presenter Mode.
    public var effectiveLargeSlotNumbers: Bool {
        presenterModeEnabled || largeSlotNumbers
    }

    /// Effective directional beam visibility accounting for Presenter Mode.
    public var effectiveDirectionalBeamEnabled: Bool {
        presenterModeEnabled || directionalBeamEnabled
    }

    /// When true, the Profile Tab Strip shows a built-in "ALL" pill at
    /// position 0 that swaps the wheel for a watchOS-style honeycomb
    /// grid of every installed app. Off by default — single-profile
    /// users shouldn't see a degenerate `[ALL] [Default]` strip unless
    /// they opt in.
    public var showAllProfile: Bool {
        get { defaults.bool(forKey: Keys.showAllProfile) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.showAllProfile) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.showAllProfile)
        }
    }

    /// User-facing appearance choice: follow the system, force light, or
    /// force dark. AppDelegate.applyPreferences() reads this and sets
    /// `NSApp.appearance` so Settings + Pin picker + alerts react live.
    public var appearanceMode: AppearanceMode {
        get {
            let raw = defaults.string(forKey: Keys.appearanceMode) ?? AppearanceMode.system.rawValue
            return AppearanceMode(rawValue: raw) ?? .system
        }
        set {
            guard (defaults.object(forKey: Keys.appearanceMode) as? String) != newValue.rawValue else {
                return
            }
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(newValue.rawValue, forKey: Keys.appearanceMode)
            }
        }
    }

    // MARK: - Onboarding

    public var onboardingShown: Bool {
        defaults.bool(forKey: Keys.onboardingShown)
    }

    public func resetOnboarding() {
        guard defaults.object(forKey: Keys.onboardingShown) != nil else { return }
        objectWillChange.send()
        withInternalDefaultsWrite {
            defaults.removeObject(forKey: Keys.onboardingShown)
        }
    }
}
