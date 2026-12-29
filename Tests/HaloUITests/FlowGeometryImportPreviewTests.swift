import XCTest
@testable import HaloUI

final class FlowGeometryImportPreviewTests: XCTestCase {
    /// Inner card width in `ProfileImportPreviewSheet`: 480 pt sheet minus
    /// outer horizontal padding and 12 pt card padding on each side.
    private let previewCardInnerWidth: CGFloat = 420
    private let pillHeight: CGFloat = 18

    func testThreeMetadataPillsWrapCleanlyIntoTwoRowsInEnglishAndChinese() {
        // Realistic widths for:
        // EN: "Spatial memory mode" + "External display connected (skipped)" + "3 app triggers"
        // ZH: "空间记忆模式" + "已连接外接显示器（已跳过）" + "3 条应用触发规则"
        let pillSets: [[CGFloat]] = [
            [138, 224, 102], // EN total with spacing: 138 + 6 + 224 + 6 + 102 = 476 > 420
            [108, 212, 126], // ZH total with spacing: 108 + 6 + 212 + 6 + 126 = 458 > 420
        ]

        for widths in pillSets {
            let sizes = widths.map { CGSize(width: $0, height: pillHeight) }
            let result = FlowGeometry.layout(
                sizes: sizes,
                maxWidth: previewCardInnerWidth,
                spacing: 6,
                lineSpacing: 6
            )

            XCTAssertEqual(result.frames.count, 3)

            // First two pills fit on row 0; third wraps cleanly onto row 1.
            XCTAssertEqual(result.frames[0].minX, 0)
            XCTAssertEqual(result.frames[0].minY, 0)
            XCTAssertEqual(result.frames[1].minX, widths[0] + 6)
            XCTAssertEqual(result.frames[1].minY, 0)
            XCTAssertEqual(result.frames[2].minX, 0)
            XCTAssertEqual(result.frames[2].minY, pillHeight + 6)

            // Individual pill widths remain uncompressed and every frame stays within 0...420.
            for (index, frame) in result.frames.enumerated() {
                XCTAssertEqual(frame.width, widths[index])
                XCTAssertEqual(frame.height, pillHeight)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, previewCardInnerWidth)
            }

            // Vertical line spacing between rows is exactly 6 pt.
            let rowGap = result.frames[2].minY - result.frames[0].maxY
            XCTAssertEqual(rowGap, 6)
            XCTAssertEqual(result.size.height, pillHeight * 2 + 6)
            assertNonOverlapping(result.frames)
        }
    }

    func testThreeStatusPillsStaySingleRowWhenCompactAndWrapUnderWideLocalization() {
        // Compact English status pills: "8 installed", "2 missing", "3 custom actions"
        let compactWidths: [CGFloat] = [78, 72, 108]
        let compactResult = FlowGeometry.layout(
            sizes: compactWidths.map { CGSize(width: $0, height: 16) },
            maxWidth: previewCardInnerWidth,
            spacing: 8,
            lineSpacing: 6
        )

        XCTAssertEqual(Set(compactResult.frames.map(\.minY)), [0])
        XCTAssertEqual(compactResult.frames.map(\.width), compactWidths)
        XCTAssertLessThanOrEqual(compactResult.size.width, previewCardInnerWidth)
        assertNonOverlapping(compactResult.frames)

        // Wide localized status pills exceeding 420 pt total wrap without squashing widths.
        let wideWidths: [CGFloat] = [142, 136, 174]
        let wideResult = FlowGeometry.layout(
            sizes: wideWidths.map { CGSize(width: $0, height: 16) },
            maxWidth: previewCardInnerWidth,
            spacing: 8,
            lineSpacing: 6
        )

        XCTAssertEqual(wideResult.frames[0].minY, 0)
        XCTAssertEqual(wideResult.frames[1].minY, 0)
        XCTAssertEqual(wideResult.frames[2].minY, 16 + 6)
        XCTAssertEqual(wideResult.frames[2].minX, 0)
        XCTAssertEqual(wideResult.frames.map(\.width), wideWidths)
        for frame in wideResult.frames {
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, previewCardInnerWidth)
        }
        assertNonOverlapping(wideResult.frames)
    }

    func testOversizedSinglePillClampsToPreviewCardInnerWidthOnItsOwnRow() {
        let sizes = [
            CGSize(width: 110, height: pillHeight),
            CGSize(width: 540, height: pillHeight),
            CGSize(width: 96, height: pillHeight),
        ]
        let result = FlowGeometry.layout(
            sizes: sizes,
            maxWidth: previewCardInnerWidth,
            spacing: 6,
            lineSpacing: 6
        )

        XCTAssertEqual(result.frames.count, 3)
        XCTAssertEqual(result.frames[0], CGRect(x: 0, y: 0, width: 110, height: pillHeight))
        XCTAssertEqual(
            result.frames[1],
            CGRect(x: 0, y: pillHeight + 6, width: previewCardInnerWidth, height: pillHeight)
        )
        XCTAssertEqual(
            result.frames[2],
            CGRect(x: 0, y: (pillHeight + 6) * 2, width: 96, height: pillHeight)
        )
        XCTAssertEqual(result.size.width, previewCardInnerWidth)
        assertNonOverlapping(result.frames)
    }

    private func assertNonOverlapping(
        _ frames: [CGRect],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for (index, frame) in frames.enumerated() {
            for other in frames[(index + 1)...] {
                XCTAssertFalse(frame.intersects(other), file: file, line: line)
            }
        }
    }
}
