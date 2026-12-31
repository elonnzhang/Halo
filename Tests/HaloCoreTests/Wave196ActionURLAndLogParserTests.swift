import Foundation
import XCTest
@testable import HaloCore

final class Wave196ActionURLAndLogParserTests: XCTestCase {

    // MARK: - Bug 421-1: Empty-port HTTP/HTTPS URL rejection

    func test_emptyPortHTTPAndHTTPSURLs_rejectedAcrossLinkURLValidateDoctorAndImport() {
        let emptyPortURLs = [
            "https://example.com:",
            "https://example.com:/path",
            "https://example.com:?q=1",
            "https://example.com:#frag",
            "https://user:pass@example.com:",
            "https://user:pass@example.com:/path",
            "http://[::1]:",
            "http://[::1]:/test",
            "http://[::1]:?q=1",
            "http://[::1]:#frag",
            "https://user:pass@[::1]:/test",
            "http://localhost:/api",
        ]

        let bundleID = "com.apple.Safari"

        for payload in emptyPortURLs {
            XCTAssertNil(
                ActionExecutor.linkURL(from: payload),
                "linkURL must reject empty-port URL \(payload.debugDescription)"
            )
            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(
                validation,
                .invalidURL,
                "validate must return .invalidURL for \(payload.debugDescription)"
            )
            XCTAssertFalse(validation.isValid, payload.debugDescription)

            let action = HaloAction(label: "Empty Port", kind: .openURL, payload: payload)
            let report = ConfigDoctor.diagnose(
                profiles: [],
                actions: [bundleID: [action]],
                whitelist: [],
                isAppInstalled: { $0 == bundleID }
            )
            XCTAssertEqual(
                report.findings,
                [.brokenActionPayload(
                    bundleID: bundleID,
                    actionID: action.id,
                    actionLabel: action.label,
                    kind: .openURL
                )],
                "ConfigDoctor must flag empty-port URL \(payload.debugDescription)"
            )

            XCTAssertNil(
                ProfileTransfer.importSafeActions([bundleID: [action]]),
                "ProfileTransfer.importSafeActions must drop empty-port URL \(payload.debugDescription)"
            )
        }
    }

    func test_validHTTPAndHTTPSURLsWithColonsOrPorts_acceptedAcrossAllEntryPoints() {
        let validURLs = [
            "https://example.com",
            "https://example.com:443/path",
            "https://example.com/a:b?x=1:2#c:d",
            "https://user:pass@example.com/path",
            "https://user:pass@example.com:8443/path",
            "https://user:p%40ss@example.com/path",
            "http://[::1]/test",
            "http://[::1]:8080/test",
            "http://user:pass@[::1]/test",
            "http://user:pass@[::1]:8080/test",
        ]

        let bundleID = "com.apple.Safari"

        for payload in validURLs {
            let parsed = ActionExecutor.linkURL(from: payload)
            XCTAssertNotNil(parsed, "linkURL must accept \(payload.debugDescription)")
            XCTAssertEqual(parsed?.absoluteString, payload, payload.debugDescription)
            XCTAssertEqual(
                ActionExecutor.validate(kind: .openURL, payload: payload),
                .valid,
                "validate must accept \(payload.debugDescription)"
            )

            let action = HaloAction(label: "Valid URL", kind: .openURL, payload: payload)
            let report = ConfigDoctor.diagnose(
                profiles: [],
                actions: [bundleID: [action]],
                whitelist: [],
                isAppInstalled: { $0 == bundleID }
            )
            XCTAssertTrue(
                report.isHealthy,
                "ConfigDoctor must accept valid URL \(payload.debugDescription): \(report.findings)"
            )

            let imported = ProfileTransfer.importSafeActions([bundleID: [action]])
            XCTAssertEqual(
                imported?[bundleID]?.map(\.payload),
                [payload],
                "ProfileTransfer.importSafeActions must preserve \(payload.debugDescription)"
            )
        }
    }

    func test_invalidAndOverflowPorts_rejectedAcrossLinkURLAndValidate() {
        let badPortURLs = [
            "https://example.com:0",
            "https://example.com:65536",
            "https://example.com:70000",
            "https://example.com:abc",
            "https://user:pass@example.com:0/path",
            "https://user:pass@example.com:65536/path",
            "http://[::1]:0/test",
            "http://[::1]:65536/test",
            "http://[::1]:abc/test",
        ]

        for payload in badPortURLs {
            XCTAssertNil(
                ActionExecutor.linkURL(from: payload),
                "linkURL must reject invalid port URL \(payload.debugDescription)"
            )
            XCTAssertEqual(
                ActionExecutor.validate(kind: .openURL, payload: payload),
                .invalidURL,
                "validate must reject invalid port URL \(payload.debugDescription)"
            )
        }
    }

