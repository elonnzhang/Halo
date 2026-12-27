import XCTest
@testable import HaloUI

final class FlowGeometryTests: XCTestCase {
    private func layout(
        _ widths: [CGFloat], height: CGFloat = 28, maxWidth: CGFloat,
        spacing: CGFloat = 8, lineSpacing: CGFloat = 6
    ) -> FlowGeometry.Result {
        FlowGeometry.layout(
            sizes: widths.map { CGSize(width: $0, height: height) },
            maxWidth: maxWidth, spacing: spacing, lineSpacing: lineSpacing)
    }

    func testEmptyInputHasNoSize() {
        let result = layout([], maxWidth: 300)
        XCTAssertTrue(result.frames.isEmpty)
        XCTAssertEqual(result.size, .zero)
    }

    func testItemsThatFitShareOneRow() {
        let result = layout([80, 60, 40], maxWidth: 300)
        XCTAssertEqual(result.frames.map(\.minX), [0, 88, 156])
        XCTAssertEqual(result.frames.map(\.minY), [0, 0, 0])
        XCTAssertEqual(result.size, CGSize(width: 196, height: 28))
    }

    func testWrapsWhenNextItemWouldOverflow() {
        // 100 + 8 + 100 = 208 > 200, so the second item starts a new row.
        let result = layout([100, 100, 60], maxWidth: 200)
        XCTAssertEqual(result.frames[0].origin, CGPoint(x: 0, y: 0))
        XCTAssertEqual(result.frames[1].origin, CGPoint(x: 0, y: 34))
        XCTAssertEqual(result.frames[2].origin, CGPoint(x: 108, y: 34))
        XCTAssertEqual(result.size, CGSize(width: 168, height: 62))
    }

    func testRowFittingExactlyIsNotWrapped() {
        let result = layout([96, 96], maxWidth: 200)
        XCTAssertEqual(result.frames.map(\.minY), [0, 0])
        XCTAssertEqual(result.size.width, 200)
    }

    func testOversizedItemIsClampedAndAlone() {
        let result = layout([40, 500, 40], maxWidth: 200)
        XCTAssertEqual(result.frames[1].width, 200)
        XCTAssertEqual(result.frames[0].minY, 0)
        XCTAssertEqual(result.frames[1].minY, 34)
        XCTAssertEqual(result.frames[1].minX, 0)
        XCTAssertEqual(result.frames[2].minY, 68)
    }

    func testRowHeightFollowsTallestItem() {
        let sizes = [CGSize(width: 50, height: 20), CGSize(width: 50, height: 40),
                     CGSize(width: 150, height: 10)]
        let result = FlowGeometry.layout(
            sizes: sizes, maxWidth: 120, spacing: 8, lineSpacing: 6)
        XCTAssertEqual(result.frames[2].minY, 46)
        XCTAssertEqual(result.size.height, 56)
    }

    func testUnboundedWidthKeepsOneRow() {
        let result = layout([300, 300, 300], maxWidth: .infinity)
        XCTAssertEqual(Set(result.frames.map(\.minY)), [0])
        XCTAssertEqual(result.size.width, 916)
    }

    func testZeroWidthPutsEachItemOnItsOwnRow() {
        let result = layout([40, 40, 40], maxWidth: 0)
        XCTAssertEqual(result.frames.map(\.minY), [0, 34, 68])
        XCTAssertEqual(result.size.height, 96)
    }

    func testZeroWidthWithZeroOrNegativeSpacingStacksEachItemOnItsOwnRow() {
        for spacing: CGFloat in [0, -12] {
            let result = layout([40, 60, 20], height: 28, maxWidth: 0, spacing: spacing, lineSpacing: 6)
            XCTAssertEqual(result.frames.map(\.minX), [0, 0, 0])
            XCTAssertEqual(result.frames.map(\.minY), [0, 34, 68])
            XCTAssertEqual(result.frames.map(\.width), [0, 0, 0])
            XCTAssertEqual(result.size, CGSize(width: 0, height: 96))
            assertAllFiniteAndNonOverlapping(result)
        }
    }

