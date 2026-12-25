import AppKit
import HaloCore

public extension WhitelistSuggestions {
    /// Subset of `curated` whose app is currently installed on the user's
    /// system. We avoid seeding bundle IDs that resolve to a missing icon
    /// so the Whitelist tab never shows ghost rows.
    @MainActor
    static func installedSubset() -> [String] {
        filtered { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }
}
