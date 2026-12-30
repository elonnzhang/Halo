import Foundation

/// Pure search-ranking and section-ordering logic for `AppListPicker`.
///
/// Ranks matches across all apps by `GridState.fuzzyScore(query:app:)` first,
/// breaking equal-score ties in favor of currently running apps. When the best
/// overall match is not running, the `"All applications"` section renders above
/// `"Running now"` so the highlighted `Return` target is always the first tile.
public enum AppPickerSearch {
    public struct Result: Equatable, Sendable {
        public let running: [GridState.GridApp]
        public let installed: [GridState.GridApp]
        public let topMatchID: String?
        public let showsInstalledSectionFirst: Bool

        public var isEmpty: Bool {
            running.isEmpty && installed.isEmpty
        }

        public init(
            running: [GridState.GridApp],
            installed: [GridState.GridApp],
            topMatchID: String?,
            showsInstalledSectionFirst: Bool
        ) {
            self.running = running
            self.installed = installed
            self.topMatchID = topMatchID
            self.showsInstalledSectionFirst = showsInstalledSectionFirst
        }
    }

    public static func rank(
        apps: [GridState.GridApp],
        query: String,
        runningBundleIDs: Set<String>
    ) -> Result {
        let trimmed = GridState.trimmedSearchQuery(query)
        let runningKeys = GridState.normalizedBundleIDKeys(runningBundleIDs)
        if trimmed.isEmpty {
            let sorted = apps.sorted(by: alphabeticalOrder)
            var running: [GridState.GridApp] = []
            var installed: [GridState.GridApp] = []
            for app in sorted {
                let isRunning = !runningKeys.isEmpty
                    && (app.normalizedBundleIDKey.map(runningKeys.contains) ?? false)
                if isRunning {
                    running.append(app)
                } else {
                    installed.append(app)
                }
            }
            return Result(
                running: running,
                installed: installed,
                topMatchID: nil,
                showsInstalledSectionFirst: false
            )
        }

        let ranked = apps
            .compactMap { app -> (app: GridState.GridApp, score: Int, isRunning: Bool)? in
                guard let score = GridState.fuzzyScore(query: trimmed, app: app), score > 0 else {
                    return nil
                }
                let isRunning = !runningKeys.isEmpty
                    && (app.normalizedBundleIDKey.map(runningKeys.contains) ?? false)
                return (app, score, isRunning)
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
                return alphabeticalOrder(lhs.app, rhs.app)
            }

        var running: [GridState.GridApp] = []
        var installed: [GridState.GridApp] = []
        for entry in ranked {
            if entry.isRunning {
                running.append(entry.app)
            } else {
                installed.append(entry.app)
            }
        }

        let topMatchID = ranked.first?.app.bundleID
        let showsInstalledSectionFirst = ranked.first.map { !$0.isRunning } ?? false

        return Result(
            running: running,
            installed: installed,
            topMatchID: topMatchID,
            showsInstalledSectionFirst: showsInstalledSectionFirst
        )
    }

    public static func shouldAnimateSkeleton(
        reduceMotion: Bool,
        isWindowActive: Bool,
        isHostPaused: Bool = false
    ) -> Bool {
        !reduceMotion && isWindowActive && !isHostPaused
    }

    public static func shouldRunCatalogWork(
        isWindowActive: Bool,
        isHostPaused: Bool = false
    ) -> Bool {
        isWindowActive && !isHostPaused
    }

    public static func shouldResumePrefetch(
        isWindowActive: Bool,
        isLoading: Bool,
        hasCompletedPrefetch: Bool,
        hasPendingEntries: Bool,
        isHostPaused: Bool = false
    ) -> Bool {
        isWindowActive && !isHostPaused && !isLoading && !hasCompletedPrefetch && hasPendingEntries
    }

    private static func alphabeticalOrder(_ lhs: GridState.GridApp, _ rhs: GridState.GridApp) -> Bool {
        let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if nameOrder != .orderedSame {
            return nameOrder == .orderedAscending
        }
        return lhs.bundleID < rhs.bundleID
    }
}
