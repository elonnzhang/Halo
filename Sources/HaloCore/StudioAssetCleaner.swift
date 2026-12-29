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

/// Pure Foundation + Darwin filesystem garbage collector and private atomic
/// writer for Halo Studio theme files (`<UUID>.json`) and sanitized image
/// assets (`<UUID>.png`).
public enum StudioAssetCleaner {
    /// Result of a descriptor-anchored, symlink-safe regular file read.
    public enum ReadPrivateFileResult: Equatable, Sendable {
        case missing
        case data(Data)
        case rejected
    }

    /// Ensures `directory` exists as a real (non-symlink) directory and tightens
    /// its POSIX permissions to `0700` via `fchmod(2)` on an `O_NOFOLLOW`
    /// directory descriptor.
    public static func ensurePrivateDirectory(_ directory: URL) throws {
        let dirfd = try openOrCreatePrivateDirectory(directory)
        _ = Darwin.close(dirfd)
    }

    /// Returns `true` iff `filename` inside `directory` is an existing regular
    /// file (never a symlink, directory, or FIFO) whose byte size lies in
    /// `minBytes...maxBytes`, verified via an `O_NOFOLLOW` directory descriptor
    /// and `fstatat(..., AT_SYMLINK_NOFOLLOW)`.
    public static func privateRegularFileExists(
        named filename: String,
        in directory: URL,
        minBytes: Int = 1,
        maxBytes: Int = Int.max
    ) -> Bool {
        guard minBytes >= 0, maxBytes >= minBytes, isValidSingleComponentFilename(filename) else {
            return false
        }
        guard case .opened(let dirfd) = openDirectoryNoFollow(directory) else {
            return false
        }
        defer { _ = Darwin.close(dirfd) }

        var st = stat()
        let (statRC, _) = filename.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fstatat(dirfd, cName, &st, AT_SYMLINK_NOFOLLOW)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0
        else {
            return false
        }
        return st.st_size >= Int64(minBytes) && st.st_size <= Int64(maxBytes)
    }

    /// Reads regular file `filename` inside `directory` via an `O_NOFOLLOW`
    /// directory descriptor (`open` + `openat` + `fstat(S_IFREG)`), bounded to
    /// `maxBytes`. Returns `.missing` only for `ENOENT` on `directory` or
    /// `filename`, and `.rejected` for invalid inputs, symlinked parent
    /// directories, non-regular entries, oversized files, or I/O errors.
    public static func readPrivateRegularFile(
        named filename: String,
        in directory: URL,
        maxBytes: Int
    ) -> ReadPrivateFileResult {
        guard maxBytes >= 0, isValidSingleComponentFilename(filename) else {
            return .rejected
        }

        let dirfd: Int32
        switch openDirectoryNoFollow(directory) {
        case .missing:
            return .missing
        case .other:
            return .rejected
        case .opened(let openedFD):
            dirfd = openedFD
        }
        defer { _ = Darwin.close(dirfd) }

        let (fd, openErr) = filename.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.openat(dirfd, cName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        if fd < 0 {
            return openErr == ENOENT ? .missing : .rejected
        }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Int64(maxBytes)
        else {
            return .rejected
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), maxBytes))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remaining = maxBytes - data.count
            let want = remaining >= buffer.count ? buffer.count : (remaining + 1)
            let (count, readErr) = buffer.withUnsafeMutableBytes { raw -> (ssize_t, Int32) in
                guard let base = raw.baseAddress else { return (-1, EINVAL) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                if count > remaining {
                    return .rejected
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
                continue
            } else {
                return .rejected
            }
        }
        return .data(data)
    }

    /// Removes regular file `filename` inside `directory` via an `O_NOFOLLOW`
    /// directory descriptor (`fstatat(..., AT_SYMLINK_NOFOLLOW)` + `unlinkat`).
    /// Refuses invalid filenames, symlinked parent directories, and non-regular
    /// entries without touching any external target.
    public static func removePrivateRegularFile(
        named filename: String,
        in directory: URL
    ) -> Bool {
        guard isValidSingleComponentFilename(filename) else {
            return false
        }
        guard case .opened(let dirfd) = openDirectoryNoFollow(directory) else {
            return false
        }
        defer { _ = Darwin.close(dirfd) }
        return unlinkRegularEntry(filename, in: dirfd)
    }

