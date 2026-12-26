import AppKit
import HaloCore

public extension WhitelistSuggestions {
    /// Subset of `curated` whose app is currently installed on the user's
    /// system. We avoid seeding bundle IDs that resolve to a missing icon
    /// so the Whitelist tab never shows ghost rows.
    ///
    /// Thread-safe (`NSWorkspace.urlForApplication(withBundleIdentifier:)` is
    /// thread-safe) and queries LaunchServices directly rather than going
    /// through `AppIconResolver.applicationURL(for:)` so probing uninstalled
    /// curated suggestions does not evict user/wheel entries from the bounded
    /// negative cache.
    nonisolated static func installedSubset() -> [String] {
        filtered { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    /// Runs `installedSubset()` off the main actor so LaunchServices probes
    /// never block UI frames, propagating cooperative cancellation between
    /// LaunchServices lookups.
    nonisolated static func installedSubsetAsync() async -> [String] {
        let worker = Task.detached(priority: .userInitiated) { () -> [String] in
            var installed: [String] = []
            for bundleID in curated {
                guard !Task.isCancelled else { return [] }
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
                    installed.append(bundleID)
                }
            }
            return installed
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
