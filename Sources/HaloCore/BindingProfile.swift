import Foundation

/// How unpinned wheel slots are populated for a profile.
public enum ProfileSlotSource: String, Codable, CaseIterable, Sendable {
    /// Explicit pins plus Top-N usage ranking (MFU / Balanced / MRU).
    case usageAndPins
    /// Live regular GUI apps currently open in the macOS Dock.
    case runningDockApps
}

/// Display-topology condition under which Halo automatically switches to a profile.
public enum ProfileDisplayTrigger: String, Codable, CaseIterable, Sendable {
    /// No display-based auto-switching (default).
    case any
    /// Trigger when only the built-in display is active (no external display).
    case builtInOnly
    /// Trigger when an external display is connected.
    case externalDisplay
}

/// One named profile's worth of bindings. v1.2 scope: pinned slots,
/// overflow pins, identity-colour overrides. v1.3 deepening:
/// `slotCount`, `tint`, and `frequencyProfile` moved per-profile so each
/// scene can have its own wheel size, ambient identity colour, and
/// ranking strategy. Everything else (`whitelist.v1`, hotkey, layout,
/// language, sound, …) stays user-global on `AppPreferences`.
public struct BindingProfile: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var pinnedBundleIDs: [String?]
    public var overflowPinnedBundleIDs: [String]
    public var identityOverrides: [String: IdentityColor]
    /// How many slots this profile shows. Clamped to 4...12 on read/write
    /// just like the legacy global value. v1.2 plists lack this key —
    /// `Codable` falls through to the default decoder, so the
    /// `nilDecodingFallback` in `init(from:)` synthesises it from the
    /// pin-array length below.
    public var slotCount: Int
    /// Ambient profile tint applied to the wheel's halo glow when no slot
    /// is hovered. `nil` keeps Halo's idle look untinted (current
    /// behaviour). Picker UI ships in v1.3.
    public var tint: IdentityColor?
    /// Ranking strategy applied to the Top-N feed for this profile.
    /// Decoder default is `.balanced` so v1.2 plists still load; the
    /// `AppPreferences` migration backfills the legacy global value on
    /// the first v1.3 load so users don't silently lose their setting.
    public var frequencyProfile: FrequencyProfile
    /// Bundle IDs of apps whose activation automatically switches Halo
    /// to this profile when global auto-switch is enabled. Decoder
    /// defaults to `[]` so existing stored profiles load without migration.
    public var triggerBundleIDs: [String]
    /// Source used to populate unpinned wheel slots. Decoder defaults to
    /// `.usageAndPins` so existing v1.2/v1.3 plists decode cleanly.
    public var slotSource: ProfileSlotSource
    /// Display topology condition that automatically switches Halo to this
    /// profile when global auto-switch is enabled. Decoder defaults to
    /// `.any` so existing stored profiles load without migration.
    public var displayTrigger: ProfileDisplayTrigger
    /// Spatial Memory Mode: when `true` and `slotSource == .usageAndPins`,
    /// the wheel shows only explicit pins at their configured directions;
    /// usage never auto-fills or reshuffles unpinned slots. Decoder
    /// defaults to `false` so existing stored profiles load unchanged.
    public var spatialMemoryMode: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        pinnedBundleIDs: [String?] = Array(repeating: nil, count: 8),
        overflowPinnedBundleIDs: [String] = [],
        identityOverrides: [String: IdentityColor] = [:],
        slotCount: Int = 8,
        tint: IdentityColor? = nil,
        frequencyProfile: FrequencyProfile = .balanced,
        triggerBundleIDs: [String] = [],
        slotSource: ProfileSlotSource = .usageAndPins,
        displayTrigger: ProfileDisplayTrigger = .any,
        spatialMemoryMode: Bool = false
    ) {
        self.id = id
        self.name = name
        self.pinnedBundleIDs = pinnedBundleIDs
        self.overflowPinnedBundleIDs = overflowPinnedBundleIDs
        self.identityOverrides = identityOverrides
        self.slotCount = max(4, min(12, slotCount))
        self.tint = tint
        self.frequencyProfile = frequencyProfile
        self.triggerBundleIDs = triggerBundleIDs
        self.slotSource = slotSource
        self.displayTrigger = displayTrigger
        self.spatialMemoryMode = spatialMemoryMode
    }

    /// Custom decoder so v1.2/v1.3 plists (which lack `slotCount`, `tint`,
    /// `frequencyProfile`, `triggerBundleIDs`, `slotSource`, or
    /// `displayTrigger`) still load.
    /// Missing `slotCount` inherits the pin-array length so the profile keeps
    /// rendering at whatever width it was last sized to; missing `tint`
    /// stays `nil`; missing `frequencyProfile` defaults to `.balanced`
    /// and gets overwritten by `AppPreferences.migrateFrequencyIntoProfilesIfNeeded()`
    /// on first launch after upgrade; missing `triggerBundleIDs` defaults to `[]`;
    /// missing `slotSource` defaults to `.usageAndPins`; missing
    /// `displayTrigger` defaults to `.any`; missing `spatialMemoryMode`
    /// defaults to `false`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let pins = try c.decode([String?].self, forKey: .pinnedBundleIDs)
        let overflow = try c.decode([String].self, forKey: .overflowPinnedBundleIDs)
        let overrides = try c.decode([String: IdentityColor].self, forKey: .identityOverrides)
        let inferredSlotCount = max(4, min(12, pins.count))
        let slotCount = (try c.decodeIfPresent(Int.self, forKey: .slotCount)) ?? inferredSlotCount
        let tint = try c.decodeIfPresent(IdentityColor.self, forKey: .tint)
        let frequency = (try c.decodeIfPresent(FrequencyProfile.self, forKey: .frequencyProfile)) ?? .balanced
        let triggers = (try c.decodeIfPresent([String].self, forKey: .triggerBundleIDs)) ?? []
        let slotSource = (try c.decodeIfPresent(ProfileSlotSource.self, forKey: .slotSource)) ?? .usageAndPins
        let displayTrigger = (try c.decodeIfPresent(ProfileDisplayTrigger.self, forKey: .displayTrigger)) ?? .any
        let spatialMemoryMode = (try c.decodeIfPresent(Bool.self, forKey: .spatialMemoryMode)) ?? false
        self.init(
            id: id,
            name: name,
            pinnedBundleIDs: pins,
            overflowPinnedBundleIDs: overflow,
            identityOverrides: overrides,
            slotCount: slotCount,
            tint: tint,
            frequencyProfile: frequency,
            triggerBundleIDs: triggers,
            slotSource: slotSource,
            displayTrigger: displayTrigger,
            spatialMemoryMode: spatialMemoryMode
        )
    }

    /// Whether Spatial Memory Mode actually applies: the flag only affects
    /// usage-ranked profiles, so a `.runningDockApps` profile carrying a
    /// stale `true` keeps its normal behaviour.
    public var isSpatialMemoryActive: Bool {
        spatialMemoryMode && slotSource == .usageAndPins
    }

    /// Whether this profile has any slot pins, hidden overflow pins, or
    /// identity-colour overrides that `AppPreferences.clearAllBindings()` clears.
    public var hasClearableBindings: Bool {
        pinnedBundleIDs.contains { Self.normalizedBundleID($0) != nil }
            || overflowPinnedBundleIDs.contains { Self.normalizedBundleID($0) != nil }
            || identityOverrides.keys.contains { Self.normalizedBundleID($0) != nil }
    }

    /// Whether an empty live-wheel slot at `slot` can be pinned via the Pin
    /// picker. `.runningDockApps` mirrors live Dock apps and disables live
    /// wheel curation (matching `togglePinInActiveProfile` /
    /// `rotateActiveProfilePins` / `swapActiveProfileSlots`), while Settings'
    /// `BindingWheelView` retains explicit `0..<slotCount` pinning.
    public func canPinEmptySlot(at slot: Int) -> Bool {
        guard slotSource != .runningDockApps else { return false }
        let clampedCount = max(4, min(12, slotCount))
        return (0..<clampedCount).contains(slot)
    }

    /// Launchable pinned bundle IDs visible on the active wheel: capped to
    /// `slotCount` (clamped to `4...12`), trimmed of whitespace/newlines,
    /// omitting blank entries, and deduplicated case-insensitively in slot order.
    public var launchablePinnedBundleIDs: [String] {
        let limit = max(4, min(12, slotCount))
        var seenKeys: Set<String> = []
        var result: [String] = []
        for raw in pinnedBundleIDs.prefix(limit) {
            guard let trimmed = Self.normalizedBundleID(raw),
                  seenKeys.insert(trimmed.lowercased()).inserted
            else { continue }
            result.append(trimmed)
        }
        return result
    }
}

