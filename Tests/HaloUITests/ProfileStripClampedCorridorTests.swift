import XCTest
import AppKit
import CoreGraphics
import HaloCore
@testable import HaloUI

final class ProfileStripClampedCorridorTests: XCTestCase {
    private let baseDiscDiameter: CGFloat = 380
    private let baseTotalDiameter: CGFloat = 580
    private let baseDeadzoneRadius: CGFloat = 56
    private let baseIconSize: CGFloat = 48
    private let baseIconRadius: CGFloat = 380 * 0.285

    private func makeThreeRingLayout() -> RadialRingLayout {
        RadialGeometry.ringLayout(
            slotCount: 24,
            baseDiscDiameter: baseDiscDiameter,
            baseTotalDiameter: baseTotalDiameter,
            deadzoneRadius: baseDeadzoneRadius,
            baseIconSize: baseIconSize,
            baseIconRadius: baseIconRadius
        )
    }

    private func makeSingleRingLayout() -> RadialRingLayout {
        RadialGeometry.ringLayout(
            slotCount: 8,
            baseDiscDiameter: baseDiscDiameter,
            baseTotalDiameter: baseTotalDiameter,
            deadzoneRadius: baseDeadzoneRadius,
            baseIconSize: baseIconSize,
            baseIconRadius: baseIconRadius
        )
    }