    func testPositiveWidthKeepsZeroWidthItemsOnSameRow() {
        let withSpacing = FlowGeometry.layout(
            sizes: [
                CGSize(width: 0, height: 20),
                CGSize(width: 0, height: 24),
                CGSize(width: 60, height: 28),
            ],
            maxWidth: 200,
            spacing: 8,
            lineSpacing: 6
        )
        XCTAssertEqual(withSpacing.frames[0], CGRect(x: 0, y: 0, width: 0, height: 20))
        XCTAssertEqual(withSpacing.frames[1], CGRect(x: 8, y: 0, width: 0, height: 24))
        XCTAssertEqual(withSpacing.frames[2], CGRect(x: 16, y: 0, width: 60, height: 28))
        XCTAssertEqual(withSpacing.size, CGSize(width: 76, height: 28))
        assertAllFiniteAndNonOverlapping(withSpacing)

        let zeroSpacing = FlowGeometry.layout(
            sizes: [
                CGSize(width: 0, height: 20),
                CGSize(width: 0, height: 24),
                CGSize(width: 60, height: 28),
            ],
            maxWidth: 200,
            spacing: 0,
            lineSpacing: 6
        )
        XCTAssertEqual(zeroSpacing.frames.map(\.minY), [0, 0, 0])
        XCTAssertEqual(zeroSpacing.frames.map(\.minX), [0, 0, 0])
        XCTAssertEqual(zeroSpacing.size, CGSize(width: 60, height: 28))
        assertAllFiniteAndNonOverlapping(zeroSpacing)
    }

    func testFramesNeverOverlapAndStayInsideTheLimit() {
        let widths: [CGFloat] = (0..<40).map { CGFloat(30 + ($0 * 37) % 120) }
        let result = layout(widths, maxWidth: 360)
        for (index, frame) in result.frames.enumerated() {
            XCTAssertLessThanOrEqual(frame.maxX, 360.001)
            for other in result.frames[(index + 1)...] {
                XCTAssertFalse(frame.intersects(other))
            }
        }
    }

    func testNonFiniteItemSizesAreTreatedAsZero() {
        let result = FlowGeometry.layout(
            sizes: [CGSize(width: CGFloat.nan, height: 28), CGSize(width: 40, height: CGFloat.infinity)],
            maxWidth: 200, spacing: 8, lineSpacing: 6)
        XCTAssertEqual(result.frames[0].width, 0)
        XCTAssertEqual(result.frames[1].height, 0)
        XCTAssertTrue(result.size.width.isFinite && result.size.height.isFinite)
    }

    func testNegativeAndNegativeInfiniteItemSizesAreTreatedAsZero() {
        let result = FlowGeometry.layout(
            sizes: [
                CGSize(width: -50, height: -20),
                CGSize(width: -CGFloat.infinity, height: 24),
                CGSize(width: 60, height: -CGFloat.infinity),
            ],
            maxWidth: 200, spacing: 8, lineSpacing: 6)
        XCTAssertEqual(result.frames[0], CGRect(x: 0, y: 0, width: 0, height: 0))
        XCTAssertEqual(result.frames[1], CGRect(x: 8, y: 0, width: 0, height: 24))
        XCTAssertEqual(result.frames[2], CGRect(x: 16, y: 0, width: 60, height: 0))
        XCTAssertEqual(result.size, CGSize(width: 76, height: 24))
    }

    func testNegativeSpacingClampsToZeroWithoutOverlap() {
        let result = layout([60, 50, 40], maxWidth: 200, spacing: -12, lineSpacing: 6)
        XCTAssertEqual(result.frames.map(\.minX), [0, 60, 110])
        XCTAssertEqual(result.frames.map(\.minY), [0, 0, 0])
        XCTAssertEqual(result.size, CGSize(width: 150, height: 28))
        assertAllFiniteAndNonOverlapping(result)
    }

    func testNonFiniteSpacingClampsToZero() {
        for badSpacing: CGFloat in [.nan, .infinity, -.infinity] {
            let result = layout([60, 50, 120], maxWidth: 150, spacing: badSpacing, lineSpacing: 6)
            XCTAssertEqual(result.frames[0].origin, CGPoint(x: 0, y: 0))
            XCTAssertEqual(result.frames[1].origin, CGPoint(x: 60, y: 0))
            XCTAssertEqual(result.frames[2].origin, CGPoint(x: 0, y: 34))
            XCTAssertEqual(result.size, CGSize(width: 120, height: 62))
            assertAllFiniteAndNonOverlapping(result)
        }
    }

    func testNegativeLineSpacingClampsToZeroWithoutOverlap() {
        let result = layout([100, 100, 100], height: 28, maxWidth: 150, spacing: 8, lineSpacing: -20)
        XCTAssertEqual(result.frames.map(\.minY), [0, 28, 56])
        XCTAssertEqual(result.size, CGSize(width: 100, height: 84))
        assertAllFiniteAndNonOverlapping(result)
    }

