import Darwin
import XCTest
@testable import HaloCore

final class LogFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-logfile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func lines(_ url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    func test_flush_writesQueuedLinesInOrder() throws {
        let file = LogFile(url: dir.appendingPathComponent("halo.log"), maxBytes: 1_000_000)
        for i in 0..<200 {
            file.append(level: "INFO", category: "test", message: "line \(i)")
        }
        file.flush()
        let written = try lines(file.url)
        XCTAssertEqual(written.count, 200)
        XCTAssertTrue(written[0].hasSuffix("[INFO ] [test] line 0"), written[0])
        XCTAssertTrue(written[199].hasSuffix("[INFO ] [test] line 199"), written[199])
    }

    func test_append_rotatesPastSizeCap() throws {
        let file = LogFile(url: dir.appendingPathComponent("halo.log"), maxBytes: 500)
        for i in 0..<20 {
            file.append(level: "DEBUG", category: "test", message: "rotation line \(i)")
        }
        file.flush()
        // Only the latest rotated chunk is kept, so the two files hold the
        // most recent lines, contiguous and in order.
        let kept = try (lines(file.rotatedURL) + lines(file.url))
            .compactMap { Int($0.components(separatedBy: "rotation line ").last ?? "") }
        XCTAssertFalse(try lines(file.rotatedURL).isEmpty)
        XCTAssertEqual(kept, Array((20 - kept.count)..<20))
        let size = try FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int ?? 0
        XCTAssertLessThan(size, 600)
    }

    func test_append_keepsLinesWrittenByAnotherWriter() throws {
        // A second Halo process appending to the same file must not be overwritten.
        let url = dir.appendingPathComponent("halo.log")
        let first = LogFile(url: url, maxBytes: 1_000_000)
        let second = LogFile(url: url, maxBytes: 1_000_000)
        first.append(level: "INFO", category: "a", message: "one")
        first.flush()
        second.append(level: "INFO", category: "b", message: "two")
        second.flush()
        first.append(level: "INFO", category: "a", message: "three")
        first.flush()
        XCTAssertEqual(try lines(url).map { $0.components(separatedBy: "] ").last ?? "" },
                       ["one", "two", "three"])
    }

    func test_append_failsClosedOnSymlinkWithoutModifyingTarget() throws {
        let secretURL = dir.appendingPathComponent("secret.txt")
        let originalContent = "ORIGINAL_SECRET_CONTENT\n"
        try originalContent.write(to: secretURL, atomically: true, encoding: .utf8)

        let symlinkURL = dir.appendingPathComponent("halo.log")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: secretURL)

        let file = LogFile(url: symlinkURL, maxBytes: 1_000_000)
        file.append(level: "INFO", category: "test", message: "must not follow symlink")
        file.flush()

        XCTAssertEqual(try String(contentsOf: secretURL, encoding: .utf8), originalContent)

        // Dangling symlink must also fail closed without creating the target file.
        let missingTarget = dir.appendingPathComponent("should-not-be-created.txt")
        let danglingURL = dir.appendingPathComponent("dangling.log")
        try FileManager.default.createSymbolicLink(at: danglingURL, withDestinationURL: missingTarget)

        let danglingFile = LogFile(url: danglingURL, maxBytes: 1_000_000)
        danglingFile.append(level: "INFO", category: "test", message: "must not create target")
        danglingFile.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))
    }

    func test_append_failsClosedOnFIFOWithoutHanging() throws {
        let fifoURL = dir.appendingPathComponent("pipe.log")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        // Without any reader, O_NONBLOCK fails open immediately instead of blocking.
        let file = LogFile(url: fifoURL, maxBytes: 1_000_000)
        file.append(level: "INFO", category: "test", message: "no reader fifo")
        file.flush()

        // Even with an open reader (so open() succeeds), fstat rejects S_IFIFO and writes nothing.
        let readFD = Darwin.open(fifoURL.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(readFD, 0)
        defer { if readFD >= 0 { _ = Darwin.close(readFD) } }

        file.append(level: "INFO", category: "test", message: "active reader fifo")
        file.flush()

        var buf = [UInt8](repeating: 0, count: 64)
        let bytesRead = Darwin.read(readFD, &buf, buf.count)
        XCTAssertLessThanOrEqual(bytesRead, 0, "LogFile must not write bytes into a FIFO")
    }

    func test_append_sanitizesNewlinesAndCarriageReturnsToSingleLine() throws {
        let file = LogFile(url: dir.appendingPathComponent("sanitized.log"), maxBytes: 1_000_000)
        file.append(
            level: "INFO\nFAKE",
            category: "test\r\ncat",
            message: "first line\n2026-04-12T10:00:00.000Z [ERROR] [switcher] forged\r\nsecond\rthird\n\nfourth"
        )
        file.append(level: "DEBUG", category: "test", message: "normal line")
        file.flush()

        let raw = try String(contentsOf: file.url, encoding: .utf8)
        XCTAssertFalse(raw.contains("\r"), "Raw carriage returns must be sanitized")

        let writtenLines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        // Two log lines + trailing empty component after final '\n'.
        XCTAssertEqual(writtenLines.count, 3)
        XCTAssertEqual(writtenLines.last, "")
        XCTAssertTrue(writtenLines[0].contains("[test cat]"))
        XCTAssertTrue(writtenLines[0].contains("first line 2026-04-12T10:00:00.000Z [ERROR] [switcher] forged second third fourth"))

        let parsed = DiagnosticLogParser.parse(raw)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(DiagnosticLogParser.summarize(parsed).errorCount, 0)
    }

    func test_append_createsLogFileWith0600Permissions() throws {
        let url = dir.appendingPathComponent("private.log")
        let file = LogFile(url: url, maxBytes: 1_000_000)
        file.append(level: "INFO", category: "test", message: "private entry")
        file.flush()

        var st = stat()
        XCTAssertEqual(Darwin.lstat(url.path, &st), 0)
        XCTAssertEqual(st.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
    }

    func test_append_recreatesDeletedParentDirectoryWith0700PermissionsAnd0600File() throws {
        let logDir = dir.appendingPathComponent("HaloLogs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: logDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let logURL = logDir.appendingPathComponent("halo.log")
        let file = LogFile(url: logURL, maxBytes: 1_000_000)

        file.append(level: "INFO", category: "test", message: "before delete")
        file.flush()
        XCTAssertEqual(try lines(logURL).count, 1)

        // Simulate ~/Library/Logs/Halo/ being removed mid-session.
        try FileManager.default.removeItem(at: logDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logDir.path))

        file.append(level: "INFO", category: "test", message: "after self-heal")
        file.flush()

        var dirStat = stat()
        XCTAssertEqual(Darwin.lstat(logDir.path, &dirStat), 0)
        XCTAssertEqual(dirStat.st_mode & S_IFMT, S_IFDIR)
        XCTAssertEqual(dirStat.st_mode & 0o777, 0o700)

        var fileStat = stat()
        XCTAssertEqual(Darwin.lstat(logURL.path, &fileStat), 0)
        XCTAssertEqual(fileStat.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(fileStat.st_mode & 0o777, 0o600)

        let healedLines = try lines(logURL)
        XCTAssertEqual(healedLines.count, 1)
        XCTAssertTrue(healedLines[0].hasSuffix("[INFO ] [test] after self-heal"), healedLines[0])
    }

    func test_append_rejectsSymlinkedLogDirectoryWithoutTouchingTarget() throws {
        // 1. Live symlinked parent directory must never be traversed or written through.
        let victimDir = dir.appendingPathComponent("victim-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: victimDir, withIntermediateDirectories: true)
        let symlinkDir = dir.appendingPathComponent("symlink-logs", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: victimDir)

        let symlinkedLogURL = symlinkDir.appendingPathComponent("halo.log")
        let symlinkedFile = LogFile(url: symlinkedLogURL, maxBytes: 1_000_000)
        symlinkedFile.append(level: "INFO", category: "test", message: "must not write via symlinked dir")
        symlinkedFile.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: victimDir.appendingPathComponent("halo.log").path))

        // 2. Dangling symlinked parent directory must also fail closed without creating the target.
        let missingTargetDir = dir.appendingPathComponent("never-created-dir", isDirectory: true)
        let danglingDir = dir.appendingPathComponent("dangling-logs", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: danglingDir, withDestinationURL: missingTargetDir)

        let danglingDirFile = LogFile(url: danglingDir.appendingPathComponent("halo.log"), maxBytes: 1_000_000)
        danglingDirFile.append(level: "INFO", category: "test", message: "must not recreate dangling symlink target")
        danglingDirFile.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTargetDir.path))
        var linkStat = stat()
        XCTAssertEqual(Darwin.lstat(danglingDir.path, &linkStat), 0)
        XCTAssertEqual(linkStat.st_mode & S_IFMT, S_IFLNK)
    }

    func test_rotateIfNeeded_refusesToRotateSymlinkAndPreservesNonRegularRotatedTarget() throws {
        // 1. A symlink at halo.log pointing to an oversized file must never be rotated over halo.log.1.
        let targetURL = dir.appendingPathComponent("oversized-target.log")
        let targetPayload = String(repeating: "A", count: 512) + "\n"
        try targetPayload.write(to: targetURL, atomically: true, encoding: .utf8)

        let symlinkLogURL = dir.appendingPathComponent("symlink-rotate.log")
        try FileManager.default.createSymbolicLink(at: symlinkLogURL, withDestinationURL: targetURL)

        let symlinkFile = LogFile(url: symlinkLogURL, maxBytes: 64)
        symlinkFile.append(level: "INFO", category: "test", message: "trigger rotation check")
        symlinkFile.flush()

        var logStat = stat()
        XCTAssertEqual(Darwin.lstat(symlinkLogURL.path, &logStat), 0)
        XCTAssertEqual(logStat.st_mode & S_IFMT, S_IFLNK)
        XCTAssertFalse(FileManager.default.fileExists(atPath: symlinkFile.rotatedURL.path))
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), targetPayload)

        // 2. A directory at halo.log.1 must never be removed or overwritten during rotation.
        let dirCaseLogURL = dir.appendingPathComponent("dir-rotated.log")
        let dirCaseFile = LogFile(url: dirCaseLogURL, maxBytes: 64)
        try String(repeating: "B", count: 256).write(to: dirCaseLogURL, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dirCaseFile.rotatedURL, withIntermediateDirectories: true)
        let sentinelInDir = dirCaseFile.rotatedURL.appendingPathComponent("keep.txt")
        try "keep".write(to: sentinelInDir, atomically: true, encoding: .utf8)

        dirCaseFile.append(level: "INFO", category: "test", message: "must not remove dir")
        dirCaseFile.flush()

        var rotatedDirStat = stat()
        XCTAssertEqual(Darwin.lstat(dirCaseFile.rotatedURL.path, &rotatedDirStat), 0)
        XCTAssertEqual(rotatedDirStat.st_mode & S_IFMT, S_IFDIR)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelInDir.path))

        // 3. A symlink at halo.log.1 must never be unlinked or replaced during rotation.
        let linkCaseLogURL = dir.appendingPathComponent("link-rotated.log")
        let linkCaseFile = LogFile(url: linkCaseLogURL, maxBytes: 64)
        try String(repeating: "C", count: 256).write(to: linkCaseLogURL, atomically: true, encoding: .utf8)
        let victimURL = dir.appendingPathComponent("victim.txt")
        try "VICTIM".write(to: victimURL, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: linkCaseFile.rotatedURL, withDestinationURL: victimURL)

        linkCaseFile.append(level: "INFO", category: "test", message: "must not replace rotated symlink")
        linkCaseFile.flush()

        var rotatedLinkStat = stat()
        XCTAssertEqual(Darwin.lstat(linkCaseFile.rotatedURL.path, &rotatedLinkStat), 0)
        XCTAssertEqual(rotatedLinkStat.st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try String(contentsOf: victimURL, encoding: .utf8), "VICTIM")
    }

    func test_logDirectory_prefersHaloLogDirOverride() {
        let dir = HaloLog.logDirectory(environment: ["HALO_LOG_DIR": "/tmp/halo-smoke/logs"],
                                       runningTests: true)
        XCTAssertEqual(dir.path, "/tmp/halo-smoke/logs")
    }

    func test_logDirectory_ignoresEmptyOverride() {
        let app = HaloLog.logDirectory(environment: ["HALO_LOG_DIR": ""], runningTests: false)
        XCTAssertTrue(app.path.hasSuffix("/Library/Logs/Halo"), app.path)
        let tests = HaloLog.logDirectory(environment: ["HALO_LOG_DIR": ""], runningTests: true)
        XCTAssertEqual(tests.lastPathComponent, "HaloTests-Logs")
    }

    func test_logFileURL_staysOutOfUserLogsDuringTests() {
        let userLogs = FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/Halo").standardizedFileURL.path
        XCTAssertFalse(HaloLog.logFileURL.standardizedFileURL.path.hasPrefix(userLogs),
                       HaloLog.logFileURL.path)
    }

    // MARK: - DiagnosticLogParser.summarize

    func test_summarize_emptyInput() {
        let summary = DiagnosticLogParser.summarize([])
        XCTAssertEqual(summary, DiagnosticLogSummary(total: 0, errorCount: 0, infoCount: 0, debugCount: 0))
    }

    func test_summarize_mixedLevels() {
        let entries = DiagnosticLogParser.parse("""
        2026-04-12T10:00:00.000Z [DEBUG] [hotkey] key down
        2026-04-12T10:00:01.000Z [INFO ] [summon] wheel opened
        2026-04-12T10:00:02.000Z [INFO ] [switcher] activated Safari
        2026-04-12T10:00:03.000Z [WARN ] [identity] fallback color
        2026-04-12T10:00:04.000Z [ERROR] [switcher] activation failed
        2026-04-12T10:00:05.000Z [DEBUG] [perf] refreshSlots 1.2ms
        2026-04-12T10:00:06.000Z [ERROR] [lifecycle] failed to persist state
        unstructured continuation or raw line
        """)
        let summary = DiagnosticLogParser.summarize(entries)
        XCTAssertEqual(summary, DiagnosticLogSummary(total: 7, errorCount: 2, warningCount: 1, infoCount: 2, debugCount: 2))
    }

    func test_summarize_mixedLevelsWithLeadingUnknown() {
        let entries = DiagnosticLogParser.parse("""
        orphan raw line
        2026-04-12T10:00:00.000Z [DEBUG] [hotkey] key down
        2026-04-12T10:00:01.000Z [INFO ] [summon] wheel opened
        2026-04-12T10:00:02.000Z [ERROR] [switcher] activation failed
        """)
        let summary = DiagnosticLogParser.summarize(entries)
        XCTAssertEqual(summary, DiagnosticLogSummary(total: 4, errorCount: 1, infoCount: 1, debugCount: 1))
    }

    func test_summarize_errorOnly() {
        let entries = DiagnosticLogParser.parse("""
        2026-04-12T10:00:00.000Z [ERROR] [hotkey] register failed
        2026-04-12T10:00:01.000Z [FAULT] [lifecycle] unexpected nil store
        2026-04-12T10:00:02.000Z [ERROR] [switcher] permission denied
        """)
        let summary = DiagnosticLogParser.summarize(entries)
        XCTAssertEqual(summary, DiagnosticLogSummary(total: 3, errorCount: 3, infoCount: 0, debugCount: 0))
    }

    // MARK: - DiagnosticLog.redactedPath & export header privacy

    func test_redactedPath_homeSubpath() {
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
    }

    func test_redactedPath_exactHomePath() {
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice", homeDirectory: "/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice/"),
            "~/Library/Logs/Halo/halo.log"
        )
    }

    func test_redactedPath_leavesSiblingPrefixUntouched() {
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice2/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "/Users/alice2/Library/Logs/Halo/halo.log"
        )
    }

    func test_redactedPath_leavesNonHomeAndEmptyHomeUntouched() {
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/var/log/halo.log", homeDirectory: "/Users/alice"),
            "/var/log/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/var/log/halo.log", homeDirectory: ""),
            "/var/log/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/var/log/halo.log", homeDirectory: "/"),
            "/var/log/halo.log"
        )
    }

    func test_makeHeader_redactsHomeDirectory() {
        let home = NSHomeDirectory()
        let userLogPath = (home as NSString).appendingPathComponent("Library/Logs/Halo/halo.log")
        let header = DiagnosticLog.makeHeader(logPath: userLogPath, homeDirectory: home)
        XCTAssertTrue(header.contains("~/Library/Logs/Halo/halo.log"), header)
        if home != "/" && !home.isEmpty {
            XCTAssertFalse(header.contains(home), header)
        }
    }

    // MARK: - DiagnosticLog.readBoundedLogChunk & export safety

    func test_readBoundedLogChunk_failsClosedOnNonRegularAndMissingFiles() throws {
        let regularURL = dir.appendingPathComponent("regular.log")
        try "hello world\n".write(to: regularURL, atomically: true, encoding: .utf8)

        let symlinkURL = dir.appendingPathComponent("symlink.log")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: regularURL)

        let danglingURL = dir.appendingPathComponent("dangling.log")
        try FileManager.default.createSymbolicLink(
            at: danglingURL,
            withDestinationURL: dir.appendingPathComponent("does-not-exist.log")
        )

        let fifoURL = dir.appendingPathComponent("pipe.log")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        let subdirURL = dir.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subdirURL, withIntermediateDirectories: true)

        XCTAssertEqual(
            DiagnosticLog.readBoundedLogChunk(at: regularURL, maxBytes: DiagnosticLog.maxExportFileBytes),
            Data("hello world\n".utf8)
        )
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: symlinkURL, maxBytes: DiagnosticLog.maxExportFileBytes))
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: danglingURL, maxBytes: DiagnosticLog.maxExportFileBytes))
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: fifoURL, maxBytes: DiagnosticLog.maxExportFileBytes))
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: subdirURL, maxBytes: DiagnosticLog.maxExportFileBytes))
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: dir.appendingPathComponent("missing.log"), maxBytes: DiagnosticLog.maxExportFileBytes))
    }

    func test_export_combinesRotatedAndCurrentAndCallsFlush() throws {
        let rotatedURL = dir.appendingPathComponent("halo.log.1")
        let currentURL = dir.appendingPathComponent("halo.log")
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        try "2026-06-15T08:00:00.000Z [INFO ] [test] rotated entry\n".write(to: rotatedURL, atomically: true, encoding: .utf8)
        try "2026-06-15T08:01:00.000Z [INFO ] [test] current entry\n".write(to: currentURL, atomically: true, encoding: .utf8)

        var flushed = false
        let dest = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: rotatedURL,
            destinationDirectory: outDir,
            flush: { flushed = true }
        )

        XCTAssertTrue(flushed)
        XCTAssertEqual(dest.deletingLastPathComponent().standardizedFileURL, outDir.standardizedFileURL)
        let content = try String(contentsOf: dest, encoding: .utf8)
        let rotatedRange = try XCTUnwrap(content.range(of: "rotated entry"))
        let currentRange = try XCTUnwrap(content.range(of: "current entry"))
        XCTAssertLessThan(rotatedRange.lowerBound, currentRange.lowerBound)
    }

    func test_export_skipsSymlinksAndFIFOsSafely() throws {
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let secretURL = dir.appendingPathComponent("secret.txt")
        try "TOP_SECRET_DO_NOT_EXPORT\n".write(to: secretURL, atomically: true, encoding: .utf8)

        let symlinkRotatedURL = dir.appendingPathComponent("halo.log.1")
        try FileManager.default.createSymbolicLink(at: symlinkRotatedURL, withDestinationURL: secretURL)

        let currentURL = dir.appendingPathComponent("halo.log")
        try "2026-06-15T08:02:00.000Z [INFO ] [test] safe current line\n".write(to: currentURL, atomically: true, encoding: .utf8)

        let dest1 = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: symlinkRotatedURL,
            destinationDirectory: outDir,
            flush: {}
        )
        let exported1 = try String(contentsOf: dest1, encoding: .utf8)
        XCTAssertFalse(exported1.contains("TOP_SECRET_DO_NOT_EXPORT"))
        XCTAssertTrue(exported1.contains("safe current line"))

        // FIFO as rotated log must not hang and must be skipped cleanly.
        let fifoURL = dir.appendingPathComponent("fifo.log.1")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        let dest2 = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: fifoURL,
            destinationDirectory: outDir,
            flush: {}
        )
        let exported2 = try String(contentsOf: dest2, encoding: .utf8)
        XCTAssertTrue(exported2.contains("safe current line"))
        XCTAssertFalse(exported2.contains("halo.log.1 (rotated)"))

        // When current is a symlink and rotated is a FIFO, no regular log exists -> .noLogYet.
        let symlinkCurrentURL = dir.appendingPathComponent("symlink-current.log")
        try FileManager.default.createSymbolicLink(at: symlinkCurrentURL, withDestinationURL: secretURL)

        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: symlinkCurrentURL,
                rotatedLogURL: fifoURL,
                destinationDirectory: outDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.noLogYet = error else {
                XCTFail("Expected ExportError.noLogYet, got \(error)")
                return
            }
        }
    }

    func test_export_throwsNoLogYetWhenMissingOrDangling() throws {
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let missingCurrent = dir.appendingPathComponent("missing.log")
        let missingRotated = dir.appendingPathComponent("missing.log.1")

        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: missingCurrent,
                rotatedLogURL: missingRotated,
                destinationDirectory: outDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.noLogYet = error else {
                XCTFail("Expected ExportError.noLogYet, got \(error)")
                return
            }
        }

        let danglingCurrent = dir.appendingPathComponent("dangling.log")
        try FileManager.default.createSymbolicLink(at: danglingCurrent, withDestinationURL: missingCurrent)

        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: danglingCurrent,
                rotatedLogURL: missingRotated,
                destinationDirectory: outDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.noLogYet = error else {
                XCTFail("Expected ExportError.noLogYet, got \(error)")
                return
            }
        }
    }

    func test_export_boundsOversizedLogChunkToMaxExportFileBytes() throws {
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let currentURL = dir.appendingPathComponent("oversized.log")
        let missingRotated = dir.appendingPathComponent("missing.log.1")

        let leadingSentinel = Data("LEADING_OLD_SENTINEL\n".utf8)
        let trailingSentinel = Data("TRAILING_RECENT_SENTINEL\n".utf8)
        let fillerLength = DiagnosticLog.maxExportFileBytes + 64 * 1024
        var oversized = Data()
        oversized.reserveCapacity(leadingSentinel.count + fillerLength + 1 + trailingSentinel.count)
        oversized.append(leadingSentinel)
        oversized.append(Data(repeating: UInt8(ascii: "A"), count: fillerLength))
        oversized.append(UInt8(ascii: "\n"))
        oversized.append(trailingSentinel)
        try oversized.write(to: currentURL, options: .atomic)

        let chunk = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: currentURL, maxBytes: DiagnosticLog.maxExportFileBytes)
        )
        XCTAssertLessThanOrEqual(chunk.count, DiagnosticLog.maxExportFileBytes)
        XCTAssertNil(chunk.range(of: leadingSentinel))
        XCTAssertNotNil(chunk.range(of: trailingSentinel))

        let dest = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {}
        )
        let exportedData = try Data(contentsOf: dest)
        // Header + section marker is small (< 4 KiB); chunk itself is capped at maxExportFileBytes.
        XCTAssertLessThanOrEqual(exportedData.count, DiagnosticLog.maxExportFileBytes + 4096)
        XCTAssertNil(exportedData.range(of: leadingSentinel))
        XCTAssertNotNil(exportedData.range(of: trailingSentinel))
        XCTAssertNotNil(String(data: exportedData, encoding: .utf8))
    }

    func test_readBoundedLogChunk_truncationPreservesValidUTF8Boundary() throws {
        let logURL = dir.appendingPathComponent("utf8-boundary.log")
        // Repeat a 3-byte Chinese line so slicing at arbitrary byte offsets lands mid-codepoint.
        let line = "2026-12-26T10:00:00Z INFO [wheel] 切换到微信应用\n"
        let repeated = String(repeating: line, count: 60)
        try Data(repeated.utf8).write(to: logURL, options: .atomic)

        // Offset lands strictly inside a 3-byte UTF-8 sequence.
        let lineBytes = Data(line.utf8).count
        let cap = lineBytes * 3 + 10
        let chunk = try XCTUnwrap(DiagnosticLog.readBoundedLogChunk(at: logURL, maxBytes: cap))
        XCTAssertLessThanOrEqual(chunk.count, cap)
        let decoded = try XCTUnwrap(String(data: chunk, encoding: .utf8))
        XCTAssertTrue(decoded.hasPrefix("2026-12-26T10:00:00Z INFO [wheel] 切换到微信应用\n"))

        // Also verify single-line (no newline) multi-byte UTF-8 truncation drops orphaned continuation bytes.
        let singleLineURL = dir.appendingPathComponent("utf8-singleline.log")
        let noNewline = String(repeating: "测", count: 40) // 120 bytes (3 bytes each)
        try Data(noNewline.utf8).write(to: singleLineURL, options: .atomic)
        let singleChunk = try XCTUnwrap(DiagnosticLog.readBoundedLogChunk(at: singleLineURL, maxBytes: 17))
        XCTAssertLessThanOrEqual(singleChunk.count, 17)
        let decodedSingle = try XCTUnwrap(String(data: singleChunk, encoding: .utf8))
        XCTAssertFalse(decodedSingle.isEmpty)
        XCTAssertTrue(decodedSingle.allSatisfy { $0 == "测" })
    }

    func test_readBoundedLogChunk_preservesCompleteLinesAtExactNewlineBoundary() throws {
        // Two-line log where line 2 (including trailing '\n') has exact byte length == maxBytes.
        let twoLineURL = dir.appendingPathComponent("exact-boundary-two-lines.log")
        let line1 = "2026-12-27T10:00:00.000Z [INFO ] [test] first line\n"
        let line2 = "2026-12-27T10:00:01.000Z [INFO ] [test] second complete line\n"
        try Data((line1 + line2).utf8).write(to: twoLineURL, options: .atomic)

        let line2Bytes = Data(line2.utf8).count
        let twoLineChunk = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: twoLineURL, maxBytes: line2Bytes)
        )
        XCTAssertEqual(String(data: twoLineChunk, encoding: .utf8), line2)

        // Three-line log where lines 2 + 3 have exact byte length == maxBytes.
        let threeLineURL = dir.appendingPathComponent("exact-boundary-three-lines.log")
        let line3 = "2026-12-27T10:00:02.000Z [WARN ] [test] third complete line\n"
        try Data((line1 + line2 + line3).utf8).write(to: threeLineURL, options: .atomic)

        let tailTwoLines = line2 + line3
        let tailTwoLinesBytes = Data(tailTwoLines.utf8).count
        let threeLineChunk = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: threeLineURL, maxBytes: tailTwoLinesBytes)
        )
        XCTAssertEqual(String(data: threeLineChunk, encoding: .utf8), tailTwoLines)

        // Mid-line truncation (startOffset - 1 is NOT '\n') still drops the partial leading line cleanly.
        let midLineChunk = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: threeLineURL, maxBytes: tailTwoLinesBytes + 5)
        )
        XCTAssertEqual(String(data: midLineChunk, encoding: .utf8), tailTwoLines)
    }

    // MARK: - Wave-14 Track A regressions (0600 permissions)

    func test_append_tightensPreexistingLogFilePermissionsTo0600() throws {
        let url = dir.appendingPathComponent("preexisting.log")
        try "2026-06-15T08:00:00.000Z [INFO ] [test] existing line\n".write(
            to: url, atomically: true, encoding: .utf8
        )
        XCTAssertEqual(Darwin.chmod(url.path, mode_t(0o644)), 0)

        var beforeStat = stat()
        XCTAssertEqual(Darwin.lstat(url.path, &beforeStat), 0)
        XCTAssertEqual(beforeStat.st_mode & 0o777, 0o644)

        let file = LogFile(url: url, maxBytes: 1_000_000)
        file.append(level: "INFO", category: "test", message: "after tightening")
        file.flush()

        var afterStat = stat()
        XCTAssertEqual(Darwin.lstat(url.path, &afterStat), 0)
        XCTAssertEqual(afterStat.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(afterStat.st_mode & 0o777, 0o600)

        let written = try lines(url)
        XCTAssertEqual(written.count, 2)
        XCTAssertTrue(written[1].hasSuffix("[INFO ] [test] after tightening"))
    }

    func test_export_sets0600PermissionsOnExportedDiagnosticFile() throws {
        let currentURL = dir.appendingPathComponent("halo.log")
        let missingRotated = dir.appendingPathComponent("halo.log.1")
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try "2026-06-15T08:01:00.000Z [INFO ] [test] private diagnostic entry\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )

        let dest = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {}
        )

        var st = stat()
        XCTAssertEqual(Darwin.lstat(dest.path, &st), 0)
        XCTAssertEqual(st.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
    }

    func test_export_sameSecondAndCollidingExportsProduceDistinctFilesWith0600Permissions() throws {
        let currentURL = dir.appendingPathComponent("halo.log")
        let missingRotated = dir.appendingPathComponent("halo.log.1")
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let fixedDate = Date(timeIntervalSince1970: 1_780_000_000)

        try "2026-06-15T08:01:00.000Z [INFO ] [test] FIRST_EXPORT_BODY\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )
        let first = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {},
            now: fixedDate
        )

        try "2026-06-15T08:01:00.200Z [INFO ] [test] SECOND_EXPORT_BODY\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )
        let second = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {},
            now: fixedDate
        )

        try "2026-06-15T08:01:00.400Z [INFO ] [test] THIRD_EXPORT_BODY\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )
        let third = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {},
            now: fixedDate
        )

        let baseStem = first.deletingPathExtension().lastPathComponent
        XCTAssertEqual(first.lastPathComponent, "\(baseStem).log")
        XCTAssertEqual(second.lastPathComponent, "\(baseStem)-2.log")
        XCTAssertEqual(third.lastPathComponent, "\(baseStem)-3.log")
        XCTAssertEqual(Set([first.path, second.path, third.path]).count, 3)

        // None of the earlier exports may be overwritten.
        XCTAssertTrue(try String(contentsOf: first, encoding: .utf8).contains("FIRST_EXPORT_BODY"))
        XCTAssertFalse(try String(contentsOf: first, encoding: .utf8).contains("SECOND_EXPORT_BODY"))
        XCTAssertTrue(try String(contentsOf: second, encoding: .utf8).contains("SECOND_EXPORT_BODY"))
        XCTAssertTrue(try String(contentsOf: third, encoding: .utf8).contains("THIRD_EXPORT_BODY"))

        // Pre-existing symlink at -4.log must not be followed or overwritten; export skips to -5.log.
        let victimURL = dir.appendingPathComponent("victim.txt")
        try "DO_NOT_OVERWRITE\n".write(to: victimURL, atomically: true, encoding: .utf8)
        let symlinkSlot4 = outDir.appendingPathComponent("\(baseStem)-4.log")
        try FileManager.default.createSymbolicLink(at: symlinkSlot4, withDestinationURL: victimURL)

        try "2026-06-15T08:01:00.600Z [INFO ] [test] FIFTH_EXPORT_BODY\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )
        let fifth = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {},
            now: fixedDate
        )
        XCTAssertEqual(fifth.lastPathComponent, "\(baseStem)-5.log")
        XCTAssertEqual(try String(contentsOf: victimURL, encoding: .utf8), "DO_NOT_OVERWRITE\n")
        XCTAssertTrue(try String(contentsOf: fifth, encoding: .utf8).contains("FIFTH_EXPORT_BODY"))

        // Every exported file preserves regular-file 0600 permissions.
        for exported in [first, second, third, fifth] {
            var st = stat()
            XCTAssertEqual(Darwin.lstat(exported.path, &st), 0)
            XCTAssertEqual(st.st_mode & S_IFMT, S_IFREG)
            XCTAssertEqual(st.st_mode & 0o777, 0o600)
        }

        // No leftover hidden or `.tmp` temporary files remain in the export directory.
        let entries = try FileManager.default.contentsOfDirectory(atPath: outDir.path)
        XCTAssertTrue(
            entries.allSatisfy { !$0.hasPrefix(".") && !$0.hasSuffix(".tmp") },
            "Unexpected leftover temporary files: \(entries)"
        )
        XCTAssertEqual(
            Set(entries),
            Set([
                first.lastPathComponent,
                second.lastPathComponent,
                third.lastPathComponent,
                symlinkSlot4.lastPathComponent,
                fifth.lastPathComponent,
            ])
        )
    }

    // MARK: - Batch 119 / Wave-45: Deterministic export header timestamp

    func test_export_usesInjectedNowDateInExportedHeader() throws {
        let currentURL = dir.appendingPathComponent("halo.log")
        let missingRotated = dir.appendingPathComponent("halo.log.1")
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try "2026-06-15T08:01:00.000Z [INFO ] [test] deterministic header entry\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let exportedURL = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: outDir,
            flush: {},
            now: fixedNow
        )

        let exportedContent = try String(contentsOf: exportedURL, encoding: .utf8)
        XCTAssertTrue(
            exportedContent.contains("Generated: \(fixedNow)\n"),
            "Expected exported header to contain exact fixed timestamp 'Generated: \(fixedNow)', got:\n\(exportedContent)"
        )

        let directHeader = DiagnosticLog.makeHeader(
            logPath: currentURL.path,
            homeDirectory: "/Users/alice",
            now: fixedNow
        )
        XCTAssertTrue(directHeader.contains("Generated: \(fixedNow)\n"), directHeader)
    }

    // MARK: - DiagnosticEscapeAction two-stage Esc resolution

    func test_diagnosticEscapeAction_resolvesAllTabAndSelectionCombinationsWithTabIsolation() {
        // Activity Log tab: clears log search first; constellation selection on the
        // inactive Insights tab never blocks dismissal.
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: true,
                hasSearchText: true,
                hasSelectedConstellationNode: false
            ),
            .clearLogSearch
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: true,
                hasSearchText: true,
                hasSelectedConstellationNode: true
            ),
            .clearLogSearch
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: true,
                hasSearchText: false,
                hasSelectedConstellationNode: false
            ),
            .dismiss
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: true,
                hasSearchText: false,
                hasSelectedConstellationNode: true
            ),
            .dismiss
        )

        // Ranking Insights tab: clears pinned constellation node first; non-empty
        // log search query on the inactive Log tab never blocks dismissal.
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: false,
                hasSearchText: false,
                hasSelectedConstellationNode: true
            ),
            .clearConstellationSelection
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: false,
                hasSearchText: true,
                hasSelectedConstellationNode: true
            ),
            .clearConstellationSelection
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: false,
                hasSearchText: false,
                hasSelectedConstellationNode: false
            ),
            .dismiss
        )
        XCTAssertEqual(
            DiagnosticEscapeAction.resolve(
                isLogTab: false,
                hasSearchText: true,
                hasSelectedConstellationNode: false
            ),
            .dismiss
        )
    }

    func test_export_throwsNoLogYetWhenParentLogDirIsSymlink_andSucceedsForRealDir() throws {
        let realLogDir = dir.appendingPathComponent("real-logs", isDirectory: true)
        try FileManager.default.createDirectory(at: realLogDir, withIntermediateDirectories: true)
        let realCurrent = realLogDir.appendingPathComponent("halo.log")
        let realRotated = realLogDir.appendingPathComponent("halo.log.1")
        try "2026-06-15T08:00:00.000Z [INFO ] [test] rotated line\n".write(
            to: realRotated, atomically: true, encoding: .utf8
        )
        try "2026-06-15T08:01:00.000Z [INFO ] [test] current line\n".write(
            to: realCurrent, atomically: true, encoding: .utf8
        )

        let symlinkLogDir = dir.appendingPathComponent("symlink-logs", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkLogDir, withDestinationURL: realLogDir)

        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let symlinkCurrent = symlinkLogDir.appendingPathComponent("halo.log")
        let symlinkRotated = symlinkLogDir.appendingPathComponent("halo.log.1")

        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: symlinkCurrent))
        XCTAssertNil(DiagnosticLog.readBoundedLogChunk(at: symlinkRotated))
        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: symlinkCurrent,
                rotatedLogURL: symlinkRotated,
                destinationDirectory: outDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.noLogYet = error else {
                XCTFail("Expected ExportError.noLogYet, got \(error)")
                return
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)

        // Exporting from the real directory succeeds normally.
        let exported = try DiagnosticLog.export(
            currentLogURL: realCurrent,
            rotatedLogURL: realRotated,
            destinationDirectory: outDir,
            flush: {}
        )
        let exportedText = try String(contentsOf: exported, encoding: .utf8)
        XCTAssertTrue(exportedText.contains("rotated line"))
        XCTAssertTrue(exportedText.contains("current line"))
    }

    // MARK: - Batch 141 / Wave-56: Descriptor-anchored destination directory safety

    func test_export_rejectsSymlinkedAndDanglingDestinationDirectory_andPreservesNormalExportBehavior() throws {
        let logDir = dir.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let currentURL = logDir.appendingPathComponent("halo.log")
        let missingRotated = logDir.appendingPathComponent("halo.log.1")
        try "2026-06-15T08:05:00.000Z [INFO ] [test] export safety entry\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )

        // 1. Live symlink pointing to a real directory must fail with .writeFailed
        //    and create zero files inside the real target directory.
        let realTargetDir = dir.appendingPathComponent("real-target-out", isDirectory: true)
        try FileManager.default.createDirectory(at: realTargetDir, withIntermediateDirectories: true)
        let symlinkDestDir = dir.appendingPathComponent("symlink-dest", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDestDir, withDestinationURL: realTargetDir)

        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: currentURL,
                rotatedLogURL: missingRotated,
                destinationDirectory: symlinkDestDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.writeFailed = error else {
                XCTFail("Expected ExportError.writeFailed for symlinked destination, got \(error)")
                return
            }
        }
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(atPath: realTargetDir.path).isEmpty,
            "Symlinked destination must not create any files in target directory"
        )

        // 2. Dangling symlink destination must also fail with .writeFailed without creating target.
        let missingTargetDir = dir.appendingPathComponent("never-created-out", isDirectory: true)
        let danglingDestDir = dir.appendingPathComponent("dangling-dest", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: danglingDestDir, withDestinationURL: missingTargetDir)

        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: currentURL,
                rotatedLogURL: missingRotated,
                destinationDirectory: danglingDestDir,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.writeFailed = error else {
                XCTFail("Expected ExportError.writeFailed for dangling destination symlink, got \(error)")
                return
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTargetDir.path))

        // 3. Normal real directory still exports with 0o600 permissions and collision suffixes (-2, -3).
        let fixedNow = Date(timeIntervalSince1970: 1_750_000_000)
        let first = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: realTargetDir,
            flush: {},
            now: fixedNow
        )
        let second = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: realTargetDir,
            flush: {},
            now: fixedNow
        )
        let third = try DiagnosticLog.export(
            currentLogURL: currentURL,
            rotatedLogURL: missingRotated,
            destinationDirectory: realTargetDir,
            flush: {},
            now: fixedNow
        )

        XCTAssertTrue(first.lastPathComponent.hasSuffix(".log"))
        XCTAssertTrue(second.lastPathComponent.hasSuffix("-2.log"), second.lastPathComponent)
        XCTAssertTrue(third.lastPathComponent.hasSuffix("-3.log"), third.lastPathComponent)

        for exportedURL in [first, second, third] {
            var st = stat()
            XCTAssertEqual(Darwin.lstat(exportedURL.path, &st), 0)
            XCTAssertEqual(st.st_mode & S_IFMT, S_IFREG)
            XCTAssertEqual(st.st_mode & 0o777, 0o600)
        }
    }

    // MARK: - Batch 159 / Wave-65: Captured errno reporting & non-directory parent safety

    func test_export_missingDestinationReportsENOENT_andLogFileFailsClosedOnRegularFileParent() throws {
        let logDir = dir.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let currentURL = logDir.appendingPathComponent("halo.log")
        let missingRotated = logDir.appendingPathComponent("halo.log.1")
        try "2026-06-15T08:05:00.000Z [INFO ] [test] errno capture entry\n".write(
            to: currentURL, atomically: true, encoding: .utf8
        )

        let missingDest = dir.appendingPathComponent("does-not-exist", isDirectory: true)
        let expectedENOENT = String(cString: strerror(ENOENT))
        XCTAssertThrowsError(
            try DiagnosticLog.export(
                currentLogURL: currentURL,
                rotatedLogURL: missingRotated,
                destinationDirectory: missingDest,
                flush: {}
            )
        ) { error in
            guard case DiagnosticLog.ExportError.writeFailed(let message) = error else {
                XCTFail("Expected ExportError.writeFailed, got \(error)")
                return
            }
            XCTAssertEqual(message, expectedENOENT)
        }

        // When parent path is an existing regular file (`ENOTDIR`, not `ENOENT`),
        // LogFile must fail closed without clobbering the file.
        let fileAsParent = dir.appendingPathComponent("not-a-directory")
        try "KEEP_ME\n".write(to: fileAsParent, atomically: true, encoding: .utf8)
        let badLogFile = LogFile(
            url: fileAsParent.appendingPathComponent("halo.log"),
            maxBytes: 1_000_000
        )
        badLogFile.append(level: "INFO", category: "test", message: "must fail closed")
        badLogFile.flush()

        XCTAssertEqual(try String(contentsOf: fileAsParent, encoding: .utf8), "KEEP_ME\n")
    }

    // MARK: - Batch 283 / Wave-127: Path redaction & hardwareIdentifier hardening

    func test_redactedPath_handlesCaseInsensitivePrivatePrefixAndDuplicateSlashes() {
        // Case-insensitive APFS home prefix variants.
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/users/Alice/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/USERS/ALICE", homeDirectory: "/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/USERS/ALICE/", homeDirectory: "/Users/alice"),
            "~"
        )

        // Optional /private prefix on path or home (both directions).
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/private/Users/alice/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/PRIVATE/users/Alice/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/private/Users/alice", homeDirectory: "/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice/Library/Logs/Halo/halo.log", homeDirectory: "/private/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice", homeDirectory: "/private/Users/alice"),
            "~"
        )

        // Duplicate slashes normalized in both path and home.
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice//Library///Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("//Users///alice//", homeDirectory: "/Users//alice///"),
            "~"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("//private//Users/Alice//Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice/"),
            "~/Library/Logs/Halo/halo.log"
        )

        // Strict directory boundary semantics & safe edge cases.
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/users/alicex/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "/users/alicex/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/private/Users/alice2/Library/Logs/Halo/halo.log", homeDirectory: "/Users/alice"),
            "/private/Users/alice2/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/Users/alice/Library/Logs/Halo/halo.log", homeDirectory: "///"),
            "/Users/alice/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath("/var/log/halo.log", homeDirectory: "/private"),
            "/var/log/halo.log"
        )
    }

    func test_redactedPath_lexicallyNormalizesDotAndParentSegments() {
        // Lexical '.' and '..' normalization in path & homeDirectory collapses to ~ with zero username leak.
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/other/../alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/alice"
            ),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/private/./Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/alice"
            ),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/./Library/Logs/../Logs/Halo/halo.log",
                homeDirectory: "/Users/alice"
            ),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/alice/."
            ),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/other/../alice"
            ),
            "~/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/.",
                homeDirectory: "/Users/alice"
            ),
            "~"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/../../../Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/alice"
            ),
            "~/Library/Logs/Halo/halo.log"
        )

        // Paths that escape the home directory via '..' must NOT be rewritten with '~'.
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/../bob/halo.log",
                homeDirectory: "/Users/alice"
            ),
            "/Users/alice/../bob/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/..",
                homeDirectory: "/Users/alice"
            ),
            "/Users/alice/.."
        )

        // homeDirectory values that reduce lexically to '/' must leave the input path untouched.
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/Users/.."
            ),
            "/Users/alice/Library/Logs/Halo/halo.log"
        )
        XCTAssertEqual(
            DiagnosticLog.redactedPath(
                "/Users/alice/Library/Logs/Halo/halo.log",
                homeDirectory: "/private/.."
            ),
            "/Users/alice/Library/Logs/Halo/halo.log"
        )
    }

    func test_hardwareIdentifier_liveReturnsNonEmptyModel() {
        let model = DiagnosticLog.hardwareIdentifier()
        XCTAssertFalse(model.isEmpty)
        XCTAssertEqual(model, model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func test_hardwareIdentifier_handlesSysctlFailuresBoundsAndPayloads() {
        func runLookup(
            firstStatus: Int32 = 0,
            firstSize: Int,
            secondStatus: Int32 = 0,
            secondSize: Int? = nil,
            bytes: [UInt8] = []
        ) -> String {
            var callCount = 0
            return DiagnosticLog.hardwareIdentifier { buffer, size in
                callCount += 1
                if callCount == 1 {
                    XCTAssertNil(buffer)
                    size = firstSize
                    return firstStatus
                }
                if let buffer, !bytes.isEmpty {
                    let copyCount = min(bytes.count, size)
                    bytes.withUnsafeBytes { src in
                        if let srcBase = src.baseAddress {
                            buffer.copyMemory(from: srcBase, byteCount: copyCount)
                        }
                    }
                }
                size = secondSize ?? bytes.count
                return secondStatus
            }
        }

        // Failure statuses.
        XCTAssertEqual(runLookup(firstStatus: -1, firstSize: 16), "Unknown")
        XCTAssertEqual(
            runLookup(firstStatus: 0, firstSize: 8, secondStatus: -1, bytes: Array("Mac15,6\0".utf8)),
            "Unknown"
        )

        // Zero or oversized (> 256) sizes.
        XCTAssertEqual(runLookup(firstSize: 0), "Unknown")
        XCTAssertEqual(runLookup(firstSize: DiagnosticLog.maxHardwareIdentifierBytes + 1), "Unknown")
        XCTAssertEqual(
            runLookup(firstSize: 8, secondSize: 0, bytes: Array("Mac15,6\0".utf8)),
            "Unknown"
        )
        XCTAssertEqual(
            runLookup(firstSize: 8, secondSize: 12, bytes: Array("Mac15,6\0".utf8)),
            "Unknown"
        )

        // Valid NUL-terminated UTF-8 and trimmed whitespace.
        let validBytes = Array("Mac15,6\0".utf8)
        XCTAssertEqual(runLookup(firstSize: validBytes.count, bytes: validBytes), "Mac15,6")

        let paddedBytes = Array("  MacBookPro18,3 \n\0".utf8)
        XCTAssertEqual(runLookup(firstSize: paddedBytes.count, bytes: paddedBytes), "MacBookPro18,3")

        // Whitespace-only & NUL-only outputs.
        let whitespaceBytes = Array(" \t\r\n\0".utf8)
        XCTAssertEqual(runLookup(firstSize: whitespaceBytes.count, bytes: whitespaceBytes), "Unknown")

        let nulOnlyBytes: [UInt8] = [0, 0, 0]
        XCTAssertEqual(runLookup(firstSize: nulOnlyBytes.count, bytes: nulOnlyBytes), "Unknown")

        // Embedded NUL truncates cleanly at first NUL byte.
        let embeddedNulBytes = Array("Mac14,2\0TRAILING_GARBAGE\0".utf8)
        XCTAssertEqual(runLookup(firstSize: embeddedNulBytes.count, bytes: embeddedNulBytes), "Mac14,2")

        // Invalid UTF-8 bytes fall back to "Unknown".
        let invalidUTF8: [UInt8] = [0xFF, 0xFE, 0x00]
        XCTAssertEqual(runLookup(firstSize: invalidUTF8.count, bytes: invalidUTF8), "Unknown")
    }

    func test_retryOnEINTR_retriesUntilSuccessOrNonEINTRError() {
        // Retries multiple EINTRs then returns success.
        var successAttempts = 0
        let (okRC, okErr) = DiagnosticLog.retryOnEINTR {
            successAttempts += 1
            if successAttempts < 4 {
                return (-1, EINTR)
            }
            return (42, 0)
        }
        XCTAssertEqual(successAttempts, 4)
        XCTAssertEqual(okRC, 42)
        XCTAssertEqual(okErr, 0)

        // Retries EINTR then stops on a real error (EEXIST).
        var existAttempts = 0
        let (existRC, existErr) = DiagnosticLog.retryOnEINTR {
            existAttempts += 1
            if existAttempts <= 2 {
                return (-1, EINTR)
            }
            return (-1, EEXIST)
        }
        XCTAssertEqual(existAttempts, 3)
        XCTAssertEqual(existRC, -1)
        XCTAssertEqual(existErr, EEXIST)

        // Retries EINTR then stops on EACCES.
        var accessAttempts = 0
        let (accessRC, accessErr) = DiagnosticLog.retryOnEINTR {
            accessAttempts += 1
            if accessAttempts == 1 {
                return (-1, EINTR)
            }
            return (-1, EACCES)
        }
        XCTAssertEqual(accessAttempts, 2)
        XCTAssertEqual(accessRC, -1)
        XCTAssertEqual(accessErr, EACCES)

        // Returns immediately on non-EINTR success or error.
        var immediateOKAttempts = 0
        let (immOKRC, immOKErr) = DiagnosticLog.retryOnEINTR {
            immediateOKAttempts += 1
            return (0, 0)
        }
        XCTAssertEqual(immediateOKAttempts, 1)
        XCTAssertEqual(immOKRC, 0)
        XCTAssertEqual(immOKErr, 0)

        var immediateErrAttempts = 0
        let (immErrRC, immErrVal) = DiagnosticLog.retryOnEINTR {
            immediateErrAttempts += 1
            return (-1, ENOENT)
        }
        XCTAssertEqual(immediateErrAttempts, 1)
        XCTAssertEqual(immErrRC, -1)
        XCTAssertEqual(immErrVal, ENOENT)
    }

    func test_isFatalCloseError_treatsSuccessAndEINTRAsNonFatalAndIOErrorsAsFatal() {
        XCTAssertFalse(DiagnosticLog.isFatalCloseError(rc: 0, errnoValue: 0))
        XCTAssertFalse(DiagnosticLog.isFatalCloseError(rc: 0, errnoValue: EIO))
        XCTAssertFalse(DiagnosticLog.isFatalCloseError(rc: -1, errnoValue: EINTR))
        XCTAssertTrue(DiagnosticLog.isFatalCloseError(rc: -1, errnoValue: EIO))
        XCTAssertTrue(DiagnosticLog.isFatalCloseError(rc: -1, errnoValue: ENOSPC))
    }

    func test_retryOnEINTR_cancellable_handlesPreCancelMidRetryCancelAndRetriesToResult() throws {
        // 1. Pre-cancelled: throws CancellationError before invoking body.
        var preCancelBodyCalls = 0
        var preCancelChecks = 0
        XCTAssertThrowsError(
            try DiagnosticLog.retryOnEINTR(
                isCancelled: {
                    preCancelChecks += 1
                    return true
                },
                {
                    preCancelBodyCalls += 1
                    return (0, 0)
                }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
        XCTAssertEqual(preCancelChecks, 1)
        XCTAssertEqual(preCancelBodyCalls, 0)

        // 2. Cancelled mid-EINTR retry: allows 2 EINTR attempts then throws on 3rd check.
        var midCancelBodyCalls = 0
        var midCancelChecks = 0
        XCTAssertThrowsError(
            try DiagnosticLog.retryOnEINTR(
                isCancelled: {
                    midCancelChecks += 1
                    return midCancelChecks >= 3
                },
                {
                    midCancelBodyCalls += 1
                    return (-1, EINTR)
                }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
        XCTAssertEqual(midCancelChecks, 3)
        XCTAssertEqual(midCancelBodyCalls, 2)

        // 3. Retries EINTR to success when not cancelled.
        var okAttempts = 0
        var okChecks = 0
        let (okRC, okErr) = try DiagnosticLog.retryOnEINTR(
            isCancelled: {
                okChecks += 1
                return false
            },
            {
                okAttempts += 1
                return okAttempts < 3 ? (-1, EINTR) : (7, 0)
            }
        )
        XCTAssertEqual(okAttempts, 3)
        XCTAssertEqual(okChecks, 3)
        XCTAssertEqual(okRC, 7)
        XCTAssertEqual(okErr, 0)

        // 4. Retries EINTR then stops on a real non-EINTR error.
        var errAttempts = 0
        var errChecks = 0
        let (errRC, errVal) = try DiagnosticLog.retryOnEINTR(
            isCancelled: {
                errChecks += 1
                return false
            },
            {
                errAttempts += 1
                return errAttempts == 1 ? (-1, EINTR) : (-1, EACCES)
            }
        )
        XCTAssertEqual(errAttempts, 2)
        XCTAssertEqual(errChecks, 2)
        XCTAssertEqual(errRC, -1)
        XCTAssertEqual(errVal, EACCES)
    }

    // MARK: - Batch 292 / Wave-131: DiagnosticSheetInteractionPolicy

    func test_diagnosticSheetInteractionPolicy_canInitiateClearUsage_coversAll256Combinations() {
        var combinationsChecked = 0
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            for isPresentingSavePanel in [false, true] {
                                for isExportBusy in [false, true] {
                                    for isConfirmingClearUsage in [false, true] {
                                        combinationsChecked += 1
                                        let expected = isWindowOpen
                                            && isSheetVisible
                                            && !isMiniaturized
                                            && !isSystemSuspended
                                            && !hasActiveModalWindow
                                            && !isPresentingSavePanel
                                            && !isExportBusy
                                            && !isConfirmingClearUsage
                                        XCTAssertEqual(
                                            DiagnosticSheetInteractionPolicy.canInitiateClearUsage(
                                                isWindowOpen: isWindowOpen,
                                                isSheetVisible: isSheetVisible,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended,
                                                hasActiveModalWindow: hasActiveModalWindow,
                                                isPresentingSavePanel: isPresentingSavePanel,
                                                isExportBusy: isExportBusy,
                                                isConfirmingClearUsage: isConfirmingClearUsage
                                            ),
                                            expected,
                                            "open=\(isWindowOpen) visible=\(isSheetVisible) mini=\(isMiniaturized) suspended=\(isSystemSuspended) modal=\(hasActiveModalWindow) savePanel=\(isPresentingSavePanel) exportBusy=\(isExportBusy) confirmingClear=\(isConfirmingClearUsage)"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 256)
    }

    func test_diagnosticSheetInteractionPolicy_canPerformForegroundSideEffect_coversAllCombinations() {
        var combinationsChecked = 0
        for canHostPerformSideEffect in [false, true] {
            for isConfirmingClearUsage in [false, true] {
                combinationsChecked += 1
                let expected = canHostPerformSideEffect && !isConfirmingClearUsage
                XCTAssertEqual(
                    DiagnosticSheetInteractionPolicy.canPerformForegroundSideEffect(
                        canHostPerformSideEffect: canHostPerformSideEffect,
                        isConfirmingClearUsage: isConfirmingClearUsage
                    ),
                    expected,
                    "host=\(canHostPerformSideEffect) confirmingClear=\(isConfirmingClearUsage)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_diagnosticSheetInteractionPolicy_canDismissSheet_coversAllCombinations() {
        var combinationsChecked = 0
        for isPresentingSavePanel in [false, true] {
            for isConfirmingClearUsage in [false, true] {
                combinationsChecked += 1
                let expected = !isPresentingSavePanel && !isConfirmingClearUsage
                XCTAssertEqual(
                    DiagnosticSheetInteractionPolicy.canDismissSheet(
                        isPresentingSavePanel: isPresentingSavePanel,
                        isConfirmingClearUsage: isConfirmingClearUsage
                    ),
                    expected,
                    "savePanel=\(isPresentingSavePanel) confirmingClear=\(isConfirmingClearUsage)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_diagnosticSheetInteractionPolicy_canHandleKeyboardShortcut_coversAllCombinations() {
        var combinationsChecked = 0
        for isPresentingSavePanel in [false, true] {
            for isConfirmingClearUsage in [false, true] {
                combinationsChecked += 1
                let expected = !isPresentingSavePanel && !isConfirmingClearUsage
                XCTAssertEqual(
                    DiagnosticSheetInteractionPolicy.canHandleKeyboardShortcut(
                        isPresentingSavePanel: isPresentingSavePanel,
                        isConfirmingClearUsage: isConfirmingClearUsage
                    ),
                    expected,
                    "savePanel=\(isPresentingSavePanel) confirmingClear=\(isConfirmingClearUsage)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    // MARK: - Batch 298 / Wave-134: Modal control, Constellation pin & deferred focus policies

    func test_diagnosticSheetInteractionPolicy_canInteractWithSheetControls_coversAllCombinations() {
        var combinationsChecked = 0
        for isPresentingSavePanel in [false, true] {
            for isConfirmingClearUsage in [false, true] {
                combinationsChecked += 1
                let expected = !isPresentingSavePanel && !isConfirmingClearUsage
                XCTAssertEqual(
                    DiagnosticSheetInteractionPolicy.canInteractWithSheetControls(
                        isPresentingSavePanel: isPresentingSavePanel,
                        isConfirmingClearUsage: isConfirmingClearUsage
                    ),
                    expected,
                    "savePanel=\(isPresentingSavePanel) confirmingClear=\(isConfirmingClearUsage)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_diagnosticSheetInteractionPolicy_canToggleConstellationPin_coversAllCombinations() {
        var combinationsChecked = 0
        for slotSource in ProfileSlotSource.allCases {
            for canPerformForegroundSideEffect in [false, true] {
                for isPresentingSavePanel in [false, true] {
                    for isConfirmingClearUsage in [false, true] {
                        combinationsChecked += 1
                        let expected = slotSource == .usageAndPins
                            && canPerformForegroundSideEffect
                            && !isPresentingSavePanel
                            && !isConfirmingClearUsage
                        XCTAssertEqual(
                            DiagnosticSheetInteractionPolicy.canToggleConstellationPin(
                                slotSource: slotSource,
                                canPerformForegroundSideEffect: canPerformForegroundSideEffect,
                                isPresentingSavePanel: isPresentingSavePanel,
                                isConfirmingClearUsage: isConfirmingClearUsage
                            ),
                            expected,
                            "slotSource=\(slotSource) foreground=\(canPerformForegroundSideEffect) savePanel=\(isPresentingSavePanel) confirmingClear=\(isConfirmingClearUsage)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, ProfileSlotSource.allCases.count * 8)
    }

    func test_diagnosticSheetInteractionPolicy_shouldApplyDeferredLogSearchFocus_coversAllCombinations() {
        var combinationsChecked = 0
        for isLogTabSelected in [false, true] {
            for isSheetVisible in [false, true] {
                for isWindowOpen in [false, true] {
                    for isPresentingSavePanel in [false, true] {
                        for isConfirmingClearUsage in [false, true] {
                            combinationsChecked += 1
                            let expected = isLogTabSelected
                                && isSheetVisible
                                && isWindowOpen
                                && !isPresentingSavePanel
                                && !isConfirmingClearUsage
                            XCTAssertEqual(
                                DiagnosticSheetInteractionPolicy.shouldApplyDeferredLogSearchFocus(
                                    isLogTabSelected: isLogTabSelected,
                                    isSheetVisible: isSheetVisible,
                                    isWindowOpen: isWindowOpen,
                                    isPresentingSavePanel: isPresentingSavePanel,
                                    isConfirmingClearUsage: isConfirmingClearUsage
                                ),
                                expected,
                                "logTab=\(isLogTabSelected) visible=\(isSheetVisible) open=\(isWindowOpen) savePanel=\(isPresentingSavePanel) confirmingClear=\(isConfirmingClearUsage)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 32)
    }

    // MARK: - Batch 312 / Wave-141: Validated clearUsageHistory() commit policy

    func test_diagnosticSheetInteractionPolicy_canCommitClearUsage_coversAll64Combinations() {
        var combinationsChecked = 0
        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for isPresentingSavePanel in [false, true] {
                            for isExportBusy in [false, true] {
                                combinationsChecked += 1
                                let expected = isWindowOpen
                                    && isSheetVisible
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !isPresentingSavePanel
                                    && !isExportBusy
                                XCTAssertEqual(
                                    DiagnosticSheetInteractionPolicy.canCommitClearUsage(
                                        isWindowOpen: isWindowOpen,
                                        isSheetVisible: isSheetVisible,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        isPresentingSavePanel: isPresentingSavePanel,
                                        isExportBusy: isExportBusy
                                    ),
                                    expected,
                                    "open=\(isWindowOpen) visible=\(isSheetVisible) mini=\(isMiniaturized) suspended=\(isSystemSuspended) savePanel=\(isPresentingSavePanel) exportBusy=\(isExportBusy)"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 64)
    }
}
