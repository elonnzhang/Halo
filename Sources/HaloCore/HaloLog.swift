import Darwin
import Foundation
import os.log

/// Halo's logging facility. Each line is tee'd into two places:
///
/// 1. `os.Logger` under the `com.halo.launcher` subsystem — visible live
///    via `log stream --predicate 'subsystem == "com.halo.launcher"'` or
///    Console.app while developing.
/// 2. A plain-text file at `~/Library/Logs/Halo/halo.log` — survives
///    process death and is what `DiagnosticLog.export()` ships to the
///    user. We can't rely on `log show` against the unified log archive
///    (macOS 26 returns "Could not open local log store" on some
///    machines), so the file is the source of truth for diagnostics.
///
/// File rotation: when `halo.log` exceeds 5 MB it's renamed to
/// `halo.log.1` and a fresh `halo.log` starts. The export bundles both.
public enum HaloLog {
    public static let subsystem = "com.halo.launcher"

    public static let lifecycle  = HaloLogger(category: "lifecycle")
    public static let hotkey     = HaloLogger(category: "hotkey")
    public static let summon     = HaloLogger(category: "summon")
    public static let switcher   = HaloLogger(category: "switcher")
    public static let identity   = HaloLogger(category: "identity")
    public static let usage      = HaloLogger(category: "usage")
    public static let settings   = HaloLogger(category: "settings")
    public static let onboarding = HaloLogger(category: "onboarding")
    public static let perf       = HaloLogger(category: "perf")

    /// Where the live log file lives. Created lazily on first write.
    /// `HALO_LOG_DIR` in the launch environment redirects it (`make smoke`
    /// uses a scratch directory), and test runs log to a temp directory, so
    /// neither touches the user's log.
    public static let logFileURL: URL = {
        let dir = logDirectory(environment: ProcessInfo.processInfo.environment,
                               runningTests: isRunningTests)
        try? StudioAssetCleaner.ensurePrivateDirectory(dir)
        return dir.appendingPathComponent("halo.log")
    }()

    static func logDirectory(environment: [String: String], runningTests: Bool) -> URL {
        if let override = environment["HALO_LOG_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if runningTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("HaloTests-Logs", isDirectory: true)
        }
        return FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Logs/Halo", isDirectory: true)
    }

    private static var isRunningTests: Bool {
        NSClassFromString("XCTestCase") != nil
    }

    /// Rotated copy of the previous logFile when size cap is hit.
    public static var rotatedLogFileURL: URL {
        logFileURL.appendingPathExtension("1")
    }

    private static let file = LogFile(url: logFileURL, maxBytes: 5_000_000)

    static func appendFile(level: String, category: String, message: String) {
        file.append(level: level, category: category, message: message)
    }

    /// Block until every line logged so far is on disk. Call before reading
    /// the log file back or before the process exits.
    public static func flush() {
        file.flush()
    }
}

/// The rolling text file behind `HaloLog`. Callers only stamp and enqueue a
/// line; a serial utility queue does the file I/O, so logging from the main
/// thread never waits on the disk. Each write still reopens the file and
/// appends at its end, because other Halo processes (a second build, a test
/// copy) may append to or rotate the same file.
final class LogFile: @unchecked Sendable {
    let url: URL
    let rotatedURL: URL
    private let maxBytes: UInt64
    private let queue = DispatchQueue(label: "com.halo.launcher.log-file", qos: .utility)
    /// Only touched on `queue`.
    private let timestamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init(url: URL, maxBytes: UInt64) {
        self.url = url
        self.rotatedURL = url.appendingPathExtension("1")
        self.maxBytes = maxBytes
    }

    /// Collapses ASCII & Unicode line breaks (`\r`, `\n`, VT, FF, NEL, LS, PS)
    /// into single spaces so multi-line inputs cannot forge fake log entries or
    /// break `DiagnosticLogParser` framing or viewer line layout.
    static func sanitizeLineComponent(_ text: String) -> String {
        let isLineBreak: (UnicodeScalar) -> Bool = { scalar in
            switch scalar.value {
            case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029:
                return true
            default:
                return false
            }
        }
        guard text.unicodeScalars.contains(where: isLineBreak) else {
            return text
        }
        var out = String()
        out.reserveCapacity(text.utf8.count)
        var previousWasLineBreak = false
        for scalar in text.unicodeScalars {
            if isLineBreak(scalar) {
                if !previousWasLineBreak {
                    out.append(" ")
                    previousWasLineBreak = true
                }
            } else {
                out.unicodeScalars.append(scalar)
                previousWasLineBreak = false
            }
        }
        return out
    }

    func append(level: String, category: String, message: String) {
        let now = Date()
        queue.async { [self] in
            rotateIfNeeded()
            let stamp = timestamp.string(from: now)
            let cleanLevel = Self.sanitizeLineComponent(level)
            let cleanCategory = Self.sanitizeLineComponent(category)
            let cleanMessage = Self.sanitizeLineComponent(message)
            let levelPad = cleanLevel.padding(toLength: 5, withPad: " ", startingAt: 0)
            let line = "\(stamp) [\(levelPad)] [\(cleanCategory)] \(cleanMessage)\n"
            guard let data = line.data(using: .utf8) else { return }

            writeAtomicAppend(data)
        }
    }

    func flush() {
        queue.sync {}
    }

    private static func isValidFilename(_ name: String) -> Bool {
        !name.isEmpty
            && name != "."
            && name != ".."
            && !name.contains("/")
            && !name.utf8.contains(0)
    }