/// Resolution produced when reconciling an open empty-slot Pin picker window
/// against the live `AppPreferences.profiles` array.
public enum PinPickerSessionResolution: Equatable, Sendable {
    case keep(profileName: String?)
    case dismiss
}

/// Pure policy deciding whether an open Pin picker window targeting
/// `(profileID, slot)` stays open (with an updated title when profile count or
/// name changed) or must dismiss because the profile or slot is no longer
/// pinnable.
public enum PinPickerSessionPolicy {
    public static func reconcile(
        profileID: UUID,
        slot: Int,
        profiles: [BindingProfile]
    ) -> PinPickerSessionResolution {
        guard let profile = profiles.first(where: { $0.id == profileID }),
              profile.canPinEmptySlot(at: slot)
        else {
            return .dismiss
        }
        return .keep(profileName: profiles.count > 1 ? profile.name : nil)
    }
}

extension BindingProfile {
    /// Preset profile whose unpinned slots live-mirror the user's currently
    /// open Dock apps.
    public static func dockRunningDefault(slotCount: Int = 8) -> BindingProfile {
        let clamped = max(4, min(12, slotCount))
        return BindingProfile(
            name: "Default",
            pinnedBundleIDs: Array(repeating: nil, count: clamped),
            slotCount: clamped,
            slotSource: .runningDockApps
        )
    }

