import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class HaloStateArcTests: XCTestCase {
    private func makeArc(slot: Int = 3) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: "com.test.app",
            appName: "Test",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )
    }

    func test_showArc_setsActiveArc_andClearsHoverChip() {
        let state = HaloState()
        state.phase = .idle
        state.arcHoverChip = 99
        state.showArc(makeArc(slot: 2))
        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertNil(state.arcHoverChip)
    }

    func test_showArc_isNoOpWhenHidden() {
        let state = HaloState()
        state.phase = .hidden
        state.showArc(makeArc())
        XCTAssertNil(state.activeArc)
    }

    func test_hideArc_clearsState() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc())
        state.arcHoverChip = 1
        state.hideArc()
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
    }
}

@MainActor
final class ActionArcGeometryTests: XCTestCase {
    func test_chipCenters_landOnExpectedRadius() {
        // 4 chips, slot 0 (12 o'clock), N=8.
        for i in 0..<4 {
            let p = ActionArcGeometry.chipCenter(
                chipIndex: i,
                slotIndex: 0,
                sectorCount: 8,
                chipCount: 4
            )
            let r = (p.x * p.x + p.y * p.y).squareRoot()
            XCTAssertEqual(r, ActionArcGeometry.arcRadius, accuracy: 0.001)
        }
    }

    func test_chipHitTest_findsClosestChip_orNilOutside() {
        let center = ActionArcGeometry.chipCenter(
            chipIndex: 1, slotIndex: 0, sectorCount: 8, chipCount: 4
        )
        // Cursor timer feeds points in math y-up coords; chipCenter is
        // also y-up; no flip needed.
        XCTAssertEqual(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: center,
                slotIndex: 0, sectorCount: 8, chipCount: 4
            ),
            1
        )
        // Way outside the wheel — nothing.
        XCTAssertNil(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: CGPoint(x: 800, y: 800),
                slotIndex: 0, sectorCount: 8, chipCount: 4
            )
        )
        // Centre of wheel — no chip.
        XCTAssertNil(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: .zero,
                slotIndex: 0, sectorCount: 8, chipCount: 4
            )
        )
    }

    // MARK: - 4–6 chip arcs (Action Arc 2.0)

    private static func chord(_ a: Double, _ b: Double, radius: CGFloat) -> CGFloat {
        2 * radius * CGFloat(sin(abs(a - b) / 2))
    }

    func test_arcSpan_nominalDegreesPerChipCount() {
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 4), 48)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 5), 60)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 6), 72)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 1), 48)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees, 48)
    }

    func test_arcSpan_keepsNominalOnDefaultWheel_widensOnSmallestWheel() {
        // Single-ring arc radius = haloDiameter / 2 * 0.84 + 80.
        let smallest: CGFloat = 280 / 2 * 0.84 + 80   // 197.6
        let standard: CGFloat = 380 / 2 * 0.84 + 80   // 239.6
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 4, radius: smallest), 48)
        for count in 4...6 {
            XCTAssertEqual(
                ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: standard),
                ActionArcGeometry.arcSpanDegrees(forChipCount: count)
            )
        }
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 5, radius: smallest), 60)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 6, radius: smallest), 72)
    }

    func test_adjacentChips_neverCloserThanDiameterPlusGutter() {
        let radii: [CGFloat] = [197.6, 220, 239.6, 264.8, 320]
        for radius in radii {
            for count in 4...6 {
                let angles = (0..<count).map {
                    ActionArcGeometry.chipAngle(chipIndex: $0, chipCount: count, slotAngle: .pi / 2, radius: radius)
                }
                for i in 1..<count {
                    let distance = Self.chord(angles[i - 1], angles[i], radius: radius)
                    XCTAssertGreaterThan(
                        distance,
                        ActionArcGeometry.chipDiameter + 12,
                        "r=\(radius) count=\(count) pair=\(i)"
                    )
                }
                // Fan stays centred on the slot bearing.
                XCTAssertEqual((angles.first! + angles.last!) / 2, .pi / 2, accuracy: 1e-9)
            }
        }
    }

    func test_liveChipCenters_hitTestRoundTripsForFourToSixChips() {
        for count in 4...6 {
            for slot in [0, 3, 7] {
                let centers = (0..<count).map {
                    ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, sectorCount: 8, chipCount: count)
                }
                for (idx, center) in centers.enumerated() {
                    let r = (center.x * center.x + center.y * center.y).squareRoot()
                    XCTAssertEqual(r, ActionArcGeometry.arcRadius, accuracy: 0.001)
                    XCTAssertEqual(
                        ActionArcGeometry.chipIndex(forCenteredPoint: center, slotIndex: slot, sectorCount: 8, chipCount: count),
                        idx
                    )
                    if idx > 0 {
                        let prev = centers[idx - 1]
                        let distance = hypot(center.x - prev.x, center.y - prev.y)
                        XCTAssertGreaterThan(distance, ActionArcGeometry.minChipSpacing)
                        // A point 40% of the way from prev → current still picks prev.
                        let nearPrev = CGPoint(
                            x: prev.x + (center.x - prev.x) * 0.4,
                            y: prev.y + (center.y - prev.y) * 0.4
                        )
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(forCenteredPoint: nearPrev, slotIndex: slot, sectorCount: 8, chipCount: count),
                            idx - 1
                        )
                    }
                }
                XCTAssertNil(
                    ActionArcGeometry.chipIndex(forCenteredPoint: .zero, slotIndex: slot, sectorCount: 8, chipCount: count)
                )
            }
        }
    }

    func test_fourChipArc_matchesClassicLayout() {
        // 4-chip arcs keep the 48° span so existing muscle memory holds.
        let r = ActionArcGeometry.arcRadius
        let first = ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, sectorCount: 8, chipCount: 4)
        let expected = Double.pi / 2 + 24 * .pi / 180
        XCTAssertEqual(first.x, CGFloat(cos(expected)) * r, accuracy: 0.001)
        XCTAssertEqual(first.y, CGFloat(sin(expected)) * r, accuracy: 0.001)
    }
}
