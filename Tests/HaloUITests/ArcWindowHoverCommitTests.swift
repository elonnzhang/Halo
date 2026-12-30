import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ArcWindowHoverCommitTests: XCTestCase {
    private let bundleID = "com.test.app"

    private func makeArc(slot: Int = 2, windowCount: Int = 0) -> ActiveArc {
        var arc = ActiveArc(
            slotIndex: slot,
            bundleID: bundleID,
            appName: "TestApp",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )
        arc.windows = makeWindows(windowCount)
        return arc
    }

    private func makeWindows(_ count: Int) -> [AppWindowSummary] {
        (0..<count).map {
            AppWindowSummary(id: 100 + $0, title: "Window \($0)", isMinimized: $0 % 2 == 1)
        }
    }

    // MARK: - 1. ArcWindowShelfLayout capsule rects & hit-testing

    func test_arcWindowCapsule_resolvedWidth_validatesFinitePositiveAndRejectsInvalid() {
        XCTAssertEqual(ArcWindowCapsule.resolvedWidth(200), 200)
        XCTAssertEqual(ArcWindowCapsule.resolvedWidth(148), 148)
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(nil))
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(0))
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(-10))
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(.nan))
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(.infinity))
        XCTAssertNil(ArcWindowCapsule.resolvedWidth(-.infinity))
    }

    func test_arcWindowShelfLayout_capsuleRectsAndHitTest_matchAllQuadrantsAndClampedBounds() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let canvasDiameter = layout.totalDiameter
        let half = canvasDiameter / 2

        // Cover all 4 quadrants (slot angles at 12, 3, 6, 9 o'clock and diagonals)
        // plus clamped visible bounds (top-right / bottom-left screen edges).
        let clampedBoundsCases: [CGRect?] = [
            nil,
            // Clipped on right and top edges (y-down canvas coords).
            CGRect(x: -half, y: -half + 140, width: canvasDiameter - 150, height: canvasDiameter - 140),
            // Clipped on left and bottom edges (y-down canvas coords).
            CGRect(x: -half + 150, y: -half, width: canvasDiameter - 150, height: canvasDiameter - 140),
        ]

        for visibleBounds in clampedBoundsCases {
            for slot in 0..<8 {
                let slotAngle = layout.bearingRadians(forSlot: slot)
                let chipCenters = (0..<4).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: 4
                    )
                }
                // Including count > maxDisplayedWindows (7 -> capped at 5).
                for windowCount in [2, 3, 5, 7] {
                    let displayed = min(windowCount, WindowSwitcher.maxDisplayedWindows)
                    let shelf = ArcWindowShelfLayout.resolve(
                        slotAngle: slotAngle,
                        windowCount: displayed,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: visibleBounds,
                        discRadius: layout.visibleOuterRadius,
                        chipCenters: chipCenters
                    )
                    let rects = ArcWindowShelfLayout.capsuleRects(for: shelf, windowCount: windowCount)
                    let context = "slot=\(slot) count=\(windowCount) bounds=\(String(describing: visibleBounds))"

                    XCTAssertEqual(rects.count, displayed, context)
                    // Capsule 0 is at the top of the shelf (maxY == shelf.frame.maxY),
                    // and the last capsule ends at the bottom (minY == shelf.frame.minY).
                    XCTAssertEqual(rects.first!.maxY, shelf.frame.maxY, accuracy: 0.001, context)
                    XCTAssertEqual(rects.last!.minY, shelf.frame.minY, accuracy: 0.001, context)

                    for (index, rect) in rects.enumerated() {
                        XCTAssertEqual(rect.width, shelf.size.width, accuracy: 0.001, context)
                        XCTAssertEqual(
                            ArcWindowCapsule.resolvedWidth(shelf.size.width),
                            rect.width,
                            "\(context) capsule=\(index)"
                        )
                        XCTAssertEqual(rect.height, ArcWindowShelfLayout.capsuleHeight, accuracy: 0.001, context)
                        let hit = ArcWindowShelfLayout.windowIndex(
                            forCenteredPoint: CGPoint(x: rect.midX, y: rect.midY),
                            slotAngle: slotAngle,
                            windowCount: windowCount,
                            canvasDiameter: canvasDiameter,
                            visibleBounds: visibleBounds,
                            discRadius: layout.visibleOuterRadius,
                            chipCenters: chipCenters
                        )
                        XCTAssertEqual(hit, index, "\(context) capsule=\(index)")

                        // Gap between adjacent capsules must not hit either capsule.
                        if index + 1 < rects.count {
                            let nextRect = rects[index + 1]
                            XCTAssertEqual(
                                rect.minY - nextRect.maxY,
                                ArcWindowShelfLayout.capsuleSpacing,
                                accuracy: 0.001,
                                context
                            )
                            let gapPoint = CGPoint(x: rect.midX, y: (rect.minY + nextRect.maxY) / 2)
                            XCTAssertNil(
                                ArcWindowShelfLayout.windowIndex(
                                    forCenteredPoint: gapPoint,
                                    slotAngle: slotAngle,
                                    windowCount: windowCount,
                                    canvasDiameter: canvasDiameter,
                                    visibleBounds: visibleBounds,
                                    discRadius: layout.visibleOuterRadius,
                                    chipCenters: chipCenters
                                ),
                                "\(context) gap=\(index)"
                            )
                        }
                    }

                    // Outside the shelf (e.g., wheel centre or beyond outer edge) returns nil.
                    XCTAssertNil(
                        ArcWindowShelfLayout.windowIndex(
                            forCenteredPoint: .zero,
                            slotAngle: slotAngle,
                            windowCount: windowCount,
                            canvasDiameter: canvasDiameter,
                            visibleBounds: visibleBounds,
                            discRadius: layout.visibleOuterRadius,
                            chipCenters: chipCenters
                        ),
                        context
                    )
                }
            }
        }

        // Fewer than 2 windows and non-finite coordinates always return nil.
        for count in [0, 1] {
            XCTAssertNil(
                ArcWindowShelfLayout.windowIndex(
                    forCenteredPoint: CGPoint(x: 200, y: -200),
                    slotAngle: .pi / 2,
                    windowCount: count,
                    canvasDiameter: canvasDiameter
                )
            )
        }
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 0),
            CGPoint(x: 0, y: CGFloat.infinity),
            CGPoint(x: -CGFloat.infinity, y: 0),
        ] {
            XCTAssertNil(
                ArcWindowShelfLayout.windowIndex(
                    forCenteredPoint: badPoint,
                    slotAngle: .pi / 2,
                    windowCount: 3,
                    canvasDiameter: canvasDiameter
                )
            )
        }
    }

    func test_arcWindowShelfLayout_windowIndex_hitsInclusiveEdgesAndRejectsJustOutside() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let canvasDiameter = layout.totalDiameter
        let half = canvasDiameter / 2

        let boundsCases: [(label: String, bounds: CGRect?)] = [
            ("unclipped", nil),
            (
                "topRightClipped",
                CGRect(x: -half, y: -half + 140, width: canvasDiameter - 150, height: canvasDiameter - 140)
            ),
            (
                "bottomLeftClipped",
                CGRect(x: -half + 150, y: -half, width: canvasDiameter - 150, height: canvasDiameter - 140)
            ),
        ]

        for boundsCase in boundsCases {
            for slot in [0, 2, 4, 6] {
                let slotAngle = layout.bearingRadians(forSlot: slot)
                let chipCenters = (0..<4).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: slot,
                        layout: layout,
                        chipCount: 4
                    )
                }

                for windowCount in 2...5 {
                    let shelf = ArcWindowShelfLayout.resolve(
                        slotAngle: slotAngle,
                        windowCount: windowCount,
                        canvasDiameter: canvasDiameter,
                        visibleBounds: boundsCase.bounds,
                        discRadius: layout.visibleOuterRadius,
                        chipCenters: chipCenters
                    )
                    let rects = ArcWindowShelfLayout.capsuleRects(for: shelf, windowCount: windowCount)
                    let context = "bounds=\(boundsCase.label) slot=\(slot) count=\(windowCount)"
                    XCTAssertEqual(rects.count, windowCount, context)

                    for (index, rect) in rects.enumerated() {
                        // All 4 corners + all 4 edge midpoints (including maxX and maxY) must hit inclusively.
                        let inclusivePoints: [(String, CGPoint)] = [
                            ("minX,minY", CGPoint(x: rect.minX, y: rect.minY)),
                            ("maxX,minY", CGPoint(x: rect.maxX, y: rect.minY)),
                            ("minX,maxY", CGPoint(x: rect.minX, y: rect.maxY)),
                            ("maxX,maxY", CGPoint(x: rect.maxX, y: rect.maxY)),
                            ("minX,midY", CGPoint(x: rect.minX, y: rect.midY)),
                            ("maxX,midY", CGPoint(x: rect.maxX, y: rect.midY)),
                            ("midX,minY", CGPoint(x: rect.midX, y: rect.minY)),
                            ("midX,maxY", CGPoint(x: rect.midX, y: rect.maxY)),
                        ]
                        for (edgeLabel, pt) in inclusivePoints {
                            let hit = ArcWindowShelfLayout.windowIndex(
                                forCenteredPoint: pt,
                                slotAngle: slotAngle,
                                windowCount: windowCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: boundsCase.bounds,
                                discRadius: layout.visibleOuterRadius,
                                chipCenters: chipCenters
                            )
                            XCTAssertEqual(hit, index, "\(context) capsule=\(index) edge=\(edgeLabel)")
                        }

                        // 0.01 pt outside any edge must return nil.
                        let epsilon: CGFloat = 0.01
                        let outsidePoints: [(String, CGPoint)] = [
                            ("left", CGPoint(x: rect.minX - epsilon, y: rect.midY)),
                            ("right", CGPoint(x: rect.maxX + epsilon, y: rect.midY)),
                            ("bottom", CGPoint(x: rect.midX, y: rect.minY - epsilon)),
                            ("top", CGPoint(x: rect.midX, y: rect.maxY + epsilon)),
                            ("topRightOutside", CGPoint(x: rect.maxX + epsilon, y: rect.maxY + epsilon)),
                        ]
                        for (outLabel, pt) in outsidePoints {
                            let hit = ArcWindowShelfLayout.windowIndex(
                                forCenteredPoint: pt,
                                slotAngle: slotAngle,
                                windowCount: windowCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: boundsCase.bounds,
                                discRadius: layout.visibleOuterRadius,
                                chipCenters: chipCenters
                            )
                            XCTAssertNil(hit, "\(context) capsule=\(index) outside=\(outLabel)")
                        }

                        // Points inside the capsuleSpacing gap between adjacent capsules must return nil.
                        if index + 1 < rects.count {
                            let nextRect = rects[index + 1]
                            let gapPoints = [
                                CGPoint(x: rect.midX, y: rect.minY - epsilon),
                                CGPoint(x: rect.midX, y: (rect.minY + nextRect.maxY) / 2),
                                CGPoint(x: rect.midX, y: nextRect.maxY + epsilon),
                            ]
                            for gapPt in gapPoints {
                                let hit = ArcWindowShelfLayout.windowIndex(
                                    forCenteredPoint: gapPt,
                                    slotAngle: slotAngle,
                                    windowCount: windowCount,
                                    canvasDiameter: canvasDiameter,
                                    visibleBounds: boundsCase.bounds,
                                    discRadius: layout.visibleOuterRadius,
                                    chipCenters: chipCenters
                                )
                                XCTAssertNil(hit, "\(context) gap between \(index) and \(index + 1)")
                            }
                        }
                    }

                    // Non-finite points always return nil.
                    let nonFinitePoints = [
                        CGPoint(x: .nan, y: rects[0].midY),
                        CGPoint(x: rects[0].midX, y: .nan),
                        CGPoint(x: .infinity, y: rects[0].midY),
                        CGPoint(x: rects[0].midX, y: -.infinity),
                    ]
                    for badPt in nonFinitePoints {
                        XCTAssertNil(
                            ArcWindowShelfLayout.windowIndex(
                                forCenteredPoint: badPt,
                                slotAngle: slotAngle,
                                windowCount: windowCount,
                                canvasDiameter: canvasDiameter,
                                visibleBounds: boundsCase.bounds,
                                discRadius: layout.visibleOuterRadius,
                                chipCenters: chipCenters
                            ),
                            "\(context) nonFinite=\(badPt)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 2. HaloState pointer hover, keyboard focus, and chip mutual exclusion

    func test_haloState_updateArcPointer_setsAndClearsArcHoverWindowIndex_mutuallyExclusiveWithChipAndKeyboard() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        state.updateActiveArcWindows(makeWindows(3), forBundleID: bundleID, slotIndex: 2)

        // Hovering a window capsule sets `arcHoverWindowIndex`, `activeArcWindowIndex`, and `selectedArcWindow`.
        state.updateArcPointer(chip: nil, windowIndex: 1, pointerMoved: true)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 1)
        XCTAssertEqual(state.activeArcWindowIndex, 1)
        XCTAssertEqual(state.selectedArcWindow?.id, 101)

        // Moving onto a chip clears `arcHoverWindowIndex` (strict mutual exclusion).
        state.updateArcPointer(chip: 2, windowIndex: 1, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.activeArcWindowIndex)
        XCTAssertNil(state.selectedArcWindow)

        // Moving back onto a window capsule clears `arcHoverChip`.
        state.updateArcPointer(chip: nil, windowIndex: 0, pointerMoved: true)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcHoverWindowIndex, 0)
        XCTAssertEqual(state.selectedArcWindow?.id, 100)

        // Stepping keyboard window selection clears `arcHoverWindowIndex` and takes ownership.
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertEqual(state.activeArcWindowIndex, 2)
        XCTAssertEqual(state.selectedArcWindow?.id, 102)

        // Parked cursor (`pointerMoved == false`) must preserve keyboard focus and ignore pointer window/chip.
        state.updateArcPointer(chip: nil, windowIndex: 0, pointerMoved: false)
        XCTAssertEqual(state.arcSelectedWindowIndex, 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.selectedArcWindow?.id, 102)

        // Real pointer movement releases keyboard ownership and hands highlight to pointer window capsule.
        state.updateArcPointer(chip: nil, windowIndex: 0, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 0)
        XCTAssertEqual(state.selectedArcWindow?.id, 100)

        // Out-of-bounds window index or clearing off-target clears `arcHoverWindowIndex`.
        state.updateArcPointer(chip: nil, windowIndex: 9, pointerMoved: true)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.selectedArcWindow)

        state.updateArcPointer(chip: nil, windowIndex: -1, pointerMoved: true)
        XCTAssertNil(state.arcHoverWindowIndex)

        // Direct property mutual exclusion: setting `arcHoverWindowIndex` clears chip & keyboard.
        state.arcHoverChip = 1
        state.arcHoverWindowIndex = 2
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 2)

        state.arcSelectedWindowIndex = 1
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)

        // Lifecycle cleanup: `hideArc` and `showArc` and `advanceSelection` clear `arcHoverWindowIndex`.
        state.arcHoverWindowIndex = 1
        state.showArc(makeArc(slot: 3))
        XCTAssertNil(state.arcHoverWindowIndex)

        state.updateActiveArcWindows(makeWindows(3), forBundleID: bundleID, slotIndex: 3)
        state.arcHoverWindowIndex = 2
        state.hideArc()
        XCTAssertNil(state.arcHoverWindowIndex)
    }

    // MARK: - 3. HaloState window list reconciliation for hovered window

    func test_haloState_updateActiveArcWindows_reconcilesHoveredWindowByIDAndClearsWhenClosed() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        let initial = makeWindows(4) // ids: 100, 101, 102, 103
        state.updateActiveArcWindows(initial, forBundleID: bundleID, slotIndex: 2)

        // Pointer hovers window id 101 (index 1).
        state.updateArcPointer(chip: nil, windowIndex: 1, pointerMoved: true)
        XCTAssertEqual(state.arcHoverWindowIndex, 1)
        XCTAssertEqual(state.selectedArcWindow?.id, 101)

        // Reorder windows: id 101 moves from index 1 -> index 3; pointer hover follows without promoting to keyboard.
        let reordered = [initial[2], initial[0], initial[3], initial[1]]
        state.updateActiveArcWindows(reordered, forBundleID: bundleID, slotIndex: 2)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.arcHoverWindowIndex, 3)
        XCTAssertEqual(state.selectedArcWindow?.id, 101)

        // Hovered window closes (id 101 removed, 3 other windows remain) -> clears `arcHoverWindowIndex`.
        let withoutHovered = [initial[2], initial[0], initial[3]]
        state.updateActiveArcWindows(withoutHovered, forBundleID: bundleID, slotIndex: 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.selectedArcWindow)

        // Hover another window (index 0, id 102), then drop window count below 2 -> clears `arcHoverWindowIndex`.
        state.updateArcPointer(chip: nil, windowIndex: 0, pointerMoved: true)
        XCTAssertEqual(state.arcHoverWindowIndex, 0)
        state.updateActiveArcWindows([initial[2]], forBundleID: bundleID, slotIndex: 2)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    // MARK: - 4. RadialView drag/click hover & commit for window capsules

    func test_radialView_gestureChangedAndEnded_commitsHoveredArcWindow() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        let windows = makeWindows(3) // ids 100, 101, 102
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 2)

        var selectedWindows: [(Int, String)] = []
        var commitCount = 0
        state.onSelectArcWindow = { id, bid in selectedWindows.append((id, bid)) }
        state.onCommit = { commitCount += 1 }

        // Verify coordinate round-trip from SwiftUI gesture location -> `RadialView.arcWindowIndex`.
        let layout = RadialGeometry.liveRingLayout(slotCount: state.slotCount)
        let canvasDiameter = layout.totalDiameter
        let scale: CGFloat = 1.0
        let arc = state.activeArc!
        let chipCenters = (0..<arc.chips.count).map {
            ActionArcGeometry.chipCenter(
                chipIndex: $0,
                slotIndex: arc.slotIndex,
                layout: layout,
                chipCount: arc.chips.count
            )
        }
        let shelf = ArcWindowShelfLayout.resolve(
            slotAngle: layout.bearingRadians(forSlot: arc.slotIndex),
            windowCount: windows.count,
            canvasDiameter: canvasDiameter,
            visibleBounds: nil,
            discRadius: layout.visibleOuterRadius,
            chipCenters: chipCenters
        )
        let rects = ArcWindowShelfLayout.capsuleRects(for: shelf, windowCount: windows.count)
        let targetCentered = CGPoint(x: rects[1].midX, y: rects[1].midY)
        // Convert centered y-up -> SwiftUI y-down gesture location.
        let gestureLocation = CGPoint(
            x: (targetCentered.x + canvasDiameter / 2) * scale,
            y: (canvasDiameter / 2 - targetCentered.y) * scale
        )
        XCTAssertEqual(
            RadialView.arcWindowIndex(
                atGestureLocation: gestureLocation,
                for: arc,
                layout: layout,
                panelScale: scale,
                canvasDiameter: canvasDiameter
            ),
            1
        )

        // Dragging onto a window capsule updates `arcHoverWindowIndex` without changing slot phase.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in 1 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(state.arcHoverWindowIndex, 1)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertTrue(selectedWindows.isEmpty)

        // Releasing over a window capsule commits that window via `onSelectArcWindow` (not slot commit).
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in 1 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(selectedWindows.count, 1)
        XCTAssertEqual(selectedWindows.first?.0, 101)
        XCTAssertEqual(selectedWindows.first?.1, bundleID)
        XCTAssertEqual(commitCount, 0)

        // Chip hit takes priority over window hit if both callbacks return non-nil.
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in 0 },
            arcWindowIndex: { _ in 2 },
            sectorIndex: { 6 }
        )
        XCTAssertEqual(commitCount, 1)
        XCTAssertEqual(state.arcHoverChip, 0)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(selectedWindows.count, 1)

        // Dragging off both chip and window onto a slot clears stale `arcHoverWindowIndex` and activates slot.
        state.arcHoverWindowIndex = 2
        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in nil },
            arcWindowIndex: { _ in nil },
            sectorIndex: { 5 }
        )
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.phase, .previewing(5))
        XCTAssertEqual(commitCount, 2)
    }
}
