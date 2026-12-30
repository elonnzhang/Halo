import Foundation

/// Snapshot of the Mac's current display setup used by display-aware
/// automatic profile switching.
public struct DisplayTopology: Equatable, Sendable {
    public let screenCount: Int
    public let hasExternalDisplay: Bool

    public init(screenCount: Int, hasExternalDisplay: Bool) {
        self.screenCount = max(0, screenCount)
        self.hasExternalDisplay = hasExternalDisplay
    }

    /// Returns whether this display topology satisfies `trigger`.
    /// `.any` never triggers an automatic switch on its own, and a transient
    /// zero-screen snapshot (`screenCount == 0`) matches no display trigger.
    public func matches(_ trigger: ProfileDisplayTrigger) -> Bool {
        switch trigger {
        case .any:
            return false
        case .builtInOnly:
            return screenCount > 0 && !hasExternalDisplay
        case .externalDisplay:
            return screenCount > 0 && hasExternalDisplay
        }
    }
}

/// Pure state machine governing automatic profile switching by frontmost app
/// and display topology.
///
/// When the user manually switches profiles (via Tab, pill click, or menu bar)
/// while app X is frontmost, Halo latches `manualOverrideAppBundleID = X` so
/// it won't fight the user by switching back while they stay in app X. As soon
/// as a *different* regular app Y activates, or the display topology changes,
/// the override clears and bound auto-switch rules apply again.
public struct ProfileAutoSwitcher: Sendable, Equatable {
    /// Bundle ID of the frontmost app during which the user last made an
    /// explicit manual profile switch. Cleared automatically on the next
    /// activation of any different app or when the display topology changes.
    public private(set) var manualOverrideAppBundleID: String?
    /// Last observed display topology. Duplicate notifications reporting the
    /// same topology are ignored so wake events do not re-trigger switching.
    public private(set) var lastTopology: DisplayTopology?

    public init(
        manualOverrideAppBundleID: String? = nil,
        lastTopology: DisplayTopology? = nil
    ) {
        self.manualOverrideAppBundleID = Self.normalizedBundleID(manualOverrideAppBundleID)
        self.lastTopology = lastTopology
    }

