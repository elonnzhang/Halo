import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

final class DynamicPetalLayoutTests: XCTestCase {

    // MARK: - 1. Ring partitioning

    func test_ringCounts_partitionsSingleDualAndTripleRings() {
        for n in 1...12 {
            XCTAssertEqual(RadialGeometry.ringCounts(for: n), [n], "n=\(n)")
        }
        // Balanced 2-ring partitions (13...20)
        XCTAssertEqual(RadialGeometry.ringCounts(for: 13), [6, 7])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 14), [6, 8])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 15), [6, 9])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 16), [7, 9])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 17), [7, 10])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 18), [8, 10])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 19), [8, 11])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 20), [8, 12])

        // Balanced 3-ring partitions (21...36)
        XCTAssertEqual(RadialGeometry.ringCounts(for: 21), [6, 7, 8])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 24), [6, 8, 10])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 30), [7, 10, 13])
        XCTAssertEqual(RadialGeometry.ringCounts(for: 36), [8, 12, 16])

        // Invariants across every multi-ring count 13...36
        for n in 13...36 {
            let counts = RadialGeometry.ringCounts(for: n)
            XCTAssertEqual(counts.count, n <= 20 ? 2 : 3, "n=\(n)")
            XCTAssertEqual(counts.reduce(0, +), n, "n=\(n)")
            for i in 0..<(counts.count - 1) {
                XCTAssertLessThanOrEqual(counts[i], counts[i + 1], "n=\(n) counts=\(counts)")
            }
        }
    }

    @MainActor
    func test_wheelRingPartition_matchesRadialGeometryAndPracticeSessionGuidedIndicesAcrossAllCounts() {
        // Boundary and > maxDynamicSlotCount parity between HaloCore and HaloUI.
        for extra in [-5, 0, 37, 48, 64] {
            XCTAssertEqual(
                WheelRingPartition.ringCounts(for: extra),
                RadialGeometry.ringCounts(for: extra),
                "extra=\(extra)"
            )
        }
        // PracticeSession preserves > 36 / Int.max behavior unchanged.
        XCTAssertEqual(PracticeSession.guidedSlotIndices(slotCount: 37), [0, 9, 18, 27])
        XCTAssertEqual(
            PracticeSession.guidedSlotIndices(slotCount: Int.max),
            [0, Int.max / 4, 2 * (Int.max / 4) + 1, 3 * (Int.max / 4) + 2]
        )

        for n in 1...WheelSlotResolver.maxDynamicSlotCount {
            let coreCounts = WheelRingPartition.ringCounts(for: n)
            let uiCounts = RadialGeometry.ringCounts(for: n)
            XCTAssertEqual(coreCounts, uiCounts, "n=\(n)")
            XCTAssertEqual(coreCounts.reduce(0, +), n, "n=\(n)")

            let ring0Count = uiCounts[0]
            let layout = RadialGeometry.liveRingLayout(slotCount: n)
            let guided = PracticeSession.guidedSlotIndices(slotCount: n)
            XCTAssertEqual(guided.count, PracticeMode.guided.roundCount, "n=\(n)")

            for idx in guided {
                XCTAssertTrue((0..<ring0Count).contains(idx), "n=\(n) idx=\(idx) ring0=\(ring0Count)")
                XCTAssertEqual(layout.ring(forSlot: idx)?.ringIndex, 0, "n=\(n) idx=\(idx)")
            }

            if n >= 4 {
                XCTAssertTrue(
                    zip(guided, guided.dropFirst()).allSatisfy { $0 < $1 },
                    "n=\(n) guided indices must be strictly increasing: \(guided)"
                )

                // Verify the 4 guided slots land in 4 distinct 90° quadrants on ring 0
                // (clockwise from 12 o'clock, rotated by -60° so 5/6/7-slot inner rings
                // cleanly separate into 4 equal quadrants).
                var quadrants: Set<Int> = []
                for idx in guided {
                    let bearing = layout.bearingRadians(forSlot: idx)
                    var cwDeg = (90.0 - bearing * 180.0 / .pi).truncatingRemainder(dividingBy: 360.0)
                    if cwDeg < 0 { cwDeg += 360.0 }
                    let shifted = (cwDeg + 60.0).truncatingRemainder(dividingBy: 360.0)
                    quadrants.insert(Int(floor(shifted / 90.0)))
                }
                XCTAssertEqual(quadrants, Set([0, 1, 2, 3]), "n=\(n) guided=\(guided) quadrants=\(quadrants)")
            }
        }
    }

    // MARK: - 2. Single-ring zero-regression invariant (N <= 12)

    func test_singleRing_preservesExactDefaultGeometry() {
        let baseDisc: CGFloat = 380
        let baseTotal: CGFloat = 660
        let deadzone: CGFloat = 56
        let baseIconSize: CGFloat = 48
        let baseIconRadius: CGFloat = 107.8

        for n in [1, 4, 6, 8, 10, 12] {
            let layout = RadialGeometry.ringLayout(
                slotCount: n,
                baseDiscDiameter: baseDisc,
                baseTotalDiameter: baseTotal,
                deadzoneRadius: deadzone,
                baseIconSize: baseIconSize,
                baseIconRadius: baseIconRadius
            )
            XCTAssertEqual(layout.ringCount, 1, "n=\(n)")
            XCTAssertFalse(layout.isMultiRing, "n=\(n)")
            XCTAssertEqual(layout.discDiameter, baseDisc, accuracy: 0.001, "n=\(n)")
            XCTAssertEqual(layout.totalDiameter, baseTotal, accuracy: 0.001, "n=\(n)")
            XCTAssertEqual(layout.visibleOuterRadius, baseDisc / 2 * 0.84, accuracy: 0.001, "n=\(n)")
            XCTAssertEqual(layout.ringGap, 0, "n=\(n)")

            let ring = try! XCTUnwrap(layout.rings.first)
            XCTAssertEqual(ring.count, n, "n=\(n)")
            XCTAssertEqual(ring.iconRadius, baseIconRadius, accuracy: 0.001, "n=\(n)")
            XCTAssertEqual(ring.iconSize, baseIconSize, accuracy: 0.001, "n=\(n)")
            XCTAssertEqual(ring.gapDegrees, n > 1 ? 1.0 : 0.0, accuracy: 0.001, "n=\(n)")
        }
    }

    // MARK: - 3. Multi-ring non-overlap, bounds & seamless hit-testing

    func test_multiRing_nonOverlappingIconsAndSeamlessHitTesting() {
        let sampleCounts = [13, 18, 20, 21, 25, 28, 36]
        let configs: [(name: String, disc: CGFloat, total: CGFloat, deadzone: CGFloat, icon: CGFloat, maxDisc: CGFloat?)] = [
            ("live-default-380", 380, 660, 56, 48, nil),
            ("live-min-280", 280, 560, 56, 48, nil),
            ("settings-preview-280", 280, 340, 39, 38, 280),
        ]

        for config in configs {
            for n in sampleCounts {
                let layout = RadialGeometry.ringLayout(
                    slotCount: n,
                    baseDiscDiameter: config.disc,
                    baseTotalDiameter: config.total,
                    deadzoneRadius: config.deadzone,
                    baseIconSize: config.icon,
                    baseIconRadius: (config.disc / 2 * 0.84 + config.deadzone) / 2,
                    maxDiscDiameter: config.maxDisc
                )

                XCTAssertEqual(layout.slotCount, n, "\(config.name) n=\(n)")
                XCTAssertEqual(layout.ringCount, n <= 20 ? 2 : 3, "\(config.name) n=\(n)")
                XCTAssertTrue(layout.isMultiRing, "\(config.name) n=\(n)")
                XCTAssertEqual(layout.rings.map(\.count).reduce(0, +), n)

                // Check every ring's icon non-overlap and radial clearance.
                var expectedStart = 0
                for (rIdx, ring) in layout.rings.enumerated() {
                    XCTAssertEqual(ring.ringIndex, rIdx)
                    XCTAssertEqual(ring.startIndex, expectedStart)
                    expectedStart += ring.count

                    XCTAssertGreaterThan(ring.outerRadius, ring.innerRadius, "\(config.name) n=\(n) ring=\(rIdx)")
                    XCTAssertGreaterThanOrEqual(ring.iconRadius - ring.iconSize / 2, ring.innerRadius, "\(config.name) n=\(n) ring=\(rIdx)")
                    XCTAssertLessThanOrEqual(ring.iconRadius + ring.iconSize / 2, ring.outerRadius, "\(config.name) n=\(n) ring=\(rIdx)")

                    if ring.count > 1 {
                        XCTAssertGreaterThan(ring.iconChord, ring.iconSize, "\(config.name) n=\(n) ring=\(rIdx) chord=\(ring.iconChord) icon=\(ring.iconSize)")
                        XCTAssertGreaterThan(ring.gapDegrees, 0)
                    } else {
                        XCTAssertEqual(ring.gapDegrees, 0)
                    }

                    // Adjacent rings must be separated by positive ringGap.
                    if rIdx + 1 < layout.rings.count {
                        let nextRing = layout.rings[rIdx + 1]
                        XCTAssertEqual(nextRing.innerRadius - ring.outerRadius, layout.ringGap, accuracy: 0.001)
                    }
                }

                // Every single slot 0..<n must hit-test accurately at its icon center.
                let reach = layout.reachRadius
                for slot in 0..<n {
                    let center = layout.iconCenter(forSlot: slot)
                    let hit = layout.sectorIndex(for: center, outerReachRadius: reach)
                    XCTAssertEqual(hit, slot, "\(config.name) n=\(n) slot=\(slot)")

                    // Scaled gesture variant (1.0x and 1.3x) must also match.
                    for scale in [CGFloat(1.0), CGFloat(1.3)] {
                        let gesturePt = CGPoint(
                            x: (center.x + layout.totalDiameter / 2) * scale,
                            y: (layout.totalDiameter / 2 - center.y) * scale
                        )
                        let gestureHit = layout.sectorIndex(
                            forGestureLocation: gesturePt,
                            panelScale: scale,
                            outerReachRadius: reach
                        )
                        XCTAssertEqual(gestureHit, slot, "\(config.name) n=\(n) slot=\(slot) scale=\(scale)")
                    }
                }

                // Hub deadzone returns nil; beyond reach returns nil.
                XCTAssertNil(layout.sectorIndex(for: .zero, outerReachRadius: reach))
                XCTAssertNil(layout.sectorIndex(for: CGPoint(x: 0, y: config.deadzone - 1), outerReachRadius: reach))
                XCTAssertNil(layout.sectorIndex(for: CGPoint(x: 0, y: reach + 1), outerReachRadius: reach))

                // Zero dead hairline between rings: sweep radial distance across all ring boundaries.
                for i in 0..<(layout.rings.count - 1) {
                    let rOuter = layout.rings[i].outerRadius
                    let rInner = layout.rings[i + 1].innerRadius
                    let mid = (rOuter + rInner) / 2
                    for probeR in [rOuter, mid - 0.01, mid, mid + 0.01, rInner] {
                        let hit = layout.sectorIndex(for: CGPoint(x: 0, y: probeR), outerReachRadius: reach)
                        XCTAssertNotNil(hit, "Dead band detected at r=\(probeR) for \(config.name) n=\(n)")
                    }
                    // Just inside midpoint hits inner ring (slot 0 at 12 o'clock); at/outside hits outer ring's 12 o'clock slot.
                    XCTAssertEqual(
                        layout.sectorIndex(for: CGPoint(x: 0, y: mid - 0.01), outerReachRadius: reach),
                        layout.rings[i].startIndex
                    )
                    XCTAssertEqual(
                        layout.sectorIndex(for: CGPoint(x: 0, y: mid + 0.01), outerReachRadius: reach),
                        layout.rings[i + 1].startIndex
                    )
                }
            }
        }
    }

    // MARK: - 3b. Equal-area-per-app radii, tapering bands & unified icons (N = 13...36)

    func test_multiRing_equalAreaTaperingBandsAndUnifiedIconsAcrossAllCounts() {
        let configs: [(name: String, disc: CGFloat, total: CGFloat, deadzone: CGFloat, icon: CGFloat, maxDisc: CGFloat?)] = [
            ("live-default-380", 380, 660, 56, 48, nil),
            ("live-min-280", 280, 560, 56, 48, nil),
            ("settings-preview-280", 280, 340, 39, 38, 280),
        ]

        for config in configs {
            for n in 13...36 {
                let layout = RadialGeometry.ringLayout(
                    slotCount: n,
                    baseDiscDiameter: config.disc,
                    baseTotalDiameter: config.total,
                    deadzoneRadius: config.deadzone,
                    baseIconSize: config.icon,
                    baseIconRadius: (config.disc / 2 * 0.84 + config.deadzone) / 2,
                    maxDiscDiameter: config.maxDisc
                )

                let rings = layout.rings
                XCTAssertEqual(rings.count, n <= 20 ? 2 : 3, "\(config.name) n=\(n)")

                // Band widths strictly decrease outward (Δr_0 > Δr_1 [> Δr_2]).
                for i in 0..<(rings.count - 1) {
                    XCTAssertEqual(rings[i].bandWidth, rings[i].outerRadius - rings[i].innerRadius, accuracy: 0.0001)
                    XCTAssertGreaterThan(
                        rings[i].bandWidth,
                        rings[i + 1].bandWidth,
                        "\(config.name) n=\(n) ring \(i) band=\(rings[i].bandWidth) not > ring \(i + 1) band=\(rings[i + 1].bandWidth)"
                    )
                }

                // Near-identical surface area per slot across rings (ratio in 1.00...1.15).
                let areas = rings.map(\.areaPerSlot)
                let minArea = try! XCTUnwrap(areas.min())
                let maxArea = try! XCTUnwrap(areas.max())
                XCTAssertGreaterThan(minArea, 0, "\(config.name) n=\(n)")
                let areaRatio = maxArea / minArea
                XCTAssertGreaterThanOrEqual(areaRatio, 1.0 - 0.0001, "\(config.name) n=\(n)")
                XCTAssertLessThanOrEqual(areaRatio, 1.15, "\(config.name) n=\(n) areas=\(areas)")

                // Unified icon size across all rings, with chord and radial clearance.
                // Live wheels (`maxDisc == nil`) preserve exact `baseIconSize` on
                // 2-ring wheels; denser 3-ring wheels shrink icons uniformly only
                // as far as the screen-safe `maxLiveTotalDiameter` requires.
                let unifiedIcon = rings[0].iconSize
                if config.maxDisc == nil {
                    if n <= 20 {
                        XCTAssertEqual(unifiedIcon, config.icon, accuracy: 0.001, "\(config.name) n=\(n)")
                    } else {
                        XCTAssertLessThanOrEqual(unifiedIcon, config.icon, "\(config.name) n=\(n)")
                        XCTAssertGreaterThanOrEqual(unifiedIcon, RadialGeometry.minLiveIconSize, "\(config.name) n=\(n)")
                    }
                    XCTAssertLessThanOrEqual(layout.totalDiameter, RadialGeometry.maxLiveTotalDiameter, "\(config.name) n=\(n)")
                }
                for ring in rings {
                    XCTAssertEqual(ring.iconSize, unifiedIcon, accuracy: 0.001, "\(config.name) n=\(n) ring=\(ring.ringIndex)")
                    XCTAssertGreaterThan(ring.iconChord, ring.iconSize, "\(config.name) n=\(n) ring=\(ring.ringIndex)")
                    XCTAssertGreaterThanOrEqual(ring.iconRadius - ring.iconSize / 2, ring.innerRadius, "\(config.name) n=\(n) ring=\(ring.ringIndex)")
                    XCTAssertLessThanOrEqual(ring.iconRadius + ring.iconSize / 2, ring.outerRadius, "\(config.name) n=\(n) ring=\(ring.ringIndex)")
                }

                // Fixed preview container stays cleanly inside its outer cap.
                if let maxDisc = config.maxDisc {
                    let expectedCap = maxDisc / 2 * (rings.count >= 3 ? 0.92 : 0.88)
                    XCTAssertEqual(layout.visibleOuterRadius, expectedCap, accuracy: 0.01, "\(config.name) n=\(n)")
                }

                // Every single slot 0..<n hit-tests accurately at its icon center.
                let reach = layout.reachRadius
                for slot in 0..<n {
                    let center = layout.iconCenter(forSlot: slot)
                    XCTAssertEqual(
                        layout.sectorIndex(for: center, outerReachRadius: reach),
                        slot,
                        "\(config.name) n=\(n) slot=\(slot)"
                    )
                }
            }
        }
    }

    // MARK: - 3c. Screen-safe envelope on small displays

    /// 1280×800 and 1440×900 visible frames (menu bar 25pt, Dock 75pt).
    static let smallVisibleFrames: [(name: String, visible: CGRect)] = [
        ("1280x800", CGRect(x: 0, y: 75, width: 1280, height: 700)),
        ("1440x900", CGRect(x: 0, y: 75, width: 1440, height: 800)),
    ]

    /// Vertical extent of the profile tab strip (38pt inset + ~34pt capsule)
    /// inside a placed panel, in Cocoa y-up screen coordinates.
    static func profileStripRange(for placement: RadialPanelPlacement) -> ClosedRange<CGFloat> {
        let inset: CGFloat = 38
        let stripHeight: CGFloat = 36
        if placement.edgeAnchor == .top {
            return (placement.frame.minY + inset)...(placement.frame.minY + inset + stripHeight)
        }
        return (placement.frame.maxY - inset - stripHeight)...(placement.frame.maxY - inset)
    }

    func test_liveMultiRing_discAndProfileStripStayInsideSmallDisplays() {
        let configs: [(name: String, disc: CGFloat, icon: CGFloat)] = [
            ("default-380-48", 380, 48),
            ("max-440-48", 440, 48),
            ("max-440-64", 440, 64),
            ("min-280-36", 280, 36),
        ]
        for config in configs {
            for n in 1...36 {
                let layout = RadialGeometry.ringLayout(
                    slotCount: n,
                    baseDiscDiameter: config.disc,
                    baseTotalDiameter: config.disc + 280,
                    deadzoneRadius: 56,
                    baseIconSize: config.icon,
                    baseIconRadius: (config.disc / 2 * 0.84 + 56) / 2
                )
                XCTAssertLessThanOrEqual(layout.totalDiameter, RadialGeometry.maxLiveTotalDiameter, "\(config.name) n=\(n)")
                if n <= 20 && config.icon == 48 {
                    XCTAssertEqual(layout.rings[0].iconSize, 48, accuracy: 0.001, "\(config.name) n=\(n)")
                }

                for screen in Self.smallVisibleFrames {
                    let visible = screen.visible
                    for anchorY in stride(from: visible.minY - 40, through: visible.maxY + 40, by: 20) {
                        let placement = RadialPanelFrame.placement(
                            forAnchor: CGPoint(x: visible.midX, y: anchorY),
                            in: visible,
                            panelSize: layout.totalDiameter,
                            discSize: layout.discDiameter
                        )
                        let center = placement.center
                        let discRadius = layout.discDiameter / 2
                        let context = "\(config.name) n=\(n) \(screen.name) anchorY=\(anchorY)"
                        XCTAssertGreaterThanOrEqual(center.y - discRadius, visible.minY - 0.5, context)
                        XCTAssertLessThanOrEqual(center.y + discRadius, visible.maxY + 0.5, context)
                        let strip = Self.profileStripRange(for: placement)
                        XCTAssertGreaterThanOrEqual(strip.lowerBound, visible.minY - 0.5, "strip \(context)")
                        XCTAssertLessThanOrEqual(strip.upperBound, visible.maxY + 0.5, "strip \(context)")
                    }
                }
            }
        }
    }

    // MARK: - 4. AnnularSectorShape paths

    func test_annularSectorShape_producesNonEmptyPathsIncludingSingleSlotOuterRing() {
        for n in [18, 21, 36] {
            let layout = RadialGeometry.ringLayout(
                slotCount: n,
                baseDiscDiameter: 380,
                baseTotalDiameter: 660,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 107.8
            )
            let rect = CGRect(x: 0, y: 0, width: layout.discDiameter, height: layout.discDiameter)
            for ring in layout.rings {
                for local in 0..<ring.count {
                    let shape = AnnularSectorShape(
                        index: local,
                        sectorCount: ring.count,
                        innerRadius: ring.innerRadius,
                        outerRadius: ring.outerRadius,
                        gapDegrees: ring.gapDegrees
                    )
                    let path = shape.path(in: rect)
                    XCTAssertFalse(path.isEmpty, "Empty annular path for n=\(n) ring=\(ring.ringIndex) local=\(local)")
                }
            }
        }
        // Also verify single-slot annular ring shape (sectorCount == 1) explicitly.
        let fullAnnulus = AnnularSectorShape(
            index: 0,
            sectorCount: 1,
            innerRadius: 60,
            outerRadius: 110,
            gapDegrees: 0
        ).path(in: CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertFalse(fullAnnulus.isEmpty)
    }

    // MARK: - 5. ActionArcGeometry & ActionArcView alignment on multi-ring wheels

    @MainActor
    func test_actionArcGeometry_alignsWithMultiRingBearingsAndClearsDiscRim() {
        for n in [18, 36] {
            let layout = RadialGeometry.liveRingLayout(slotCount: n)
            let arcR = ActionArcGeometry.arcRadius(for: layout)
            XCTAssertGreaterThanOrEqual(arcR, layout.discDiameter / 2 + 34, "n=\(n)")

            // Probe representative slots across every ring (inner, middle, outer).
            let probeSlots = layout.rings.flatMap { ring -> [Int] in
                ring.count > 1 ? [ring.startIndex, ring.startIndex + 1, ring.endIndex - 1] : [ring.startIndex]
            }

            for slot in probeSlots {
                let expectedBearing = layout.bearingRadians(forSlot: slot)
                XCTAssertEqual(
                    ActionArcGeometry.slotAngle(slotIndex: slot, in: layout),
                    expectedBearing,
                    accuracy: 0.0001
                )

                for chipIdx in 0..<4 {
                    let center = ActionArcGeometry.chipCenter(
                        chipIndex: chipIdx,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: 4
                    )
                    let hitViaLayout = ActionArcGeometry.chipIndex(
                        forCenteredPoint: center,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: 4
                    )
                    let hitViaSectorCount = ActionArcGeometry.chipIndex(
                        forCenteredPoint: center,
                        slotIndex: slot,
                        sectorCount: n,
                        chipCount: 4
                    )
                    XCTAssertEqual(hitViaLayout, chipIdx, "n=\(n) slot=\(slot) chip=\(chipIdx)")
                    XCTAssertEqual(hitViaSectorCount, chipIdx, "n=\(n) slot=\(slot) chip=\(chipIdx)")
                }
            }
        }
    }

    // MARK: - 6. HaloState precondition & SwiftUI hosting smoke test

    @MainActor
    func test_haloStateAndViews_hostCleanlyAt18And36Slots() {
        for n in [18, 25, 36] {
            let state = HaloState()
            state.slotCount = n
            state.phase = .hovering(n - 1)
            state.summonProgress = 1
            state.slots = (0..<n).map { i in
                HaloSlot(
                    id: i,
                    app: AppRef(bundleID: "com.example.App\(i)", name: "App \(i)"),
                    identityColor: IdentityColor(lightness: 0.65, chroma: 0.16, hue: Double(i * 23 % 360)),
                    runState: .running
                )
            }
            let arc = ActiveArc(
                slotIndex: n - 1,
                bundleID: "com.example.App\(n - 1)",
                appName: "App \(n - 1)",
                chips: [
                    .builtin(.quit),
                    .builtin(.fullscreenToggle),
                    .builtin(.hide),
                    .emptyCustom,
                ],
                appIsFullscreen: false,
                axGranted: false
            )
            state.activeArc = arc

            let layout = RadialGeometry.liveRingLayout(slotCount: n)
            let radialHost = NSHostingView(rootView: RadialView(state: state))
            radialHost.frame = NSRect(x: 0, y: 0, width: layout.totalDiameter, height: layout.totalDiameter)
            radialHost.layoutSubtreeIfNeeded()
            XCTAssertEqual(state.slotCount, n)

            let arcHost = NSHostingView(rootView: ActionArcView(
                arc: arc,
                hoverChip: 1,
                sectorCount: n,
                ringLayout: layout
            ))
            arcHost.frame = NSRect(x: 0, y: 0, width: layout.totalDiameter, height: layout.totalDiameter)
            arcHost.layoutSubtreeIfNeeded()
        }
    }

    // MARK: - 7. Botanical wheel Color Memory identity redaction

    @MainActor
    func test_botanicalSlots_hideIdentitiesFalseReturnsSlotsUnchanged() {
        let slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
                runState: .running,
                isPinned: true
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
                identityColor: IdentityColor(lightness: 0.72, chroma: 0.16, hue: 85),
                runState: .launchable,
                isPinned: false
            ),
        ]

        let result = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: false,
            isIdentityHidden: { _ in true }
        )
        XCTAssertEqual(result, slots)
    }

    @MainActor
    func test_botanicalSlots_allHiddenRetainsSlotCountAndMetadataWithRedactedApps() {
        let slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
                runState: .running,
                isPinned: true
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
                identityColor: IdentityColor(lightness: 0.72, chroma: 0.16, hue: 85),
                runState: .launchable,
                isPinned: false
            ),
            HaloSlot.emptySlot(
                id: 2,
                fallback: IdentityColor(lightness: 0.55, chroma: 0.08, hue: 140)
            ),
        ]

        let result = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: true,
            isIdentityHidden: { _ in true }
        )

        XCTAssertEqual(result.count, slots.count)
        for (original, redacted) in zip(slots, result) {
            XCTAssertEqual(redacted.id, original.id)
            XCTAssertNil(redacted.app)
            XCTAssertEqual(redacted.identityColor, original.identityColor)
            XCTAssertEqual(redacted.runState, original.runState)
            XCTAssertEqual(redacted.isPinned, original.isPinned)
        }
    }

    @MainActor
    func test_botanicalSlots_subsetRevealedPreservesRevealedAppsAndRedactsHiddenApps() {
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let notes = AppRef(bundleID: "com.apple.Notes", name: "Notes")
        let mail = AppRef(bundleID: "com.apple.mail", name: "Mail")
        let slots = [
            HaloSlot(
                id: 0,
                app: safari,
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
                runState: .running,
                isPinned: true
            ),
            HaloSlot(
                id: 1,
                app: notes,
                identityColor: IdentityColor(lightness: 0.72, chroma: 0.16, hue: 85),
                runState: .launchable,
                isPinned: false
            ),
            HaloSlot(
                id: 2,
                app: mail,
                identityColor: IdentityColor(lightness: 0.66, chroma: 0.15, hue: 240),
                runState: .launching,
                isPinned: true
            ),
        ]

        let revealed: Set<Int> = [1]
        let result = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: true,
            isIdentityHidden: { !revealed.contains($0) }
        )

        XCTAssertEqual(result.count, 3)
        XCTAssertNil(result[0].app)
        XCTAssertEqual(result[0].id, 0)
        XCTAssertEqual(result[0].identityColor, slots[0].identityColor)
        XCTAssertEqual(result[0].runState, .running)
        XCTAssertTrue(result[0].isPinned)

        XCTAssertEqual(result[1], slots[1])
        XCTAssertEqual(result[1].app, notes)

        XCTAssertNil(result[2].app)
        XCTAssertEqual(result[2].id, 2)
        XCTAssertEqual(result[2].identityColor, slots[2].identityColor)
        XCTAssertEqual(result[2].runState, .launching)
        XCTAssertTrue(result[2].isPinned)
    }

    @MainActor
    func test_effectivePetalStyle_redactsOverrideWhenIdentityHidden() {
        var theme = StudioTheme()
        theme.shape = .petal
        var customPetal = StudioTheme.Petal()
        customPetal.color = "#D94F6F"
        customPetal.length = 0.86
        customPetal.iconScale = 0.92
        theme.petals["com.apple.Safari"] = customPetal

        let safariSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
            identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
            runState: .running,
            isPinned: true
        )
        let unstyledSlot = HaloSlot(
            id: 1,
            app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
            identityColor: IdentityColor(lightness: 0.72, chroma: 0.16, hue: 85),
            runState: .launchable,
            isPinned: false
        )
        let emptySlot = HaloSlot.emptySlot(
            id: 2,
            fallback: IdentityColor(lightness: 0.55, chroma: 0.08, hue: 140)
        )

        // When identity is visible, per-app override resolves; unstyled/empty return nil.
        XCTAssertEqual(
            RadialView.effectivePetalStyle(for: safariSlot, in: theme, hideIdentity: false),
            customPetal
        )
        XCTAssertNil(RadialView.effectivePetalStyle(for: unstyledSlot, in: theme, hideIdentity: false))
        XCTAssertNil(RadialView.effectivePetalStyle(for: emptySlot, in: theme, hideIdentity: false))

        // When identity is hidden (Color Memory), per-app petal override is redacted to nil.
        XCTAssertNil(RadialView.effectivePetalStyle(for: safariSlot, in: theme, hideIdentity: true))
    }

    @MainActor
    func test_studioBotanicalWheel_equatableDetectsRedactedToRevealedTransition() {
        var theme = StudioTheme()
        theme.shape = .leaf
        var customLeaf = StudioTheme.Petal()
        customLeaf.length = 0.88
        theme.petals["com.apple.Safari"] = customLeaf

        let artwork = StudioArtwork(theme: theme)
        let layout = RadialGeometry.liveRingLayout(slotCount: 4)
        let slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
                runState: .running,
                isPinned: true
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
                identityColor: IdentityColor(lightness: 0.72, chroma: 0.16, hue: 85),
                runState: .launchable,
                isPinned: false
            ),
        ]

        let allHiddenA = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: true,
            isIdentityHidden: { _ in true }
        )
        let allHiddenB = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: true,
            isIdentityHidden: { _ in true }
        )
        let revealedSlot0 = RadialView.botanicalSlots(
            from: slots,
            hideIdentities: true,
            isIdentityHidden: { $0 != 0 }
        )

        let wheelHiddenA = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: allHiddenA)
        let wheelHiddenB = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: allHiddenB)
        let wheelRevealed = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: revealedSlot0)

        XCTAssertEqual(wheelHiddenA, wheelHiddenB)
        XCTAssertNotEqual(
            wheelHiddenA,
            wheelRevealed,
            "StudioBotanicalWheel.== must detect when a slot transitions from redacted (app == nil) to revealed (app != nil)"
        )
    }
}