    /// Canonical default profile used at first launch and as last-resort
    /// self-heal when no profiles exist. Defaults to live open Dock apps
    /// with 8 slots so new installs work immediately without setup.
    public static func freshDefault() -> BindingProfile {
        dockRunningDefault()
    }

    /// Return a new profile with its pin array resized to `newN`. Same
    /// shrink/grow semantics the old `AppPreferences.resizePinned(from:to:)`
    /// used: shrinking spills trailing non-nil pins into overflow; growing
    /// refills leading nil slots from overflow in order.
    public func resizing(slotCount newN: Int) -> BindingProfile {
        let clamped = max(4, min(12, newN))
        var copy = self
        copy.slotCount = clamped

        var pins = Self.normalizedUniquePins(pinnedBundleIDs)
        let overflow: [String]

        if clamped < pins.count {
            let remainingPins = Array(pins.prefix(clamped))
            let visibleKeys = Set(remainingPins.compactMap { $0?.lowercased() })
            overflow = Self.normalizedOverflow(
                overflowPinnedBundleIDs,
                spilled: pins[clamped...].compactMap { $0 },
                excludingKeys: visibleKeys
            )
            pins = remainingPins
        } else if clamped > pins.count {
            pins.append(contentsOf: Array(repeating: nil, count: clamped - pins.count))
            var visibleKeys = Set(pins.compactMap { $0?.lowercased() })
            var remaining: [String] = []
            var remainingKeys: Set<String> = []
            for raw in overflowPinnedBundleIDs {
                guard let id = Self.normalizedBundleID(raw) else { continue }
                let key = id.lowercased()
                guard !visibleKeys.contains(key) else { continue }
                if let firstEmpty = pins.firstIndex(where: { $0 == nil }) {
                    pins[firstEmpty] = id
                    visibleKeys.insert(key)
                } else if remainingKeys.insert(key).inserted {
                    remaining.append(id)
                }
            }
            overflow = remaining
        } else {
            let visibleKeys = Set(pins.compactMap { $0?.lowercased() })
            overflow = Self.normalizedOverflow(overflowPinnedBundleIDs, excludingKeys: visibleKeys)
        }

        copy.pinnedBundleIDs = pins
        copy.overflowPinnedBundleIDs = overflow
        return copy
    }

    /// Return a new profile with `pinnedBundleIDs` (normalized to `slotCount`
    /// clamped to `4...12`, preserving `nil` gaps) rotated by `delta` positions:
    /// `+1` moves slot `i` clockwise to `(i + 1) % n`;
    /// `-1` moves slot `i` counter-clockwise to `(i - 1 + n) % n`.
    /// No-op when `delta % n == 0` or all slots are `nil`.
    /// All other fields (`overflowPinnedBundleIDs`, `identityOverrides`,
    /// `spatialMemoryMode`, `displayTrigger`, `tint`, …) are preserved unchanged.
    public func rotatingPins(by delta: Int) -> BindingProfile {
        let n = max(4, min(12, slotCount))
        let rem = delta % n
        let shift = rem >= 0 ? rem : rem + n
        guard shift != 0 else { return self }

        let base = normalizingPinnedLength(to: n)
        let normalized = base.pinnedBundleIDs
        guard normalized.contains(where: { $0 != nil }) else { return self }

        var rotated = Array<String?>(repeating: nil, count: n)
        for i in 0..<n {
            rotated[(i + shift) % n] = normalized[i]
        }

        var copy = base
        copy.slotCount = n
        copy.pinnedBundleIDs = rotated
        return copy
    }

