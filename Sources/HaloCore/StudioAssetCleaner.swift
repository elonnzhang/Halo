import Foundation

/// Outcome of a single `StudioAssetCleaner.prune` pass over a Studio storage
/// root's `themes` and `assets` directories.
public struct StudioAssetPruneReport: Equatable, Sendable {
    public let removedThemes: Int
    public let removedAssetIDs: Set<UUID>
    public let abortedDueToUnreadableTheme: Bool

    public init(
        removedThemes: Int,
        removedAssetIDs: Set<UUID>,
        abortedDueToUnreadableTheme: Bool
    ) {
        self.removedThemes = removedThemes
        self.removedAssetIDs = removedAssetIDs
        self.abortedDueToUnreadableTheme = abortedDueToUnreadableTheme
    }
}

/// Pure Foundation filesystem garbage collector for Halo Studio theme files
/// (`<UUID>.json`) and sanitized image assets (`<UUID>.png`).
public enum StudioAssetCleaner {
    /// Removes stale `<UUID>.json` theme files for profiles outside
    /// `activeProfileIDs` (when provided), then removes `.png` files in
    /// `assetsDir` that are neither referenced by any live saved profile theme
    /// on disk nor listed in `extraReferenced`.
    ///
    /// Fails closed on asset pruning (`abortedDueToUnreadableTheme == true`,
    /// `removedAssetIDs.isEmpty`) if `themesDir` exists as a non-directory,
    /// cannot be enumerated, or any live profile's theme file is non-regular,
    /// unreadable, or throws from `loadTheme`.
    public static func prune(
        themesDir: URL,
        assetsDir: URL,
        activeProfileIDs: Set<UUID>?,
        extraReferenced: Set<UUID> = [],
        loadTheme: (URL) throws -> StudioTheme
    ) -> StudioAssetPruneReport {
        let fm = FileManager.default
        let hasAssetsDir = pathKind(assetsDir, fm: fm) == .directory
        if !hasAssetsDir && activeProfileIDs == nil {
            return StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        var referenced = extraReferenced
        var removedThemes = 0

        switch pathKind(themesDir, fm: fm) {
        case .missing:
            break
        case .other:
            return StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: true
            )
        case .directory:
            guard let themeFiles = try? fm.contentsOfDirectory(
                at: themesDir,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else {
                return StudioAssetPruneReport(
                    removedThemes: 0,
                    removedAssetIDs: [],
                    abortedDueToUnreadableTheme: true
                )
            }

            var liveDecodeFailed = false
            for fileURL in themeFiles where fileURL.pathExtension.lowercased() == "json" {
                let stem = fileURL.deletingPathExtension().lastPathComponent
                guard let profileID = UUID(uuidString: stem) else { continue }

                if let activeProfileIDs, !activeProfileIDs.contains(profileID) {
                    guard isRegularFile(fileURL) else { continue }
                    do {
                        try fm.removeItem(at: fileURL)
                        removedThemes += 1
                    } catch {
                        continue
                    }
                    continue
                }

                guard hasAssetsDir, !liveDecodeFailed else { continue }
                guard isRegularFile(fileURL) else {
                    liveDecodeFailed = true
                    continue
                }
                do {
                    let theme = try loadTheme(fileURL)
                    referenced.formUnion(theme.referencedAssetIDs)
                } catch {
                    liveDecodeFailed = true
                }
            }

            if liveDecodeFailed {
                return StudioAssetPruneReport(
                    removedThemes: removedThemes,
                    removedAssetIDs: [],
                    abortedDueToUnreadableTheme: true
                )
            }
        }

        guard hasAssetsDir else {
            return StudioAssetPruneReport(
                removedThemes: removedThemes,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        guard let assetFiles = try? fm.contentsOfDirectory(
            at: assetsDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return StudioAssetPruneReport(
                removedThemes: removedThemes,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        var onDiskByID: [UUID: [URL]] = [:]
        for fileURL in assetFiles where fileURL.pathExtension.lowercased() == "png" {
            guard isRegularFile(fileURL) else { continue }
            let stem = fileURL.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem) else { continue }
            onDiskByID[id, default: []].append(fileURL)
        }

        let orphans = StudioTheme.orphanAssetIDs(onDisk: Set(onDiskByID.keys), referenced: referenced)
        var removedAssetIDs: Set<UUID> = []
        for id in orphans {
            guard let urls = onDiskByID[id] else { continue }
            for url in urls {
                do {
                    try fm.removeItem(at: url)
                    removedAssetIDs.insert(id)
                } catch {
                    continue
                }
            }
        }

        return StudioAssetPruneReport(
            removedThemes: removedThemes,
            removedAssetIDs: removedAssetIDs,
            abortedDueToUnreadableTheme: false
        )
    }

    private enum PathKind {
        case missing
        case directory
        case other
    }

    /// Inspects the final path component with `lstat` semantics (never follows
    /// symlinks, including dangling symlinks) so symlinked roots never escape
    /// the Studio storage directory or bypass fail-closed theme checks.
    private static func pathKind(_ url: URL, fm: FileManager) -> PathKind {
        do {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            if (attrs[.type] as? FileAttributeType) == .typeDirectory {
                return .directory
            }
            return .other
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileReadNoSuchFileError {
            return .missing
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain
            && error.code == Int(ENOENT) {
            return .missing
        } catch {
            return .other
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }
}