    func test_unclampedOrNilVisibleBounds_matchesBaseCorridorRadius() {
        let single = makeSingleRingLayout()
        let threeRing = makeThreeRingLayout()

        for (wheel, envelope) in [(single, single), (single, threeRing), (threeRing, threeRing)] {
            let base = RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: wheel.visibleOuterRadius,
                envelopeVisibleOuterRadius: envelope.visibleOuterRadius
            )
            let fullVisible = CGRect(
                x: -envelope.totalDiameter / 2,
                y: -envelope.totalDiameter / 2,
                width: envelope.totalDiameter,
                height: envelope.totalDiameter
            )
            for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
                XCTAssertEqual(
                    RadialGeometry.profileStripCorridorRadius(
                        wheelVisibleOuterRadius: wheel.visibleOuterRadius,
                        envelopeVisibleOuterRadius: envelope.visibleOuterRadius,
                        canvasDiameter: envelope.totalDiameter,
                        edgeAnchor: anchor,
                        visibleBounds: nil,
                        deadzoneRadius: wheel.deadzoneRadius
                    ),
                    base,
                    accuracy: 1e-6,
                    "nil visibleBounds should match base for anchor=\(anchor)"
                )
                XCTAssertEqual(
                    RadialGeometry.profileStripCorridorRadius(
                        wheelVisibleOuterRadius: wheel.visibleOuterRadius,
                        envelopeVisibleOuterRadius: envelope.visibleOuterRadius,
                        canvasDiameter: envelope.totalDiameter,
                        edgeAnchor: anchor,
                        visibleBounds: fullVisible,
                        deadzoneRadius: wheel.deadzoneRadius
                    ),
                    base,
                    accuracy: 1e-6,
                    "unclamped visibleBounds should match base for anchor=\(anchor)"
                )
            }
        }
    }

    func test_threeRingWheelAt135xOnMacBookAir_tightensCorridorToClampedStripInnerEdge() {
        let layout = makeThreeRingLayout()
        let canvasDiameter = layout.totalDiameter
        let base = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius
        )

        // 1280x800 MacBook Air (~700pt visible height) at 1.35x panelScale:
        // half visible height in unscaled canvas points = 350 / 1.35 ≈ 259.26pt.
        let visibleHalfHeight = (CGFloat(700) / 2) / CGFloat(1.35)
        let visibleBounds = CGRect(
            x: -canvasDiameter / 2,
            y: -visibleHalfHeight,
            width: canvasDiameter,
            height: visibleHalfHeight * 2
        )

        let padding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: false,
            visibleBounds: visibleBounds
        )
        let expectedInnerRadius = canvasDiameter / 2 - padding - 36
        XCTAssertLessThan(
            expectedInnerRadius,
            base,
            "clamped strip inner edge should enter inside visibleOuterRadius on 1280x800 @ 1.35x"
        )

        for anchor in [SummonEdgeAnchor.none, .bottom] {
            let corridor = RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: anchor,
                visibleBounds: visibleBounds,
                deadzoneRadius: layout.deadzoneRadius
            )
            XCTAssertEqual(corridor, expectedInnerRadius, accuracy: 1e-6, "anchor=\(anchor)")

            // A pointer on the inner half of the clamped strip sits strictly inside
            // `base` yet must now register inside the strip corridor.
            let innerHalfOfStrip = CGPoint(x: 0, y: (expectedInnerRadius + base) / 2)
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: innerHalfOfStrip,
                    edgeAnchor: anchor,
                    visibleOuterRadius: base,
                    profileCount: 3
                ),
                "unclamped base radius missed inner half of strip"
            )
            XCTAssertTrue(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: innerHalfOfStrip,
                    edgeAnchor: anchor,
                    visibleOuterRadius: corridor,
                    profileCount: 3
                ),
                "tightened corridor must cover inner half of strip for anchor=\(anchor)"
            )

            // Just below the strip's inner edge remains normal wheel territory.
            let belowStrip = CGPoint(x: 0, y: expectedInnerRadius - 2)
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: belowStrip,
                    edgeAnchor: anchor,
                    visibleOuterRadius: corridor,
                    profileCount: 3
                ),
                "wheel interior below clamped strip stays interactive for anchor=\(anchor)"
            )
        }
    }

    func test_topEdgeAnchorClampedBottomStrip_tightensNegativeYCorridor() {
        let layout = makeThreeRingLayout()
        let canvasDiameter = layout.totalDiameter
        let base = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius
        )

        // Bottom overhang pushes the bottom-anchored strip (.top edge anchor)
        // inward toward the wheel centre while leaving the top side unclamped.
        let bottomOverhang: CGFloat = 150
        let visibleBounds = CGRect(
            x: -canvasDiameter / 2,
            y: -canvasDiameter / 2,
            width: canvasDiameter,
            height: canvasDiameter - bottomOverhang
        )

        let bottomPadding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: true,
            visibleBounds: visibleBounds
        )
        let expectedInnerRadius = canvasDiameter / 2 - bottomPadding - 36
        XCTAssertLessThan(expectedInnerRadius, base)

        let corridor = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius,
            canvasDiameter: canvasDiameter,
            edgeAnchor: .top,
            visibleBounds: visibleBounds,
            deadzoneRadius: layout.deadzoneRadius
        )
        XCTAssertEqual(corridor, expectedInnerRadius, accuracy: 1e-6)

        // Negative-Y corridor captures the clamped bottom strip's inner half.
        let clampedBottomStripPoint = CGPoint(x: 0, y: -((expectedInnerRadius + base) / 2))
        XCTAssertTrue(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: clampedBottomStripPoint,
                edgeAnchor: .top,
                visibleOuterRadius: corridor,
                profileCount: 2
            )
        )
        // Above the bottom strip's inner edge remains normal wheel territory.
        let aboveBottomStrip = CGPoint(x: 0, y: -(expectedInnerRadius - 2))
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: aboveBottomStrip,
                edgeAnchor: .top,
                visibleOuterRadius: corridor,
                profileCount: 2
            )
        )
        // Positive-Y side is untouched when strip is placed below (.top anchor).
        let topSidePoint = CGPoint(x: 0, y: (expectedInnerRadius + base) / 2)
        XCTAssertFalse(
            RadialGeometry.isInProfileStripCorridor(
                centeredPoint: topSidePoint,
                edgeAnchor: .top,
                visibleOuterRadius: corridor,
                profileCount: 2
            )
        )
    }

    func test_extremeClampNeverInvadesDeadzoneAndNonFiniteInputsFallBack() {
        let layout = makeThreeRingLayout()
        let canvasDiameter = layout.totalDiameter
        let base = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius
        )

        // Extreme tiny viewport near the centre pushes stripInnerRadius below deadzoneRadius.
        let tinyVisible = CGRect(x: -canvasDiameter / 2, y: -20, width: canvasDiameter, height: 40)
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            let corridor = RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: anchor,
                visibleBounds: tinyVisible,
                deadzoneRadius: layout.deadzoneRadius
            )
            XCTAssertTrue(corridor.isFinite)
            XCTAssertEqual(corridor, layout.deadzoneRadius, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(corridor, layout.deadzoneRadius)
            XCTAssertLessThanOrEqual(corridor, base)
        }

        // Degenerate / empty / non-finite visibleBounds fall back cleanly to `base`.
        let badRects: [CGRect] = [
            .null,
            .zero,
            .infinite,
            CGRect(x: -100, y: -100, width: 0, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: 0),
            CGRect(x: -100, y: -100, width: 200, height: -40),
            CGRect(x: CGFloat.nan, y: -100, width: 200, height: 200),
            CGRect(x: -100, y: CGFloat.nan, width: 200, height: 200),
            CGRect(x: -100, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: -100, y: -100, width: 200, height: CGFloat.infinity),
        ]
        for rect in badRects {
            for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
                let corridor = RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: layout.visibleOuterRadius,
                    envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                    canvasDiameter: canvasDiameter,
                    edgeAnchor: anchor,
                    visibleBounds: rect,
                    deadzoneRadius: layout.deadzoneRadius
                )
                XCTAssertEqual(corridor, base, accuracy: 1e-6, "rect=\(rect) anchor=\(anchor)")
            }
        }

        // Invalid scalar parameters fall back cleanly to `base` and remain finite.
        let clampedVisible = CGRect(x: -canvasDiameter / 2, y: -200, width: canvasDiameter, height: 400)
        XCTAssertEqual(
            RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: .nan,
                edgeAnchor: .none,
                visibleBounds: clampedVisible,
                deadzoneRadius: layout.deadzoneRadius
            ),
            base,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: 0,
                edgeAnchor: .none,
                visibleBounds: clampedVisible,
                deadzoneRadius: layout.deadzoneRadius
            ),
            base,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: .none,
                visibleBounds: clampedVisible,
                deadzoneRadius: layout.deadzoneRadius,
                stripHeight: 0
            ),
            base,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: .none,
                visibleBounds: clampedVisible,
                deadzoneRadius: layout.deadzoneRadius,
                basePadding: .nan
            ),
            base,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: .none,
                visibleBounds: clampedVisible,
                deadzoneRadius: layout.deadzoneRadius,
                edgeMargin: -4
            ),
            base,
            accuracy: 1e-6
        )
        // Non-finite deadzoneRadius sanitizes to 0 and still returns a finite tightened corridor.
        let withNanDeadzone = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius,
            canvasDiameter: canvasDiameter,
            edgeAnchor: .none,
            visibleBounds: tinyVisible,
            deadzoneRadius: .nan
        )
        XCTAssertTrue(withNanDeadzone.isFinite)
        XCTAssertGreaterThanOrEqual(withNanDeadzone, 0)
        XCTAssertLessThanOrEqual(withNanDeadzone, base)

        // Synthetic deadzoneRadius > base must never exceed `base` and stays non-negative & finite.
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            let deadzoneAboveBase = RadialGeometry.profileStripCorridorRadius(
                wheelVisibleOuterRadius: layout.visibleOuterRadius,
                envelopeVisibleOuterRadius: layout.visibleOuterRadius,
                canvasDiameter: canvasDiameter,
                edgeAnchor: anchor,
                visibleBounds: tinyVisible,
                deadzoneRadius: base + 80
            )
            XCTAssertTrue(deadzoneAboveBase.isFinite)
            XCTAssertGreaterThanOrEqual(deadzoneAboveBase, 0)
            XCTAssertLessThanOrEqual(deadzoneAboveBase, base)
            XCTAssertEqual(deadzoneAboveBase, base, accuracy: 1e-6, "anchor=\(anchor)")
        }
    }

    @MainActor
    func test_activeArcDisablesClampedProfileStripCorridor_soOuterSlotRemainsInteractive() throws {
        let layout = makeThreeRingLayout()
        let canvasDiameter = layout.totalDiameter
        let base = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius
        )
        let visibleHalfHeight = (CGFloat(700) / 2) / CGFloat(1.35)
        let visibleBounds = CGRect(
            x: -canvasDiameter / 2,
            y: -visibleHalfHeight,
            width: canvasDiameter,
            height: visibleHalfHeight * 2
        )
        let tightened = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: layout.visibleOuterRadius,
            envelopeVisibleOuterRadius: layout.visibleOuterRadius,
            canvasDiameter: canvasDiameter,
            edgeAnchor: .none,
            visibleBounds: visibleBounds,
            deadzoneRadius: layout.deadzoneRadius
        )
        XCTAssertLessThan(tightened, base)

        // Pure geometry check: while an Action Arc is active, ProfileTabBar is
        // hidden and its tightened corridor never intercepts points on either side.
        let innerHalfPoint = CGPoint(x: 0, y: (tightened + base) / 2)
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            let probe = anchor == .top ? CGPoint(x: 0, y: -innerHalfPoint.y) : innerHalfPoint
            XCTAssertTrue(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: probe,
                    edgeAnchor: anchor,
                    visibleOuterRadius: tightened,
                    profileCount: 3,
                    hasActiveArc: false
                ),
                "without activeArc, tightened corridor captures clamped strip for anchor=\(anchor)"
            )
            XCTAssertFalse(
                RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: probe,
                    edgeAnchor: anchor,
                    visibleOuterRadius: tightened,
                    profileCount: 3,
                    hasActiveArc: true
                ),
                "with activeArc, hidden ProfileTabBar must not carve a deadzone for anchor=\(anchor)"
            )
        }

        // End-to-end HaloWindow.updateHover check on a 3-ring wheel with clamped visibleCanvasBounds.
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let prefs = AppPreferences.shared
        let previous = (prefs.haloDiameter, prefs.iconSize, prefs.iconRadius, prefs.panelScale)
        defer {
            prefs.haloDiameter = previous.0
            prefs.iconSize = previous.1
            prefs.iconRadius = previous.2
            prefs.panelScale = previous.3
        }
        prefs.haloDiameter = baseDiscDiameter
        prefs.iconSize = baseIconSize
        prefs.iconRadius = baseIconRadius
        prefs.panelScale = 1.35

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.profilePills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "Default", tint: nil),
            ProfilePill(id: UUID(), name: "Work", tint: nil),
        ]
        state.activeProfileID = state.profilePills[1].id
        state.slotCount = 24
        state.layoutEnvelopeSlotCount = 24
        state.phase = .idle
        state.edgeAnchor = .none

        let liveLayout = RadialGeometry.liveRingLayout(slotCount: 24)
        let liveHalfH = (CGFloat(700) / 2) / state.wheelScale
        let liveVisible = CGRect(
            x: -liveLayout.totalDiameter / 2,
            y: -liveHalfH,
            width: liveLayout.totalDiameter,
            height: liveHalfH * 2
        )
        state.visibleCanvasBounds = liveVisible

        let liveTightened = RadialGeometry.profileStripCorridorRadius(
            wheelVisibleOuterRadius: liveLayout.visibleOuterRadius,
            envelopeVisibleOuterRadius: liveLayout.visibleOuterRadius,
            canvasDiameter: liveLayout.totalDiameter,
            edgeAnchor: .none,
            visibleBounds: liveVisible,
            deadzoneRadius: liveLayout.deadzoneRadius
        )
        XCTAssertLessThan(liveTightened, liveLayout.visibleOuterRadius)

        let window = HaloWindow(state: state)
        let side = liveLayout.totalDiameter * state.wheelScale
        let frame = NSRect(x: 200, y: 120, width: side, height: side)
        window.panel.setFrame(frame, display: false)
        window.panel.orderFrontRegardless()
        addTeardownBlock { window.panel.orderOut(nil) }

        let probeOffsetY = (liveTightened + liveLayout.visibleOuterRadius) / 2
        let probeScreenPoint = CGPoint(
            x: frame.midX,
            y: frame.midY + probeOffsetY * state.wheelScale
        )
        let expectedOuterTopSlot = try XCTUnwrap(
            liveLayout.sectorIndex(
                for: CGPoint(x: 0, y: probeOffsetY),
                outerReachRadius: liveLayout.visibleOuterRadius
            )
        )

        // Without an active arc, the clamped strip corridor wins -> hover stays .idle.
        window.updateHover(forScreenCursor: probeScreenPoint)
        XCTAssertEqual(state.phase, .idle)

        // With an active arc open on an unrelated slot (3 o'clock inner ring),
        // ProfileTabBar is hidden, so the same point inside visibleOuterRadius
        // must hover the visible 12 o'clock outer-ring slot instead of deadzoning.
        state.showArc(ActiveArc(
            slotIndex: 2,
            bundleID: "com.test.rightslot",
            appName: "RightSlot",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: true
        ))
        window.updateHover(forScreenCursor: probeScreenPoint)
        XCTAssertEqual(state.phase, .hovering(expectedOuterTopSlot))
    }
}
