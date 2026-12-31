import Darwin
import Foundation

/// Bundles Halo's rolling log file (and the previous-rotation copy, if
/// present) into a single text file the user can attach to a bug report.
///
/// Unlike the previous implementation, this does NOT shell out to the
/// `log` CLI — `log show` against the unified archive fails on macOS 26
/// in certain configurations. Reading our own file is always reliable.
public enum DiagnosticLog {
    public enum ExportError: Error, LocalizedError {
        case noDownloads
        case noLogYet
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noDownloads:
                return "Could not locate the user's Downloads folder."
            case .noLogYet:
                return "No log entries have been recorded yet — try summoning Halo or interacting with Settings first."
            case .writeFailed(let msg):
                return "Failed to write diagnostic file: \(msg)."
            }
        }
    }

    /// Collapse a leading user home directory prefix to `~` so exported logs
    /// never leak `/Users/<username>/...` (including case-insensitive APFS
    /// variants, `/private` aliases, and repeated slashes) while leaving
    /// sibling prefixes such as `/Users/alice2` and non-home paths intact.
    public static func redactedPath(
        _ path: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        let normalizedHome = normalizePathForRedaction(homeDirectory)
        guard !normalizedHome.isEmpty, normalizedHome != "/" else { return path }

        let normalizedPath = normalizePathForRedaction(path)
        guard !normalizedPath.isEmpty else { return path }

        let posixLocale = Locale(identifier: "en_US_POSIX")
        var homeCandidates = [normalizedHome]
        let privatePrefix = "/private/"
        if let range = normalizedHome.range(
            of: privatePrefix,
            options: [.anchored, .caseInsensitive],
            locale: posixLocale
        ) {
            let stripped = "/" + String(normalizedHome[range.upperBound...])
            if stripped != "/" {
                homeCandidates.append(stripped)
            }
        } else if normalizedHome.hasPrefix("/"),
                  normalizedHome.caseInsensitiveCompare("/private") != .orderedSame {
            homeCandidates.append("/private" + normalizedHome)
        }

        for candidate in homeCandidates {
            guard let matchRange = normalizedPath.range(
                of: candidate,
                options: [.anchored, .caseInsensitive],
                locale: posixLocale
            ) else {
                continue
            }
            let remainder = normalizedPath[matchRange.upperBound...]
            if remainder.isEmpty {
                return "~"
            }
            if remainder.first == "/" {
                return "~" + String(remainder)
            }
        }
        return path
    }

    private static func normalizePathForRedaction(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("/") {
            var stack: [Substring] = []
            for component in raw.split(separator: "/", omittingEmptySubsequences: true) {
                if component == "." {
                    continue
                }
                if component == ".." {
                    if !stack.isEmpty {
                        stack.removeLast()
                    }
                    continue
                }
                stack.append(component)
            }
            return stack.isEmpty ? "/" : "/" + stack.joined(separator: "/")
        }
        var normalized = ""
        normalized.reserveCapacity(raw.count)
        var previousWasSlash = false
        for ch in raw {
            if ch == "/" {
                if !previousWasSlash {
                    normalized.append(ch)
                    previousWasSlash = true
                }
            } else {
                normalized.append(ch)
                previousWasSlash = false
            }
        }
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    /// Maximum number of bytes read from any single log file during export
    /// (6 MiB, leaving headroom above HaloLog's 5 MiB rotation cap while
    /// preventing unbounded memory allocation).
    public static let maxExportFileBytes = 6 * 1024 * 1024

    /// Retries a POSIX syscall wrapper returning `(rc, errno)` while it fails
    /// with `rc < 0 && err == EINTR`.
    internal static func retryOnEINTR(_ body: () -> (Int32, Int32)) -> (Int32, Int32) {
        while true {
            let (rc, err) = body()
            if rc < 0 && err == EINTR {
                continue
            }
            return (rc, err)
        }
    }

    /// Retries a POSIX syscall wrapper returning `(rc, errno)` while it fails
    /// with `rc < 0 && err == EINTR`, checking `isCancelled` before each
    /// attempt (including retries) and throwing `CancellationError` if
    /// cancelled.
    internal static func retryOnEINTR(
        isCancelled: () -> Bool,
        _ body: () -> (Int32, Int32)
    ) throws -> (Int32, Int32) {
        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let (rc, err) = body()
            if rc < 0 && err == EINTR {
                continue
            }
            return (rc, err)
        }
    }

    /// On Darwin/macOS, `close(2)` always closes the descriptor even when
    /// interrupted by a signal (`EINTR`), so `close` must not be retried and
    /// `EINTR` is non-fatal.
    internal static func isFatalCloseError(rc: Int32, errnoValue: Int32) -> Bool {
        rc != 0 && errnoValue != EINTR
    }

    /// Opens a regular log file via its parent directory descriptor using
    /// `O_DIRECTORY | O_NOFOLLOW` on the parent and `openat(..., O_NOFOLLOW)`
    /// on the leaf, verifying `S_IFDIR` on the parent and `S_IFREG` on the
    /// file. Returns `-1` on invalid URLs, missing entries, symlinked parent
    /// directories, leaf symlinks, FIFOs, directories, or open errors.
    internal static func openRegularLogFileNoFollow(at url: URL) -> Int32 {
        guard url.isFileURL, !url.hasDirectoryPath else { return -1 }
        let standardized = url.standardizedFileURL

        let filename = standardized.lastPathComponent
        guard !filename.isEmpty,
              filename != ".",
              filename != "..",
              !filename.contains("/"),
              !filename.utf8.contains(0)
        else {
            return -1
        }

        var parentPath = standardized.deletingLastPathComponent().path
        while parentPath.count > 1 && parentPath.hasSuffix("/") {
            parentPath.removeLast()
        }
        guard !parentPath.isEmpty, !parentPath.utf8.contains(0) else { return -1 }

        let (dirfd, _) = parentPath.withCString { cParent in
            retryOnEINTR {
                let opened = Darwin.open(cParent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard dirfd >= 0 else { return -1 }

        var dirStat = stat()
        let (dirStatRC, _) = retryOnEINTR {
            let rc = Darwin.fstat(dirfd, &dirStat)
            return (rc, rc < 0 ? errno : 0)
        }
        guard dirStatRC == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR
        else {
            _ = Darwin.close(dirfd)
            return -1
        }

        let (fd, _) = filename.withCString { cName in
            retryOnEINTR {
                let opened = Darwin.openat(dirfd, cName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        _ = Darwin.close(dirfd)
        guard fd >= 0 else { return -1 }

        var fileStat = stat()
        let (fileStatRC, _) = retryOnEINTR {
            let rc = Darwin.fstat(fd, &fileStat)
            return (rc, rc < 0 ? errno : 0)
        }
        guard fileStatRC == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG
        else {
            _ = Darwin.close(fd)
            return -1
        }
        return fd
    }

    /// Aligns a trailing bounded chunk to a clean LF, CRLF, or bare-CR line
    /// boundary (or, when no line break exists in `data`, strips leading
    /// orphaned UTF-8 continuation bytes so strict UTF-8 decoders never fail
    /// on a mid-codepoint cut).
    internal static func alignBoundedChunk(
        _ data: Data,
        previousByte: UInt8?,
        truncated: Bool
    ) -> (data: Data, aligned: Bool) {
        if !truncated {
            return (data, true)
        }
        if previousByte == 0x0A {
            return (data, true)
        }
        if previousByte == 0x0D {
            if data.first == 0x0A {
                return (Data(data.dropFirst()), true)
            }
            return (data, true)
        }
        if let idx = data.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            var next = data.index(after: idx)
            if data[idx] == 0x0D, next < data.endIndex, data[next] == 0x0A {
                next = data.index(after: next)
            }
            return (next < data.endIndex ? Data(data[next...]) : Data(), true)
        }
        var idx = data.startIndex
        while idx < data.endIndex, (data[idx] & 0xC0) == 0x80 {
            idx = data.index(after: idx)
        }
        let stripped = idx > data.startIndex ? Data(data[idx...]) : data
        return (stripped, false)
    }

    /// Atomically opens `url` without following parent or leaf symlinks or
    /// blocking on FIFOs, verifies the open descriptor is a regular file, and
    /// reads at most `maxBytes` bytes (reading the trailing `maxBytes` when the
    /// file exceeds the cap so the most recent log entries are preserved).
    /// Returns `nil` on missing files, symlinks, FIFOs, directories, or read
    /// errors.
    internal static func readBoundedLogChunk(
        at url: URL,
        maxBytes: Int = maxExportFileBytes
    ) -> Data? {
        let fd = openRegularLogFileNoFollow(at: url)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0
        else { return nil }

        let limit = max(0, maxBytes)
        if limit == 0 { return Data() }

        let truncated = st.st_size > Int64(limit)
        var previousByte: UInt8?
        if truncated {
            let startOffset = st.st_size - Int64(limit)
            guard Darwin.lseek(fd, off_t(startOffset - 1), SEEK_SET) >= 0 else { return nil }
            var prevByte: UInt8 = 0
            while true {
                let (count, readErr): (ssize_t, Int32) = withUnsafeMutableBytes(of: &prevByte) { raw in
                    guard let base = raw.baseAddress else { return (-1, EINVAL) }
                    let n = Darwin.read(fd, base, 1)
                    return (n, n < 0 ? errno : 0)
                }
                if count == 1 {
                    previousByte = prevByte
                    break
                } else if count == 0 {
                    return Data()
                } else if readErr == EINTR {
                    continue
                } else {
                    return nil
                }
            }
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), limit))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < limit {
            let want = min(buffer.count, limit - data.count)
            let (count, readErr): (ssize_t, Int32) = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (-1, EINVAL) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
                continue
            } else {
                return nil
            }
        }

        return alignBoundedChunk(data, previousByte: previousByte, truncated: truncated).data
    }

    /// Concatenate the current log file (and the rotated previous one, if
    /// any) into `~/Downloads/Halo-diagnostic-<timestamp>.log`. Returns
    /// the destination URL.
    public static func export() throws -> URL {
        guard let downloads = FileManager.default.urls(
            for: .downloadsDirectory, in: .userDomainMask
        ).first else {
            throw ExportError.noDownloads
        }
        return try export(
            currentLogURL: HaloLog.logFileURL,
            rotatedLogURL: HaloLog.rotatedLogFileURL,
            destinationDirectory: downloads,
            flush: HaloLog.flush
        )
    }

    /// Maximum number of collision-avoidance suffixes tried when exporting into
    /// a directory that already contains `Halo-diagnostic-<timestamp>.log`.
    internal static let maxCollisionAttempts = 1000

    internal static func export(
        currentLogURL: URL,
        rotatedLogURL: URL,
        destinationDirectory: URL,
        flush: () -> Void,
        now: Date = Date()
    ) throws -> URL {
        flush()

        let rotatedChunk = readBoundedLogChunk(at: rotatedLogURL, maxBytes: maxExportFileBytes)
        let currentChunk = readBoundedLogChunk(at: currentLogURL, maxBytes: maxExportFileBytes)
        guard rotatedChunk != nil || currentChunk != nil else {
            throw ExportError.noLogYet
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let baseName = "Halo-diagnostic-\(stamp)"

        var body = Data()
        if let header = makeHeader(logPath: currentLogURL.path, now: now).data(using: .utf8) {
            body.append(header)
        }

        // Older rotated chunk first so the file reads chronologically.
        if let rotatedChunk {
            body.append("\n===== halo.log.1 (rotated) =====\n".data(using: .utf8) ?? Data())
            body.append(rotatedChunk)
        }

        if let currentChunk {
            body.append("\n===== halo.log (current) =====\n".data(using: .utf8) ?? Data())
            body.append(currentChunk)
        }

        let dest = try writePrivateFileWithoutOverwriting(
            body,
            baseName: baseName,
            extension: "log",
            in: destinationDirectory
        )

        HaloLog.settings.info("Exported diagnostic log to \(dest.lastPathComponent)")
        return dest
    }

    private static func isSafePathComponent(_ component: String) -> Bool {
        !component.isEmpty
            && component != "."
            && component != ".."
            && !component.contains("/")
            && !component.utf8.contains(0)
    }

    /// Anchors `directory` via `O_DIRECTORY | O_NOFOLLOW`, creates a `0600`
    /// temporary sibling file with `openat(..., O_CREAT | O_EXCL | O_NOFOLLOW)`,
    /// enforces `fchmod(fd, 0o600)`, writes all bytes, and publishes it to the
    /// first unused candidate name (`<baseName>.<ext>`, `<baseName>-2.<ext>`, …)
    /// without overwriting any existing file or following symlinks. Uses atomic
    /// `linkat(2)` + `unlinkat(2)` on filesystems supporting hard links
    /// (APFS/HFS+), falling back to atomic `renameatx_np(2)` (`RENAME_EXCL`)
    /// before `fstatat(2)` (`AT_SYMLINK_NOFOLLOW`) + `renameat(2)` if the
    /// filesystem rejects both hard links and exclusive renames.
    private static func writePrivateFileWithoutOverwriting(
        _ data: Data,
        baseName: String,
        extension ext: String,
        in directory: URL
    ) throws -> URL {
        guard directory.isFileURL else {
            throw ExportError.writeFailed("Destination directory is not a file URL")
        }
        guard isSafePathComponent(baseName), isSafePathComponent(ext) else {
            throw ExportError.writeFailed("Invalid diagnostic filename")
        }

        var dirPath = directory.standardizedFileURL.path
        while dirPath.count > 1 && dirPath.hasSuffix("/") {
            dirPath.removeLast()
        }
        guard !dirPath.isEmpty, !dirPath.utf8.contains(0) else {
            throw ExportError.writeFailed("Invalid destination directory path")
        }

        let (dirfd, dirOpenErr) = dirPath.withCString { cDir in
            retryOnEINTR {
                let opened = Darwin.open(cDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard dirfd >= 0 else {
            throw ExportError.writeFailed(String(cString: strerror(dirOpenErr)))
        }
        defer { _ = Darwin.close(dirfd) }

        var dirStat = stat()
        let (dirStatRC, statErr) = retryOnEINTR {
            let rc = Darwin.fstat(dirfd, &dirStat)
            return (rc, rc < 0 ? errno : 0)
        }
        if dirStatRC != 0 {
            throw ExportError.writeFailed(String(cString: strerror(statErr)))
        }
        guard (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            throw ExportError.writeFailed(String(cString: strerror(ENOTDIR)))
        }

        let tempName = ".\(baseName).\(UUID().uuidString).tmp"
        let (fd, openErr) = tempName.withCString { cTemp in
            retryOnEINTR {
                let opened = Darwin.openat(
                    dirfd,
                    cTemp,
                    O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                    mode_t(0o600)
                )
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard fd >= 0 else {
            throw ExportError.writeFailed(String(cString: strerror(openErr)))
        }
        var tempMoved = false
        defer {
            if !tempMoved {
                _ = tempName.withCString { cTemp in
                    retryOnEINTR {
                        let rc = Darwin.unlinkat(dirfd, cTemp, 0)
                        return (rc, rc < 0 ? errno : 0)
                    }
                }
            }
        }

        var writeErr: Int32 = 0
        let (chmodRC, chmodErr) = retryOnEINTR {
            let rc = Darwin.fchmod(fd, mode_t(0o600))
            return (rc, rc < 0 ? errno : 0)
        }
        if chmodRC != 0 {
            writeErr = chmodErr
        }
        if writeErr == 0 {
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
        }
        let closeRC = Darwin.close(fd)
        let closeErr = closeRC == 0 ? Int32(0) : errno
        if writeErr != 0 {
            throw ExportError.writeFailed(String(cString: strerror(writeErr)))
        }
        if isFatalCloseError(rc: closeRC, errnoValue: closeErr) {
            throw ExportError.writeFailed(String(cString: strerror(closeErr)))
        }

        var hardLinksUnsupported = false
        var renameExclUnsupported = false
        for attempt in 1...maxCollisionAttempts {
            let candidateName = attempt == 1 ? "\(baseName).\(ext)" : "\(baseName)-\(attempt).\(ext)"

            if !hardLinksUnsupported {
                let (linkResult, linkErr) = tempName.withCString { cTemp in
                    candidateName.withCString { cCandidate in
                        retryOnEINTR {
                            let rc = Darwin.linkat(dirfd, cTemp, dirfd, cCandidate, 0)
                            return (rc, rc < 0 ? errno : 0)
                        }
                    }
                }
                if linkResult == 0 {
                    _ = tempName.withCString { cTemp in
                        retryOnEINTR {
                            let rc = Darwin.unlinkat(dirfd, cTemp, 0)
                            return (rc, rc < 0 ? errno : 0)
                        }
                    }
                    tempMoved = true
                    return directory.appendingPathComponent(candidateName)
                }
                if linkErr == EEXIST {
                    continue
                }
                if linkErr == EXDEV
                    || linkErr == EPERM
                    || linkErr == EACCES
                    || linkErr == ENOTSUP
                    || linkErr == EOPNOTSUPP
                    || linkErr == EMLINK
                    || linkErr == EINVAL {
                    hardLinksUnsupported = true
                } else {
                    throw ExportError.writeFailed(String(cString: strerror(linkErr)))
                }
            }

            if !renameExclUnsupported {
                let (renameExclResult, renameExclErr) = tempName.withCString { cTemp in
                    candidateName.withCString { cCandidate in
                        retryOnEINTR {
                            let rc = Darwin.renameatx_np(dirfd, cTemp, dirfd, cCandidate, UInt32(RENAME_EXCL))
                            return (rc, rc < 0 ? errno : 0)
                        }
                    }
                }
                if renameExclResult == 0 {
                    tempMoved = true
                    return directory.appendingPathComponent(candidateName)
                }
                if renameExclErr == EEXIST {
                    continue
                }
                if renameExclErr == ENOTSUP || renameExclErr == EOPNOTSUPP || renameExclErr == EINVAL {
                    renameExclUnsupported = true
                } else {
                    throw ExportError.writeFailed(String(cString: strerror(renameExclErr)))
                }
            }

            var st = stat()
            let (statResult, statErr) = candidateName.withCString { cCandidate in
                retryOnEINTR {
                    let rc = Darwin.fstatat(dirfd, cCandidate, &st, AT_SYMLINK_NOFOLLOW)
                    return (rc, rc < 0 ? errno : 0)
                }
            }
            if statResult == 0 {
                continue
            }
            if statErr != ENOENT {
                throw ExportError.writeFailed(String(cString: strerror(statErr)))
            }
            let (renameResult, renameErr) = tempName.withCString { cTemp in
                candidateName.withCString { cCandidate in
                    retryOnEINTR {
                        let rc = Darwin.renameat(dirfd, cTemp, dirfd, cCandidate)
                        return (rc, rc < 0 ? errno : 0)
                    }
                }
            }
            if renameResult == 0 {
                tempMoved = true
                return directory.appendingPathComponent(candidateName)
            }
            throw ExportError.writeFailed(String(cString: strerror(renameErr)))
        }

        throw ExportError.writeFailed("Too many existing diagnostic exports for \(baseName).\(ext)")
    }

    static func makeHeader(
        logPath: String = HaloLog.logFileURL.path,
        homeDirectory: String = NSHomeDirectory(),
        now: Date = Date()
    ) -> String {
        """
        ===== Halo diagnostic =====
        Generated: \(now)
        Halo version: \(Halo.version)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Hardware: \(hardwareIdentifier())
        Log path: \(redactedPath(logPath, homeDirectory: homeDirectory))
        ===========================
        """
    }

    internal static let maxHardwareIdentifierBytes = 256

    internal static func hardwareIdentifier() -> String {
        hardwareIdentifier { buffer, size in
            Darwin.sysctlbyname("hw.model", buffer, &size, nil, 0)
        }
    }

    internal static func hardwareIdentifier(
        sysctlLookup: (UnsafeMutableRawPointer?, inout Int) -> Int32
    ) -> String {
        var size = 0
        guard sysctlLookup(nil, &size) == 0,
              size > 0,
              size <= maxHardwareIdentifierBytes
        else {
            return "Unknown"
        }

        var buffer = [CChar](repeating: 0, count: size)
        let status: Int32 = buffer.withUnsafeMutableBytes { raw in
            sysctlLookup(raw.baseAddress, &size)
        }
        guard status == 0, size > 0, size <= buffer.count else {
            return "Unknown"
        }

        let bytes = buffer.prefix(size).prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        guard let decoded = String(bytes: bytes, encoding: .utf8) else {
            return "Unknown"
        }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unknown" : trimmed
    }
}

/// Single-pass level breakdown of parsed `DiagnosticLogEntry` rows.
/// Unstructured `.unknown` entries count toward `total` only, so
/// `errorCount + warningCount + infoCount + debugCount <= total`.
public struct DiagnosticLogSummary: Equatable, Sendable {
    public let total: Int
    public let errorCount: Int
    public let warningCount: Int
    public let infoCount: Int
    public let debugCount: Int

    public init(
        total: Int,
        errorCount: Int,
        warningCount: Int = 0,
        infoCount: Int,
        debugCount: Int
    ) {
        self.total = total
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.infoCount = infoCount
        self.debugCount = debugCount
    }
}

extension DiagnosticLogParser {
    /// Count entries across severity levels in a single pass.
    public static func summarize(_ entries: [DiagnosticLogEntry]) -> DiagnosticLogSummary {
        var errorCount = 0
        var warningCount = 0
        var infoCount = 0
        var debugCount = 0
        for entry in entries {
            switch entry.level {
            case .error:
                errorCount += 1
            case .warning:
                warningCount += 1
            case .info:
                infoCount += 1
            case .debug:
                debugCount += 1
            case .unknown:
                break
            }
        }
        return DiagnosticLogSummary(
            total: entries.count,
            errorCount: errorCount,
            warningCount: warningCount,
            infoCount: infoCount,
            debugCount: debugCount
        )
    }
}

/// Two-stage `Esc` action resolution for the Diagnostics sheet so active log
/// search queries or pinned App Constellation selections clear before
/// dismissing the sheet.
public enum DiagnosticEscapeAction: Equatable, Sendable {
    case clearLogSearch
    case clearConstellationSelection
    case dismiss

    public static func resolve(
        isLogTab: Bool,
        hasSearchText: Bool,
        hasSelectedConstellationNode: Bool
    ) -> DiagnosticEscapeAction {
        if isLogTab {
            return hasSearchText ? .clearLogSearch : .dismiss
        }
        return hasSelectedConstellationNode ? .clearConstellationSelection : .dismiss
    }
}

/// Pure interaction-gating policies for the Diagnostics & Insights sheet so
/// destructive confirmation alerts, save panels, and paused/backgrounded host
/// windows never overlap with foreground side effects, sheet dismissal, or
/// sheet-level keyboard shortcuts.
public enum DiagnosticSheetInteractionPolicy: Sendable {
    /// Whether the sheet may initiate the "Clear 7-day usage…" confirmation alert.
    public static func canInitiateClearUsage(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool,
        isExportBusy: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
            && !isPresentingSavePanel
            && !isExportBusy
            && !isConfirmingClearUsage
    }

    /// Whether a confirmed "Clear 7-day usage history?" destructive action
    /// may mutate and flush `UsageStore`.
    public static func canCommitClearUsage(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isPresentingSavePanel: Bool,
        isExportBusy: Bool
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !isPresentingSavePanel
            && !isExportBusy
    }

    /// Whether foreground side effects (Reveal in Finder, Copy) may run right
    /// now. Blocked whenever the host window cannot perform foreground side
    /// effects or while the Clear Usage confirmation alert is active.
    public static func canPerformForegroundSideEffect(
        canHostPerformSideEffect: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        canHostPerformSideEffect && !isConfirmingClearUsage
    }

    /// Whether the Diagnostics sheet may be dismissed (`Done`, interactive
    /// dismiss, or `Esc` dismissal). Blocked while a save panel or the Clear
    /// Usage confirmation alert is active.
    public static func canDismissSheet(
        isPresentingSavePanel: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        !isPresentingSavePanel && !isConfirmingClearUsage
    }

    /// Whether sheet-level keyboard shortcuts (`⌘F`, `⌘P`, `Esc`) may be
    /// handled by the sheet. Blocked while a save panel or the Clear Usage
    /// confirmation alert is active.
    public static func canHandleKeyboardShortcut(
        isPresentingSavePanel: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        !isPresentingSavePanel && !isConfirmingClearUsage
    }

    /// Whether interactive sheet controls (tab picker, refresh buttons, log
    /// filters, error pill, reset filters) may be used. Blocked while a save
    /// panel or the Clear Usage confirmation alert is active.
    public static func canInteractWithSheetControls(
        isPresentingSavePanel: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        !isPresentingSavePanel && !isConfirmingClearUsage
    }

    /// Whether App Constellation nodes may toggle pin state in the active
    /// profile. Allowed only for `.usageAndPins` profiles while foreground
    /// side effects are permitted and neither a save panel nor the Clear Usage
    /// confirmation alert is active.
    public static func canToggleConstellationPin(
        slotSource: ProfileSlotSource,
        canPerformForegroundSideEffect: Bool,
        isPresentingSavePanel: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        slotSource == .usageAndPins
            && canPerformForegroundSideEffect
            && !isPresentingSavePanel
            && !isConfirmingClearUsage
    }

    /// Whether a deferred `⌘F` focus transfer onto the Activity Log search
    /// field may proceed. Requires the Activity Log tab, visible sheet, open
    /// host window, and no active save panel or Clear Usage confirmation alert.
    public static func shouldApplyDeferredLogSearchFocus(
        isLogTabSelected: Bool,
        isSheetVisible: Bool,
        isWindowOpen: Bool,
        isPresentingSavePanel: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        isLogTabSelected
            && isSheetVisible
            && isWindowOpen
            && !isPresentingSavePanel
            && !isConfirmingClearUsage
    }
}