    func testNonFiniteLineSpacingClampsToZero() {
        for badLineSpacing: CGFloat in [.nan, .infinity, -.infinity] {
            let result = layout([100, 100], height: 28, maxWidth: 150, spacing: 8, lineSpacing: badLineSpacing)
            XCTAssertEqual(result.frames.map(\.minY), [0, 28])
            XCTAssertEqual(result.size, CGSize(width: 100, height: 56))
            assertAllFiniteAndNonOverlapping(result)
        }
    }

    func testNegativeMaxWidthClampsItemWidthsToZero() {
        let result = layout([40, 80, 20], height: 28, maxWidth: -100, spacing: 8, lineSpacing: 6)
        XCTAssertEqual(result.frames.map(\.width), [0, 0, 0])
        XCTAssertEqual(result.frames.map(\.minY), [0, 34, 68])
        XCTAssertEqual(result.size, CGSize(width: 0, height: 96))
        assertAllFiniteAndNonOverlapping(result)
    }

    func testNonFiniteMaxWidthKeepsSingleRow() {
        for unbounded: CGFloat in [.nan, .infinity, -.infinity] {
            let result = layout([80, 60, 40], height: 28, maxWidth: unbounded, spacing: 8, lineSpacing: 6)
            XCTAssertEqual(result.frames.map(\.minX), [0, 88, 156])
            XCTAssertEqual(result.frames.map(\.minY), [0, 0, 0])
            XCTAssertEqual(result.size, CGSize(width: 196, height: 28))
            assertAllFiniteAndNonOverlapping(result)
        }
    }

    func testCombinedPathologicalInputsStayFiniteAndNonOverlapping() {
        let sizes = [
            CGSize(width: -10, height: CGFloat.nan),
            CGSize(width: 80, height: 24),
            CGSize(width: CGFloat.infinity, height: -CGFloat.infinity),
            CGSize(width: 70, height: 30),
            CGSize(width: CGFloat.nan, height: 18),
        ]
        for maxWidth: CGFloat in [-50, 0, 100, .nan, .infinity, -.infinity] {
            for spacing: CGFloat in [-8, .nan, .infinity, -.infinity] {
                for lineSpacing: CGFloat in [-6, .nan, .infinity, -.infinity] {
                    let result = FlowGeometry.layout(
                        sizes: sizes, maxWidth: maxWidth,
                        spacing: spacing, lineSpacing: lineSpacing)
                    XCTAssertEqual(result.frames.count, sizes.count)
                    assertAllFiniteAndNonOverlapping(result)
                }
            }
        }
    }

    func testExtremeFiniteSumsStayFinite() {
        let huge = CGFloat.greatestFiniteMagnitude * 0.75
        let horizontal = FlowGeometry.layout(
            sizes: [CGSize(width: huge, height: 24), CGSize(width: huge, height: 24)],
            maxWidth: .infinity,
            spacing: 8,
            lineSpacing: 8
        )
        XCTAssertEqual(horizontal.frames.count, 2)
        XCTAssertTrue(horizontal.size.width.isFinite && horizontal.size.height.isFinite)
        for frame in horizontal.frames {
            XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite)
            XCTAssertTrue(frame.size.width.isFinite && frame.size.height.isFinite)
        }

        let vertical = FlowGeometry.layout(
            sizes: [CGSize(width: 80, height: huge), CGSize(width: 80, height: huge)],
            maxWidth: 100,
            spacing: 8,
            lineSpacing: huge
        )
        XCTAssertEqual(vertical.frames.count, 2)
        XCTAssertTrue(vertical.size.width.isFinite && vertical.size.height.isFinite)
        for frame in vertical.frames {
            XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite)
            XCTAssertTrue(frame.size.width.isFinite && frame.size.height.isFinite)
        }
    }

    private func assertAllFiniteAndNonOverlapping(
        _ result: FlowGeometry.Result,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(result.size.width.isFinite && result.size.width >= 0, file: file, line: line)
        XCTAssertTrue(result.size.height.isFinite && result.size.height >= 0, file: file, line: line)
        for (index, frame) in result.frames.enumerated() {
            XCTAssertTrue(frame.origin.x.isFinite && frame.origin.x >= 0, file: file, line: line)
            XCTAssertTrue(frame.origin.y.isFinite && frame.origin.y >= 0, file: file, line: line)
            XCTAssertTrue(frame.size.width.isFinite && frame.size.width >= 0, file: file, line: line)
            XCTAssertTrue(frame.size.height.isFinite && frame.size.height >= 0, file: file, line: line)
            for other in result.frames[(index + 1)...] where !frame.isEmpty && !other.isEmpty {
                XCTAssertFalse(frame.intersects(other), file: file, line: line)
            }
        }
    }
}
