import Darwin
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

/// Pure Foundation + Darwin filesystem garbage collector for Halo Studio theme
/// files (`<UUID>.json`) and sanitized image assets (`<UUID>.png`).
public enum StudioAssetCleaner {
    /// Removes stale `<UUID>.json` theme files for profiles outside
    /// `activeProfileIDs` (when provided), then removes `.png` files in
    /// `assetsDir` that are neither referenced by any live saved profile theme
    /// on disk nor listed in `extraReferenced`.
    ///
    /// Reads each live theme directly through the already-open `themesDir`
    /// descriptor via `openat(themesFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)`
    /// with `fstat(S_IFREG)` and a `maxThemeBytes` cap, eliminating both
    /// parent-directory symlink swaps and unbounded/FIFO reads.
    public static func prune(
        themesDir: URL,
        assetsDir: URL,
        activeProfileIDs: Set<UUID>?,
        extraReferenced: Set<UUID> = [],
        maxThemeBytes: Int = StudioThemePackage.maxStoredThemeBytes,
        decodeTheme: (Data) throws -> StudioTheme = StudioThemePackage.decodeSavedTheme
    ) -> StudioAssetPruneReport {
        pruneImpl(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: activeProfileIDs,
            extraReferenced: extraReferenced,
            readLiveTheme: { themesFD, name in
                guard maxThemeBytes > 0,
                      let data = readRegularEntryData(name, in: themesFD, maxBytes: maxThemeBytes)
                else { return nil }
                return try decodeTheme(data)
            }
        )
    }

    /// Path-based overload retained for custom `loadTheme(URL)` callers/tests.
    /// Still opens `themesDir` and `assetsDir` with `O_DIRECTORY | O_NOFOLLOW`
    /// and verifies regular files via `fstatat(..., AT_SYMLINK_NOFOLLOW)`
    /// before delegating to `loadTheme`. Prefer the descriptor-bound
    /// `decodeTheme:` overload for TOCTOU-free bounded reads.
    public static func prune(
        themesDir: URL,
        assetsDir: URL,
        activeProfileIDs: Set<UUID>?,
        extraReferenced: Set<UUID> = [],
        loadTheme: (URL) throws -> StudioTheme
    ) -> StudioAssetPruneReport {
        pruneImpl(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: activeProfileIDs,
            extraReferenced: extraReferenced,
            readLiveTheme: { themesFD, name in
                guard isRegularEntry(name, in: themesFD) else { return nil }
                let fileURL = themesDir.appendingPathComponent(name, isDirectory: false)
                return try loadTheme(fileURL)
            }
        )
    }

