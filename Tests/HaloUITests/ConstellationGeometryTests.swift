import XCTest
import HaloCore
@testable import HaloUI

final class ConstellationGeometryTests: XCTestCase {
    private let canvas = CGSize(width: 640, height: 170)
    private let color = IdentityColor(lightness: 0.7, chroma: 0.12, hue: 200)

    private func slot(_ index: Int, score: Double, activations: Int = 5, source: SlotSource = .mfu) -> ConstellationNodeInput {
        ConstellationNodeInput(
            id: "com.test.slot\(index)",
            label: "Slot \(index)",
            activations7d: activations,
            normalizedScore: score,
            activationShare: score / 4,
            source: source,
            isSlotted: true,
            slotIndex: index,
            color: color
        )
    }

    private func runnerUp(_ name: String, activations: Int, score: Double) -> ConstellationNodeInput {
        ConstellationNodeInput(
            id: "com.test.\(name)",
            label: name,
            activations7d: activations,
            normalizedScore: score,
            activationShare: score / 4,
            source: .empty,
            isSlotted: false,
            slotIndex: nil,
            color: color
        )
    }

    private func mixedInputs(slots: Int = 8, runnerUps: Int = 10) -> [ConstellationNodeInput] {
        let slotted = (0..<slots).map { slot($0, score: 1 - Double($0) * 0.08, activations: 40 - $0 * 3) }
        let extras = (0..<runnerUps).map { runnerUp("r\($0)", activations: 12 - $0, score: 0.3 - Double($0) * 0.02) }
        // Interleave runner-ups first to prove ordering doesn't depend on input order.
        return extras + slotted
    }

    private func assertInsideCanvas(_ nodes: [ConstellationNodeLayout], _ size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        for node in nodes {
            XCTAssertTrue(node.center.x.isFinite && node.center.y.isFinite && node.radius.isFinite, file: file, line: line)
            XCTAssertGreaterThanOrEqual(node.center.x - node.radius, 0, "\(node.id) left", file: file, line: line)
            XCTAssertGreaterThanOrEqual(node.center.y - node.radius, 0, "\(node.id) top", file: file, line: line)
            XCTAssertLessThanOrEqual(node.center.x + node.radius, size.width, "\(node.id) right", file: file, line: line)
            XCTAssertLessThanOrEqual(node.center.y + node.radius, size.height, "\(node.id) bottom", file: file, line: line)
        }
    }

    private func distanceFromCenter(_ node: ConstellationNodeLayout, _ size: CGSize) -> CGFloat {
        hypot(node.center.x - size.width / 2, node.center.y - size.height / 2)
    }

    // MARK: Empty & degenerate

    func testEmptyInputReturnsEmpty() {
        XCTAssertTrue(ConstellationGeometry.layout(nodes: [], in: canvas).isEmpty)
    }

    func testDegenerateCanvasReturnsEmptyWithoutNaN() {
        let nodes = mixedInputs()
        XCTAssertTrue(ConstellationGeometry.layout(nodes: nodes, in: .zero).isEmpty)
        XCTAssertTrue(ConstellationGeometry.layout(nodes: nodes, in: CGSize(width: -10, height: 100)).isEmpty)
        XCTAssertTrue(ConstellationGeometry.layout(nodes: nodes, in: CGSize(width: CGFloat.nan, height: 100)).isEmpty)
        XCTAssertTrue(ConstellationGeometry.layout(nodes: nodes, in: CGSize(width: CGFloat.infinity, height: 100)).isEmpty)

        let tiny = CGSize(width: 30, height: 30)
        let laidOut = ConstellationGeometry.layout(nodes: nodes, in: tiny)
        XCTAssertFalse(laidOut.isEmpty)
        for node in laidOut {
            XCTAssertTrue(node.center.x.isFinite && node.center.y.isFinite)
        }
    }

