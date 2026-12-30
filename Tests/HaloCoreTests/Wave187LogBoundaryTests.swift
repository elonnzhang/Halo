import Foundation
import XCTest
@testable import HaloCore

final class Wave187LogBoundaryTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-wave187-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func test_alignBoundedChunk_handlesBareCR_CRLF_andSplitCRLF() {
        // 1. Not truncated: returns data untouched and aligned == true.
        let raw = Data("line1\rline2\r\n".utf8)
        let untruncated = DiagnosticLog.alignBoundedChunk(raw, previousByte: 0x41, truncated: false)
        XCTAssertEqual(untruncated.data, raw)
        XCTAssertTrue(untruncated.aligned)

        // 2. Truncated right after LF: already at a clean boundary.
        let afterLF = DiagnosticLog.alignBoundedChunk(Data("line2\n".utf8), previousByte: 0x0A, truncated: true)
        XCTAssertEqual(String(data: afterLF.data, encoding: .utf8), "line2\n")
        XCTAssertTrue(afterLF.aligned)

        // 3. Truncated right after bare CR (next byte is NOT LF): preserve complete leading line.
        let afterBareCR = DiagnosticLog.alignBoundedChunk(Data("line2\rline3\r".utf8), previousByte: 0x0D, truncated: true)
        XCTAssertEqual(String(data: afterBareCR.data, encoding: .utf8), "line2\rline3\r")
        XCTAssertTrue(afterBareCR.aligned)

        // 4. Truncated strictly between CR and LF (previousByte == 0x0D, data.first == 0x0A):
        //    drop ONLY that single orphaned 0x0A byte.
        let splitCRLF = DiagnosticLog.alignBoundedChunk(Data("\nline2\r\n".utf8), previousByte: 0x0D, truncated: true)
        XCTAssertEqual(String(data: splitCRLF.data, encoding: .utf8), "line2\r\n")
        XCTAssertTrue(splitCRLF.aligned)

        // 5. Split CRLF followed by a blank LF line preserves the second LF.
        let splitCRLFBlankLine = DiagnosticLog.alignBoundedChunk(Data("\n\nline3\n".utf8), previousByte: 0x0D, truncated: true)
        XCTAssertEqual(String(data: splitCRLFBlankLine.data, encoding: .utf8), "\nline3\n")
        XCTAssertTrue(splitCRLFBlankLine.aligned)

        // 6. Mid-line cut with bare CR inside data skips partial head and the single CR.
        let midBareCR = DiagnosticLog.alignBoundedChunk(Data("partial\rline2\rline3".utf8), previousByte: 0x78, truncated: true)
        XCTAssertEqual(String(data: midBareCR.data, encoding: .utf8), "line2\rline3")
        XCTAssertTrue(midBareCR.aligned)

        // 7. Mid-line cut with CRLF inside data skips partial head AND both CR+LF bytes.
        let midCRLF = DiagnosticLog.alignBoundedChunk(Data("partial\r\nline2\r\n".utf8), previousByte: 0x78, truncated: true)
        XCTAssertEqual(String(data: midCRLF.data, encoding: .utf8), "line2\r\n")
        XCTAssertTrue(midCRLF.aligned)

        // 8. Mid-line cut with LF inside data skips partial head and LF.
        let midLF = DiagnosticLog.alignBoundedChunk(Data("partial\nline2\n".utf8), previousByte: 0x78, truncated: true)
        XCTAssertEqual(String(data: midLF.data, encoding: .utf8), "line2\n")
        XCTAssertTrue(midLF.aligned)

        // 9. Mid-line cut where CR or CRLF sits at the very end of the chunk returns empty aligned data.
        let trailingCR = DiagnosticLog.alignBoundedChunk(Data("partial\r".utf8), previousByte: 0x78, truncated: true)
        XCTAssertTrue(trailingCR.data.isEmpty)
        XCTAssertTrue(trailingCR.aligned)

        let trailingCRLF = DiagnosticLog.alignBoundedChunk(Data("partial\r\n".utf8), previousByte: 0x78, truncated: true)
        XCTAssertTrue(trailingCRLF.data.isEmpty)
        XCTAssertTrue(trailingCRLF.aligned)

