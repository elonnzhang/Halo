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
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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

    func append(level: String, category: String, message: String) {
        let now = Date()
        queue.async { [self] in
            rotateIfNeeded()
            let stamp = timestamp.string(from: now)
            let levelPad = level.padding(toLength: 5, withPad: " ", startingAt: 0)
            let line = "\(stamp) [\(levelPad)] [\(category)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }

            if FileManager.default.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: url)
            }
        }
    }

    func flush() {
        queue.sync {}
    }

    private func rotateIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? UInt64,
              size > maxBytes
        else { return }
        try? FileManager.default.removeItem(at: rotatedURL)
        try? FileManager.default.moveItem(at: url, to: rotatedURL)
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
