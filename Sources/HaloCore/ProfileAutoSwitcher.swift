import Foundation

/// Pure state machine governing automatic profile switching by frontmost app.
///
/// When the user manually switches profiles (via Tab, pill click, or menu bar)
/// while app X is frontmost, Halo latches `manualOverrideAppBundleID = X` so
/// it won't fight the user by switching back while they stay in app X. As soon
/// as a *different* regular app Y activates, the override clears and bound
/// auto-switch rules apply again.
public struct ProfileAutoSwitcher: Sendable, Equatable {
    /// Bundle ID of the frontmost app during which the user last made an
    /// explicit manual profile switch. Cleared automatically on the next
    /// activation of any different app.
    public private(set) var manualOverrideAppBundleID: String?

    public init(manualOverrideAppBundleID: String? = nil) {
        self.manualOverrideAppBundleID = manualOverrideAppBundleID
    }

    /// Record that the user explicitly switched profiles while `bundleID`
    /// was frontmost. Subsequent auto-switch checks for the same `bundleID`
    /// are suppressed until another app becomes frontmost.
    public mutating func noteManualSwitch(whileFrontmost bundleID: String?) {
        guard let bundleID, !bundleID.isEmpty else {
            manualOverrideAppBundleID = nil
            return
        }
        manualOverrideAppBundleID = bundleID
    }

    /// Record that `bundleID` became frontmost even while auto-switching is
    /// temporarily deferred (for example, while the wheel or grid is visible).
    /// Clears any stale manual override from a previous app.
    public mutating func noteFrontmostApp(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if let override = manualOverrideAppBundleID, override != bundleID {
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
        guard !bundleID.isEmpty else { return nil }

        // Switching to a different app clears any previous manual override
        // even if auto-switch is currently disabled, so stale overrides do
        // not linger when the user turns auto-switch back on later.
        if let override = manualOverrideAppBundleID {
            if override == bundleID {
                return nil
            }
            manualOverrideAppBundleID = nil
        }

        guard isEnabled else { return nil }

        guard let match = profiles.first(where: { $0.triggerBundleIDs.contains(bundleID) }),
              match.id != activeProfileID
        else {
            return nil
        }
        return match.id
    }
}
