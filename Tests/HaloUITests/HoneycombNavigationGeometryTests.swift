import XCTest
import CoreGraphics
@testable import HaloUI

final class HoneycombNavigationGeometryTests: XCTestCase {
    private let sin60: CGFloat = 0.866_025_4

    func test_verticalStep_movesSingleHexRowWithoutSkippingAcrossSizesStretchesAndSpacings() throws {
        let counts = [19, 37, 100]
        let stretches = [CGSize(width: 1.0, height: 1.0), CGSize(width: 1.8, height: 1.0)]
        let spacings: [CGFloat] = [1, 100, 135]

        for count in counts {
            for stretch in stretches {
                for spacing in spacings {
                    let cells = HoneycombLensGeometry.cells(count: count, spacing: spacing, stretch: stretch)
                    let pitch = spacing * sin60
                    let tol = max(0.01, spacing * 0.002)

                    let downIndex = HoneycombLensGeometry.neighbourIndex(from: 0, direction: .down, in: cells)
                    let upIndex = HoneycombLensGeometry.neighbourIndex(from: 0, direction: .up, in: cells)

                    let downIdx = try XCTUnwrap(
                        downIndex,
                        "Expected .down neighbour from center for count=\(count) stretch=\(stretch) spacing=\(spacing)"
                    )
                    let upIdx = try XCTUnwrap(
                        upIndex,
                        "Expected .up neighbour from center for count=\(count) stretch=\(stretch) spacing=\(spacing)"
                    )

                    let dyDown = cells[downIdx].y - cells[0].y
                    let dyUp = cells[0].y - cells[upIdx].y

                    XCTAssertEqual(
                        dyDown,
                        pitch,
                        accuracy: tol,
                        "count=\(count) stretch=\(stretch) spacing=\(spacing) skipped row on .down (dy=\(dyDown))"
                    )
                    XCTAssertEqual(
                        dyUp,
                        pitch,
                        accuracy: tol,
                        "count=\(count) stretch=\(stretch) spacing=\(spacing) skipped row on .up (dy=\(dyUp))"
                    )
                    XCTAssertEqual(
                        abs(cells[downIdx].x - cells[0].x),
                        spacing * 0.5,
                        accuracy: tol,
                        "Adjacent hex row must shift horizontally by spacing/2"
                    )
                    XCTAssertEqual(
                        abs(cells[upIdx].x - cells[0].x),
                        spacing * 0.5,
                        accuracy: tol,
                        "Adjacent hex row must shift horizontally by spacing/2"
                    )

                    // Second step from the odd row must also advance by a single row pitch (not 2x pitch).
                    if let down2Idx = HoneycombLensGeometry.neighbourIndex(from: downIdx, direction: .down, in: cells) {
                        XCTAssertEqual(
                            cells[down2Idx].y - cells[downIdx].y,
                            pitch,
                            accuracy: tol,
                            "Second .down step from odd row must advance exactly 1 row"
                        )
                    }
                    if let up2Idx = HoneycombLensGeometry.neighbourIndex(from: upIdx, direction: .up, in: cells) {
                        XCTAssertEqual(
                            cells[upIdx].y - cells[up2Idx].y,
                            pitch,
                            accuracy: tol,
                            "Second .up step from odd row must advance exactly 1 row"
                        )
                    }
                }
            }
        }
    }

    func test_verticalNavigation_isExactInverseFromEvenAndOddRows_withZeroHorizontalDrift() throws {
        let spacing: CGFloat = 100
        let pitch = spacing * sin60
        let cells = HoneycombLensGeometry.cells(count: 100, spacing: spacing)
        let tol: CGFloat = 0.05

        // Verify .down -> .up and .up -> .down reversibility across both even and odd interior cells.
        var verifiedEven = 0
        var verifiedOdd = 0
        for startIdx in cells.indices {
            let start = cells[startIdx]
            let rowIndex = Int((start.y / pitch).rounded())
            if abs(rowIndex) <= 2, abs(start.x) <= spacing * 2.1 {
                let down = try XCTUnwrap(HoneycombLensGeometry.neighbourIndex(from: startIdx, direction: .down, in: cells))
                let backUp = try XCTUnwrap(HoneycombLensGeometry.neighbourIndex(from: down, direction: .up, in: cells))
                XCTAssertEqual(backUp, startIdx, "down -> up must return to exact start cell (row=\(rowIndex))")

                let up = try XCTUnwrap(HoneycombLensGeometry.neighbourIndex(from: startIdx, direction: .up, in: cells))
                let backDown = try XCTUnwrap(HoneycombLensGeometry.neighbourIndex(from: up, direction: .down, in: cells))
                XCTAssertEqual(backDown, startIdx, "up -> down must return to exact start cell (row=\(rowIndex))")

                if rowIndex.isMultiple(of: 2) {
                    verifiedEven += 1
                } else {
                    verifiedOdd += 1
                }
            }
        }
        XCTAssertGreaterThan(verifiedEven, 0)
        XCTAssertGreaterThan(verifiedOdd, 0)

        // 4 consecutive .down steps from center (row 0 -> 1 -> 2 -> 3 -> 4) zig-zag vertically with zero drift.
        var path: [Int] = [0]
        var cursor = 0
        for step in 1...4 {
            let next = try XCTUnwrap(
                HoneycombLensGeometry.neighbourIndex(from: cursor, direction: .down, in: cells),
                "Expected .down step \(step)"
            )
            XCTAssertEqual(cells[next].y, CGFloat(step) * pitch, accuracy: tol)
            let expectedX: CGFloat = step.isMultiple(of: 2) ? 0 : spacing * 0.5
            XCTAssertEqual(cells[next].x, expectedX, accuracy: tol, "Unexpected horizontal drift at step \(step)")
            path.append(next)
            cursor = next
        }

        // Reversing 4 consecutive .up steps retraces the exact same path back to row 0.
        for step in stride(from: 3, through: 0, by: -1) {
            let prev = try XCTUnwrap(
                HoneycombLensGeometry.neighbourIndex(from: cursor, direction: .up, in: cells),
                "Expected .up step back to \(step)"
            )
            XCTAssertEqual(prev, path[step], "Reverse .up at step \(step) must retrace exact path")
            cursor = prev
        }
    }