    /// Return a new profile with `pinnedBundleIDs[first]` and
    /// `pinnedBundleIDs[second]` swapped when both indices are within
    /// `0..<max(4, min(12, slotCount))` and `first != second`. No-op otherwise.
    public func swappingSlots(_ first: Int, _ second: Int) -> BindingProfile {
        let n = max(4, min(12, slotCount))
        guard (0..<n).contains(first),
              (0..<n).contains(second),
              first != second
        else { return self }

        let base = normalizingPinnedLength(to: n)
        var pins = base.pinnedBundleIDs
        guard pins[first] != pins[second] else { return self }
        pins.swapAt(first, second)

        var copy = base
        copy.slotCount = n
        copy.pinnedBundleIDs = pins
        return copy
    }

    /// Ensures `slotCount` is clamped to `4...12`, `pinnedBundleIDs.count == slotCount`,
    /// and normalizes visible and overflow bundle IDs (trimming whitespace,
    /// coercing blanks to `nil`, deduplicating across regions). Excess trailing
    /// non-empty pins spill into `overflowPinnedBundleIDs` rather than being
    /// dropped; short arrays are padded with `nil` without pulling from
    /// `overflowPinnedBundleIDs`.
    internal func normalizingPinnedLength(to n: Int) -> BindingProfile {
        let clamped = max(4, min(12, n))
        var copy = self
        copy.slotCount = clamped
        let normalizedPins = Self.normalizedUniquePins(pinnedBundleIDs)
        let remainingPins: [String?]
        let spilled: [String]
        if normalizedPins.count > clamped {
            remainingPins = Array(normalizedPins.prefix(clamped))
            spilled = normalizedPins[clamped...].compactMap { $0 }
        } else if normalizedPins.count < clamped {
            remainingPins = normalizedPins + Array(repeating: nil, count: clamped - normalizedPins.count)
            spilled = []
        } else {
            remainingPins = normalizedPins
            spilled = []
        }
        let visibleKeys = Set(remainingPins.compactMap { $0?.lowercased() })
        copy.pinnedBundleIDs = remainingPins
        copy.overflowPinnedBundleIDs = Self.normalizedOverflow(
            copy.overflowPinnedBundleIDs,
            spilled: spilled,
            excludingKeys: visibleKeys
        )
        return copy
    }

    private static func normalizedBundleID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedUniquePins(_ rawPins: [String?]) -> [String?] {
        var seenKeys: Set<String> = []
        return rawPins.map { raw in
            guard let id = normalizedBundleID(raw),
                  seenKeys.insert(id.lowercased()).inserted
            else { return nil }
            return id
        }
    }

    private static func normalizedOverflow(
        _ rawOverflow: [String],
        spilled: [String] = [],
        excludingKeys visibleKeys: Set<String>
    ) -> [String] {
        var cleaned: [String] = []
        var seenKeys: Set<String> = []
        for raw in rawOverflow {
            guard let id = normalizedBundleID(raw) else { continue }
            let key = id.lowercased()
            guard !visibleKeys.contains(key),
                  seenKeys.insert(key).inserted
            else { continue }
            cleaned.append(id)
        }
        for id in spilled {
            let key = id.lowercased()
            guard !visibleKeys.contains(key),
                  seenKeys.insert(key).inserted
            else { continue }
            cleaned.append(id)
        }
        return cleaned
    }
}

extension AppPreferences {
    /// Spatial Memory Mode for the *active* profile. Persists through the
    /// same atomic profile write path as the other per-profile settings.
    public var spatialMemoryMode: Bool {
        get { activeProfile.spatialMemoryMode }
        set {
            let activeID = activeProfileID
            mutateProfiles { profiles in
                guard let idx = profiles.firstIndex(where: { $0.id == activeID }),
                      profiles[idx].spatialMemoryMode != newValue
                else { return false }
                profiles[idx].spatialMemoryMode = newValue
                return true
            }
        }
    }
}