    // MARK: - Bug 421-2: DiagnosticLogParser strict level and category validation

    func test_parseLine_rejectsUnknownLevelsAndEmptyCategoriesAsUnknownRawLines() throws {
        let nonStructuredLines = [
            "2026-06-15T08:30:00Z [BOGUS] [switcher] unknown level",
            "2026-06-15T08:30:00Z [TRACE] [hotkey] unsupported trace level",
            "2026-06-15T08:30:00Z [] [lifecycle] empty level brackets",
            "2026-06-15T08:30:00Z [   ] [lifecycle] whitespace level brackets",
            "2026-06-15T08:30:00Z [INFO ] [] empty category",
            "2026-06-15T08:30:00Z [ERROR] [   ] whitespace category",
            "2026-06-15T08:30:00Z [INFO ] []",
            "2026-06-15T08:30:00Z [ERROR] [   ]",
        ]

        for raw in nonStructuredLines {
            let entry = try XCTUnwrap(DiagnosticLogParser.parseLine(raw, id: 7), raw)
            XCTAssertEqual(entry.id, 7)
            XCTAssertEqual(entry.level, .unknown, raw)
            XCTAssertNil(entry.timestamp, raw)
            XCTAssertNil(entry.timestampText, raw)
            XCTAssertEqual(entry.category, "", raw)
            XCTAssertEqual(entry.message, raw, raw)
            XCTAssertEqual(entry.rawLine, raw, raw)
        }
    }

    func test_parse_foldsUnknownLevelAndEmptyCategoryLinesOntoPrecedingErrorEntry() {
        let childContinuation = "2026-06-15T08:30:00Z [child] [stderr] detail"
        let emptyCategoryLine = "2026-06-15T08:30:00.100Z [INFO ] [] stray bracketed output"
        let whitespaceCategoryLine = "2026-06-15T08:30:00.200Z [WARN ] [   ] padded blank category"
        let text = """
        2026-06-15T08:29:59.500Z [ERROR] [switcher] Subprocess failed:
        \(childContinuation)
        \(emptyCategoryLine)
        \(whitespaceCategoryLine)
        2026-06-15T08:30:01.000Z [INFO ] [lifecycle] Recovered cleanly
        """

        let entries = DiagnosticLogParser.parse(text)
        XCTAssertEqual(entries.count, 2)

        XCTAssertEqual(entries[0].level, .error)
        XCTAssertEqual(entries[0].category, "switcher")
        XCTAssertNotNil(entries[0].timestamp)
        XCTAssertEqual(
            entries[0].message,
            [
                "Subprocess failed:",
                childContinuation,
                emptyCategoryLine,
                whitespaceCategoryLine,
            ].joined(separator: "\n")
        )
        XCTAssertTrue(entries[0].rawLine.contains(childContinuation))
        XCTAssertTrue(entries[0].rawLine.contains(emptyCategoryLine))
        XCTAssertTrue(entries[0].rawLine.contains(whitespaceCategoryLine))

        XCTAssertEqual(entries[1].level, .info)
        XCTAssertEqual(entries[1].category, "lifecycle")
        XCTAssertEqual(entries[1].message, "Recovered cleanly")

        // Continuation lines stay visible when filtering at minimumLevel: .error.
        let errorOnly = DiagnosticLogParser.filter(entries, minimumLevel: .error)
        XCTAssertEqual(errorOnly.count, 1)
        XCTAssertTrue(errorOnly[0].message.contains(childContinuation))
        XCTAssertTrue(errorOnly[0].message.contains(emptyCategoryLine))
        XCTAssertTrue(errorOnly[0].message.contains(whitespaceCategoryLine))

        // Bogus/empty categories must never leak into discovered categories.
        let categories = DiagnosticLogParser.categories(in: entries)
        XCTAssertFalse(categories.contains("stderr"))
        XCTAssertFalse(categories.contains(""))
        XCTAssertEqual(categories, DiagnosticLogParser.knownCategories)
    }

    func test_readTail_doesNotTreatUnknownLevelContinuationAsStructuredBoundary() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-wave196-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("halo.log")
        let line0 = "2026-06-15T08:29:50.000Z [INFO ] [lifecycle] startup padding entry"
        let line1 = "2026-06-15T08:29:59.000Z [ERROR] [switcher] child exited with status 1"
        let continuation = "2026-06-15T08:30:00Z [child] [stderr] detail"
        let line2 = "2026-06-15T08:30:01.000Z [INFO ] [summon] wheel opened"
        let line3 = "2026-06-15T08:30:02.000Z [WARN ] [hotkey] fallback active"

