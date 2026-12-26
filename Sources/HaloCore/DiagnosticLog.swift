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

    /// Maximum number of bytes read from any single log file during export
    /// (6 MiB, leaving headroom above HaloLog's 5 MiB rotation cap while
    /// preventing unbounded memory allocation).
    public static let maxExportFileBytes = 6 * 1024 * 1024

    /// Atomically opens `url` without following symlinks or blocking on FIFOs,
    /// verifies the open descriptor is a regular file, and reads at most
    /// `maxBytes` bytes (reading the trailing `maxBytes` when the file exceeds
    /// the cap so the most recent log entries are preserved). Returns `nil` on
    /// missing files, symlinks, FIFOs, directories, or read errors.
    internal static func readBoundedLogChunk(
        at url: URL,
        maxBytes: Int = maxExportFileBytes
    ) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0
        else { return nil }

        let limit = max(0, maxBytes)
        if limit == 0 { return Data() }

        let truncated = st.st_size > Int64(limit)
        if truncated {
            let startOffset = st.st_size - Int64(limit)
            guard Darwin.lseek(fd, off_t(startOffset), SEEK_SET) >= 0 else { return nil }
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), limit))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < limit {
            let want = min(buffer.count, limit - data.count)
            let count = buffer.withUnsafeMutableBytes { raw -> ssize_t in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, want)
            }
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }

        if truncated, !data.isEmpty {
            // Drop any leading partial line (or orphaned UTF-8 continuation
            // bytes if there is no newline) so strict UTF-8 readers never
            // fail on a mid-codepoint truncation boundary.
            if let newlineIdx = data.firstIndex(of: 0x0A) {
                let nextIdx = data.index(after: newlineIdx)
                data = nextIdx < data.endIndex ? Data(data[nextIdx...]) : Data()
            } else {
                var idx = data.startIndex
                while idx < data.endIndex, (data[idx] & 0xC0) == 0x80 {
                    idx = data.index(after: idx)
                }
                if idx > data.startIndex {
                    data = Data(data[idx...])
                }
            }
        }
        return data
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

    internal static func export(
        currentLogURL: URL,
        rotatedLogURL: URL,
        destinationDirectory: URL,
        flush: () -> Void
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
        let stamp = formatter.string(from: Date())
        let dest = destinationDirectory.appendingPathComponent("Halo-diagnostic-\(stamp).log")

        var body = Data()
        if let header = makeHeader(logPath: currentLogURL.path).data(using: .utf8) {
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

        try writePrivateFileAtomically(body, to: dest)

        HaloLog.settings.info("Exported diagnostic log to \(dest.lastPathComponent)")
        return dest
    }

    /// Creates a `0600` temporary sibling file with `O_CREAT | O_EXCL | O_NOFOLLOW`,
    /// writes all bytes, and atomically renames it into place so the exported
    /// log is never momentarily world-readable and never follows a destination symlink.
    private static func writePrivateFileAtomically(_ data: Data, to dest: URL) throws {
        let dir = dest.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(dest.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = Darwin.open(
            tempURL.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
            mode_t(0o600)
        )
        guard fd >= 0 else {
            throw ExportError.writeFailed(String(cString: strerror(errno)))
        }
        var renamed = false
        defer {
            if !renamed {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        var writeErr: Int32 = 0
        _ = Darwin.fchmod(fd, mode_t(0o600))
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            let total = rawBuffer.count
            while offset < total {
                let written = Darwin.write(fd, base.advanced(by: offset), total - offset)
                if written > 0 {
                    offset += written
                } else if written < 0, errno == EINTR {
                    continue
                } else {
                    writeErr = errno
                    return
                }
            }
        }
        let closeResult = Darwin.close(fd)
        if writeErr != 0 {
            throw ExportError.writeFailed(String(cString: strerror(writeErr)))
        }
        if closeResult != 0 {
            throw ExportError.writeFailed(String(cString: strerror(errno)))
        }
        guard Darwin.rename(tempURL.path, dest.path) == 0 else {
            throw ExportError.writeFailed(String(cString: strerror(errno)))
        }
        renamed = true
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
