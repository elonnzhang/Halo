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

    // MARK: - Window capsules

    private let twoWindows = [
        AppWindowSummary(id: 0, title: "Doc A", isMinimized: false),
        AppWindowSummary(id: 2, title: "Doc B", isMinimized: true),
    ]

    func test_newArc_startsWithoutWindows() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc())
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_updateActiveArcWindows_updatesMatchingArc() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
    }

    func test_updateActiveArcWindows_ignoresStaleSlotOrBundle() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.windows, [])
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.other.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_updateActiveArcWindows_ignoredWithoutArc() {
        let state = HaloState()
        state.phase = .idle
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
    }

    func test_hideArc_clearsWindows_andReshowStartsEmpty() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        state.hideArc()
        XCTAssertNil(state.activeArc)
        // A late fetch for the closed arc must not resurrect it.
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
        state.showArc(makeArc(slot: 3))
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_arcWindowSelection_forwardsToStateCallback() {
        let state = HaloState()
        state.phase = .idle
        var received: [(Int, String)] = []
        state.onSelectArcWindow = { received.append(($0, $1)) }
        state.showArc(makeArc(slot: 3))
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(received.map(\.0), [2])
        XCTAssertEqual(received.map(\.1), ["com.test.app"])
    }

    // MARK: - Async fullscreen state

    func test_updateActiveArcFullscreen_updatesMatchingArc() {
        let state = HaloState()
        state.phase = .idle
        var received: [Int] = []
        state.onSelectArcWindow = { id, _ in received.append(id) }
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        // Windows and the capsule callback survive the rebuild.
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(received, [2])
    }

    func test_updateActiveArcFullscreen_ignoresMismatchedBundleID() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcFullscreen(true, forBundleID: "com.other.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_updateActiveArcFullscreen_ignoresMismatchedSlotIndex() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_updateActiveArcFullscreen_ignoredWhenArcHidden() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.hideArc()
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
    }

    func test_activeArcEquality_ignoresSelectionCallback() {
        var withCallback = makeArc()
        withCallback.onSelectWindow = { _, _ in }
        XCTAssertEqual(withCallback, makeArc())
        withCallback.windows = twoWindows
        XCTAssertNotEqual(withCallback, makeArc())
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
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 5), 70)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 6), 102)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 1), 48)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees, 48)
    }

    func test_arcSpan_keepsNominalOnDefaultWheel_widensOnSmallestWheel() {
        // Single-ring arc radius = haloDiameter / 2 * 0.84 + 80.
        let smallest: CGFloat = 280 / 2 * 0.84 + 80   // 197.6
        let standard: CGFloat = 380 / 2 * 0.84 + 80   // 239.6
        for count in 4...6 {
            XCTAssertEqual(
                ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: standard),
                ActionArcGeometry.arcSpanDegrees(forChipCount: count)
            )
        }
        // On the smallest 280pt wheel, 4-chip and 5-chip arcs widen past their
        // nominal spans to preserve `minChipSpacing` (66pt) label/badge clearance;
        // 6-chip already exceeds 66pt chord at 102° and widens further on tighter radii.
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 4, radius: smallest), 48)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 5, radius: smallest), 70)
        XCTAssertGreaterThanOrEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 6, radius: smallest), 102)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 6, radius: 180), 102)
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
                        ActionArcGeometry.minChipSpacing,
                        "r=\(radius) count=\(count) pair=\(i)"
                    )
                }
                // Fan stays centred on the slot bearing.
                XCTAssertEqual((angles.first! + angles.last!) / 2, .pi / 2, accuracy: 1e-9)
            }
        }
    }

    func test_sixChipArc_atThreeOClock_clearsLabelPillAndNextDigitBadge() {
        // Pin global haloDiameter to the default 380pt so host user defaults
        // cannot make this geometry test flaky.
        let savedDiameter = AppPreferences.shared.haloDiameter
        AppPreferences.shared.haloDiameter = 380
        defer { AppPreferences.shared.haloDiameter = savedDiameter }

        // 3 o'clock (slotIndex == 2 on 8-slot wheel): chips stack vertically,
        // so chip i's bottom pill label sits directly above chip i+1's top-left
        // digit badge. Verify both 5-chip and 6-chip arcs keep >= 64pt vertical
        // centre-to-centre gap and zero label/digit-badge overlap.
        let chipD = ActionArcGeometry.chipDiameter
        let labelOffsetFromCenter = chipD / 2 + 11 // matches ActionArcView.chipForegroundItem
        let labelHalfHeight: CGFloat = 9           // 11pt semibold + 2pt vertical padding ≈ 18pt tall
        let labelHalfWidth: CGFloat = 59           // maxWidth 104 + 7pt horizontal padding each side
        let badgeOffset = chipD * 0.36
        let badgeRadius: CGFloat = 6.5             // 13×13pt digit badge

        for chipCount in [5, 6] {
            let centers = (0..<chipCount).map {
                ActionArcGeometry.chipCenter(
                    chipIndex: $0,
                    slotIndex: 2,
                    sectorCount: 8,
                    chipCount: chipCount
                )
            }
            for i in 0..<(chipCount - 1) {
                let upper = centers[i]
                let lower = centers[i + 1]
                let verticalGap = upper.y - lower.y
                let context = "chipCount=\(chipCount) pair=\(i)->\(i + 1)"
                XCTAssertGreaterThanOrEqual(verticalGap, 64, context)

                // y-up coordinates: upper chip's pill label bottom vs lower chip's digit badge top.
                let labelPill = CGRect(
                    x: upper.x - labelHalfWidth,
                    y: upper.y - (labelOffsetFromCenter + labelHalfHeight),
                    width: labelHalfWidth * 2,
                    height: labelHalfHeight * 2
                )
                let nextDigitBadge = CGRect(
                    x: lower.x - badgeOffset - badgeRadius,
                    y: lower.y + badgeOffset - badgeRadius,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )
                XCTAssertGreaterThan(labelPill.minY, nextDigitBadge.maxY, context)
                XCTAssertFalse(Self.rectsOverlap(labelPill, nextDigitBadge), context)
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

    // MARK: - Window capsule shelf

    private static func rectsOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.intersects(b) && !a.intersection(b).isEmpty
    }

    func test_windowShelf_clearsChipsLabelsDiscAndStaysInCanvas() {
        for slotCount in [4, 6, 8, 12, 24, 36] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            let half = layout.totalDiameter / 2
            for slot in 0..<slotCount {
                for windowCount in 2...WindowSwitcher.maxDisplayedWindows {
                    let shelf = ArcWindowShelfLayout.resolve(
                        slotAngle: layout.bearingRadians(forSlot: slot),
                        windowCount: windowCount,
                        canvasDiameter: layout.totalDiameter
                    )
                    let rect = CGRect(
                        x: shelf.center.x - shelf.size.width / 2,
                        y: shelf.center.y - shelf.size.height / 2,
                        width: shelf.size.width,
                        height: shelf.size.height
                    )
                    let context = "slots=\(slotCount) slot=\(slot) windows=\(windowCount)"
                    XCTAssertTrue(
                        CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half).contains(rect),
                        context
                    )
                    let inner = shelf.innerCorner
                    XCTAssertGreaterThan(
                        hypot(inner.x, inner.y),
                        layout.visibleOuterRadius + 8,
                        context
                    )
                    for chipCount in 4...6 {
                        for chip in 0..<chipCount {
                            let c = ActionArcGeometry.chipCenter(
                                chipIndex: chip, slotIndex: slot, layout: layout, chipCount: chipCount
                            )
                            // Chip disc plus its pill label and digit badge (y-up).
                            let footprint = ArcWindowShelfLayout.chipFootprint(center: c)
                            XCTAssertFalse(Self.rectsOverlap(rect, footprint), "\(context) chips=\(chipCount) chip=\(chip)")
                        }
                    }
                }
            }
        }
    }

    func test_windowShelf_picksCornerOppositeSlot() {
        let top = ArcWindowShelfLayout.resolve(slotAngle: .pi / 2, windowCount: 3, canvasDiameter: 660)
        XCTAssertEqual(top.cornerY, -1)
        XCTAssertEqual(top.cornerX, 1)
        let bottom = ArcWindowShelfLayout.resolve(slotAngle: -.pi / 2, windowCount: 3, canvasDiameter: 660)
        XCTAssertEqual(bottom.cornerY, 1)
        let upperRight = ArcWindowShelfLayout.resolve(slotAngle: .pi / 4, windowCount: 2, canvasDiameter: 660)
        XCTAssertEqual(upperRight.cornerX, -1)
        XCTAssertEqual(upperRight.cornerY, -1)
        XCTAssertEqual(
            ArcWindowShelfLayout.stackHeight(windowCount: 5),
            5 * ArcWindowShelfLayout.capsuleHeight + 4 * ArcWindowShelfLayout.capsuleSpacing
        )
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
