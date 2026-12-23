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

    private enum Keys {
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
        static let actionBindings  = "halo.prefs.actionBindings.v1"
        static let appearanceMode  = "halo.prefs.appearanceMode"
        static let onboardingShown = "halo.onboarding.shown"
        static let showAllProfile  = "halo.prefs.showAllProfile"
        static let lensTilt        = "halo.prefs.allNew.tilt"
        static let lensEllipseAuto = "halo.prefs.allNew.ellipseAuto"
        static let lensEllipse     = "halo.prefs.allNew.ellipseRatio"
        static let lensRimFade     = "halo.prefs.allNew.rimFade"
        // Multi-profile — owns pins / overflow / identity overrides.
        // As of v1.3.0 the three legacy keys above are only touched
        // by `migrateLegacyKeysIntoDefaultProfile()`, which exists
        // exclusively for direct v1.0 → v1.3.0 upgrades that never saw
        // the v1.1.2 multi-profile schema. The projection getters
        // (`pinnedBundleIDs`, `overflowPinnedBundleIDs`,
        // `identityOverride(for:)`) read from the active profile only.
        static let profilesV1      = "halo.prefs.profiles.v1"
        static let activeProfile   = "halo.prefs.activeProfileID"
        // v1.3.0 frequency-per-profile migration sentinel. Set once
        // after the legacy global `Keys.profile` value has been
        // backfilled into every existing profile's `frequencyProfile`
        // field; prevents subsequent launches from re-overwriting the
        // user's per-profile choices.
        static let profilesFrequencyMigrated = "halo.prefs.profilesFrequencyMigrated.v1"
    }

    // MARK: - Layout defaults

    public static let defaultHaloDiameter: CGFloat = 380
    public static let defaultIconSize: CGFloat = 48
    /// Default deadzone (centre hub) diameter — not user-tunable yet but
    /// referenced from the icon-radius bounds math.
    public static let layoutDeadzoneDiameter: CGFloat = 112
    /// Fraction of `haloDiameter / 2` where the soft-edge alpha mask
    /// starts fading. Icons should sit inside this; the default
    /// `iconRadius` centres them between the hub edge and this value.
    public static let visibleOuterFactor: CGFloat = 0.84

    private let defaults: UserDefaults

    // MARK: - Multi-profile backing storage

    private var _profiles: [BindingProfile] = []
    private var _activeProfileID: UUID = UUID()
    private var _profilesLoaded = false
    /// In-memory action bindings cache. Action settings views query bindings
    /// during frequent SwiftUI body recomputations; decoding the same
    /// UserDefaults blob for every row adds avoidable main-actor work.
    private var _actionMapCache: [String: [HaloAction]]?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        registerDefaults()
        if defaults.data(forKey: Keys.profilesV1) == nil {
            migrateLegacyKeysIntoDefaultProfile()
        }
        migrateFrequencyIntoProfilesIfNeeded()
    }

    private func migrateLegacyKeysIntoDefaultProfile() {
        // Read legacy keys raw; the projection getters below aren't
        // safe to call before profiles.v1 is initialised. SlotCount
        // determines the pin array length.
        let slot: Int = {
            let raw = defaults.integer(forKey: Keys.slotCount)
            return max(4, min(12, raw == 0 ? 8 : raw))
        }()

        let pins: [String?] = {
            if let data = defaults.data(forKey: Keys.pinnedSlots),
               let decoded = try? JSONDecoder().decode([String?].self, from: data),
               decoded.count == slot {
                return decoded
            }
            return Array(repeating: nil, count: slot)
        }()

        let overflow: [String] = {
            guard let data = defaults.data(forKey: Keys.overflowPins),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr
        }()

        let overrides: [String: IdentityColor] = {
            struct M: Codable { var entries: [String: IdentityColor] }
            guard let data = defaults.data(forKey: Keys.identityOver),
                  let map = try? JSONDecoder().decode(M.self, from: data)
            else { return [:] }
            return map.entries
        }()

        let migrated = BindingProfile(
            name: "Default",
            pinnedBundleIDs: pins,
            overflowPinnedBundleIDs: overflow,
            identityOverrides: overrides,
            slotCount: slot
        )
        writeProfiles([migrated], activeID: migrated.id)
        HaloLog.settings.info("Migrated legacy prefs into Default profile (slots: \(slot), pins: \(pins.compactMap { $0 }.count), overrides: \(overrides.count))")
    }

    /// One-shot backfill of the legacy global `Keys.profile` ranking
    /// value into every profile's per-profile `frequencyProfile`. Runs
    /// at most once thanks to the `profilesFrequencyMigrated.v1`
    /// sentinel; subsequent launches no-op even if the legacy key is
    /// later mirrored by a v1.2 rollback or a `defaults write`.
    private func migrateFrequencyIntoProfilesIfNeeded() {
        guard !defaults.bool(forKey: Keys.profilesFrequencyMigrated) else { return }
        loadProfilesIfNeeded()
        let raw = defaults.string(forKey: Keys.profile) ?? FrequencyProfile.balanced.rawValue
        let legacy = FrequencyProfile(rawValue: raw) ?? .balanced
        var changed = 0
        for idx in _profiles.indices where _profiles[idx].frequencyProfile != legacy {
            _profiles[idx].frequencyProfile = legacy
            changed += 1
        }
        if changed > 0 {
            writeProfiles(_profiles, activeID: _activeProfileID)
            HaloLog.settings.info("Migrated \(changed) profiles to per-profile frequency: \(legacy.rawValue)")
        }
        defaults.set(true, forKey: Keys.profilesFrequencyMigrated)
    }

    public var profiles: [BindingProfile] {
        loadProfilesIfNeeded()
        return _profiles
    }

    public var activeProfileID: UUID {
        loadProfilesIfNeeded()
        return _activeProfileID
    }

    public var activeProfile: BindingProfile {
        loadProfilesIfNeeded()
        if let p = _profiles.first(where: { $0.id == _activeProfileID }) { return p }
        // Self-heal: stale active id points at a missing profile.
        if let first = _profiles.first {
            HaloLog.settings.info("activeProfileID \(_activeProfileID) missing; falling back to \(first.id)")
            _activeProfileID = first.id
            persistActiveID()
            return first
        }
        // Last-resort: empty array (only happens if the plist was hand-edited).
        let fresh = BindingProfile.freshDefault()
        _profiles = [fresh]
        _activeProfileID = fresh.id
        writeProfiles(_profiles, activeID: _activeProfileID)
        return fresh
    }

    private func loadProfilesIfNeeded() {
        guard !_profilesLoaded else { return }
        _profilesLoaded = true
        if let data = defaults.data(forKey: Keys.profilesV1),
           let decoded = try? JSONDecoder().decode([BindingProfile].self, from: data),
           !decoded.isEmpty {
            _profiles = decoded
            if let raw = defaults.string(forKey: Keys.activeProfile),
               let uuid = UUID(uuidString: raw) {
                _activeProfileID = uuid
            } else {
                _activeProfileID = decoded[0].id
            }
        } else {
            let fresh = BindingProfile.freshDefault()
            _profiles = [fresh]
            _activeProfileID = fresh.id
            writeProfiles(_profiles, activeID: _activeProfileID)
        }
    }

    private func writeProfiles(_ profiles: [BindingProfile], activeID: UUID) {
        _profiles = profiles
        _activeProfileID = activeID
        _profilesLoaded = true
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Keys.profilesV1)
        }
        defaults.set(activeID.uuidString, forKey: Keys.activeProfile)
    }

    private func persistActiveID() {
        defaults.set(_activeProfileID.uuidString, forKey: Keys.activeProfile)
    }

    /// Mutate the active profile in place and persist. Caller is
    /// responsible for `objectWillChange.send()`.
    private func updateActiveProfile(_ mutate: (inout BindingProfile) -> Void) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == _activeProfileID }) else {
            _ = activeProfile   // self-heal
            return updateActiveProfile(mutate)
        }
        var profile = _profiles[idx]
        mutate(&profile)
        _profiles[idx] = profile
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    // MARK: - Profile management

    @discardableResult
    public func addProfile(name: String, cloning sourceID: UUID?) -> BindingProfile {
        loadProfilesIfNeeded()
        let n = slotCount
        let inheritedFrequency = (_profiles.first(where: { $0.id == _activeProfileID })?.frequencyProfile) ?? .balanced
        let new: BindingProfile
        if let sourceID = sourceID,
           let source = _profiles.first(where: { $0.id == sourceID })
        {
            // Clone inherits every field including slotCount, tint,
            // and frequencyProfile.
            new = BindingProfile(
                id: UUID(),
                name: name,
                pinnedBundleIDs: source.pinnedBundleIDs,
                overflowPinnedBundleIDs: source.overflowPinnedBundleIDs,
                identityOverrides: source.identityOverrides,
                slotCount: source.slotCount,
                tint: source.tint,
                frequencyProfile: source.frequencyProfile
            )
        } else {
            // Fresh profile inherits the *current* slot count and
            // ranking strategy so the user keeps the same wheel width
            // and Top-N behaviour they were configuring on before. The
            // pin array is empty, so they start from a clean slate.
            new = BindingProfile(
                name: name,
                pinnedBundleIDs: Array(repeating: nil, count: n),
                slotCount: n,
                frequencyProfile: inheritedFrequency
            )
        }
        objectWillChange.send()
        _profiles.append(new)
        writeProfiles(_profiles, activeID: _activeProfileID)
        HaloLog.settings.info("Added profile '\(name)' (clone of: \(sourceID?.uuidString ?? "blank"))")
        return new
    }

    public func renameProfile(_ id: UUID, to newName: String) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == id }) else { return }
        objectWillChange.send()
        _profiles[idx].name = newName
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    public func deleteProfile(_ id: UUID) {
        loadProfilesIfNeeded()
        guard _profiles.count > 1 else {
            HaloLog.settings.error("Refusing to delete the last profile (id: \(id))")
            return
        }
        guard let idx = _profiles.firstIndex(where: { $0.id == id }) else { return }
        objectWillChange.send()
        _profiles.remove(at: idx)
        if _activeProfileID == id {
            _activeProfileID = _profiles[0].id
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    public func switchToProfile(_ id: UUID) {
        loadProfilesIfNeeded()
        guard let target = _profiles.first(where: { $0.id == id }) else {
            HaloLog.settings.error("switchToProfile(\(id)) — id not found")
            return
        }
        guard id != _activeProfileID else { return }
        objectWillChange.send()
        _activeProfileID = id
        persistActiveID()
        // Mirror the new active profile's slotCount into the legacy key
        // so a v1.2 rollback (or a `defaults read` snapshot) lands on the
        // currently-visible wheel size.
        defaults.set(max(4, min(12, target.slotCount)), forKey: Keys.slotCount)
        HaloLog.settings.info("Switched to profile '\(target.name)' (slots: \(target.slotCount))")
    }

    /// Move `id` to `newIndex` in the profile list. Clamps to the
    /// current bounds; no-op if the profile is already at the target.
    /// Pure presentation — the active profile stays active.
    public func reorderProfile(_ id: UUID, to newIndex: Int) {
        loadProfilesIfNeeded()
        guard let current = _profiles.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(_profiles.count - 1, newIndex))
        guard current != target else { return }
        objectWillChange.send()
        let moved = _profiles.remove(at: current)
        _profiles.insert(moved, at: target)
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Activate the next profile in the user's pill order, wrapping
    /// around. No-op when there's only one profile. `delta` is +1 for
    /// "next" / -1 for "previous" — matches the slot-cycle convention.
    public func cycleActiveProfile(by delta: Int) {
        loadProfilesIfNeeded()
        guard _profiles.count > 1 else { return }
        guard let idx = _profiles.firstIndex(where: { $0.id == _activeProfileID }) else {
            // Active id is stale; activeProfile getter would self-heal,
            // but we're moving anyway — just jump to the first profile.
            switchToProfile(_profiles[0].id)
            return
        }
        let n = _profiles.count
        let next = ((idx + delta) % n + n) % n
        switchToProfile(_profiles[next].id)
    }

    /// Append pre-built profiles (e.g. from `.haloprofile` import) in a
    /// single atomic write. When `switchingToFirst` is true, activates the
    /// first appended profile and mirrors its legacy keys.
    internal func appendProfiles(_ newProfiles: [BindingProfile], switchingToFirst: Bool) {
        guard !newProfiles.isEmpty else { return }
        loadProfilesIfNeeded()
        objectWillChange.send()
        _profiles.append(contentsOf: newProfiles)
        if switchingToFirst, let first = newProfiles.first {
            _activeProfileID = first.id
            defaults.set(max(4, min(12, first.slotCount)), forKey: Keys.slotCount)
            defaults.set(first.frequencyProfile.rawValue, forKey: Keys.profile)
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Mutate the full profile array in a single atomic write (used by
    /// `ConfigDoctor` cleanup). Returning `false` from `mutate` skips
    /// notifications and persistence.
    internal func mutateProfiles(_ mutate: (inout [BindingProfile]) -> Bool) {
        loadProfilesIfNeeded()
        var copy = _profiles
        guard mutate(&copy) else { return }
        objectWillChange.send()
        writeProfiles(copy, activeID: _activeProfileID)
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
            Keys.appearanceMode: AppearanceMode.system.rawValue,
            Keys.showAllProfile: false,
            Keys.lensTilt: Double(Self.lensTiltDefault),
            Keys.lensEllipseAuto: true,
            Keys.lensEllipse: Double(Self.lensEllipseDefault),
            Keys.lensRimFade: Double(Self.lensRimFadeDefault),
        ])
    }

    // MARK: - Simple scalars

    /// Slot count now belongs to the *active* profile — switching profile
    /// changes the wheel width, per the v1.3 handoff. The legacy
    /// `Keys.slotCount` defaults are still mirrored on every write so a
    /// v1.2 rollback (or an old `defaults read` snapshot) gets the most
    /// recently-active profile's slotCount. Reads fall back to the legacy
    /// key only if the profile array isn't loaded yet (cold path during
    /// migration); once profiles are in memory the active profile is the
    /// source of truth.
    public var slotCount: Int {
        get {
            if _profilesLoaded {
                return max(4, min(12, activeProfile.slotCount))
            }
            return max(4, min(12, defaults.integer(forKey: Keys.slotCount)))
        }
        set {
            let clamped = max(4, min(12, newValue))
            guard clamped != slotCount else { return }
            objectWillChange.send()
            defaults.set(clamped, forKey: Keys.slotCount)
            updateActiveProfile { profile in
                profile = profile.resizing(slotCount: clamped)
            }
        }
    }

    /// Set slot count for an arbitrary profile (not necessarily the
    /// active one). Used by the Settings UI when the user has multiple
    /// profile pills and tweaks the slot count on a non-active one.
    public func setSlotCount(_ count: Int, for profileID: UUID) {
        let clamped = max(4, min(12, count))
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard _profiles[idx].slotCount != clamped else { return }
        objectWillChange.send()
        _profiles[idx] = _profiles[idx].resizing(slotCount: clamped)
        if profileID == _activeProfileID {
            defaults.set(clamped, forKey: Keys.slotCount)
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Update the tint of an arbitrary profile. Passing `nil` clears it
    /// (no ambient glow on the wheel).
    public func setTint(_ tint: IdentityColor?, for profileID: UUID) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard _profiles[idx].tint != tint else { return }
        objectWillChange.send()
        _profiles[idx].tint = tint
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Ranking strategy for the *active* profile. v1.3.0 reverses the
    /// v1.2 contract (which kept this global) — see
    /// `docs/superpowers/specs/2026-05-14-multi-profile-design.md` §3.
    /// The setter mirrors the new value back to the legacy
    /// `Keys.profile` global so a v1.2 rollback (or an outside
    /// `defaults read`) lands on the most-recently-active profile's
    /// ranking. Reads fall back to the legacy key only on the cold
    /// path before `_profilesLoaded`.
    public var frequencyProfile: FrequencyProfile {
        get {
            if _profilesLoaded {
                return activeProfile.frequencyProfile
            }
            let raw = defaults.string(forKey: Keys.profile) ?? FrequencyProfile.balanced.rawValue
            return FrequencyProfile(rawValue: raw) ?? .balanced
        }
        set {
            guard newValue != frequencyProfile else { return }
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: Keys.profile)
            updateActiveProfile { profile in
                profile.frequencyProfile = newValue
            }
        }
    }

    /// Set the ranking strategy for an arbitrary profile, not
    /// necessarily the active one. Used by the Apps tab when the user
    /// edits a non-active profile pill.
    public func setFrequencyProfile(_ profile: FrequencyProfile, for profileID: UUID) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard _profiles[idx].frequencyProfile != profile else { return }
        objectWillChange.send()
        _profiles[idx].frequencyProfile = profile
        if profileID == _activeProfileID {
            defaults.set(profile.rawValue, forKey: Keys.profile)
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    public var summonPosition: SummonPosition {
        get {
            let raw = defaults.string(forKey: Keys.summonPosition) ?? SummonPosition.mouse.rawValue
            return SummonPosition(rawValue: raw) ?? .mouse
        }
        set {
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: Keys.summonPosition)
        }
    }

    public var hotkeyKeyCode: UInt32 {
        get { UInt32(defaults.integer(forKey: Keys.hotkeyKeyCode)) }
        set {
            objectWillChange.send()
            defaults.set(Int(newValue), forKey: Keys.hotkeyKeyCode)
        }
    }

    public var hotkeyModifiers: HotkeyModifiers {
        get { HotkeyModifiers(rawValue: UInt32(defaults.integer(forKey: Keys.hotkeyMods))) }
        set {
            objectWillChange.send()
            defaults.set(Int(newValue.rawValue), forKey: Keys.hotkeyMods)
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
            let raw = defaults.double(forKey: Keys.cmdHoldDuration)
            let value = raw == 0 ? 1.5 : raw
            return max(0.5, min(3.0, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(0.5, min(3.0, newValue))
            defaults.set(clamped, forKey: Keys.cmdHoldDuration)
        }
    }

    /// Maximum allowed delay between releasing ⌘ after the first tap and
    /// pressing it again to register a double-tap. Clamped to [0.15, 0.50]
    /// seconds — tight enough that ⌘+c → ⌘+v in rapid succession only
    /// triggers if both presses are pure (no other key in between) AND
    /// happen within the window.
    public var cmdDoubleTapGap: TimeInterval {
        get {
            let raw = defaults.double(forKey: Keys.cmdDoubleTapGap)
            let value = raw == 0 ? 0.30 : raw
            return max(0.15, min(0.50, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(0.15, min(0.50, newValue))
            defaults.set(clamped, forKey: Keys.cmdDoubleTapGap)
        }
    }

    /// User-facing language override. `nil` means follow the system locale.
    /// Writing also mirrors into `AppleLanguages` so the override survives
    /// across launches and is picked up by SwiftUI / Foundation localization.
    /// Takes effect on next launch — SwiftUI's `Text("key")` resolves at view
    /// build time against `Bundle.main`'s current localization, which only
    /// re-evaluates after process restart.
    public var appLanguageOverride: String? {
        get { defaults.string(forKey: Keys.languageOverride) }
        set {
            objectWillChange.send()
            if let value = newValue {
                defaults.set(value, forKey: Keys.languageOverride)
                defaults.set([value], forKey: "AppleLanguages")
            } else {
                defaults.removeObject(forKey: Keys.languageOverride)
                defaults.removeObject(forKey: "AppleLanguages")
            }
        }
    }

    public var autostart: Bool {
        get { defaults.bool(forKey: Keys.autostart) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.autostart)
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
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: Keys.doubleTapTrigger)
        }
    }

    /// When true, the scroll wheel / two-finger swipe rotates Halo's
    /// highlighted slot while Halo is summoned. Off makes scrolls inert.
    public var scrollToSwitch: Bool {
        get { defaults.bool(forKey: Keys.scrollToSwitch) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.scrollToSwitch)
        }
    }

    /// When true, pressing a digit / `0` / `-` / `=` commits the matching
    /// slot directly.
    public var numberKeyCommit: Bool {
        get { defaults.bool(forKey: Keys.numberKeyCommit) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.numberKeyCommit)
        }
    }

    /// When true, Halo seeds its highlight on summon to the slot index of
    /// the frontmost app (if pinned), so a "Halo → scroll once → switch
    /// back" gesture is one tick away. Falls back to slot 0.
    public var highlightFrontmostOnSummon: Bool {
        get { defaults.bool(forKey: Keys.highlightFront) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.highlightFront)
        }
    }

    /// Master switch for the three UX sound effects (summon / commit /
    /// slide). Defaults on so first-launch users hear feedback at least
    /// once and can discover the toggle in Settings → Sound.
    public var soundEffectsEnabled: Bool {
        get { defaults.bool(forKey: Keys.soundEffects) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.soundEffects)
        }
    }

    /// When true, the Profile Tab Strip shows a built-in "ALL" pill at
    /// position 0 that swaps the wheel for a watchOS-style honeycomb
    /// grid of every installed app. Off by default — single-profile
    /// users shouldn't see a degenerate `[ALL] [Default]` strip unless
    /// they opt in.
    public var showAllProfile: Bool {
        get { defaults.bool(forKey: Keys.showAllProfile) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.showAllProfile)
        }
    }

    // MARK: - ALL grid lens

    public static let lensTiltDefault: CGFloat = 27
    public static let lensTiltRange: ClosedRange<CGFloat> = 0...60
    public static let lensEllipseDefault: CGFloat = 1.6
    public static let lensEllipseRange: ClosedRange<CGFloat> = 1...2.2
    /// Matches the flat sheet's rim dimming (edge icons at 64 % opacity).
    public static let lensRimFadeDefault: CGFloat = 0.36
    public static let lensRimFadeRange: ClosedRange<CGFloat> = 0...0.8

    /// How much the ALL lens dims icons away from the middle: 0 keeps every icon
    /// opaque, 0.36 matches the flat sheet.
    public var lensRimFade: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensRimFade)), Self.lensRimFadeRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensRimFadeRange)), forKey: Keys.lensRimFade)
        }
    }

    /// Degrees an ALL icon turns away from the viewer at the screen edge.
    public var lensTilt: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensTilt)), Self.lensTiltRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensTiltRange)), forKey: Keys.lensTilt)
        }
    }

    /// When true, the ALL lens takes the screen's aspect ratio.
    public var lensEllipseAuto: Bool {
        get { defaults.bool(forKey: Keys.lensEllipseAuto) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.lensEllipseAuto)
        }
    }

    /// Long-axis : short-axis ratio of the ALL lens when not automatic.
    public var lensEllipseRatio: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensEllipse)), Self.lensEllipseRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensEllipseRange)), forKey: Keys.lensEllipse)
        }
    }

    /// Restore the ALL lens to its default tilt, ellipse and rim fade.
    public func resetLens() {
        objectWillChange.send()
        defaults.removeObject(forKey: Keys.lensTilt)
        defaults.removeObject(forKey: Keys.lensEllipseAuto)
        defaults.removeObject(forKey: Keys.lensEllipse)
        defaults.removeObject(forKey: Keys.lensRimFade)
    }

    private static func clamp(_ value: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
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
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: Keys.appearanceMode)
        }
    }

    // MARK: - Pinned slots (projected from active profile)

    /// `nil` at index i means "let the engine fill this slot from Top-N".
    public var pinnedBundleIDs: [String?] {
        let n = slotCount
        let pins = activeProfile.pinnedBundleIDs
        if pins.count == n { return pins }
        // The active profile's pin array was sized for a different
        // global slotCount — clamp on read; the next setter call
        // through `updateActiveProfile` re-aligns the stored value.
        if pins.count > n {
            return Array(pins.prefix(n))
        }
        return pins + Array(repeating: nil, count: n - pins.count)
    }

    /// Bundle IDs that were pinned at a higher slot index than the current
    /// `slotCount` allows; preserved per VISUAL §11 ("Pin 超出部分保留但暂不显示").
    public var overflowPinnedBundleIDs: [String] {
        activeProfile.overflowPinnedBundleIDs
    }

    public func setPinnedBundleID(_ id: String?, at slot: Int) {
        let n = slotCount
        guard (0..<n).contains(slot) else { return }
        objectWillChange.send()
        updateActiveProfile { profile in
            // Realign before the mutation in case the array drifted
            // from `slotCount`.
            if profile.pinnedBundleIDs.count != n {
                profile = profile.resizing(slotCount: n)
            }
            profile.pinnedBundleIDs[slot] = id
        }
    }

    /// Swap the pinned bundle IDs at two slots within the active
    /// profile. No-op when either index is out of range or both
    /// indices are equal. One write through `updateActiveProfile` so
    /// observers see a single transition rather than the intermediate
    /// state.
    public func swapPins(at slotA: Int, and slotB: Int) {
        let n = slotCount
        guard (0..<n).contains(slotA), (0..<n).contains(slotB), slotA != slotB else { return }
        objectWillChange.send()
        updateActiveProfile { profile in
            if profile.pinnedBundleIDs.count != n {
                profile = profile.resizing(slotCount: n)
            }
            let tmp = profile.pinnedBundleIDs[slotA]
            profile.pinnedBundleIDs[slotA] = profile.pinnedBundleIDs[slotB]
            profile.pinnedBundleIDs[slotB] = tmp
        }
    }

    // MARK: - Identity color override (projected from active profile)

    public func identityOverride(for bundleID: String) -> IdentityColor? {
        activeProfile.identityOverrides[bundleID]
    }

    public func setIdentityOverride(_ color: IdentityColor?, for bundleID: String) {
        objectWillChange.send()
        updateActiveProfile { profile in
            if let color = color {
                profile.identityOverrides[bundleID] = color
            } else {
                profile.identityOverrides.removeValue(forKey: bundleID)
            }
        }
    }

    // MARK: - Layout (user-tunable wheel sizing)

    /// Outer diameter of the radial Halo, in points. Clamped to a usable
    /// range so users can't shrink the wheel below sector legibility or
    /// blow it past a small display.
    public var haloDiameter: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.haloDiameter))
            let value = raw == 0 ? Self.defaultHaloDiameter : raw
            return max(280, min(440, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(280, min(440, newValue))
            defaults.set(Double(clamped), forKey: Keys.haloDiameter)
        }
    }

    /// Slot icon dimension, in points.
    public var iconSize: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.iconSize))
            let value = raw == 0 ? Self.defaultIconSize : raw
            return max(36, min(64, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(36, min(64, newValue))
            defaults.set(Double(clamped), forKey: Keys.iconSize)
        }
    }

    /// Distance from the wheel centre to each slot icon's centre, in
    /// points. Bounds depend on `haloDiameter` and `iconSize` — icons
    /// must clear the hub on the inside and the feathered rim on the
    /// outside. Stored value is auto-clamped on read so a stored value
    /// from a larger Halo configuration won't render off-screen if the
    /// user shrinks the wheel later.
    public var iconRadius: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.iconRadius))
            let value = raw == 0 ? defaultIconRadius : raw
            let bounds = iconRadiusBounds
            return max(bounds.min, min(bounds.max, value))
        }
        set {
            objectWillChange.send()
            let bounds = iconRadiusBounds
            let clamped = max(bounds.min, min(bounds.max, newValue))
            defaults.set(Double(clamped), forKey: Keys.iconRadius)
        }
    }

    /// What `iconRadius` would compute to from the current `haloDiameter`
    /// + the layout deadzone, mid-balanced between hub edge and the
    /// soft-mask fade-start. Used as the auto value when the user
    /// hasn't set an override yet, and as the target of `resetLayout()`.
    public var defaultIconRadius: CGFloat {
        let visibleOuter = haloDiameter / 2 * Self.visibleOuterFactor
        let hubR = Self.layoutDeadzoneDiameter / 2
        return (visibleOuter + hubR) / 2
    }

    /// Allowed range for `iconRadius` given current `haloDiameter` /
    /// `iconSize`. The 4 pt padding on each end keeps the icon glyph
    /// from kissing the hub or the fade.
    public var iconRadiusBounds: (min: CGFloat, max: CGFloat) {
        let hubR = Self.layoutDeadzoneDiameter / 2
        let visibleOuter = haloDiameter / 2 * Self.visibleOuterFactor
        let halfIcon = iconSize / 2
        let lower = hubR + halfIcon + 4
        let upper = max(lower, visibleOuter - halfIcon - 4)
        return (lower, upper)
    }

    /// Renderer-time uniform multiplier applied at the Halo panel root —
    /// scales every layout dimension together so visually-impaired users
    /// can enlarge the wheel without re-tuning the three base sliders.
    /// Clamped to 0.80–1.50: smaller breaks sector hit-test precision;
    /// larger overflows a 13" display.
    public var panelScale: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.panelScale))
            let value = raw == 0 ? 1.0 : raw
            return max(0.80, min(1.50, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(0.80, min(1.50, newValue))
            defaults.set(Double(clamped), forKey: Keys.panelScale)
        }
    }

    /// Restore all layout values (including panelScale) to their defaults.
    public func resetLayout() {
        objectWillChange.send()
        defaults.removeObject(forKey: Keys.haloDiameter)
        defaults.removeObject(forKey: Keys.iconSize)
        defaults.removeObject(forKey: Keys.iconRadius)
        defaults.removeObject(forKey: Keys.panelScale)
        HaloLog.settings.info("Reset wheel layout to defaults")
    }

    // MARK: - Whitelist

    /// Bundle IDs of frontmost apps where Halo's triggers (chord +
    /// double-tap) are suppressed entirely. Edits dedupe in stable order
    /// so the UI's row order matches storage order.
    public var whitelistedBundleIDs: [String] {
        get {
            guard let data = defaults.data(forKey: Keys.whitelist),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr
        }
        set {
            objectWillChange.send()
            var seen: Set<String> = []
            let deduped = newValue.filter { seen.insert($0).inserted }
            if let data = try? JSONEncoder().encode(deduped) {
                defaults.set(data, forKey: Keys.whitelist)
            }
        }
    }

    /// O(1) suppression check for the event-tap hot path. Frontmost may
    /// be `nil` during transitions (lockscreen, app launch); treat that
    /// as "not whitelisted" so we don't drop the trigger when the user
    /// is trying to recover focus.
    public func isHaloSuppressed(forFrontmost bundleID: String?) -> Bool {
        guard let bundleID = bundleID else { return false }
        return whitelistedBundleIDs.contains(bundleID)
    }

    // MARK: - Action bindings (Action Ring layer 2)

    /// JSON-encoded map of bundleID → ordered list of HaloAction. Stored as
    /// a single Data blob so the existing `objectWillChange` plumbing fires
    /// on any edit and so we don't pollute UserDefaults with one key per
    /// bundle. Cap-free at storage; the renderer takes the first
    /// `slotCount` entries (spec §7).
    public func actions(forBundleID bundleID: String) -> [HaloAction] {
        loadActionMap()[bundleID] ?? []
    }

    /// All bundleIDs that currently have at least one bound action.
    /// Used by Settings to list configured apps. Order is the JSON dictionary's
    /// iteration order (undefined), so callers sort however they need.
    public var actionBoundBundleIDs: [String] {
        Array(loadActionMap().keys)
    }

    /// Snapshot of every per-app custom action binding map (`bundleID` → actions).
    public var allActionBindings: [String: [HaloAction]] {
        loadActionMap()
    }

    public func setActions(_ actions: [HaloAction], forBundleID bundleID: String) {
        objectWillChange.send()
        var map = loadActionMap()
        if actions.isEmpty {
            map.removeValue(forKey: bundleID)
        } else {
            map[bundleID] = actions
        }
        saveActionMap(map)
    }

    /// Convenience: replace the action at `index`. No-op when out of bounds.
    public func updateAction(_ action: HaloAction, at index: Int, forBundleID bundleID: String) {
        var current = actions(forBundleID: bundleID)
        guard current.indices.contains(index) else { return }
        current[index] = action
        setActions(current, forBundleID: bundleID)
    }

    public func removeAction(at index: Int, forBundleID bundleID: String) {
        var current = actions(forBundleID: bundleID)
        guard current.indices.contains(index) else { return }
        current.remove(at: index)
        setActions(current, forBundleID: bundleID)
    }

    private func loadActionMap() -> [String: [HaloAction]] {
        if let cached = _actionMapCache {
            return cached
        }
        guard let data = defaults.data(forKey: Keys.actionBindings),
              let decoded = try? JSONDecoder().decode([String: [HaloAction]].self, from: data)
        else {
            _actionMapCache = [:]
            return [:]
        }
        _actionMapCache = decoded
        return decoded
    }

    private func saveActionMap(_ map: [String: [HaloAction]]) {
        if map.isEmpty {
            defaults.removeObject(forKey: Keys.actionBindings)
            _actionMapCache = [:]
            return
        }
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Keys.actionBindings)
            _actionMapCache = map
        }
    }

    // MARK: - Bindings

    public func clearAllBindings() {
        objectWillChange.send()
        let n = slotCount
        updateActiveProfile { profile in
            profile.pinnedBundleIDs = Array(repeating: nil, count: n)
            profile.overflowPinnedBundleIDs = []
            profile.identityOverrides = [:]
        }
        HaloLog.settings.info("Cleared bindings in profile '\(activeProfile.name)' (slots: \(n))")
    }

    // MARK: - Onboarding

    public func resetOnboarding() {
        objectWillChange.send()
        defaults.removeObject(forKey: Keys.onboardingShown)
    }
}
