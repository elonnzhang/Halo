import XCTest
@testable import HaloUI

final class OnboardingGeometryTests: XCTestCase {
    private let accuracy: CGFloat = 0.0001

    func testRingStartsAtTwelveAndRunsClockwise() {
        let points = OnboardingGeometry.ringOffsets(count: 4, radius: 100)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0].x, 0, accuracy: accuracy)
        XCTAssertEqual(points[0].y, -100, accuracy: accuracy)   // 12 o'clock (y down)
        XCTAssertEqual(points[1].x, 100, accuracy: accuracy)    // 3 o'clock
        XCTAssertEqual(points[1].y, 0, accuracy: accuracy)
        XCTAssertEqual(points[2].y, 100, accuracy: accuracy)    // 6 o'clock
    }

    func testRingPointsSitOnRadius() {
        for p in OnboardingGeometry.ringOffsets(count: 11, radius: 72) {
            XCTAssertEqual(hypot(p.x, p.y), 72, accuracy: accuracy)
        }
    }

    func testEmptyInputsReturnEmpty() {
        XCTAssertTrue(OnboardingGeometry.ringOffsets(count: 0, radius: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.scatterOffsets(count: 0, radius: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.honeycombOffsets(count: 0, spacing: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.burstOffsets(count: 0, minRadius: 1, maxRadius: 2).isEmpty)
    }

    func testScatterStartsOutsideRing() {
        let scatter = OnboardingGeometry.scatterOffsets(count: 8, radius: 100)
        for p in scatter {
            XCTAssertGreaterThan(hypot(p.x, p.y), 200)
        }
        XCTAssertEqual(scatter, OnboardingGeometry.scatterOffsets(count: 8, radius: 100), "deterministic")
    }

    func testHoneycombCountsAndNeighbourSpacing() {
        let cells = OnboardingGeometry.honeycombOffsets(count: 19, spacing: 30)
        XCTAssertEqual(cells.count, 19)
        XCTAssertEqual(cells[0], .zero)
        // Ring 1 cells are exactly one spacing from the centre.
        for p in cells[1...6] {
            XCTAssertEqual(hypot(p.x, p.y), 30, accuracy: accuracy)
        }
        // No two cells overlap.
        for i in cells.indices {
            for j in cells.indices where j > i {
                XCTAssertGreaterThan(hypot(cells[i].x - cells[j].x, cells[i].y - cells[j].y), 29.9)
            }
        }
        // Partial rings truncate to the requested count.
        XCTAssertEqual(OnboardingGeometry.honeycombOffsets(count: 10, spacing: 30).count, 10)
    }

    func testHoneycombRingIndex() {
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 0), 0)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 1), 1)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 6), 1)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 7), 2)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 18), 2)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 19), 3)
    }

    func testBurstStaysWithinRadii() {
        let points = OnboardingGeometry.burstOffsets(count: 40, minRadius: 80, maxRadius: 220)
        XCTAssertEqual(points.count, 40)
        for p in points {
            let d = hypot(p.x, p.y)
            XCTAssertGreaterThanOrEqual(d, 80 - accuracy)
            XCTAssertLessThanOrEqual(d, 220 + accuracy)
        }
    }
}