        let content = [line0, line1, continuation, line2, line3].joined(separator: "\n") + "\n"
        try Data(content.utf8).write(to: logURL, options: .atomic)

        // Exact window starting right on `continuation`:
        // 1. With limit == 2 and maxWindow == exact window: continuation is NOT a structured
        //    boundary, so it is skipped as an orphan and only the 2 real structured entries return.
        let tailFromContinuation = [continuation, line2, line3].joined(separator: "\n") + "\n"
        let continuationWindowBytes = UInt64(Data(tailFromContinuation.utf8).count)

        let skippedOrphan = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 2,
            flush: false,
            initialWindowBytes: continuationWindowBytes,
            maxWindowBytes: continuationWindowBytes
        )
        XCTAssertEqual(skippedOrphan.count, 2)
        XCTAssertEqual(skippedOrphan.map(\.level), [.info, .warning])
        XCTAssertEqual(skippedOrphan.map(\.category), ["summon", "hotkey"])
        XCTAssertEqual(skippedOrphan.map(\.message), ["wheel opened", "fallback active"])
        XCTAssertFalse(DiagnosticLogParser.categories(in: skippedOrphan).contains("stderr"))

        // 2. With limit == 3 and larger maxWindow: initial window starts on `continuation`,
        //    finds only 2 real structured entries (< limit), expands backward, and cleanly
        //    recovers `line1` with `continuation` folded onto it.
        let recoveredThree = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 3,
            flush: false,
            initialWindowBytes: continuationWindowBytes,
            maxWindowBytes: 4096
        )
        XCTAssertEqual(recoveredThree.count, 3)
        XCTAssertEqual(recoveredThree.map(\.level), [.error, .info, .warning])
        XCTAssertEqual(recoveredThree.map(\.category), ["switcher", "summon", "hotkey"])
        XCTAssertEqual(
            recoveredThree[0].message,
            "child exited with status 1\n\(continuation)"
        )
        XCTAssertEqual(recoveredThree[1].message, "wheel opened")
        XCTAssertEqual(recoveredThree[2].message, "fallback active")
        XCTAssertFalse(DiagnosticLogParser.categories(in: recoveredThree).contains("stderr"))
    }

    func test_parseLine_preservesAllValidLevelAliasesAndCategories() throws {
        let cases: [(line: String, level: DiagnosticLogLevel, category: String, message: String)] = [
            (
                "2026-06-15T08:30:00.000Z [DEBUG] [hotkey] key down",
                .debug,
                "hotkey",
                "key down"
            ),
            (
                "2026-06-15T08:30:01.000Z [INFO] [lifecycle] unpadded info",
                .info,
                "lifecycle",
                "unpadded info"
            ),
            (
                "2026-06-15T08:30:02.000Z [INFO ] [summon] padded info",
                .info,
                "summon",
                "padded info"
            ),
            (
                "2026-06-15T08:30:03.000Z [WARN] [identity] unpadded warn",
                .warning,
                "identity",
                "unpadded warn"
            ),
            (
                "2026-06-15T08:30:04.000Z [WARN ] [identity] padded warn",
                .warning,
                "identity",
                "padded warn"
            ),
            (
                "2026-06-15T08:30:05.000Z [WARNING] [settings] full warning",
                .warning,
                "settings",
                "full warning"
            ),
            (
                "2026-06-15T08:30:06.000Z [warn] [custom-cat] lowercase warn",
                .warning,
                "custom-cat",
                "lowercase warn"
            ),
            (
                "2026-06-15T08:30:07.000Z [ERROR] [switcher] activation failed",
                .error,
                "switcher",
                "activation failed"
            ),
            (
                "2026-06-15T08:30:08Z [FAULT] [perf] critical fault",
                .error,
                "perf",
                "critical fault"
            ),
            (
                "2026-06-15T08:30:09Z [INFO ] [  trimmed-cat  ] message with trimmed category",
                .info,
                "trimmed-cat",
                "message with trimmed category"
            ),
        ]

        for sample in cases {
            let entry = try XCTUnwrap(DiagnosticLogParser.parseLine(sample.line), sample.line)
            XCTAssertNotNil(entry.timestamp, sample.line)
            XCTAssertNotNil(entry.timestampText, sample.line)
            XCTAssertEqual(entry.level, sample.level, sample.line)
            XCTAssertEqual(entry.category, sample.category, sample.line)
            XCTAssertEqual(entry.message, sample.message, sample.line)
            XCTAssertEqual(entry.rawLine, sample.line, sample.line)
        }
    }
}