        // 10. Mid-line cut with no line terminator strips leading UTF-8 continuation bytes and reports aligned == false.
        var orphanUTF8 = Data([0x80, 0xBF])
        orphanUTF8.append(Data("测abc".utf8))
        let noBreak = DiagnosticLog.alignBoundedChunk(orphanUTF8, previousByte: 0xE6, truncated: true)
        XCTAssertEqual(String(data: noBreak.data, encoding: .utf8), "测abc")
        XCTAssertFalse(noBreak.aligned)
    }

    func test_readBoundedLogChunk_bareCR_andMixedCRLF_alignsWithoutPartialHeadOrDataLoss() throws {
        // 1. Bare-CR log file: exact boundary and mid-line truncation.
        let bareCRURL = dir.appendingPathComponent("bare-cr.log")
        let cr1 = "2026-12-30T10:00:00.000Z [INFO ] [wheel] 切换第一个应用\r"
        let cr2 = "2026-12-30T10:00:01.000Z [INFO ] [wheel] 切换第二个应用\r"
        let cr3 = "2026-12-30T10:00:02.000Z [WARN ] [wheel] 切换第三个应用\r"
        try Data((cr1 + cr2 + cr3).utf8).write(to: bareCRURL, options: .atomic)

        let tailTwoCR = cr2 + cr3
        let tailTwoCRBytes = Data(tailTwoCR.utf8).count

        // Exact bare-CR boundary: previousByte == 0x0D must NOT drop cr2.
        let exactBareCR = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: bareCRURL, maxBytes: tailTwoCRBytes)
        )
        XCTAssertEqual(String(data: exactBareCR, encoding: .utf8), tailTwoCR)

        // Mid-line truncation (landing inside cr1's multi-byte UTF-8 text): drops partial cr1 cleanly.
        let midBareCR = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: bareCRURL, maxBytes: tailTwoCRBytes + 7)
        )
        XCTAssertEqual(String(data: midBareCR, encoding: .utf8), tailTwoCR)

        // 2. CRLF log file: exact boundary, split CRLF boundary, and mid-line truncation.
        let crlfURL = dir.appendingPathComponent("crlf.log")
        let w1 = "2026-12-30T11:00:00.000Z [INFO ] [arc] alpha entry\r\n"
        let w2 = "2026-12-30T11:00:01.000Z [INFO ] [arc] beta entry\r\n"
        let w3 = "2026-12-30T11:00:02.000Z [ERROR] [arc] gamma entry\r\n"
        try Data((w1 + w2 + w3).utf8).write(to: crlfURL, options: .atomic)

        let tailTwoCRLF = w2 + w3
        let tailTwoCRLFBytes = Data(tailTwoCRLF.utf8).count

        // Exact CRLF boundary (previousByte == 0x0A): preserves w2 + w3.
        let exactCRLF = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: crlfURL, maxBytes: tailTwoCRLFBytes)
        )
        XCTAssertEqual(String(data: exactCRLF, encoding: .utf8), tailTwoCRLF)

        // Split CRLF boundary (+1 byte puts previousByte on '\r' and first chunk byte on '\n'):
        // drops ONLY the orphaned '\n' and preserves w2 + w3 with zero data loss.
        let splitCRLF = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: crlfURL, maxBytes: tailTwoCRLFBytes + 1)
        )
        XCTAssertEqual(String(data: splitCRLF, encoding: .utf8), tailTwoCRLF)

        // Mid-line truncation (+8 bytes lands inside w1): drops partial w1 AND both '\r\n'.
        let midCRLF = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: crlfURL, maxBytes: tailTwoCRLFBytes + 8)
        )
        XCTAssertEqual(String(data: midCRLF, encoding: .utf8), tailTwoCRLF)

        // 3. Mixed CR, CRLF, and LF line endings in a single log file.
        let mixedURL = dir.appendingPathComponent("mixed.log")
        let m1 = "2026-12-30T12:00:00.000Z [INFO ] [mix] first cr\r"
        let m2 = "2026-12-30T12:00:01.000Z [INFO ] [mix] second crlf\r\n"
        let m3 = "2026-12-30T12:00:02.000Z [INFO ] [mix] third lf\n"
        try Data((m1 + m2 + m3).utf8).write(to: mixedURL, options: .atomic)

        let tailMixed = m2 + m3
        let tailMixedBytes = Data(tailMixed.utf8).count
        let mixedMid = try XCTUnwrap(
            DiagnosticLog.readBoundedLogChunk(at: mixedURL, maxBytes: tailMixedBytes + 4)
        )
        XCTAssertEqual(String(data: mixedMid, encoding: .utf8), tailMixed)
    }

    func test_readTail_bareCR_exceedingWindow_alignsCleanlyWithoutCorruptHead() throws {
        // 1. Bare-CR log file exceeding initialWindowBytes with mid-entry cut.
        let bareCRURL = dir.appendingPathComponent("tail-bare-cr.log")
        var rawLines: [String] = []
        for idx in 0..<20 {
            let sec = String(format: "%02d", idx)
            rawLines.append("2026-12-30T13:00:\(sec).000Z [INFO ] [wheel] bare-cr entry #\(idx)")
        }
        let content = rawLines.joined(separator: "\r") + "\r"
        try Data(content.utf8).write(to: bareCRURL, options: .atomic)

        let tailThree = DiagnosticLogParser.readTail(
            from: bareCRURL,
            limit: 3,
            flush: false,
            initialWindowBytes: 185,
            maxWindowBytes: 4096
        )
        XCTAssertEqual(tailThree.count, 3)
        XCTAssertTrue(tailThree.allSatisfy { $0.timestamp != nil }, "No corrupt partial head entry allowed")
        XCTAssertEqual(tailThree.map(\.message), [
            "bare-cr entry #17",
            "bare-cr entry #18",
            "bare-cr entry #19",
        ])

        // 2. Exact bare-CR boundary where initialWindowBytes matches the exact byte size of the last 2 lines.
        let lastTwoBytes = UInt64(Data((rawLines[18] + "\r" + rawLines[19] + "\r").utf8).count)
        let exactBareCRTail = DiagnosticLogParser.readTail(
            from: bareCRURL,
            limit: 2,
            flush: false,
            initialWindowBytes: lastTwoBytes,
            maxWindowBytes: lastTwoBytes
        )
        XCTAssertEqual(exactBareCRTail.count, 2)
        XCTAssertTrue(exactBareCRTail.allSatisfy { $0.timestamp != nil })
        XCTAssertEqual(exactBareCRTail.map(\.message), [
            "bare-cr entry #18",
            "bare-cr entry #19",
        ])

        // 3. CRLF log file where initialWindowBytes splits strictly between '\r' and '\n'.
        let crlfURL = dir.appendingPathComponent("tail-split-crlf.log")
        let crlfContent = rawLines.joined(separator: "\r\n") + "\r\n"
        try Data(crlfContent.utf8).write(to: crlfURL, options: .atomic)

        let lastTwoCRLFBytes = UInt64(Data((rawLines[18] + "\r\n" + rawLines[19] + "\r\n").utf8).count)
        let splitCRLFTail = DiagnosticLogParser.readTail(
            from: crlfURL,
            limit: 2,
            flush: false,
            initialWindowBytes: lastTwoCRLFBytes + 1,
            maxWindowBytes: lastTwoCRLFBytes + 1
        )
        XCTAssertEqual(splitCRLFTail.count, 2)
        XCTAssertTrue(splitCRLFTail.allSatisfy { $0.timestamp != nil })
        XCTAssertEqual(splitCRLFTail.map(\.message), [
            "bare-cr entry #18",
            "bare-cr entry #19",
        ])

        // 4. Single long bare-CR entry exceeding initialWindowBytes still grows the window cleanly.
        let longCRURL = dir.appendingPathComponent("tail-long-bare-cr.log")
        let longEntry1 = "2026-12-30T14:00:00.000Z [INFO ] [test] " + String(repeating: "A", count: 160)
        let longEntry2 = "2026-12-30T14:00:01.000Z [WARN ] [test] " + String(repeating: "测", count: 80)
        try Data((longEntry1 + "\r" + longEntry2 + "\r").utf8).write(to: longCRURL, options: .atomic)

        let grown = DiagnosticLogParser.readTail(
            from: longCRURL,
            limit: 1,
            flush: false,
            initialWindowBytes: 64,
            maxWindowBytes: 2048
        )
        XCTAssertEqual(grown.count, 1)
        XCTAssertNotNil(grown[0].timestamp)
        XCTAssertEqual(grown[0].level, .warning)
        XCTAssertEqual(grown[0].message, String(repeating: "测", count: 80))
    }
}