    func testSkipsNodesWithoutSlotOrActivityAndDedupesIDs() {
        let idle = runnerUp("idle", activations: 0, score: 0)
        let blank = ConstellationNodeInput(
            id: "", label: "", activations7d: 9, normalizedScore: 0.5, activationShare: 0.1,
            source: .mfu, isSlotted: true, slotIndex: 3, color: color
        )
        let pinned = slot(0, score: 0, activations: 0, source: .pinned)
        let duplicate = runnerUp("slot0", activations: 50, score: 1)  // same id as the pinned slot
        let result = ConstellationGeometry.layout(nodes: [idle, blank, duplicate, pinned], in: canvas)
        XCTAssertEqual(result.map(\.id), ["com.test.slot0"])
        XCTAssertEqual(result.first?.orbit, 0, "a zero-activation pinned slot is still shown, on the inner orbit")
    }

    // MARK: Single & multi

    func testSingleNodeSitsOnInnerOrbitAtTwelveOClock() {
        let result = ConstellationGeometry.layout(nodes: [slot(0, score: 1)], in: canvas)
        XCTAssertEqual(result.count, 1)
        let node = result[0]
        XCTAssertEqual(node.orbit, 0)
        XCTAssertEqual(node.radius, ConstellationGeometry.maxNodeRadius, accuracy: 0.0001)
        XCTAssertEqual(node.center.x, canvas.width / 2, accuracy: 0.5)
        XCTAssertLessThan(node.center.y, canvas.height / 2)
        assertInsideCanvas(result, canvas)
    }

    func testSlotsGoInnerInSlotOrderAndRunnerUpsOuterByFrequency() {
        let result = ConstellationGeometry.layout(nodes: mixedInputs(), in: canvas)
        XCTAssertEqual(result.count, 18)
        let inner = result.filter { $0.orbit == 0 }
        let outer = result.filter { $0.orbit == 1 }
        XCTAssertEqual(inner.map(\.input.slotIndex), (0..<8).map { Optional($0) })
        XCTAssertTrue(inner.allSatisfy(\.input.isSlotted))
        XCTAssertEqual(outer.map(\.input.activations7d), outer.map(\.input.activations7d).sorted(by: >))
        XCTAssertTrue(outer.allSatisfy { !$0.input.isSlotted })
        XCTAssertEqual(Array(result.prefix(8)).map(\.orbit), Array(repeating: 0, count: 8))
    }

    func testCapsAtTwentyFourKeepingAllSlots() {
        let result = ConstellationGeometry.layout(nodes: mixedInputs(slots: 12, runnerUps: 30), in: canvas)
        XCTAssertEqual(result.count, ConstellationGeometry.maxNodes)
        XCTAssertEqual(result.filter { $0.orbit == 0 }.count, 12)
        XCTAssertEqual(result.filter { $0.orbit == 1 }.count, 12)
        // The 12 kept runner-ups are the most frequent ones.
        let keptRunnerUps = Set(result.filter { $0.orbit == 1 }.map(\.id))
        XCTAssertEqual(keptRunnerUps, Set((0..<12).map { "com.test.r\($0)" }))
    }

    func testLayoutIsDeterministic() {
        let nodes = mixedInputs(slots: 10, runnerUps: 14)
        XCTAssertEqual(
            ConstellationGeometry.layout(nodes: nodes, in: canvas),
            ConstellationGeometry.layout(nodes: nodes.reversed(), in: canvas)
        )
    }

    // MARK: Bounds

    func testAllCoordinatesFiniteAndInsideCanvas() {
        let sizes = [canvas, CGSize(width: 420, height: 170), CGSize(width: 900, height: 210), CGSize(width: 200, height: 200), CGSize(width: 80, height: 60)]
        for size in sizes {
            let result = ConstellationGeometry.layout(nodes: mixedInputs(slots: 12, runnerUps: 12), in: size)
            XCTAssertEqual(result.count, 24)
            assertInsideCanvas(result, size)
        }
    }

    func testNonFiniteScoresStayFiniteAndInRange() {
        var nodes = [slot(0, score: .nan), slot(1, score: .infinity), slot(2, score: -3), slot(3, score: 7)]
        nodes.append(runnerUp("x", activations: 3, score: -.infinity))
        let result = ConstellationGeometry.layout(nodes: nodes, in: canvas)
        XCTAssertEqual(result.count, 5)
        assertInsideCanvas(result, canvas)
        for node in result {
            XCTAssertGreaterThanOrEqual(node.radius, ConstellationGeometry.minNodeRadius)
            XCTAssertLessThanOrEqual(node.radius, ConstellationGeometry.maxNodeRadius)
        }
    }

