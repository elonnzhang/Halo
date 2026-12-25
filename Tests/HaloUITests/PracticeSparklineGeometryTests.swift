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
}
