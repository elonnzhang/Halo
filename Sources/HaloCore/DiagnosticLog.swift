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
    /// never leak `/Users/<username>/...` while leaving sibling prefixes such
    /// as `/Users/alice2` and non-home paths intact.
    public static func redactedPath(
        _ path: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        var home = homeDirectory
        while home.count > 1 && home.hasSuffix("/") {
            home.removeLast()
        }
        guard !home.isEmpty, home != "/" else { return path }
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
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

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let dest = downloads.appendingPathComponent("Halo-diagnostic-\(stamp).log")

        HaloLog.flush()
        var body = Data()
        if let header = makeHeader().data(using: .utf8) {
            body.append(header)
        }

        // Older rotated chunk first so the file reads chronologically.
        let rotated = HaloLog.rotatedLogFileURL
        if FileManager.default.fileExists(atPath: rotated.path),
           let chunk = try? Data(contentsOf: rotated) {
            body.append("\n===== halo.log.1 (rotated) =====\n".data(using: .utf8) ?? Data())
            body.append(chunk)
        }

        if FileManager.default.fileExists(atPath: HaloLog.logFileURL.path),
           let chunk = try? Data(contentsOf: HaloLog.logFileURL) {
            body.append("\n===== halo.log (current) =====\n".data(using: .utf8) ?? Data())
            body.append(chunk)
        } else if !FileManager.default.fileExists(atPath: rotated.path) {
            throw ExportError.noLogYet
        }

        do {
            try body.write(to: dest)
        } catch {
            throw ExportError.writeFailed(error.localizedDescription)
        }

        HaloLog.settings.info("Exported diagnostic log to \(dest.lastPathComponent)")
        return dest
    }

    static func makeHeader(
        logPath: String = HaloLog.logFileURL.path,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        """
        ===== Halo diagnostic =====
        Generated: \(Date())
        Halo version: \(Halo.version)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Hardware: \(hardwareIdentifier())
        Log path: \(redactedPath(logPath, homeDirectory: homeDirectory))
        ===========================
        """
    }

    private static func hardwareIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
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