    /// Atomically writes `data` to `filename` inside `directory` with private
    /// `0700` directory permissions and `0600` file permissions without
    /// following symlinks at either the directory or destination path.
    ///
    /// Rejects invalid filenames (`""`, `"."`, `".."`, or containing `/` or
    /// `\0`), symlinked directories, and non-regular existing destinations
    /// (symlinks, directories, FIFOs). Cleans up the temporary sibling file on
    /// any failure after creation.
    public static func writePrivateAtomic(
        _ data: Data,
        filename: String,
        in directory: URL
    ) throws {
        guard isValidSingleComponentFilename(filename) else {
            throw POSIXError(.EINVAL)
        }

        let dirfd = try openOrCreatePrivateDirectory(directory)
        defer { _ = Darwin.close(dirfd) }

        var destStat = stat()
        let (statResult, statErr) = filename.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fstatat(dirfd, cName, &destStat, AT_SYMLINK_NOFOLLOW)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        if statResult == 0 {
            let fileType = destStat.st_mode & S_IFMT
            if fileType == S_IFLNK {
                throw POSIXError(.ELOOP)
            }
            guard fileType == S_IFREG else {
                throw POSIXError(fileType == S_IFDIR ? .EISDIR : .EPERM)
            }
        } else {
            guard statErr == ENOENT else {
                throw posixError(statErr)
            }
        }

        let tmpName = ".\(filename).\(UUID().uuidString).tmp"
        let (fd, openErr) = tmpName.withCString { cTmp in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.openat(
                    dirfd,
                    cTmp,
                    O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                    mode_t(0o600)
                )
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard fd >= 0 else {
            throw posixError(openErr)
        }

        var fdClosed = false
        var tempRenamed = false
        defer {
            if !fdClosed {
                _ = Darwin.close(fd)
            }
            if !tempRenamed {
                _ = tmpName.withCString { cTmp in
                    DiagnosticLog.retryOnEINTR {
                        let rc = Darwin.unlinkat(dirfd, cTmp, 0)
                        return (rc, rc < 0 ? errno : 0)
                    }
                }
            }
        }

        let (chmodRC, chmodErr) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fchmod(fd, mode_t(0o600))
            return (rc, rc < 0 ? errno : 0)
        }
        if chmodRC != 0 {
            throw posixError(chmodErr)
        }

        if !data.isEmpty {
            var writeErr: Int32 = 0
            data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var offset = 0
                let total = rawBuffer.count
                while offset < total {
                    let written = Darwin.write(fd, base.advanced(by: offset), total - offset)
                    if written > 0 {
                        offset += written
                    } else if written < 0 {
                        let err = errno
                        if err == EINTR {
                            continue
                        }
                        writeErr = err == 0 ? EIO : err
                        return
                    } else {
                        writeErr = EIO
                        return
                    }
                }
            }
            if writeErr != 0 {
                throw posixError(writeErr)
            }
        }

        fdClosed = true
        let closeRC = Darwin.close(fd)
        let closeErr = closeRC == 0 ? Int32(0) : errno
        if DiagnosticLog.isFatalCloseError(rc: closeRC, errnoValue: closeErr) {
            throw posixError(closeErr)
        }