    func testRealisticMixDoesNotOverlap() {
        // Widths the Diagnostics sheet can give the stage (620pt minimum sheet).
        for width in [560, 640, 760] as [CGFloat] {
            assertNoOverlap(ConstellationGeometry.layout(nodes: mixedInputs(slots: 12, runnerUps: 12), in: CGSize(width: width, height: 170)))
        }
    }

    func testRunnerUpOnlyConstellationDoesNotOverlap() {
        let runnerUpsOnly = mixedInputs(slots: 0, runnerUps: 10)
        let result = ConstellationGeometry.layout(nodes: runnerUpsOnly, in: CGSize(width: 560, height: 170))
        XCTAssertEqual(result.count, 10)
        XCTAssertTrue(result.allSatisfy { $0.orbit == 1 })
        assertInsideCanvas(result, CGSize(width: 560, height: 170))
        assertNoOverlap(result)
    }

    private func assertNoOverlap(_ result: [ConstellationNodeLayout], file: StaticString = #filePath, line: UInt = #line) {
        for i in result.indices {
            for j in result.indices where j > i {
                let a = result[i], b = result[j]
                let d = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
                XCTAssertGreaterThanOrEqual(d, a.radius + b.radius, "\(a.id) overlaps \(b.id)", file: file, line: line)
            }
        }
    }

    // MARK: Radius