    private static func normalizedNoFollowPath(_ url: URL) -> String {
        var path = url.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private static func openExistingDirectoryNoFollow(_ directory: URL) -> (fd: Int32, err: Int32) {
        let path = normalizedNoFollowPath(directory)
        let (dirfd, openErr) = path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.open(cPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        guard dirfd >= 0 else { return (-1, openErr) }
        var st = stat()
        let (statRC, statErr) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(dirfd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        if statRC != 0 {
            _ = Darwin.close(dirfd)
            return (-1, statErr)
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            _ = Darwin.close(dirfd)
            return (-1, ENOTDIR)
        }
        return (dirfd, 0)
    }

    private func openForAppend() -> Int32 {
        let filename = url.lastPathComponent
        guard Self.isValidFilename(filename) else { return -1 }

        let parentURL = url.deletingLastPathComponent()

        func openLogFile(in dirfd: Int32) -> (fd: Int32, err: Int32) {
            let (fd, err) = filename.withCString { cName in
                DiagnosticLog.retryOnEINTR {
                    let opened = Darwin.openat(
                        dirfd,
                        cName,
                        O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC,
                        mode_t(0o600)
                    )
                    return (opened, opened < 0 ? errno : 0)
                }
            }
            return (fd, err)
        }

        var (dirfd, dirErr) = Self.openExistingDirectoryNoFollow(parentURL)
        if dirfd < 0 {
            guard dirErr == ENOENT else { return -1 }
            // Self-heal if ~/Library/Logs/Halo/ was removed mid-session,
            // recreating it with 0700 permissions without following symlinks.
            guard (try? StudioAssetCleaner.ensurePrivateDirectory(parentURL)) != nil else {
                return -1
            }
            (dirfd, _) = Self.openExistingDirectoryNoFollow(parentURL)
            guard dirfd >= 0 else { return -1 }
        }
        defer { _ = Darwin.close(dirfd) }

        let (fd, openErr) = openLogFile(in: dirfd)
        if fd >= 0 {
            return fd
        }
        guard openErr == ENOENT else { return -1 }

        // Parent directory could have been unlinked between open and openat;
        // recreate once with 0700 permissions and retry.
        guard (try? StudioAssetCleaner.ensurePrivateDirectory(parentURL)) != nil else {
            return -1
        }
        let (retryDirFD, _) = Self.openExistingDirectoryNoFollow(parentURL)
        guard retryDirFD >= 0 else { return -1 }
        defer { _ = Darwin.close(retryDirFD) }
        return openLogFile(in: retryDirFD).fd
    }

    private func writeAtomicAppend(_ data: Data) {
        let fd = openForAppend()
        guard fd >= 0 else { return }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG
        else { return }

        if (st.st_mode & 0o777) != 0o600 {
            _ = DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fchmod(fd, mode_t(0o600))
                return (rc, rc < 0 ? errno : 0)
            }
        }

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            let total = rawBuffer.count
            while offset < total {
                let written = Darwin.write(fd, base.advanced(by: offset), total - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 {
                    let writeErr = errno
                    if writeErr == EINTR {
                        continue
                    }
                    break
                } else {
                    break
                }
            }
        }
    }

    private func rotateIfNeeded() {
        let filename = url.lastPathComponent
        let rotatedName = rotatedURL.lastPathComponent
        guard Self.isValidFilename(filename), Self.isValidFilename(rotatedName) else { return }

        let (dirfd, _) = Self.openExistingDirectoryNoFollow(url.deletingLastPathComponent())
        guard dirfd >= 0 else { return }
        defer { _ = Darwin.close(dirfd) }

        var currentStat = stat()
        let (currentRC, _) = filename.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fstatat(dirfd, cName, &currentStat, AT_SYMLINK_NOFOLLOW)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        guard currentRC == 0,
              (currentStat.st_mode & S_IFMT) == S_IFREG,
              currentStat.st_size >= 0,
              UInt64(currentStat.st_size) > maxBytes
        else { return }

        var rotatedStat = stat()
        let (rotatedResult, rotatedErr) = rotatedName.withCString { cName in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.fstatat(dirfd, cName, &rotatedStat, AT_SYMLINK_NOFOLLOW)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        if rotatedResult == 0 {
            guard (rotatedStat.st_mode & S_IFMT) == S_IFREG else { return }
        } else if rotatedErr != ENOENT {
            return
        }

        // POSIX `renameat` atomically replaces an existing regular file inside
        // the verified non-symlink directory (zero log-loss window on failure or
        // concurrent rotation) and refuses to overwrite a directory (`EISDIR`,
        // zero recursive-delete hazard).
        _ = filename.withCString { cSrc in
            rotatedName.withCString { cDst in
                DiagnosticLog.retryOnEINTR {
                    let rc = Darwin.renameat(dirfd, cSrc, dirfd, cDst)
                    return (rc, rc < 0 ? errno : 0)
                }
            }
        }
    }
}

/// One category-tagged logger. Calls fan out to `os.Logger` and to the
/// rolling file at `HaloLog.logFileURL`. Safe to call from any thread.
public struct HaloLogger: Sendable {
    public let category: String
    private let osLogger: Logger

    public init(category: String) {
        self.category = category
        self.osLogger = Logger(subsystem: HaloLog.subsystem, category: category)
    }

    public func info(_ message: String) {
        osLogger.info("\(message, privacy: .public)")
        HaloLog.appendFile(level: "INFO", category: category, message: message)
    }

    public func error(_ message: String) {
        osLogger.error("\(message, privacy: .public)")
        HaloLog.appendFile(level: "ERROR", category: category, message: message)
    }

    public func debug(_ message: String) {
        osLogger.debug("\(message, privacy: .public)")
        HaloLog.appendFile(level: "DEBUG", category: category, message: message)
    }
}
