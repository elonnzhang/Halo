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
}