    private static func pruneImpl(
        themesDir: URL,
        assetsDir: URL,
        activeProfileIDs: Set<UUID>?,
        extraReferenced: Set<UUID>,
        readLiveTheme: (Int32, String) throws -> StudioTheme?
    ) -> StudioAssetPruneReport {
        let assetsOpen = openDirectoryNoFollow(assetsDir)
        defer {
            if case .opened(let fd) = assetsOpen {
                Darwin.close(fd)
            }
        }
        let assetsFD: Int32?
        if case .opened(let fd) = assetsOpen {
            assetsFD = fd
        } else {
            assetsFD = nil
        }
        let hasAssetsDir = assetsFD != nil
        if !hasAssetsDir && activeProfileIDs == nil {
            return StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        var referenced = extraReferenced
        var removedThemes = 0

        switch openDirectoryNoFollow(themesDir) {
        case .missing:
            break
        case .other:
            return StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: true
            )
        case .opened(let themesFD):
            defer { Darwin.close(themesFD) }
            guard let themeEntries = readEntryNames(in: themesFD) else {
                return StudioAssetPruneReport(
                    removedThemes: 0,
                    removedAssetIDs: [],
                    abortedDueToUnreadableTheme: true
                )
            }

            var liveDecodeFailed = false
            for name in themeEntries.sorted() {
                guard let profileID = uuidStem(forEntryName: name, expectedExtension: "json") else {
                    continue
                }

                if let activeProfileIDs, !activeProfileIDs.contains(profileID) {
                    if unlinkRegularEntry(name, in: themesFD) {
                        removedThemes += 1
                    }
                    continue
                }

                guard hasAssetsDir, !liveDecodeFailed else { continue }
                do {
                    guard let theme = try readLiveTheme(themesFD, name) else {
                        liveDecodeFailed = true
                        continue
                    }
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

        guard let assetsFD else {
            return StudioAssetPruneReport(
                removedThemes: removedThemes,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        guard let assetEntries = readEntryNames(in: assetsFD) else {
            return StudioAssetPruneReport(
                removedThemes: removedThemes,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: false
            )
        }

        var onDiskByID: [UUID: [String]] = [:]
        for name in assetEntries.sorted() {
            guard let id = uuidStem(forEntryName: name, expectedExtension: "png") else {
                continue
            }
            guard isRegularEntry(name, in: assetsFD) else { continue }
            onDiskByID[id, default: []].append(name)
        }

        let orphans = StudioTheme.orphanAssetIDs(onDisk: Set(onDiskByID.keys), referenced: referenced)
        var removedAssetIDs: Set<UUID> = []
        for id in orphans {
            guard let names = onDiskByID[id] else { continue }
            for name in names {
                if unlinkRegularEntry(name, in: assetsFD) {
                    removedAssetIDs.insert(id)
                }
            }
        }

        return StudioAssetPruneReport(
            removedThemes: removedThemes,
            removedAssetIDs: removedAssetIDs,
            abortedDueToUnreadableTheme: false
        )
    }

    private enum DirectoryOpenResult {
        case missing
        case opened(Int32)
        case other
    }

    /// Opens `url` as a real directory without following a final-component
    /// symlink (`O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK`) and
    /// confirms `S_ISDIR` on the opened descriptor.
    private static func openDirectoryNoFollow(_ url: URL) -> DirectoryOpenResult {
        let fd = url.path.withCString { path in
            Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        if fd < 0 {
            return errno == ENOENT ? .missing : .other
        }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            Darwin.close(fd)
            return .other
        }
        return .opened(fd)
    }

    /// Reads all directory entry names (excluding `.` and `..`, including
    /// `UF_HIDDEN` and dot-files) from an already-open directory descriptor.
    private static func readEntryNames(in dirfd: Int32) -> [String]? {
        let dupFD = Darwin.fcntl(dirfd, F_DUPFD_CLOEXEC, 0)
        guard dupFD >= 0 else { return nil }
        guard let dir = Darwin.fdopendir(dupFD) else {
            Darwin.close(dupFD)
            return nil
        }
        defer { Darwin.closedir(dir) }

        var names: [String] = []
        while true {
            errno = 0
            guard let entryPtr = Darwin.readdir(dir) else {
                return errno == 0 ? names : nil
            }
            var entry = entryPtr.pointee
            let name: String? = withUnsafeBytes(of: &entry.d_name) { raw in
                let len = min(Int(entry.d_namlen), raw.count)
                return String(bytes: raw.prefix(len), encoding: .utf8)
            }
            guard let name, name != ".", name != ".." else { continue }
            names.append(name)
        }
    }

    /// Parses `<UUID>.<ext>` (case-insensitive extension). Dot-prefixed files
    /// such as `.<UUID>.json` or `.DS_Store` naturally return `nil` because
    /// `UUID(uuidString:)` rejects leading dots and non-UUID stems.
    private static func uuidStem(forEntryName name: String, expectedExtension ext: String) -> UUID? {
        let suffixLength = ext.count + 1
        guard name.count > suffixLength else { return nil }
        let dotIndex = name.index(name.endIndex, offsetBy: -suffixLength)
        guard name[dotIndex] == "." else { return nil }
        let extPart = name[name.index(after: dotIndex)...]
        guard extPart.lowercased() == ext else { return nil }
        return UUID(uuidString: String(name[..<dotIndex]))
    }

    /// Checks via `fstatat(..., AT_SYMLINK_NOFOLLOW)` that `name` inside
    /// `dirfd` is a regular file (never a symlink, directory, or FIFO).
    private static func isRegularEntry(_ name: String, in dirfd: Int32) -> Bool {
        var st = stat()
        let ok = name.withCString { cName in
            Darwin.fstatat(dirfd, cName, &st, AT_SYMLINK_NOFOLLOW) == 0
        }
        return ok && (st.st_mode & S_IFMT) == S_IFREG
    }

    /// Atomically opens `name` relative to `dirfd` without following symlinks
    /// or blocking on FIFOs, verifies `S_IFREG` and `st_size <= maxBytes`, and
    /// reads at most `maxBytes` bytes.
    private static func readRegularEntryData(_ name: String, in dirfd: Int32, maxBytes: Int) -> Data? {
        guard maxBytes > 0 else { return nil }
        let fd = name.withCString { cName in
            Darwin.openat(dirfd, cName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Int64(maxBytes)
        else { return nil }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), maxBytes))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> ssize_t in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                if data.count + count > maxBytes { return nil }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        return data
    }

    /// Verifies `name` is a regular file inside `dirfd` and unlinks it via
    /// `unlinkat(dirfd, name, 0)`, which never deletes directories and never
    /// follows directory symlinks outside `dirfd`.
    private static func unlinkRegularEntry(_ name: String, in dirfd: Int32) -> Bool {
        guard isRegularEntry(name, in: dirfd) else { return false }
        return name.withCString { cName in
            Darwin.unlinkat(dirfd, cName, 0) == 0
        }
    }
}
