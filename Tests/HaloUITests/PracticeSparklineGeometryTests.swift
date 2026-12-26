import CoreGraphics
import XCTest
@testable import HaloUI

final class PracticeSparklineGeometryTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 200, height: 36)

    func test_fewerThanTwoSamples_returnsEmpty() {
        XCTAssertTrue(PracticeSparklineGeometry.points(for: [], in: rect).isEmpty)
        XCTAssertTrue(PracticeSparklineGeometry.points(for: [420], in: rect).isEmpty)
    }

    func test_degenerateRect_returnsEmpty() {
        XCTAssertTrue(PracticeSparklineGeometry.points(for: [400, 350], in: .zero).isEmpty)
        XCTAssertTrue(PracticeSparklineGeometry.points(for: [400, 350], in: CGRect(x: 0, y: 0, width: 0, height: 36)).isEmpty)
        XCTAssertTrue(PracticeSparklineGeometry.points(for: [400, 350], in: CGRect(x: 0, y: 0, width: 200, height: -4)).isEmpty)
    }

    func test_flatSamples_centerVerticallyWithoutDivideByZero() {
        let pts = PracticeSparklineGeometry.points(for: [400, 400, 400], in: rect)
        XCTAssertEqual(pts.count, 3)
        for pt in pts {
            XCTAssertEqual(pt.y, rect.midY, accuracy: 1e-6)
            XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
        }
        XCTAssertEqual(pts.first!.x, PracticeSparklineGeometry.insetX, accuracy: 1e-6)
        XCTAssertEqual(pts.last!.x, rect.maxX - PracticeSparklineGeometry.insetX, accuracy: 1e-6)
    }

    func test_improvingSeries_descendsTowardBottomEdge() {
        // Higher ms near top (small Y), faster / lower ms near bottom (large Y).
        let pts = PracticeSparklineGeometry.points(for: [500, 400, 300], in: rect)
        XCTAssertEqual(pts.count, 3)
        XCTAssertEqual(pts[0].y, PracticeSparklineGeometry.insetY, accuracy: 1e-6)
        XCTAssertEqual(pts[1].y, rect.midY, accuracy: 1e-6)
        XCTAssertEqual(pts[2].y, rect.maxY - PracticeSparklineGeometry.insetY, accuracy: 1e-6)
        XCTAssertLessThan(pts[0].x, pts[1].x)
        XCTAssertLessThan(pts[1].x, pts[2].x)
    }

    func test_twelveSamples_spanFullHorizontalPlotMonotonically() {
        let samples = [520, 490, 505, 470, 460, 445, 430, 450, 415, 400, 390, 375]
        let pts = PracticeSparklineGeometry.points(for: samples, in: rect)
        XCTAssertEqual(pts.count, 12)
        XCTAssertEqual(pts.first!.x, PracticeSparklineGeometry.insetX, accuracy: 1e-6)
        XCTAssertEqual(pts.last!.x, rect.maxX - PracticeSparklineGeometry.insetX, accuracy: 1e-6)
        for idx in 1..<pts.count {
            XCTAssertGreaterThan(pts[idx].x, pts[idx - 1].x)
        }
    }

    func test_extremeIntSamples_doNotOverflowAndStayWithinBounds() {
        let extreme = PracticeSparklineGeometry.points(for: [Int.min, 0, Int.max], in: rect)
        XCTAssertEqual(extreme.count, 3)
        for pt in extreme {
            XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
            XCTAssertGreaterThanOrEqual(pt.x, rect.minX)
            XCTAssertLessThanOrEqual(pt.x, rect.maxX)
            XCTAssertGreaterThanOrEqual(pt.y, rect.minY)
            XCTAssertLessThanOrEqual(pt.y, rect.maxY)
        }
        XCTAssertEqual(extreme[0].y, rect.maxY - PracticeSparklineGeometry.insetY, accuracy: 1e-6)
        XCTAssertEqual(extreme[1].y, rect.midY, accuracy: 1e-4)
        XCTAssertEqual(extreme[2].y, PracticeSparklineGeometry.insetY, accuracy: 1e-6)

        let reversed = PracticeSparklineGeometry.points(for: [Int.max, Int.min], in: rect)
        XCTAssertEqual(reversed.count, 2)
        XCTAssertEqual(reversed[0].y, PracticeSparklineGeometry.insetY, accuracy: 1e-6)
        XCTAssertEqual(reversed[1].y, rect.maxY - PracticeSparklineGeometry.insetY, accuracy: 1e-6)

        for flatExtreme in [[Int.min, Int.min], [Int.max, Int.max]] {
            let pts = PracticeSparklineGeometry.points(for: flatExtreme, in: rect)
            XCTAssertEqual(pts.count, 2)
            XCTAssertEqual(pts[0].y, rect.midY, accuracy: 1e-6)
            XCTAssertEqual(pts[1].y, rect.midY, accuracy: 1e-6)
        }
    }

    func test_nullInfiniteNonFiniteAndOverflowingRects_returnEmpty() {
        let samples = [400, 350, 300]
        let badRects: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 30),
            CGRect(x: 0, y: CGFloat.infinity, width: 100, height: 30),
            CGRect(x: 0, y: -CGFloat.infinity, width: 100, height: 30),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 30),
            CGRect(x: 0, y: 0, width: 100, height: CGFloat.nan),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 30),
            CGRect(x: 0, y: 0, width: 100, height: CGFloat.infinity),
            CGRect(x: CGFloat(1e308), y: 0, width: CGFloat(1e308), height: 30),
            CGRect(x: 0, y: CGFloat(1e308), width: 100, height: CGFloat(1e308)),
        ]
        for badRect in badRects {
            XCTAssertTrue(
                PracticeSparklineGeometry.points(for: samples, in: badRect).isEmpty,
                "expected empty for rect \(badRect)"
            )
        }
    }

    func test_narrowAndShortRects_keepAllPointsStrictlyInsideRect() {
        let samples = [500, 420, 380, 310]
        let tinyRects: [CGRect] = [
            CGRect(x: 0, y: 0, width: 4, height: 36),
            CGRect(x: 0, y: 0, width: 11.9, height: 36),
            CGRect(x: 0, y: 0, width: 200, height: 4),
            CGRect(x: 0, y: 0, width: 200, height: 11.9),
            CGRect(x: 10, y: 20, width: 8, height: 6),
            CGRect(x: 40, y: 15, width: 1, height: 1),
            CGRect(x: -5, y: -10, width: 0.5, height: 0.5),
            CGRect(x: 0, y: 0, width: 12, height: 12),
        ]
        for smallRect in tinyRects {
            let pts = PracticeSparklineGeometry.points(for: samples, in: smallRect)
            XCTAssertEqual(pts.count, samples.count, "rect \(smallRect)")
            for pt in pts {
                XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "rect \(smallRect)")
                XCTAssertGreaterThanOrEqual(pt.x, smallRect.minX, "rect \(smallRect)")
                XCTAssertLessThanOrEqual(pt.x, smallRect.maxX, "rect \(smallRect)")
                XCTAssertGreaterThanOrEqual(pt.y, smallRect.minY, "rect \(smallRect)")
                XCTAssertLessThanOrEqual(pt.y, smallRect.maxY, "rect \(smallRect)")
            }
            for idx in 1..<pts.count {
                XCTAssertGreaterThanOrEqual(pts[idx].x, pts[idx - 1].x, "rect \(smallRect)")
            }
        }
    }

    func test_offsetRect_preservesMonotonicAscendingAndFlatSeries() {
        let offsetRect = CGRect(x: 24, y: 16, width: 160, height: 48)
        let ascending = PracticeSparklineGeometry.points(for: [200, 350, 500], in: offsetRect)
        XCTAssertEqual(ascending.count, 3)
        XCTAssertEqual(ascending[0].x, offsetRect.minX + PracticeSparklineGeometry.insetX, accuracy: 1e-6)
        XCTAssertEqual(ascending[2].x, offsetRect.maxX - PracticeSparklineGeometry.insetX, accuracy: 1e-6)
        XCTAssertEqual(ascending[0].y, offsetRect.maxY - PracticeSparklineGeometry.insetY, accuracy: 1e-6)
        XCTAssertEqual(ascending[1].y, offsetRect.midY, accuracy: 1e-6)
        XCTAssertEqual(ascending[2].y, offsetRect.minY + PracticeSparklineGeometry.insetY, accuracy: 1e-6)

        let flat = PracticeSparklineGeometry.points(for: [250, 250, 250, 250], in: offsetRect)
        XCTAssertEqual(flat.count, 4)
        for pt in flat {
            XCTAssertEqual(pt.y, offsetRect.midY, accuracy: 1e-6)
        }
    }
}