        let (renameResult, renameErr) = tmpName.withCString { cTmp in
            filename.withCString { cDst in
                DiagnosticLog.retryOnEINTR {
                    let rc = Darwin.renameat(dirfd, cTmp, dirfd, cDst)
                    return (rc, rc < 0 ? errno : 0)
                }
            }
        }
        guard renameResult == 0 else {
            throw posixError(renameErr)
        }
        tempRenamed = true
    }

    private static func openOrCreatePrivateDirectory(_ directory: URL) throws -> Int32 {
        guard directory.isFileURL,
              !directory.path(percentEncoded: false).utf8.contains(0)
        else {
            throw POSIXError(.EINVAL)
        }
        let standardized = directory.standardizedFileURL
        let path = normalizedNoFollowPath(standardized)
        guard !path.isEmpty, !path.utf8.contains(0) else {
            throw POSIXError(.EINVAL)
        }
        var (dirfd, openErr) = path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.open(cPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        if dirfd < 0 {
            guard openErr == ENOENT else {
                throw posixError(openErr)
            }
            try FileManager.default.createDirectory(
                at: standardized,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let (reopenedFD, reopenErr) = path.withCString { cPath in
                DiagnosticLog.retryOnEINTR {
                    let opened = Darwin.open(cPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                    return (opened, opened < 0 ? errno : 0)
                }
            }
            guard reopenedFD >= 0 else {
                throw posixError(reopenErr)
            }
            dirfd = reopenedFD
        }

        var st = stat()
        let (statRC, statErr) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(dirfd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0 else {
            _ = Darwin.close(dirfd)
            throw posixError(statErr)
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            _ = Darwin.close(dirfd)
            throw POSIXError(.ENOTDIR)
        }
        let (chmodRC, chmodErr) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fchmod(dirfd, mode_t(0o700))
            return (rc, rc < 0 ? errno : 0)
        }
        guard chmodRC == 0 else {
            _ = Darwin.close(dirfd)
            throw posixError(chmodErr)
        }
        return dirfd
    }

    private static func isValidSingleComponentFilename(_ filename: String) -> Bool {
        !filename.isEmpty
            && filename != "."
            && filename != ".."
            && !filename.contains("/")
            && !filename.utf8.contains(0)
    }

    private static func normalizedNoFollowPath(_ url: URL) -> String {
        var path = url.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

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
        guard url.isFileURL, !url.path(percentEncoded: false).utf8.contains(0) else { return .other }
        let path = normalizedNoFollowPath(url.standardizedFileURL)
        guard !path.isEmpty, !path.utf8.contains(0) else { return .other }
        let (fd, openErr) = path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.open(cPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        if fd < 0 {
            return openErr == ENOENT ? .missing : .other
        }
        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            Darwin.close(fd)
            return .other
        }
        return .opened(fd)
    }

    /// Reads all directory entry names (excluding `.` and `..`, including
    /// `UF_HIDDEN` and dot-files) from an already-open directory descriptor.
    private static func readEntryNames(in dirfd: Int32) -> [String]? {
        let (dupFD, _) = DiagnosticLog.retryOnEINTR {
            let fd = Darwin.fcntl(dirfd, F_DUPFD_CLOEXEC, 0)
            return (fd, fd < 0 ? errno : 0)
        }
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
                let err = errno
                if err == EINTR {
                    continue
                }
                return err == 0 ? names : nil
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
        let (statRC, _) = name.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fstatat(dirfd, cName, &st, AT_SYMLINK_NOFOLLOW)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        return statRC == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    /// Atomically opens `name` relative to `dirfd` without following symlinks
    /// or blocking on FIFOs, verifies `S_IFREG` and `st_size <= maxBytes`, and
    /// reads at most `maxBytes` bytes.
    private static func readRegularEntryData(_ name: String, in dirfd: Int32, maxBytes: Int) -> Data? {
        guard maxBytes > 0 else { return nil }
        let (fd, _) = name.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.openat(dirfd, cName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Int64(maxBytes)
        else { return nil }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), maxBytes))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remaining = maxBytes - data.count
            let want = remaining >= buffer.count ? buffer.count : (remaining + 1)
            let (count, readErr) = buffer.withUnsafeMutableBytes { raw -> (ssize_t, Int32) in
                guard let base = raw.baseAddress else { return (-1, EINVAL) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                if count > remaining {
                    return nil
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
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
        let (rc, _) = name.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let result = Darwin.unlinkat(dirfd, cName, 0)
                return (result, result < 0 ? errno : 0)
            }
        }
        return rc == 0
    }
}
