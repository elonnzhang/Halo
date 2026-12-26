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
}
