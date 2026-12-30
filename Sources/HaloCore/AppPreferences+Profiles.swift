import Foundation

/// Result of `AppPreferences.togglePinInActiveProfile(bundleID:)`.
public enum PinToggleOutcome: Equatable, Sendable {
    /// Pinned into a visible slot (the preferred slot when empty, otherwise the first empty slot).
    case pinned(slotIndex: Int)
    /// Every slot was taken; the pin went to the overflow list.
    case pinnedToOverflow
    /// Removed from the visible slots and/or the overflow list.
    case unpinned
    /// The active profile mirrors open Dock apps; pins were not changed.
    case unsupportedSlotSource
}

extension AppPreferences {
    // MARK: - Migrations

    internal func migrateLegacyKeysIntoDefaultProfile() {
        // Read legacy keys raw; the projection getters below aren't
        // safe to call before profiles.v1 is initialised. SlotCount
        // determines the pin array length.
        let slot: Int = {
            guard let raw = readNumericInt(forKey: Keys.slotCount), raw != 0 else { return 8 }
            return max(4, min(12, raw))
        }()

        let hasLegacyBindings =
            defaults.data(forKey: Keys.pinnedSlots) != nil
            || defaults.data(forKey: Keys.overflowPins) != nil
            || defaults.data(forKey: Keys.identityOver) != nil

        if !hasLegacyBindings {
            let fresh = BindingProfile.dockRunningDefault(slotCount: slot)
            writeProfiles([fresh], activeID: fresh.id)
            HaloLog.settings.info("Initialised fresh Default profile backed by open Dock apps (slots: \(slot))")
            return
        }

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
            slotCount: slot,
            slotSource: .usageAndPins
        )
        writeProfiles([migrated], activeID: migrated.id)
        // Legacy v1.0 upgrades with explicit pins migrate into a single
        // Default profile without inserting an extra profile behind their back.
        withInternalDefaultsWrite {
            defaults.set(true, forKey: Keys.dockDefaultPresetSeeded)
        }
        HaloLog.settings.info("Migrated legacy prefs into Default profile (slots: \(slot), pins: \(pins.compactMap { $0 }.count), overrides: \(overrides.count))")
    }

    /// One-shot backfill of the legacy global `Keys.profile` ranking
    /// value into every profile's per-profile `frequencyProfile`. Runs
    /// at most once thanks to the `profilesFrequencyMigrated.v1`
    /// sentinel; subsequent launches no-op even if the legacy key is
    /// later mirrored by a v1.2 rollback or a `defaults write`.
    internal func migrateFrequencyIntoProfilesIfNeeded() {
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
        withInternalDefaultsWrite {
            defaults.set(true, forKey: Keys.profilesFrequencyMigrated)
        }
    }

    /// One-shot migration introducing the live open-Dock-apps preset for
    /// existing multi-profile installs:
    /// - No-op if any profile already uses `.runningDockApps`.
    /// - Upgrades an unpinned `"Default"` profile in place so existing
    ///   single-profile users don't get a duplicate pill.
    /// - Otherwise inserts a fresh `.runningDockApps` preset at index 0
    ///   named `"Default"` (if unused) or `"Dock Apps"` without touching
    ///   user pins or changing `activeProfileID`.
    internal func migrateDockDefaultPresetIfNeeded() {
        guard !defaults.bool(forKey: Keys.dockDefaultPresetSeeded) else { return }
        loadProfilesIfNeeded()

        if _profiles.contains(where: { $0.slotSource == .runningDockApps }) {
            withInternalDefaultsWrite {
                defaults.set(true, forKey: Keys.dockDefaultPresetSeeded)
            }
            return
        }

        if let defaultIdx = _profiles.firstIndex(where: { $0.name == "Default" }),
           _profiles[defaultIdx].pinnedBundleIDs.allSatisfy({ $0 == nil }),
           _profiles[defaultIdx].overflowPinnedBundleIDs.isEmpty {
            _profiles[defaultIdx].slotSource = .runningDockApps
            writeProfiles(_profiles, activeID: _activeProfileID)
            HaloLog.settings.info("Upgraded unpinned Default profile to runningDockApps preset")
        } else {
            let hasDefaultName = _profiles.contains {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "default"
            }
            let presetName: String
            if !hasDefaultName {
                presetName = "Default"
            } else {
                presetName = ProfileTransfer.uniqueProfileName(
                    base: "Dock Apps",
                    existingNames: _profiles.map(\.name)
                )
            }
            let preset = BindingProfile(
                name: presetName,
                pinnedBundleIDs: Array(repeating: nil, count: 8),
                slotCount: 8,
                slotSource: .runningDockApps
            )
            _profiles.insert(preset, at: 0)
            writeProfiles(_profiles, activeID: _activeProfileID)
            HaloLog.settings.info("Seeded open-Dock-apps preset profile '\(presetName)' at index 0")
        }

        withInternalDefaultsWrite {
            defaults.set(true, forKey: Keys.dockDefaultPresetSeeded)
        }
    }

    // MARK: - Profile accessors & persistence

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
            mirrorLegacyActiveProfileKeys(first)
            return first
        }
        // Last-resort: empty array (only happens if the plist was hand-edited).
        let fresh = BindingProfile.freshDefault()
        _profiles = [fresh]
        _activeProfileID = fresh.id
        mirrorLegacyActiveProfileKeys(fresh)
        writeProfiles(_profiles, activeID: _activeProfileID)
        return fresh
    }

    internal func currentProfilesDefaultsSnapshot() -> ProfilesDefaultsSnapshot {
        ProfilesDefaultsSnapshot(
            profilesData: defaults.data(forKey: Keys.profilesV1),
            activeProfileID: defaults.string(forKey: Keys.activeProfile)
        )
    }

    private func loadProfilesIfNeeded() {
        guard !_profilesLoaded else { return }
        _profilesLoaded = true
        let rawProfilesData = defaults.data(forKey: Keys.profilesV1)
        if let data = rawProfilesData,
           let decoded = try? JSONDecoder().decode([BindingProfile].self, from: data),
           !decoded.isEmpty {
            var seenProfileIDs: Set<UUID> = []
            var seenNames: [String] = decoded.compactMap { profile in
                let trimmed = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            struct RawSlotCountProbe: Decodable {
                let slotCount: Int?
            }
            let hasOutOfRangeRawSlotCount = (try? JSONDecoder().decode([RawSlotCountProbe].self, from: data))?.contains {
                guard let raw = $0.slotCount else { return false }
                return raw < 4 || raw > 12
            } ?? false
            var didRepair = hasOutOfRangeRawSlotCount
            var normalized: [BindingProfile] = []
            normalized.reserveCapacity(decoded.count)

            for profile in decoded {
                let trimmedName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedName: String
                if trimmedName.isEmpty {
                    let repaired = ProfileTransfer.uniqueProfileName(
                        base: "Profile",
                        existingNames: seenNames
                    )
                    seenNames.append(repaired)
                    resolvedName = repaired
                } else {
                    resolvedName = trimmedName
                }
                let sanitizedTint = profile.tint?.sanitized()
                let clampedSlotCount = max(4, min(12, profile.slotCount))
                let pinNormalized = profile.normalizingPinnedLength(to: clampedSlotCount)
                let sanitizedPins = pinNormalized.pinnedBundleIDs
                let sanitizedOverflow = pinNormalized.overflowPinnedBundleIDs
                var sanitizedOverrides: [String: IdentityColor] = [:]
                var seenOverrideKeys: Set<String> = []
                for key in ProfileTransfer.canonicalFirstKeys(in: profile.identityOverrides) {
                    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty,
                          seenOverrideKeys.insert(trimmed.lowercased()).inserted,
                          let color = profile.identityOverrides[key]
                    else { continue }
                    sanitizedOverrides[trimmed] = color.sanitized()
                }
                var seenTriggerKeys: Set<String> = []
                let sanitizedTriggers: [String] = profile.triggerBundleIDs.compactMap { raw in
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, seenTriggerKeys.insert(trimmed.lowercased()).inserted else { return nil }
                    return trimmed
                }
                let resolvedID: UUID
                if seenProfileIDs.insert(profile.id).inserted {
                    resolvedID = profile.id
                } else {
                    var freshID = UUID()
                    while !seenProfileIDs.insert(freshID).inserted {
                        freshID = UUID()
                    }
                    resolvedID = freshID
                    didRepair = true
                }

                if resolvedID != profile.id
                    || resolvedName != profile.name
                    || clampedSlotCount != profile.slotCount
                    || sanitizedTint != profile.tint
                    || sanitizedPins != profile.pinnedBundleIDs
                    || sanitizedOverflow != profile.overflowPinnedBundleIDs
                    || sanitizedOverrides != profile.identityOverrides
                    || sanitizedTriggers != profile.triggerBundleIDs {
                    normalized.append(BindingProfile(
                        id: resolvedID,
                        name: resolvedName,
                        pinnedBundleIDs: sanitizedPins,
                        overflowPinnedBundleIDs: sanitizedOverflow,
                        identityOverrides: sanitizedOverrides,
                        slotCount: clampedSlotCount,
                        tint: sanitizedTint,
                        frequencyProfile: profile.frequencyProfile,
                        triggerBundleIDs: sanitizedTriggers,
                        slotSource: profile.slotSource,
                        displayTrigger: profile.displayTrigger,
                        spatialMemoryMode: profile.spatialMemoryMode
                    ))
                    didRepair = true
                } else {
                    normalized.append(profile)
                }
            }

            _profiles = normalized
            let rawActiveID = defaults.string(forKey: Keys.activeProfile)
            let resolvedActiveIDString: String
            if let raw = rawActiveID,
               let uuid = UUID(uuidString: raw),
               normalized.contains(where: { $0.id == uuid }) {
                _activeProfileID = uuid
                resolvedActiveIDString = raw
            } else {
                _activeProfileID = normalized[0].id
                resolvedActiveIDString = _activeProfileID.uuidString
                persistActiveID()
                mirrorLegacyActiveProfileKeys(normalized[0])
            }
            if didRepair {
                writeProfiles(_profiles, activeID: _activeProfileID)
            } else {
                _profilesDefaultsSnapshot = ProfilesDefaultsSnapshot(
                    profilesData: rawProfilesData,
                    activeProfileID: resolvedActiveIDString
                )
            }
        } else {
            let fresh = BindingProfile.freshDefault()
            _profiles = [fresh]
            _activeProfileID = fresh.id
            writeProfiles(_profiles, activeID: _activeProfileID)
            mirrorLegacyActiveProfileKeys(fresh)
        }
    }

    private func mirrorLegacyActiveProfileKeys(_ profile: BindingProfile) {
        withInternalDefaultsWrite {
            defaults.set(max(4, min(12, profile.slotCount)), forKey: Keys.slotCount)
            defaults.set(profile.frequencyProfile.rawValue, forKey: Keys.profile)
        }
    }

    private func writeProfiles(_ profiles: [BindingProfile], activeID: UUID) {
        _profiles = profiles
        _activeProfileID = activeID
        _profilesLoaded = true
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try? encoder.encode(profiles)
        let activeIDString = activeID.uuidString
        withInternalDefaultsWrite {
            if let data = encoded {
                defaults.set(data, forKey: Keys.profilesV1)
            }
            defaults.set(activeIDString, forKey: Keys.activeProfile)
        }
        _profilesDefaultsSnapshot = ProfilesDefaultsSnapshot(
            profilesData: encoded ?? defaults.data(forKey: Keys.profilesV1),
            activeProfileID: activeIDString
        )
    }

    private func persistActiveID() {
        let activeIDString = _activeProfileID.uuidString
        withInternalDefaultsWrite {
            defaults.set(activeIDString, forKey: Keys.activeProfile)
        }
        if var snapshot = _profilesDefaultsSnapshot {
            snapshot.activeProfileID = activeIDString
            _profilesDefaultsSnapshot = snapshot
        } else if _profilesLoaded {
            _profilesDefaultsSnapshot = currentProfilesDefaultsSnapshot()
        }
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
    public func addProfile(name: String, slotSource: ProfileSlotSource) -> BindingProfile {
        addProfile(name: name, cloning: nil, slotSource: slotSource)
    }

    @discardableResult
    public func addProfile(
        name: String,
        cloning sourceID: UUID?,
        slotSource: ProfileSlotSource = .usageAndPins
    ) -> BindingProfile {
        loadProfilesIfNeeded()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty
            ? ProfileTransfer.uniqueProfileName(base: "Profile", existingNames: _profiles.map(\.name))
            : trimmedName
        let n = slotCount
        let inheritedFrequency = (_profiles.first(where: { $0.id == _activeProfileID })?.frequencyProfile) ?? .balanced
        let new: BindingProfile
        if let sourceID = sourceID,
           let source = _profiles.first(where: { $0.id == sourceID })
        {
            // Clone inherits bindings, slotCount, tint, frequencyProfile,
            // slotSource, and spatialMemoryMode. Auto-switch trigger rules
            // and displayTrigger intentionally start empty / .any so a
            // duplicated profile never conflicts with its source.
            new = BindingProfile(
                id: UUID(),
                name: resolvedName,
                pinnedBundleIDs: source.pinnedBundleIDs,
                overflowPinnedBundleIDs: source.overflowPinnedBundleIDs,
                identityOverrides: source.identityOverrides,
                slotCount: source.slotCount,
                tint: source.tint,
                frequencyProfile: source.frequencyProfile,
                triggerBundleIDs: [],
                slotSource: source.slotSource,
                spatialMemoryMode: source.spatialMemoryMode
            )
        } else {
            // Fresh profile inherits the *current* slot count and
            // ranking strategy so the user keeps the same wheel width
            // and Top-N behaviour they were configuring on before. The
            // pin array is empty, so they start from a clean slate.
            new = BindingProfile(
                name: resolvedName,
                pinnedBundleIDs: Array(repeating: nil, count: n),
                slotCount: n,
                frequencyProfile: inheritedFrequency,
                slotSource: slotSource
            )
        }
        objectWillChange.send()
        _profiles.append(new)
        writeProfiles(_profiles, activeID: _activeProfileID)
        HaloLog.settings.info("Added profile '\(resolvedName)' (clone of: \(sourceID?.uuidString ?? "blank"), source: \(new.slotSource.rawValue))")
        return new
    }

    public func renameProfile(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == id }) else { return }
        guard _profiles[idx].name != trimmed else { return }
        objectWillChange.send()
        _profiles[idx].name = trimmed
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
            mirrorLegacyActiveProfileKeys(_profiles[0])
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
        // Mirror the new active profile's slotCount and frequencyProfile into
        // the legacy keys so rollbacks and `defaults read` snapshots stay in sync.
        mirrorLegacyActiveProfileKeys(target)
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
        guard let next = SlotCycle.adjacentSlot(from: idx, delta: delta, slotCount: _profiles.count) else { return }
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
            mirrorLegacyActiveProfileKeys(first)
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

    // MARK: - Per-profile properties

    /// Slot count belongs to the *active* profile — switching profile
    /// changes the wheel width, per the v1.3 handoff. Reads always consult
    /// `activeProfile` (loading profiles if needed) so cold launches never
    /// return a stale legacy global key. Writes still mirror `Keys.slotCount`
    /// for v1.2 rollbacks and `defaults read` snapshots.
    public var slotCount: Int {
        get {
            max(4, min(12, activeProfile.slotCount))
        }
        set {
            let clamped = max(4, min(12, newValue))
            guard clamped != slotCount else { return }
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(clamped, forKey: Keys.slotCount)
            }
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
            withInternalDefaultsWrite {
                defaults.set(clamped, forKey: Keys.slotCount)
            }
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Update the tint of an arbitrary profile. Passing `nil` clears it
    /// (no ambient glow on the wheel). Non-finite or out-of-range components
    /// are sanitized before persisting so `writeProfiles` cannot fail JSON
    /// encoding.
    public func setTint(_ tint: IdentityColor?, for profileID: UUID) {
        let sanitized = tint?.sanitized()
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard _profiles[idx].tint != sanitized else { return }
        objectWillChange.send()
        _profiles[idx].tint = sanitized
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Ranking strategy for the *active* profile. v1.3.0 reverses the
    /// v1.2 contract (which kept this global) — see
    /// `docs/superpowers/specs/2026-05-14-multi-profile-design.md` §3.
    /// Reads always consult `activeProfile` (loading profiles if needed) so
    /// cold launches never return a stale legacy global key. Writes still
    /// mirror `Keys.profile` for rollbacks and `defaults read` snapshots.
    public var frequencyProfile: FrequencyProfile {
        get {
            activeProfile.frequencyProfile
        }
        set {
            guard newValue != frequencyProfile else { return }
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(newValue.rawValue, forKey: Keys.profile)
            }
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
            withInternalDefaultsWrite {
                defaults.set(profile.rawValue, forKey: Keys.profile)
            }
        }
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Slot fill source for the active profile (usage ranking vs. live open
    /// Dock apps).
    public var slotSource: ProfileSlotSource {
        get { activeProfile.slotSource }
        set {
            guard newValue != slotSource else { return }
            objectWillChange.send()
            updateActiveProfile { profile in
                profile.slotSource = newValue
            }
        }
    }

    /// Set the slot fill source for an arbitrary profile.
    public func setSlotSource(_ source: ProfileSlotSource, for profileID: UUID) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard _profiles[idx].slotSource != source else { return }
        objectWillChange.send()
        _profiles[idx].slotSource = source
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    // MARK: - Auto-switch trigger rules

    /// Global switch controlling whether Halo automatically switches
    /// profiles when an app bound to a profile becomes frontmost.
    public var autoSwitchProfileEnabled: Bool {
        get { defaults.bool(forKey: Keys.autoSwitchProfile) }
        set {
            guard !hasPersistedBool(newValue, forKey: Keys.autoSwitchProfile) else { return }
            objectWillChange.send()
            writeBoolDefault(newValue, forKey: Keys.autoSwitchProfile)
        }
    }

    /// Return the auto-switch trigger bundle IDs bound to `profileID`.
    public func triggerBundleIDs(for profileID: UUID) -> [String] {
        loadProfilesIfNeeded()
        return _profiles.first(where: { $0.id == profileID })?.triggerBundleIDs ?? []
    }

    /// Return the names of all other profiles that currently claim `bundleID`
    /// as an auto-switch trigger, or `[]` when `bundleID` is blank or no other
    /// profile holds it.
    public func otherProfileNamesOwningTriggerApp(
        _ bundleID: String,
        excluding profileID: UUID
    ) -> [String] {
        guard let targetKey = Self.normalizedBundleIDKey(bundleID) else { return [] }
        loadProfilesIfNeeded()
        return _profiles
            .filter { profile in
                profile.id != profileID
                    && profile.triggerBundleIDs.contains {
                        Self.normalizedBundleIDKey($0) == targetKey
                    }
            }
            .map(\.name)
    }

    /// Bind `bundleID` as an auto-switch trigger for `profileID`.
    /// Deduped within the target profile and enforces the global
    /// 1-app-to-1-profile invariant by moving `bundleID` out of any
    /// other profile that previously claimed it.
    public func addTriggerApp(_ bundleID: String, to profileID: UUID) {
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return }
        let targetKey = trimmed.lowercased()
        var boundProfileName: String?
        mutateProfiles { profiles in
            guard let targetIdx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            var changed = false
            for idx in profiles.indices where idx != targetIdx {
                let beforeCount = profiles[idx].triggerBundleIDs.count
                profiles[idx].triggerBundleIDs.removeAll {
                    Self.normalizedBundleIDKey($0) == targetKey
                }
                if profiles[idx].triggerBundleIDs.count != beforeCount {
                    changed = true
                }
            }
            if !profiles[targetIdx].triggerBundleIDs.contains(where: {
                Self.normalizedBundleIDKey($0) == targetKey
            }) {
                profiles[targetIdx].triggerBundleIDs.append(trimmed)
                changed = true
            }
            guard changed else { return false }
            boundProfileName = profiles[targetIdx].name
            return true
        }
        if let boundProfileName {
            HaloLog.settings.info("Bound trigger app \(trimmed) to profile '\(boundProfileName)'")
        }
    }

    /// Remove `bundleID` from `profileID`'s auto-switch trigger list.
    public func removeTriggerApp(_ bundleID: String, from profileID: UUID) {
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return }
        let targetKey = trimmed.lowercased()
        var removedProfileName: String?
        mutateProfiles { profiles in
            guard let targetIdx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            let beforeCount = profiles[targetIdx].triggerBundleIDs.count
            profiles[targetIdx].triggerBundleIDs.removeAll {
                Self.normalizedBundleIDKey($0) == targetKey
            }
            guard profiles[targetIdx].triggerBundleIDs.count != beforeCount else { return false }
            removedProfileName = profiles[targetIdx].name
            return true
        }
        if let removedProfileName {
            HaloLog.settings.info("Removed trigger app \(trimmed) from profile '\(removedProfileName)'")
        }
    }

    /// Replace `profileID`'s auto-switch trigger list with `bundleIDs`
    /// (trimmed, deduped in order) while removing any of those bundle IDs
    /// from other profiles so 1 app never triggers multiple profiles.
    public func setTriggerApps(_ bundleIDs: [String], for profileID: UUID) {
        var seenKeys: Set<String> = []
        let cleaned = bundleIDs.compactMap { raw -> String? in
            guard let trimmed = Self.normalizedBundleID(raw),
                  seenKeys.insert(trimmed.lowercased()).inserted
            else { return nil }
            return trimmed
        }
        let claimedKeys = seenKeys

        mutateProfiles { profiles in
            guard let targetIdx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            var changed = false
            for idx in profiles.indices where idx != targetIdx {
                let beforeCount = profiles[idx].triggerBundleIDs.count
                profiles[idx].triggerBundleIDs.removeAll {
                    guard let key = Self.normalizedBundleIDKey($0) else { return false }
                    return claimedKeys.contains(key)
                }
                if profiles[idx].triggerBundleIDs.count != beforeCount {
                    changed = true
                }
            }
            if profiles[targetIdx].triggerBundleIDs != cleaned {
                profiles[targetIdx].triggerBundleIDs = cleaned
                changed = true
            }
            return changed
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

    /// Remove a single bundle ID from a profile's overflow pins without
    /// mutating visible `pinnedBundleIDs` or `identityOverrides`. Preserves
    /// the relative order of remaining overflow pins. Strict no-op (returns
    /// `false` with zero `objectWillChange` notifications or persistence
    /// writes) when `bundleID` is blank, `profileID` is missing, or no
    /// overflow entry matches after whitespace normalization.
    @discardableResult
    public func removeOverflowPinnedBundleID(_ bundleID: String, for profileID: UUID) -> Bool {
        guard let normalized = Self.normalizedBundleID(bundleID) else { return false }
        let targetKey = normalized.lowercased()
        var removedProfileName: String?
        mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            let beforeCount = profiles[idx].overflowPinnedBundleIDs.count
            profiles[idx].overflowPinnedBundleIDs.removeAll {
                Self.normalizedBundleIDKey($0) == targetKey
            }
            guard profiles[idx].overflowPinnedBundleIDs.count != beforeCount else { return false }
            removedProfileName = profiles[idx].name
            return true
        }
        guard let removedProfileName else { return false }
        HaloLog.settings.info("Removed overflow pin \(normalized) from profile '\(removedProfileName)'")
        return true
    }

    @discardableResult
    public func removeOverflowPinnedBundleID(_ bundleID: String) -> Bool {
        removeOverflowPinnedBundleID(bundleID, for: activeProfileID)
    }

    public func setPinnedBundleID(_ id: String?, at slot: Int) {
        setPinnedBundleID(id, at: slot, for: activeProfile.id)
    }

    /// Pin (or clear, when `id` is `nil`/blank) `slot` in a specific profile
    /// without mutating the currently active profile if they differ.
    /// Safely no-ops when `profileID` does not exist or `slot` is out of range.
    public func setPinnedBundleID(_ id: String?, at slot: Int, for profileID: UUID) {
        loadProfilesIfNeeded()
        guard let idx = _profiles.firstIndex(where: { $0.id == profileID }) else { return }
        let n = max(4, min(12, _profiles[idx].slotCount))
        guard (0..<n).contains(slot) else { return }
        let normalized = Self.normalizedBundleID(id)
        var profile = _profiles[idx]
        // Realign before the mutation in case the array drifted
        // from the profile's `slotCount`.
        if profile.pinnedBundleIDs.count != n {
            profile = profile.resizing(slotCount: n)
        }
        if let normalized {
            let targetKey = normalized.lowercased()
            for index in profile.pinnedBundleIDs.indices where index != slot {
                if Self.normalizedBundleIDKey(profile.pinnedBundleIDs[index]) == targetKey {
                    profile.pinnedBundleIDs[index] = nil
                }
            }
            profile.overflowPinnedBundleIDs.removeAll {
                Self.normalizedBundleIDKey($0) == targetKey
            }
        }
        profile.pinnedBundleIDs[slot] = normalized
        guard profile != _profiles[idx] else { return }
        objectWillChange.send()
        _profiles[idx] = profile
        writeProfiles(_profiles, activeID: _activeProfileID)
    }

    /// Swap the pinned bundle IDs at two slots within the active profile.
    /// No-op when either index is out of range or both indices are equal.
    public func swapPins(at slotA: Int, and slotB: Int) {
        swapPins(at: slotA, and: slotB, for: activeProfile.id)
    }

    /// Swap the pinned bundle IDs at two slots within a specific profile
    /// without mutating the currently active profile if they differ.
    /// No-op when `profileID` does not exist, either index is out of range,
    /// or both indices are equal.
    public func swapPins(at slotA: Int, and slotB: Int, for profileID: UUID) {
        performSlotSwap(slotA, slotB, for: profileID, guardRunningDockApps: false)
    }

    /// Rotate all pinned slots in the active profile by `delta` positions
    /// (`+1` clockwise, `-1` counter-clockwise). No-op when the active
    /// profile mirrors live Dock apps or has no pinned slots.
    public func rotateActiveProfilePins(by delta: Int) {
        let current = activeProfile
        guard current.slotSource != .runningDockApps,
              current.pinnedBundleIDs.contains(where: { Self.normalizedBundleID($0) != nil })
        else { return }
        let activeID = activeProfileID
        var rotatedName: String?
        var rotatedSlotCount = 0
        mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == activeID }) else { return false }
            let rotated = profiles[idx].rotatingPins(by: delta)
            guard rotated != profiles[idx] else { return false }
            profiles[idx] = rotated
            rotatedName = rotated.name
            rotatedSlotCount = rotated.slotCount
            return true
        }
        if let name = rotatedName {
            HaloLog.settings.info("Rotated pins by \(delta) in profile '\(name)' (slots: \(rotatedSlotCount))")
        }
    }

    /// Swap two pinned slot positions in the active profile. No-op when the
    /// active profile mirrors live Dock apps, indices are out of range, or
    /// `first == second`.
    public func swapActiveProfileSlots(_ first: Int, _ second: Int) {
        performSlotSwap(first, second, for: activeProfile.id, guardRunningDockApps: true)
    }

    private func performSlotSwap(
        _ first: Int,
        _ second: Int,
        for profileID: UUID,
        guardRunningDockApps: Bool
    ) {
        var swappedName: String?
        mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            if guardRunningDockApps, profiles[idx].slotSource == .runningDockApps { return false }
            let swapped = profiles[idx].swappingSlots(first, second)
            guard swapped != profiles[idx] else { return false }
            profiles[idx] = swapped
            swappedName = swapped.name
            return true
        }
        if let name = swappedName {
            HaloLog.settings.info("Swapped slots \(first) and \(second) in profile '\(name)'")
        }
    }

    // MARK: - Live curation (⌘P / ALL context menu)

    /// True when `bundleID` is pinned in the active profile, either in a
    /// pinned slot (including any unaligned trailing slot before resize) or
    /// in the overflow list.
    public func isPinnedInActiveProfile(_ bundleID: String) -> Bool {
        guard let targetKey = Self.normalizedBundleIDKey(bundleID) else { return false }
        let profile = activeProfile
        return profile.pinnedBundleIDs.contains {
            Self.normalizedBundleIDKey($0) == targetKey
        } || profile.overflowPinnedBundleIDs.contains {
            Self.normalizedBundleIDKey($0) == targetKey
        }
    }

    /// Pin `bundleID` into the active profile, or unpin it if it is
    /// already pinned. Pinning uses `preferredSlot` when it is in range and
    /// empty (so Wheel ⌘P pins in place), otherwise fills the first empty
    /// slot, or appends to the overflow list when every slot is taken.
    /// Unpinning clears only the matching entries, so other pins keep their
    /// slots. Profiles backed by `.runningDockApps` are left untouched.
    @discardableResult
    public func togglePinInActiveProfile(
        bundleID: String,
        preferredSlot: Int? = nil
    ) -> PinToggleOutcome {
        guard activeProfile.slotSource != .runningDockApps else { return .unsupportedSlotSource }
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return .unpinned }
        let targetKey = trimmed.lowercased()
        let n = slotCount
        objectWillChange.send()
        var outcome = PinToggleOutcome.unpinned
        updateActiveProfile { profile in
            profile = profile.resizing(slotCount: n)
            let wasPinned = profile.pinnedBundleIDs.contains {
                Self.normalizedBundleIDKey($0) == targetKey
            } || profile.overflowPinnedBundleIDs.contains {
                Self.normalizedBundleIDKey($0) == targetKey
            }
            if wasPinned {
                profile.pinnedBundleIDs = profile.pinnedBundleIDs.map {
                    Self.normalizedBundleIDKey($0) == targetKey ? nil : $0
                }
                profile.overflowPinnedBundleIDs.removeAll {
                    Self.normalizedBundleIDKey($0) == targetKey
                }
                outcome = .unpinned
            } else if let preferred = preferredSlot,
                      preferred >= 0 && preferred < profile.pinnedBundleIDs.count,
                      Self.normalizedBundleID(profile.pinnedBundleIDs[preferred]) == nil {
                profile.pinnedBundleIDs[preferred] = trimmed
                outcome = .pinned(slotIndex: preferred)
            } else if let slot = profile.pinnedBundleIDs.firstIndex(where: { Self.normalizedBundleID($0) == nil }) {
                profile.pinnedBundleIDs[slot] = trimmed
                outcome = .pinned(slotIndex: slot)
            } else {
                profile.overflowPinnedBundleIDs.append(trimmed)
                outcome = .pinnedToOverflow
            }
        }
        HaloLog.settings.info("Live curation \(String(describing: outcome)) \(trimmed) in profile '\(activeProfile.name)'")
        return outcome
    }

    // MARK: - Identity color override (projected from active profile)

    public func identityOverride(for bundleID: String) -> IdentityColor? {
        identityOverride(for: bundleID, in: activeProfile.id)
    }

    /// Return the identity color override for `bundleID` in a specific profile,
    /// or `nil` when `profileID` does not exist or `bundleID` is blank.
    /// Checks exact trimmed key first, then falls back deterministically to a
    /// case-insensitive trimmed match.
    public func identityOverride(for bundleID: String, in profileID: UUID) -> IdentityColor? {
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return nil }
        loadProfilesIfNeeded()
        guard let overrides = _profiles.first(where: { $0.id == profileID })?.identityOverrides else {
            return nil
        }
        if let exact = overrides[trimmed] {
            return exact
        }
        let targetKey = trimmed.lowercased()
        for key in ProfileTransfer.canonicalFirstKeys(in: overrides) {
            if Self.normalizedBundleIDKey(key) == targetKey {
                return overrides[key]
            }
        }
        return nil
    }

    public func setIdentityOverride(_ color: IdentityColor?, for bundleID: String) {
        setIdentityOverride(color, for: bundleID, in: activeProfile.id)
    }

    /// Set (or clear, when `color` is `nil`) the identity color override for
    /// `bundleID` in a specific profile without mutating the currently active
    /// profile if they differ. Strict no-op when `profileID` does not exist,
    /// `bundleID` is blank, or the sanitized override is unchanged.
    public func setIdentityOverride(_ color: IdentityColor?, for bundleID: String, in profileID: UUID) {
        guard let trimmed = Self.normalizedBundleID(bundleID) else { return }
        let targetKey = trimmed.lowercased()
        let sanitized = color?.sanitized()
        mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            let matchingKeys = profiles[idx].identityOverrides.keys.filter {
                Self.normalizedBundleIDKey($0) == targetKey
            }
            if let sanitized {
                if matchingKeys.count == 1,
                   let existingKey = matchingKeys.first,
                   existingKey == existingKey.trimmingCharacters(in: .whitespacesAndNewlines),
                   profiles[idx].identityOverrides[existingKey] == sanitized {
                    return false
                }
                for key in matchingKeys {
                    profiles[idx].identityOverrides.removeValue(forKey: key)
                }
                profiles[idx].identityOverrides[trimmed] = sanitized
                return true
            } else {
                guard !matchingKeys.isEmpty else { return false }
                for key in matchingKeys {
                    profiles[idx].identityOverrides.removeValue(forKey: key)
                }
                return true
            }
        }
    }

    // MARK: - Bindings

    public func clearAllBindings() {
        clearAllBindings(for: activeProfile.id)
    }

    /// Clear all slot pins, overflow pins, and identity-colour overrides on
    /// `profileID` without mutating the currently active profile if they differ.
    /// Strict no-op (zero `objectWillChange` / writes) when `profileID` is not
    /// found or has no clearable bindings and already matches its clamped slot
    /// count.
    public func clearAllBindings(for profileID: UUID) {
        var clearedName: String?
        var clearedSlots = 0
        mutateProfiles { profiles in
            guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            let n = max(4, min(12, profiles[idx].slotCount))
            let clearedPins = Array<String?>(repeating: nil, count: n)
            guard profiles[idx].hasClearableBindings
                || profiles[idx].pinnedBundleIDs != clearedPins
                || !profiles[idx].overflowPinnedBundleIDs.isEmpty
                || !profiles[idx].identityOverrides.isEmpty
            else { return false }
            profiles[idx].pinnedBundleIDs = clearedPins
            profiles[idx].overflowPinnedBundleIDs = []
            profiles[idx].identityOverrides = [:]
            clearedName = profiles[idx].name
            clearedSlots = n
            return true
        }
        if let name = clearedName {
            HaloLog.settings.info("Cleared bindings in profile '\(name)' (slots: \(clearedSlots))")
        }
    }

    private static func normalizedBundleID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedBundleIDKey(_ raw: String?) -> String? {
        normalizedBundleID(raw)?.lowercased()
    }
}