    func test_fourDirectionBFS_reaches100PercentOfCellsFromCenter() {
        let directions: [HoneycombLensGeometry.NavigationDirection] = [.left, .right, .up, .down]
        for count in [7, 19, 37] {
            for stretch in [CGSize(width: 1.0, height: 1.0), CGSize(width: 1.8, height: 1.0)] {
                let cells = HoneycombLensGeometry.cells(count: count, spacing: 100, stretch: stretch)
                var visited: Set<Int> = [0]
                var queue: [Int] = [0]
                var head = 0

                while head < queue.count {
                    let current = queue[head]
                    head += 1
                    for direction in directions {
                        if let next = HoneycombLensGeometry.neighbourIndex(from: current, direction: direction, in: cells),
                           visited.insert(next).inserted {
                            queue.append(next)
                        }
                    }
                }

                XCTAssertEqual(
                    visited.count,
                    count,
                    "All \(count) cells must be reachable from center (stretch=\(stretch)); reached \(visited.count)"
                )
            }
        }
    }

    func test_edgeCases_smallSearchResultsBoundariesAndInvalidInputs() throws {
        // 1-app search result: no neighbours in any direction.
        let one = HoneycombLensGeometry.cells(count: 1, spacing: 100)
        for dir in [HoneycombLensGeometry.NavigationDirection.left, .right, .up, .down] {
            XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 0, direction: dir, in: one))
        }

        // 2-app search result: horizontal pair (0, 0) and (100, 0).
        let two = HoneycombLensGeometry.cells(count: 2, spacing: 100)
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .right, in: two), 1)
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 1, direction: .left, in: two), 0)
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .left, in: two))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 1, direction: .right, in: two))

        // 3-app search result: (0,0), (100,0), (50, 86.6).
        let three = HoneycombLensGeometry.cells(count: 3, spacing: 100)
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .right, in: three), 1)
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .down, in: three), 2)
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 2, direction: .up, in: three), 0)

        // Outer boundaries of a 19-app honeycomb return nil when stepping past the extreme edge.
        let cells19 = HoneycombLensGeometry.cells(count: 19, spacing: 100)
        let rightmost = try XCTUnwrap(cells19.indices.max(by: { cells19[$0].x < cells19[$1].x }))
        let leftmost = try XCTUnwrap(cells19.indices.min(by: { cells19[$0].x < cells19[$1].x }))
        let bottommost = try XCTUnwrap(cells19.indices.max(by: { cells19[$0].y < cells19[$1].y }))
        let topmost = try XCTUnwrap(cells19.indices.min(by: { cells19[$0].y < cells19[$1].y }))

        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: rightmost, direction: .right, in: cells19))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: leftmost, direction: .left, in: cells19))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: bottommost, direction: .down, in: cells19))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: topmost, direction: .up, in: cells19))

        // Out-of-bounds indices and empty cell arrays return nil.
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .right, in: []))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: -1, direction: .right, in: cells19))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: cells19.count, direction: .right, in: cells19))

        // Non-finite source coordinate returns nil; non-finite siblings are safely ignored.
        let mixed: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: CGFloat.nan, y: 0),
            CGPoint(x: CGFloat.infinity, y: 0),
            CGPoint(x: 0, y: -CGFloat.infinity),
            CGPoint(x: 50, y: 86.60254),
        ]
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 1, direction: .right, in: mixed))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 2, direction: .left, in: mixed))
        XCTAssertNil(HoneycombLensGeometry.neighbourIndex(from: 3, direction: .down, in: mixed))
        XCTAssertEqual(HoneycombLensGeometry.neighbourIndex(from: 0, direction: .down, in: mixed), 4)
    }

    @MainActor
    func test_gridStateNeighbourBundleID_verticalStepsAdvanceSingleRowAndReverse() throws {
        let state = GridState()
        let ids = (0..<37).map { "com.example.app\($0)" }
        state.apps = ids.map {
            GridState.GridApp(bundleID: $0, name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app"))
        }
        let metrics = HoneycombLensGeometry.Metrics(iconSize: 76, spacing: 100)
        state.lens.sync(ids: ids, metrics: metrics)

        let centerID = ids[0]
        let downID = try XCTUnwrap(state.neighbourBundleID(of: centerID, delta: 5, columns: 5))
        let upID = try XCTUnwrap(state.neighbourBundleID(of: centerID, delta: -5, columns: 5))

        let downIndex = try XCTUnwrap(ids.firstIndex(of: downID))
        let upIndex = try XCTUnwrap(ids.firstIndex(of: upID))
        let pitch = metrics.spacing * sin60

        XCTAssertEqual(state.lens.cells[downIndex].y - state.lens.cells[0].y, pitch, accuracy: 0.1)
        XCTAssertEqual(state.lens.cells[0].y - state.lens.cells[upIndex].y, pitch, accuracy: 0.1)

        // Exact inverse via GridState.neighbourBundleID.
        XCTAssertEqual(state.neighbourBundleID(of: downID, delta: -5, columns: 5), centerID)
        XCTAssertEqual(state.neighbourBundleID(of: upID, delta: 5, columns: 5), centerID)
    }
}
