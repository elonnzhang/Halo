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

    func testHitTestNonFiniteAndNegativePaddingDoesNotMatchDistantNodes() throws {
        let layout = ConstellationGeometry.layout(nodes: [slot(0, score: 1)], in: canvas)
        let node = try XCTUnwrap(layout.first)
        let farPoint = CGPoint(x: node.center.x + node.radius + 50, y: node.center.y)
        let justOutsideRadius = CGPoint(x: node.center.x + node.radius + 0.5, y: node.center.y)
        let insideRadius = CGPoint(x: node.center.x + node.radius * 0.5, y: node.center.y)

        for badPadding in [CGFloat.infinity, -.infinity, .nan, -10] {
            XCTAssertNil(
                ConstellationGeometry.hitTest(point: farPoint, nodes: layout, padding: badPadding),
                "padding \(badPadding) must not match distant node"
            )
            XCTAssertNil(
                ConstellationGeometry.hitTest(point: justOutsideRadius, nodes: layout, padding: badPadding),
                "padding \(badPadding) must clamp to 0"
            )
            XCTAssertEqual(
                ConstellationGeometry.hitTest(point: insideRadius, nodes: layout, padding: badPadding)?.id,
                node.id,
                "padding \(badPadding) should still match inside node.radius"
            )
        }
    }

    func testHitTestSkipsNonFiniteOrNegativeRadiusNodes() {
        let valid = ConstellationNodeLayout(input: slot(0, score: 1), center: CGPoint(x: 100, y: 100), radius: 20, orbit: 0)
        let badNodes = [
            ConstellationNodeLayout(input: slot(1, score: 1), center: CGPoint(x: CGFloat.nan, y: 100), radius: 20, orbit: 0),
            ConstellationNodeLayout(input: slot(2, score: 1), center: CGPoint(x: 100, y: CGFloat.infinity), radius: 20, orbit: 0),
            ConstellationNodeLayout(input: slot(3, score: 1), center: CGPoint(x: 100, y: 100), radius: .nan, orbit: 0),
            ConstellationNodeLayout(input: slot(4, score: 1), center: CGPoint(x: 100, y: 100), radius: .infinity, orbit: 0),
            ConstellationNodeLayout(input: slot(5, score: 1), center: CGPoint(x: 100, y: 100), radius: -5, orbit: 0),
        ]

        XCTAssertNil(ConstellationGeometry.hitTest(point: CGPoint(x: 100, y: 100), nodes: badNodes))
        XCTAssertEqual(
            ConstellationGeometry.hitTest(point: CGPoint(x: 100, y: 100), nodes: badNodes + [valid])?.id,
            valid.id
        )
        XCTAssertNil(ConstellationGeometry.hitTest(point: CGPoint(x: 0, y: CGFloat.infinity), nodes: [valid]))
        XCTAssertNil(ConstellationGeometry.hitTest(point: CGPoint(x: -CGFloat.infinity, y: 0), nodes: [valid]))
    }

    func testOrbitAxesAndLayoutHandleNonFiniteAndExtremeCanvasSizes() {
        let invalidSizes: [CGSize] = [
            .zero,
            CGSize(width: -100, height: 100),
            CGSize(width: 100, height: -100),
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: 100, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: 100),
            CGSize(width: 100, height: CGFloat.infinity),
            CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity),
        ]
        for size in invalidSizes {
            let axes = ConstellationGeometry.orbitAxes(in: size)
            XCTAssertEqual(axes.inner, .zero, "size \(size)")
            XCTAssertEqual(axes.outer, .zero, "size \(size)")
            XCTAssertTrue(ConstellationGeometry.layout(nodes: mixedInputs(), in: size).isEmpty, "size \(size)")
        }

        let extremeSizes: [CGSize] = [
            CGSize(width: CGFloat(1e308), height: CGFloat(1e308)),
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            CGSize(width: 1000, height: CGFloat.greatestFiniteMagnitude),
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: 1000),
            CGSize(width: 1e-6, height: 1e-6),
        ]
        let nodes = mixedInputs(slots: 8, runnerUps: 8)
        for size in extremeSizes {
            let axes = ConstellationGeometry.orbitAxes(in: size)
            XCTAssertTrue(axes.outer.width.isFinite && axes.outer.height.isFinite, "size \(size)")
            XCTAssertTrue(axes.inner.width.isFinite && axes.inner.height.isFinite, "size \(size)")
            XCTAssertGreaterThanOrEqual(axes.outer.width, 0, "size \(size)")
            XCTAssertGreaterThanOrEqual(axes.outer.height, 0, "size \(size)")
            XCTAssertLessThanOrEqual(axes.inner.width, axes.outer.width, "size \(size)")
            XCTAssertLessThanOrEqual(axes.inner.height, axes.outer.height, "size \(size)")

            let laidOut = ConstellationGeometry.layout(nodes: nodes, in: size)
            XCTAssertEqual(laidOut.count, 16, "size \(size)")
            for node in laidOut {
                XCTAssertTrue(node.center.x.isFinite && node.center.y.isFinite && node.radius.isFinite, "size \(size)")
                XCTAssertGreaterThanOrEqual(node.center.x, 0, "size \(size)")
                XCTAssertLessThanOrEqual(node.center.x, size.width, "size \(size)")
                XCTAssertGreaterThanOrEqual(node.center.y, 0, "size \(size)")
                XCTAssertLessThanOrEqual(node.center.y, size.height, "size \(size)")
            }
        }
    }

    func testDuplicateAndNonFiniteNormalizedScoreTieBreakingAndZeroInputs() {
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: .nan), ConstellationGeometry.minNodeRadius, accuracy: 1e-6)
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: .infinity), ConstellationGeometry.minNodeRadius, accuracy: 1e-6)
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: -.infinity), ConstellationGeometry.minNodeRadius, accuracy: 1e-6)
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: -5), ConstellationGeometry.minNodeRadius, accuracy: 1e-6)
        XCTAssertEqual(ConstellationGeometry.nodeRadius(for: 5), ConstellationGeometry.maxNodeRadius, accuracy: 1e-6)

        // All zero-activity unslotted or blank-id inputs produce an empty constellation.
        let emptyMeaningful = [
            runnerUp("zeroA", activations: 0, score: 0.5),
            runnerUp("negA", activations: -2, score: 1.0),
            ConstellationNodeInput(
                id: "", label: "Blank", activations7d: 100, normalizedScore: 1,
                activationShare: 1, source: .mfu, isSlotted: true, slotIndex: 0, color: color
            ),
        ]
        XCTAssertTrue(ConstellationGeometry.layout(nodes: emptyMeaningful, in: canvas).isEmpty)

        // Equal activations with duplicate IDs and non-finite normalizedScore stay deterministic.
        let runnerUps = [
            runnerUp("b", activations: 10, score: .nan),
            runnerUp("a", activations: 10, score: .infinity),
            runnerUp("c", activations: 10, score: 0.5),
            runnerUp("a", activations: 10, score: 0.9),  // duplicate id of earlier runnerUp("a")
            runnerUp("d", activations: 10, score: -.infinity),
        ]
        let result = ConstellationGeometry.layout(nodes: runnerUps, in: canvas)
        // "c" has sanitized score 0.5; "a", "b", "d" all sanitize to 0 and sort by id.
        XCTAssertEqual(result.map(\.id), ["com.test.c", "com.test.a", "com.test.b", "com.test.d"])
        assertInsideCanvas(result, canvas)
    }

    func testPlottedNodesMatchesLayoutAcrossDuplicatesZeroActivityAndCap() {
        let idleRunnerUp = runnerUp("idle", activations: 0, score: 0.4)
        let negativeRunnerUp = runnerUp("neg", activations: -1, score: 0.9)
        let blankID = ConstellationNodeInput(
            id: "", label: "Blank", activations7d: 99, normalizedScore: 1,
            activationShare: 0.5, source: .openApp, isSlotted: true, slotIndex: 0, color: color
        )
        let pinnedZero = slot(0, score: 0, activations: 0, source: .pinned)
        let dupRunnerUpFirst = runnerUp("slot0", activations: 999, score: 1.0)
        let slottedRemainder = (1..<12).map { slot($0, score: 0.9 - Double($0) * 0.05, activations: 30 - $0) }
        let extraRunnerUps = (0..<20).map { runnerUp("extra\($0)", activations: 25 - $0, score: 0.6 - Double($0) * 0.02) }
        let droppedOpenSlot = ConstellationNodeInput(
            id: "com.test.slot99", label: "Dropped", activations7d: 1, normalizedScore: 0.1,
            activationShare: 0.01, source: .openApp, isSlotted: false, slotIndex: nil, color: color
        )

        let raw: [ConstellationNodeInput] =
            [idleRunnerUp, negativeRunnerUp, blankID, dupRunnerUpFirst, droppedOpenSlot]
            + extraRunnerUps.reversed()
            + slottedRemainder.reversed()
            + [pinnedZero]

        let plotted = ConstellationGeometry.plottedNodes(from: raw)
        let laidOut = ConstellationGeometry.layout(nodes: raw, in: canvas)

        XCTAssertEqual(plotted, laidOut.map(\.input))
        XCTAssertEqual(plotted.count, ConstellationGeometry.maxNodes)
        XCTAssertEqual(plotted.first, pinnedZero, "slotted entry wins over earlier runner-up duplicate")
        XCTAssertFalse(plotted.contains { $0.id.isEmpty })
        XCTAssertFalse(plotted.contains { $0.id == idleRunnerUp.id || $0.id == negativeRunnerUp.id })
        XCTAssertFalse(plotted.contains { $0.id == droppedOpenSlot.id }, "runner-ups beyond maxNodes are truncated")
        XCTAssertEqual(plotted.prefix(12).map(\.slotIndex), (0..<12).map { Optional($0) })
        XCTAssertEqual(plotted.dropFirst(12).map(\.id), (0..<12).map { "com.test.extra\($0)" })
    }

    // MARK: Prefetch pause gate

    func testConstellationPrefetchPolicyTruthTable() {
        for isEnabled in [false, true] {
            for coldCount in [-5, -1, 0, 1, 12, 24] {
                let expected = isEnabled && coldCount > 0
                XCTAssertEqual(
                    ConstellationPrefetchPolicy.shouldPrefetch(
                        isEnabled: isEnabled,
                        coldBundleIDCount: coldCount
                    ),
                    expected,
                    "Mismatch for isEnabled=\(isEnabled) coldBundleIDCount=\(coldCount)"
                )
            }
        }
    }

    func testPrefetchTaskKeyEqualityTransitions() {
        let baseIDs = ["com.apple.Safari", "com.apple.Finder"]
        let updatedIDs = ["com.apple.Safari", "com.apple.Mail"]

        let enabledBase = AppConstellationView.PrefetchTaskKey(ids: baseIDs, isEnabled: true)
        let sameEnabledBase = AppConstellationView.PrefetchTaskKey(ids: baseIDs, isEnabled: true)
        let pausedBase = AppConstellationView.PrefetchTaskKey(ids: baseIDs, isEnabled: false)
        let enabledUpdated = AppConstellationView.PrefetchTaskKey(ids: updatedIDs, isEnabled: true)
        let pausedUpdated = AppConstellationView.PrefetchTaskKey(ids: updatedIDs, isEnabled: false)

        // Identical inputs keep the task alive without spurious restarts.
        XCTAssertEqual(enabledBase, sameEnabledBase)
        XCTAssertEqual(pausedBase, AppConstellationView.PrefetchTaskKey(ids: baseIDs, isEnabled: false))

        // Flipping `isEnabled` true -> false cancels in-flight prefetch; false -> true restarts it.
        XCTAssertNotEqual(enabledBase, pausedBase)
        XCTAssertNotEqual(pausedBase, enabledBase)

        // Changing plotted node IDs restarts prefetch when enabled and stays distinct when paused.
        XCTAssertNotEqual(enabledBase, enabledUpdated)
        XCTAssertNotEqual(pausedBase, pausedUpdated)
        XCTAssertNotEqual(pausedUpdated, enabledUpdated)
    }

    // MARK: Interaction gating policy

    func testConstellationInteractionPolicyTruthTables() {
        var hoverCases = 0
        for isInteractive in [false, true] {
            for hitID in [nil, "com.apple.Safari", "com.apple.Finder"] as [String?] {
                hoverCases += 1
                let expected: String? = isInteractive ? hitID : nil
                XCTAssertEqual(
                    ConstellationInteractionPolicy.resolvedHoverID(
                        isInteractive: isInteractive,
                        hitID: hitID
                    ),
                    expected,
                    "Mismatch for isInteractive=\(isInteractive) hitID=\(String(describing: hitID))"
                )
            }
        }
        XCTAssertEqual(hoverCases, 6)

        for isInteractive in [false, true] {
            XCTAssertEqual(
                ConstellationInteractionPolicy.shouldAcceptSelectionChange(isInteractive: isInteractive),
                isInteractive,
                "Mismatch for shouldAcceptSelectionChange(isInteractive: \(isInteractive))"
            )
            XCTAssertEqual(
                ConstellationInteractionPolicy.shouldClearHoverOnInteractiveChange(isInteractive: isInteractive),
                !isInteractive,
                "Mismatch for shouldClearHoverOnInteractiveChange(isInteractive: \(isInteractive))"
            )
        }
    }

    // MARK: Crowded multi-ring orbit fitting

    func testCrowdedSlottedOrbits13To24HaveZeroOverlapAcrossRealisticStages() {
        let stageSizes: [CGSize] = [
            CGSize(width: 560, height: 158),
            CGSize(width: 574, height: 172),
            CGSize(width: 640, height: 170),
            CGSize(width: 760, height: 170),
        ]

        for size in stageSizes {
            for slottedCount in 13...24 {
                // Descending scores (with and without runner-ups filling up to 24).
                let descendingSlotted = (0..<slottedCount).map { i in
                    let score = 1.0 - Double(i) / Double(max(1, slottedCount - 1)) * 0.9
                    return slot(i, score: score, activations: 100 - i * 3)
                }
                let runnerUpCount = max(0, ConstellationGeometry.maxNodes - slottedCount)
                let runnerUps = (0..<runnerUpCount).map { i in
                    runnerUp("ru\(i)", activations: 15 - i, score: 0.35 - Double(i) * 0.02)
                }

                // Equal high scores (worst-case max radii).
                let equalHighSlotted = (0..<slottedCount).map { i in
                    slot(i, score: 1.0, activations: 50)
                }

                for (label, inputs) in [
                    ("descending-only", descendingSlotted),
                    ("descending-mixed", descendingSlotted + runnerUps),
                    ("equal-high-only", equalHighSlotted),
                    ("equal-high-mixed", equalHighSlotted + runnerUps),
                ] {
                    let result = ConstellationGeometry.layout(nodes: inputs, in: size)
                    let ctx = "size=\(Int(size.width))x\(Int(size.height)) slotted=\(slottedCount) case=\(label)"
                    XCTAssertEqual(result.count, min(ConstellationGeometry.maxNodes, inputs.count), ctx)
                    assertInsideCanvas(result, size)

                    for i in result.indices {
                        XCTAssertGreaterThan(result[i].radius, 0, ctx)
                        for j in result.indices where j > i {
                            let a = result[i], b = result[j]
                            let d = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
                            XCTAssertGreaterThanOrEqual(
                                d,
                                a.radius + b.radius - 0.001,
                                "\(a.id) overlaps \(b.id) (\(d) < \(a.radius + b.radius)) in \(ctx)"
                            )
                        }
                    }

                    // Same-orbit radii strictly preserve score monotonicity.
                    for orbit in [0, 1] {
                        let orbitNodes = result.filter { $0.orbit == orbit }
                            .sorted { $0.input.normalizedScore < $1.input.normalizedScore }
                        for (lhs, rhs) in zip(orbitNodes, orbitNodes.dropFirst()) {
                            if lhs.input.normalizedScore < rhs.input.normalizedScore {
                                XCTAssertLessThan(lhs.radius, rhs.radius, "Monotonicity broken in \(ctx) orbit=\(orbit)")
                            } else {
                                XCTAssertEqual(lhs.radius, rhs.radius, accuracy: 1e-6, "Equal score radii diverged in \(ctx) orbit=\(orbit)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testStandardOneToTwelveSlotLayoutsRemainBitIdentical() {
        // Canonical non-overlapping wheel counts (including 8-slot and 12-slot
        // standard mixed layouts) remain 100% bit-identical with unscaled radii.
        for slotCount in [1, 2, 3, 4, 5, 7, 8, 9, 12] {
            let runnerUpCount = min(12, ConstellationGeometry.maxNodes - slotCount)
            let inputs = mixedInputs(slots: slotCount, runnerUps: runnerUpCount)
            let result = ConstellationGeometry.layout(nodes: inputs, in: canvas)
            let inner = result.filter { $0.orbit == 0 }
            let outer = result.filter { $0.orbit == 1 }

            XCTAssertEqual(inner.count, slotCount)
            XCTAssertEqual(outer.count, runnerUpCount)
            assertNoOverlap(result)

            for node in result {
                XCTAssertEqual(
                    node.radius,
                    ConstellationGeometry.nodeRadius(for: node.input.normalizedScore),
                    "Unexpected radius scaling for slotCount=\(slotCount), node=\(node.id)"
                )
            }
            XCTAssertEqual(
                ConstellationGeometry.fitOrbitRadii(inner, in: canvas),
                inner,
                "fitOrbitRadii mutated uncrowded inner orbit for slotCount=\(slotCount)"
            )
            XCTAssertEqual(
                ConstellationGeometry.fitOrbitRadii(outer, avoiding: inner, in: canvas),
                outer,
                "fitOrbitRadii mutated uncrowded outer orbit for slotCount=\(slotCount)"
            )
        }

        // All 1...12 mixed layouts have zero overlap (including tip-straddling
        // counts 6, 10, 11 where high-score nodes previously overlapped at the
        // inner ellipse ends), and any uncrowded 1...12 layout is bit-identical.
        for slotCount in 1...12 {
            let runnerUpCount = min(12, ConstellationGeometry.maxNodes - slotCount)
            let highScoreResult = ConstellationGeometry.layout(
                nodes: mixedInputs(slots: slotCount, runnerUps: runnerUpCount),
                in: canvas
            )
            assertInsideCanvas(highScoreResult, canvas)
            assertNoOverlap(highScoreResult)

            let moderateSlots = (0..<slotCount).map { slot($0, score: 0.4 - Double($0) * 0.03, activations: 20 - $0) }
            let moderateRunnerUps = (0..<runnerUpCount).map { runnerUp("m\($0)", activations: 12 - $0, score: 0.25 - Double($0) * 0.015) }
            let moderateResult = ConstellationGeometry.layout(nodes: moderateSlots + moderateRunnerUps, in: canvas)
            assertNoOverlap(moderateResult)
            for node in moderateResult {
                XCTAssertEqual(
                    node.radius,
                    ConstellationGeometry.nodeRadius(for: node.input.normalizedScore),
                    "Unexpected radius scaling on uncrowded moderate layout for slotCount=\(slotCount)"
                )
            }
        }
    }

    func testDenseAllRunnerUpOuterOrbit16To24HasZeroOverlapAndPreservesMonotonicity() {
        let stageSizes: [CGSize] = [
            CGSize(width: 560, height: 158),
            CGSize(width: 574, height: 172),
            CGSize(width: 640, height: 170),
            CGSize(width: 760, height: 170),
        ]

        for size in stageSizes {
            for count in 16...24 {
                let descending = (0..<count).map { i in
                    let score = 1.0 - Double(i) / Double(count) * 0.85
                    return runnerUp("dense\(i)", activations: 60 - i, score: score)
                }
                let equalHigh = (0..<count).map { i in
                    runnerUp("eq\(i)", activations: 50, score: 1.0)
                }

                for (label, inputs) in [("descending", descending), ("equal-high", equalHigh)] {
                    let result = ConstellationGeometry.layout(nodes: inputs, in: size)
                    let ctx = "size=\(Int(size.width))x\(Int(size.height)) runnerUps=\(count) case=\(label)"
                    XCTAssertEqual(result.count, count, ctx)
                    XCTAssertTrue(result.allSatisfy { $0.orbit == 1 }, ctx)
                    assertInsideCanvas(result, size)

                    for i in result.indices {
                        XCTAssertGreaterThan(result[i].radius, 0, ctx)
                        for j in result.indices where j > i {
                            let a = result[i], b = result[j]
                            let d = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
                            XCTAssertGreaterThanOrEqual(
                                d,
                                a.radius + b.radius - 0.001,
                                "\(a.id) overlaps \(b.id) in \(ctx)"
                            )
                        }
                    }

                    let byScore = result.sorted { $0.input.normalizedScore < $1.input.normalizedScore }
                    for (lhs, rhs) in zip(byScore, byScore.dropFirst()) where lhs.input.normalizedScore < rhs.input.normalizedScore {
                        XCTAssertLessThan(lhs.radius, rhs.radius, "Monotonicity broken in \(ctx)")
                    }
                }
            }
        }
    }

    func testExtremeTinyCanvasesReturnFinitePositiveRadiiWithoutCrashing() {
        let tinySizes = [CGSize(width: 30, height: 30), CGSize(width: 80, height: 60)]
        let scenarios: [[ConstellationNodeInput]] = [
            mixedInputs(slots: 12, runnerUps: 12),
            (0..<24).map { slot($0, score: 1.0, activations: 20) },
            (0..<24).map { runnerUp("tiny\($0)", activations: 30 - $0, score: 1.0) },
        ]
        for size in tinySizes {
            for inputs in scenarios {
                let result = ConstellationGeometry.layout(nodes: inputs, in: size)
                XCTAssertEqual(result.count, 24)
                for node in result {
                    XCTAssertTrue(node.center.x.isFinite && node.center.y.isFinite)
                    XCTAssertTrue(node.radius.isFinite)
                    XCTAssertGreaterThan(node.radius, 0)
                    XCTAssertLessThanOrEqual(node.radius, ConstellationGeometry.maxNodeRadius)
                }
            }
        }
    }

    func testCrowdedTwelveSlotTwelveRunnerUpAvoidsSevereOuterRadiusCollapse() {
        let highScoreSlotted = (0..<12).map { i in
            slot(i, score: 1.0 - Double(i) * 0.05, activations: 80 - i * 4)
        }
        let highScoreRunnerUps = (0..<12).map { i in
            runnerUp("crowded\(i)", activations: 40 - i * 2, score: 0.9 - Double(i) * 0.06)
        }
        let highScoreInputs = highScoreSlotted + highScoreRunnerUps
        let standardMixedInputs = mixedInputs(slots: 12, runnerUps: 12)

        let stageExpectations: [(size: CGSize, minOuterZeroRadius: CGFloat)] = [
            (CGSize(width: 560, height: 158), 9.5),
            (CGSize(width: 640, height: 170), 13.5),
        ]

        for (size, minRadius) in stageExpectations {
            for (label, inputs) in [("high-score", highScoreInputs), ("standard-mixed", standardMixedInputs)] {
                let result = ConstellationGeometry.layout(nodes: inputs, in: size)
                let ctx = "size=\(Int(size.width))x\(Int(size.height)) case=\(label)"
                XCTAssertEqual(result.count, 24, ctx)
                assertInsideCanvas(result, size)
                assertNoOverlap(result)

                for orbit in [0, 1] {
                    let orbitNodes = result.filter { $0.orbit == orbit }
                        .sorted { $0.input.normalizedScore < $1.input.normalizedScore }
                    XCTAssertEqual(orbitNodes.count, 12, ctx)
                    for (lhs, rhs) in zip(orbitNodes, orbitNodes.dropFirst()) where lhs.input.normalizedScore < rhs.input.normalizedScore {
                        XCTAssertLessThan(lhs.radius, rhs.radius, "Monotonicity broken in \(ctx) orbit=\(orbit)")
                    }
                }

                let outer = result.filter { $0.orbit == 1 }
                XCTAssertGreaterThanOrEqual(
                    outer[0].radius,
                    minRadius,
                    "Outer star radius collapsed in \(ctx): got \(outer[0].radius) < \(minRadius)"
                )
            }
        }
    }

    func testCrowdedTwentyFourEqualHighConstellationsAt640x170And560x158() {
        // 1. 24 equal-high nodes split 12 slots + 12 runner-ups (and 7 slots + 17 runner-ups):
        //    best-clearance fallback in `relaxOuter` keeps every outer star at full `maxNodeRadius` (20pt)
        //    with zero overlap (without fallback, 12+12 at 560x158 shrank to ~15.71pt and 7+17 at 640x170 to ~16.75pt).
        let fullOuterCases: [(size: CGSize, slots: Int, runnerUps: Int)] = [
            (CGSize(width: 560, height: 158), 12, 12),
            (CGSize(width: 640, height: 170), 12, 12),
            (CGSize(width: 640, height: 170), 7, 17),
        ]
        for testCase in fullOuterCases {
            let slotted = (0..<testCase.slots).map { slot($0, score: 1.0, activations: 60) }
            let extras = (0..<testCase.runnerUps).map { runnerUp("eqMix\($0)", activations: 50, score: 1.0) }
            let result = ConstellationGeometry.layout(nodes: slotted + extras, in: testCase.size)
            let ctx = "size=\(Int(testCase.size.width))x\(Int(testCase.size.height)) \(testCase.slots)+\(testCase.runnerUps)"
            XCTAssertEqual(result.count, 24, ctx)
            assertInsideCanvas(result, testCase.size)
            assertNoOverlap(result)
            let outer = result.filter { $0.orbit == 1 }
            XCTAssertEqual(outer.count, testCase.runnerUps, ctx)
            for node in outer {
                XCTAssertEqual(
                    node.radius,
                    ConstellationGeometry.maxNodeRadius,
                    accuracy: 1e-6,
                    "Expected full maxNodeRadius (20pt) for \(node.id) in \(ctx)"
                )
            }
        }

        // 2. 24 equal-high runner-ups (0 slots + 24 outer) at 640x170:
        //    the outer ellipse perimeter (~937pt) is shorter than 24 * 40pt (960pt),
        //    so `fitOrbitRadii` uniformly scales all 24 outer stars to ~16.20pt with zero overlap.
        let size640 = CGSize(width: 640, height: 170)
        let allRunnerUps = (0..<24).map { runnerUp("eqHigh\($0)", activations: 50, score: 1.0) }
        let runnerUpResult = ConstellationGeometry.layout(nodes: allRunnerUps, in: size640)
        XCTAssertEqual(runnerUpResult.count, 24)
        XCTAssertTrue(runnerUpResult.allSatisfy { $0.orbit == 1 })
        assertInsideCanvas(runnerUpResult, size640)
        assertNoOverlap(runnerUpResult)
        let firstRadius = runnerUpResult[0].radius
        XCTAssertGreaterThanOrEqual(firstRadius, 16.0)
        XCTAssertLessThanOrEqual(firstRadius, ConstellationGeometry.maxNodeRadius)
        for node in runnerUpResult {
            XCTAssertEqual(node.radius, firstRadius, accuracy: 1e-6)
        }
    }
}