    func testRadiusGrowsMonotonicallyWithScoreWithinRange() {
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: 0), 10, accuracy: 0.0001)
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: 1), 20, accuracy: 0.0001)
        var previous = ConstellationGeometry.nodeRadius(for: 0)
        for step in 1...20 {
            let r = ConstellationGeometry.nodeRadius(for: Double(step) / 20)
            XCTAssertGreaterThan(r, previous)
            previous = r
        }

        let result = ConstellationGeometry.layout(nodes: mixedInputs(), in: canvas)
        let byScore = result.sorted { $0.input.normalizedScore < $1.input.normalizedScore }
        for (lhs, rhs) in zip(byScore, byScore.dropFirst()) where lhs.input.normalizedScore < rhs.input.normalizedScore {
            XCTAssertLessThan(lhs.radius, rhs.radius)
        }
    }

    // MARK: Orbits

    func testInnerOrbitIsCloserToCenterThanOuter() {
        let result = ConstellationGeometry.layout(nodes: mixedInputs(slots: 12, runnerUps: 12), in: canvas)
        let inner = result.filter { $0.orbit == 0 }.map { distanceFromCenter($0, canvas) }
        let outer = result.filter { $0.orbit == 1 }.map { distanceFromCenter($0, canvas) }
        XCTAssertLessThan(inner.reduce(0, +) / CGFloat(inner.count), outer.reduce(0, +) / CGFloat(outer.count))

        let axes = ConstellationGeometry.orbitAxes(in: canvas)
        XCTAssertLessThan(axes.inner.width, axes.outer.width)
        XCTAssertLessThan(axes.inner.height, axes.outer.height)
        // Every inner node lies on or inside the outer ellipse.
        for node in result where node.orbit == 0 {
            let dx = (node.center.x - canvas.width / 2) / axes.outer.width
            let dy = (node.center.y - canvas.height / 2) / axes.outer.height
            XCTAssertLessThan(dx * dx + dy * dy, 1)
        }
    }

    // MARK: Hit testing

    func testHitTestHitsInsidePaddingAndMissesOutside() {
        let result = ConstellationGeometry.layout(nodes: [slot(0, score: 0)], in: canvas)
        let node = try! XCTUnwrap(result.first)
        let reach = node.radius + 6

        XCTAssertEqual(ConstellationGeometry.hitTest(point: node.center, nodes: result)?.id, node.id)
        let edgeIn = CGPoint(x: node.center.x + reach - 0.01, y: node.center.y)
        XCTAssertEqual(ConstellationGeometry.hitTest(point: edgeIn, nodes: result)?.id, node.id)
        let edgeOut = CGPoint(x: node.center.x + reach + 0.01, y: node.center.y)
        XCTAssertNil(ConstellationGeometry.hitTest(point: edgeOut, nodes: result))
        XCTAssertNil(ConstellationGeometry.hitTest(point: edgeIn, nodes: result, padding: 0))
        XCTAssertNil(ConstellationGeometry.hitTest(point: CGPoint(x: CGFloat.nan, y: 0), nodes: result))
        XCTAssertNil(ConstellationGeometry.hitTest(point: node.center, nodes: []))
    }

    func testHitTestPrefersNearestNode() {
        let a = ConstellationNodeLayout(input: slot(0, score: 1), center: CGPoint(x: 100, y: 100), radius: 20, orbit: 0)
        let b = ConstellationNodeLayout(input: slot(1, score: 1), center: CGPoint(x: 130, y: 100), radius: 20, orbit: 0)
        XCTAssertEqual(ConstellationGeometry.hitTest(point: CGPoint(x: 112, y: 100), nodes: [a, b])?.id, a.id)
        XCTAssertEqual(ConstellationGeometry.hitTest(point: CGPoint(x: 118, y: 100), nodes: [a, b])?.id, b.id)
    }

    func testHitTestEmptyCenterAndBackgroundReturnNil() {
        let layout = ConstellationGeometry.layout(nodes: mixedInputs(slots: 8, runnerUps: 10), in: canvas)
        let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        XCTAssertNil(ConstellationGeometry.hitTest(point: center, nodes: layout))

        let backgroundPoints = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: canvas.width, y: 0),
            CGPoint(x: 0, y: canvas.height),
            CGPoint(x: canvas.width, y: canvas.height),
            CGPoint(x: -50, y: -50),
            CGPoint(x: canvas.width + 100, y: canvas.height + 100),
        ]
        for point in backgroundPoints {
            XCTAssertNil(ConstellationGeometry.hitTest(point: point, nodes: layout), "expected nil at \(point)")
        }
    }

    func testHitTestOffCenterWithinHitRadiusResolvesToStar() throws {
        let layout = ConstellationGeometry.layout(nodes: [slot(0, score: 0.5)], in: canvas)
        let node = try XCTUnwrap(layout.first)
        let hitRadius = node.radius + 6
        let invSqrt2 = CGFloat(1 / 2.0.squareRoot())

        // Slightly off-center inside the star body and inside the default hit padding.
        for fraction in [0.4, 0.9] as [CGFloat] {
            let offset = node.radius * fraction * invSqrt2
            let point = CGPoint(x: node.center.x + offset, y: node.center.y - offset)
            XCTAssertEqual(ConstellationGeometry.hitTest(point: point, nodes: layout)?.id, node.id)
        }

        let insidePadding = (hitRadius - 0.1) * invSqrt2
        let diagonalIn = CGPoint(x: node.center.x - insidePadding, y: node.center.y + insidePadding)
        XCTAssertEqual(ConstellationGeometry.hitTest(point: diagonalIn, nodes: layout)?.id, node.id)

        let outsidePadding = (hitRadius + 0.1) * invSqrt2
        let diagonalOut = CGPoint(x: node.center.x - outsidePadding, y: node.center.y + outsidePadding)
        XCTAssertNil(ConstellationGeometry.hitTest(point: diagonalOut, nodes: layout))
    }

    func testHitTestAdjacentStarsResolvesToCloserStar() {
        // Two adjacent stars whose hit-padding zones overlap (gap = 2pt, padding = 6pt).
        let a = ConstellationNodeLayout(input: slot(0, score: 0.4), center: CGPoint(x: 100, y: 80), radius: 14, orbit: 0)
        let b = ConstellationNodeLayout(input: slot(1, score: 1.0), center: CGPoint(x: 136, y: 80), radius: 20, orbit: 0)
        // Midpoint between centers is x = 118; x = 115 is inside both stars' hit radii (15 <= 20, 21 <= 26)
        // and strictly closer to star A than to star B.
        let closerToA = CGPoint(x: 115, y: 80)
        let diagonalCloserToA = CGPoint(x: 114, y: 86)

        for order in [[a, b], [b, a]] {
            XCTAssertEqual(ConstellationGeometry.hitTest(point: closerToA, nodes: order)?.id, a.id)
            XCTAssertEqual(ConstellationGeometry.hitTest(point: diagonalCloserToA, nodes: order)?.id, a.id)
        }
    }
}