    private static func normalizedBundleID(_ bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func bundleIDKey(_ bundleID: String?) -> String? {
        normalizedBundleID(bundleID)?.lowercased()
    }

    /// Record that the user explicitly switched profiles while `bundleID`
    /// was frontmost. Subsequent auto-switch checks for the same `bundleID`
    /// are suppressed until another app becomes frontmost.
    public mutating func noteManualSwitch(whileFrontmost bundleID: String?) {
        manualOverrideAppBundleID = Self.normalizedBundleID(bundleID)
    }

    /// Record that `bundleID` became frontmost even while auto-switching is
    /// temporarily deferred (for example, while the wheel or grid is visible).
    /// Clears any stale manual override from a previous app.
    public mutating func noteFrontmostApp(_ bundleID: String) {
        guard let normalizedKey = Self.bundleIDKey(bundleID) else { return }
        if let overrideKey = Self.bundleIDKey(manualOverrideAppBundleID), overrideKey != normalizedKey {
            manualOverrideAppBundleID = nil
        }
    }

    /// Resolve whether activating `bundleID` should auto-switch to a
    /// different profile.
    ///
    /// - Returns: The matching profile's UUID if `isEnabled`, not suppressed
    ///   by an active manual override for `bundleID`, and a profile other
    ///   than `activeProfileID` contains `bundleID` in `triggerBundleIDs`;
    ///   otherwise `nil`.
    public mutating func targetProfile(
        forFrontmostBundleID bundleID: String,
        profiles: [BindingProfile],
        activeProfileID: UUID,
        isEnabled: Bool
    ) -> UUID? {
        guard let normalizedKey = Self.bundleIDKey(bundleID) else { return nil }

        // Switching to a different app clears any previous manual override
        // even if auto-switch is currently disabled, so stale overrides do
        // not linger when the user turns auto-switch back on later.
        if let overrideKey = Self.bundleIDKey(manualOverrideAppBundleID) {
            if overrideKey == normalizedKey {
                return nil
            }
            manualOverrideAppBundleID = nil
        }

        guard isEnabled else { return nil }

        guard let match = profiles.first(where: { profile in
            profile.triggerBundleIDs.contains { Self.bundleIDKey($0) == normalizedKey }
        }),
              match.id != activeProfileID
        else {
            return nil
        }
        return match.id
    }

    /// Resolve whether a change in display topology should auto-switch to a
    /// different profile.
    ///
    /// - Returns: The first matching profile's UUID whose `displayTrigger` is
    ///   not `.any`, matches `topology`, and differs from `activeProfileID`;
    ///   otherwise `nil`. Transient zero-screen snapshots (`screenCount == 0`)
    ///   return `nil` without mutating state. Screen-count changes that do not
    ///   change `hasExternalDisplay` (for example entering/leaving clamshell
    ///   mode or attaching/detaching a second external monitor while already
    ///   using an external display) update `lastTopology` and return `nil`
    ///   without clearing `manualOverrideAppBundleID`.
    public mutating func targetProfile(
        forDisplayTopology topology: DisplayTopology,
        profiles: [BindingProfile],
        activeProfileID: UUID,
        isEnabled: Bool
    ) -> UUID? {
        guard topology.screenCount > 0 else {
            return nil
        }

        if let previous = lastTopology,
           previous.screenCount > 0,
           previous.hasExternalDisplay == topology.hasExternalDisplay {
            lastTopology = topology
            return nil
        }

        lastTopology = topology
        manualOverrideAppBundleID = nil

        guard isEnabled else { return nil }

        guard let match = profiles.first(where: {
            $0.displayTrigger != .any && topology.matches($0.displayTrigger)
        }), match.id != activeProfileID
        else {
            return nil
        }
        return match.id
    }
}

// MARK: - AppPreferences display trigger helpers

extension AppPreferences {
    /// Return the display topology trigger bound to `profileID`.
    public func displayTrigger(for profileID: UUID) -> ProfileDisplayTrigger {
        profiles.first(where: { $0.id == profileID })?.displayTrigger ?? .any
    }

    /// Return the names of all other profiles that currently own `trigger`,
    /// or `[]` when `trigger == .any` or no other profile holds it.
    public func otherProfileNamesOwningDisplayTrigger(
        _ trigger: ProfileDisplayTrigger,
        excluding profileID: UUID
    ) -> [String] {
        guard trigger != .any else { return [] }
        return profiles
            .filter { $0.id != profileID && $0.displayTrigger == trigger }
            .map(\.name)
    }

    /// Return the name of another profile that already owns `trigger`, or `nil`
    /// when `trigger == .any` or no other profile holds it.
    public func otherProfileNameOwningDisplayTrigger(
        _ trigger: ProfileDisplayTrigger,
        excluding profileID: UUID
    ) -> String? {
        otherProfileNamesOwningDisplayTrigger(trigger, excluding: profileID).first
    }

    /// Update the display topology trigger bound to `profileID` and persist.
    /// When `trigger != .any`, clears any other profile holding `trigger` back
    /// to `.any` inside the same atomic write.
    public func setDisplayTrigger(_ trigger: ProfileDisplayTrigger, for profileID: UUID) {
        mutateProfiles { list in
            guard let targetIdx = list.firstIndex(where: { $0.id == profileID }) else {
                return false
            }

            var changed = false
            if trigger != .any {
                for idx in list.indices where idx != targetIdx && list[idx].displayTrigger == trigger {
                    list[idx].displayTrigger = .any
                    changed = true
                }
            }

            if list[targetIdx].displayTrigger != trigger {
                list[targetIdx].displayTrigger = trigger
                changed = true
            }

            guard changed else { return false }

            HaloLog.settings.info(
                "Set display trigger for profile '\(list[targetIdx].name)' to \(trigger.rawValue)"
            )
            return true
        }
    }
}
