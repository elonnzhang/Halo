import XCTest
import AppKit
import CoreGraphics
import HaloCore
@testable import HaloUI

/// Regression coverage for the panelScale hit-test bug.
///
/// History: `RadialView.sectorIndex(at:)` was called by DragGesture with
/// `value.location` in the **scaled** view's coord space (because
/// `.gesture` was attached after `.scaleEffect(panelScale)`), but its
/// math used the **unscaled** `totalDiameter` as its frame of reference.
/// Result: with `panelScale = 1.3`, a click on slot 0 (12 o'clock) was
/// hit-tested into slot 1 — visible as the "next slot lights up briefly"
/// flash, and silently commits the wrong app.
///
/// The fix introduces `RadialGeometry.sectorIndex(forGestureLocation:…)`
/// which divides the gesture location by `panelScale` before running
/// the unscaled geometry math. These tests pin the divide in place.
final class RadialGeometryHitTestTests: XCTestCase {

    private let totalDiameter: CGFloat = 580   // matches HaloUI.Geometry.totalDiameter @ default
    private let inner: CGFloat = 56            // deadzoneDiameter / 2
    private let outer: CGFloat = 220           // haloDiameter / 2

    // Click at 12 o'clock under panelScale = 1.0: should hit slot 0.
    func test_topCenterClick_atScaleOne_hitsSlotZero() {
        // Slot 0 icon center is at (centerX, centerY - iconRadius).
        // With default iconRadius ~ 134 and totalDiameter = 580,
        // icon-relative position in scaled view at scale=1 is (290, 156).
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: CGPoint(x: 290, y: 156),
            panelScale: 1.0,
            totalDiameter: totalDiameter,
            sectorCount: 8,
            innerRadius: inner,
            outerRadius: outer
        )
        XCTAssertEqual(idx, 0)
    }

    // Same click target at panelScale = 1.3: the visible icon has moved
    // out (now at ~(377, 203) in scaled view coords). Hit-test must
    // STILL return slot 0 — otherwise we have the original bug back.
    func test_topCenterClick_atScale1_3_stillHitsSlotZero() {
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: CGPoint(x: 290 * 1.3, y: 156 * 1.3),
            panelScale: 1.3,
            totalDiameter: totalDiameter,
            sectorCount: 8,
            innerRadius: inner,
            outerRadius: outer
        )
        XCTAssertEqual(idx, 0)
    }

    // Center of the scaled view (where the hub lives) returns nil.
    // Pre-fix this returned a sector for any panelScale > 1.0 because
    // the click position fell outside innerRadius in the unscaled math.
    func test_centerClick_atScale1_3_returnsNilForHub() {
        let centerScaled = totalDiameter * 1.3 / 2
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: CGPoint(x: centerScaled, y: centerScaled),
            panelScale: 1.3,
            totalDiameter: totalDiameter,
            sectorCount: 8,
            innerRadius: inner,
            outerRadius: outer
        )
        XCTAssertNil(idx)
    }

    // Slot 4 (6 o'clock) at scale = 1.5 — slot order verifies the
    // helper isn't mirroring or swapping axes.
    func test_bottomCenterClick_atScale1_5_hitsSlot4() {
        // Below the center: y = centerY + iconRadius ~ 290 + 134 = 424.
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: CGPoint(x: 290 * 1.5, y: 424 * 1.5),
            panelScale: 1.5,
            totalDiameter: totalDiameter,
            sectorCount: 8,
            innerRadius: inner,
            outerRadius: outer
        )
        XCTAssertEqual(idx, 4)
    }

    // panelScale = 0 (degenerate) clamps to the small positive epsilon
    // and doesn't divide by zero.
    func test_zeroPanelScale_doesNotCrash() {
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: CGPoint(x: 100, y: 100),
            panelScale: 0,
            totalDiameter: totalDiameter,
            sectorCount: 8,
            innerRadius: inner,
            outerRadius: outer
        )
        // Whatever the math computes, the call must return without
        // crashing. The exact result depends on the clamp epsilon —
        // we only care that nothing throws / traps.
        _ = idx
    }

    // MARK: - Shared panel placement & edge anchor (all four edges)

    func test_panelPlacement_fourEdges_clampsDiscAndComputesEdgeAnchor() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 860) // 40pt dock, maxY = 900
        let panelSize: CGFloat = 720
        let discSize: CGFloat = 440

        let centered = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.midX, y: visible.midY),
            in: visible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(centered.edgeAnchor, .none)
        XCTAssertEqual(centered.center.x, visible.midX, accuracy: 0.01)
        XCTAssertEqual(centered.center.y, visible.midY, accuracy: 0.01)

        // Top edge
        let top = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.midX, y: visible.maxY - 10),
            in: visible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(top.edgeAnchor, .top)
        XCTAssertEqual(top.center.y + discSize / 2, visible.maxY, accuracy: 0.01)

        // Bottom edge
        let bottom = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.midX, y: visible.minY + 10),
            in: visible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(bottom.edgeAnchor, .bottom)
        XCTAssertEqual(bottom.center.y - discSize / 2, visible.minY, accuracy: 0.01)

        // Left edge
        let left = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.minX + 10, y: visible.midY),
            in: visible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(left.edgeAnchor, .none)
        XCTAssertEqual(left.center.x - discSize / 2, visible.minX, accuracy: 0.01)

        // Right edge
        let right = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.maxX - 10, y: visible.midY),
            in: visible,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(right.edgeAnchor, .none)
        XCTAssertEqual(right.center.x + discSize / 2, visible.maxX, accuracy: 0.01)
    }

    func test_panelPlacement_scaleChangesNearEdges_syncEdgeAnchorAndClamp() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let basePanel: CGFloat = 720
        let baseDisc: CGFloat = 440

        // Near top edge: small theme fits below top edge (.none); growing to 1.25 flips to .top.
        let nearTop = CGPoint(x: 720, y: 615) // at 0.75: maxY = 615 + 270 = 885 < 896
        let smallTop = RadialPanelFrame.placement(
            forAnchor: nearTop,
            in: visible,
            panelSize: basePanel * 0.75,
            discSize: baseDisc * 0.75
        )
        XCTAssertEqual(smallTop.edgeAnchor, .none)

        let largeTop = RadialPanelFrame.placement(
            forAnchor: smallTop.center,
            in: visible,
            panelSize: basePanel * 1.25,
            discSize: baseDisc * 1.25
        )
        XCTAssertEqual(largeTop.edgeAnchor, .top)
        XCTAssertLessThanOrEqual(largeTop.center.y + (baseDisc * 1.25) / 2, visible.maxY + 0.01)

        // Shrinking back to 0.75 drops below top tolerance and flips edgeAnchor back to .none.
        let shrunkTop = RadialPanelFrame.placement(
            forAnchor: largeTop.center,
            in: visible,
            panelSize: basePanel * 0.75,
            discSize: baseDisc * 0.75
        )
        XCTAssertEqual(shrunkTop.edgeAnchor, .none)

        // Near bottom edge: small theme is .none; growing to 1.25 flips to .bottom.
        let nearBottom = CGPoint(x: 720, y: 285) // at 0.75: minY = 285 - 270 = 15 > 4
        let smallBottom = RadialPanelFrame.placement(
            forAnchor: nearBottom,
            in: visible,
            panelSize: basePanel * 0.75,
            discSize: baseDisc * 0.75
        )
        XCTAssertEqual(smallBottom.edgeAnchor, .none)

        let largeBottom = RadialPanelFrame.placement(
            forAnchor: smallBottom.center,
            in: visible,
            panelSize: basePanel * 1.25,
            discSize: baseDisc * 1.25
        )
        XCTAssertEqual(largeBottom.edgeAnchor, .bottom)
        XCTAssertGreaterThanOrEqual(largeBottom.center.y - (baseDisc * 1.25) / 2, visible.minY - 0.01)

        // Near left & right edges: growing to 1.25 keeps enlarged disc inside visible bounds.
        let smallLeft = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: 170, y: 450),
            in: visible,
            panelSize: basePanel * 0.75,
            discSize: baseDisc * 0.75
        )
        let largeLeft = RadialPanelFrame.placement(
            forAnchor: smallLeft.center,
            in: visible,
            panelSize: basePanel * 1.25,
            discSize: baseDisc * 1.25
        )
        XCTAssertGreaterThanOrEqual(largeLeft.center.x - (baseDisc * 1.25) / 2, visible.minX - 0.01)

        let smallRight = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: visible.maxX - 170, y: 450),
            in: visible,
            panelSize: basePanel * 0.75,
            discSize: baseDisc * 0.75
        )
        let largeRight = RadialPanelFrame.placement(
            forAnchor: smallRight.center,
            in: visible,
            panelSize: basePanel * 1.25,
            discSize: baseDisc * 1.25
        )
        XCTAssertLessThanOrEqual(largeRight.center.x + (baseDisc * 1.25) / 2, visible.maxX + 0.01)
    }

    func test_centeredPointAndStripCorridor_alignAcrossScalesAndAnchors() {
        let visibleOuter: CGFloat = 185
        for scale in [CGFloat(0.75), 1.0, 1.25, 1.5] {
            let side = totalDiameter * scale
            let panelFrame = CGRect(x: 200, y: 120, width: side, height: side)

            // Center maps to (0, 0) → hub deadzone returns nil.
            let centerPoint = RadialGeometry.centeredPoint(
                forScreenCursor: CGPoint(x: panelFrame.midX, y: panelFrame.midY),
                inPanelFrame: panelFrame,
                wheelScale: scale
            )
            XCTAssertEqual(centerPoint.x, 0, accuracy: 0.001)
            XCTAssertEqual(centerPoint.y, 0, accuracy: 0.001)
            XCTAssertNil(
                RadialGeometry.sectorIndex(
                    for: centerPoint,
                    sectorCount: 8,
                    innerRadius: inner,
                    outerRadius: outer
                )
            )

            // 12 o'clock and 6 o'clock map to slots 0 and 4.
            let topCursor = CGPoint(x: panelFrame.midX, y: panelFrame.midY + 134 * scale)
            let bottomCursor = CGPoint(x: panelFrame.midX, y: panelFrame.midY - 134 * scale)
            XCTAssertEqual(
                RadialGeometry.sectorIndex(
                    for: RadialGeometry.centeredPoint(
                        forScreenCursor: topCursor,
                        inPanelFrame: panelFrame,
                        wheelScale: scale
                    ),
                    sectorCount: 8,
                    innerRadius: inner,
                    outerRadius: outer
                ),
                0
            )
            XCTAssertEqual(
                RadialGeometry.sectorIndex(
                    for: RadialGeometry.centeredPoint(
                        forScreenCursor: bottomCursor,
                        inPanelFrame: panelFrame,
                        wheelScale: scale
                    ),
                    sectorCount: 8,
                    innerRadius: inner,
                    outerRadius: outer
                ),
                4
            )
        }

        // Strip corridor follows edgeAnchor and only applies with >= 2 profiles.
        let aboveRim = CGPoint(x: 0, y: visibleOuter + 12)
        let belowRim = CGPoint(x: 0, y: -(visibleOuter + 12))
        XCTAssertTrue(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: aboveRim, edgeAnchor: .none, visibleOuterRadius: visibleOuter, profileCount: 2
        ))
        XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: belowRim, edgeAnchor: .none, visibleOuterRadius: visibleOuter, profileCount: 2
        ))
        XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: aboveRim, edgeAnchor: .top, visibleOuterRadius: visibleOuter, profileCount: 2
        ))
        XCTAssertTrue(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: belowRim, edgeAnchor: .top, visibleOuterRadius: visibleOuter, profileCount: 2
        ))
        XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: aboveRim, edgeAnchor: .none, visibleOuterRadius: visibleOuter, profileCount: 1
        ))
    }

    // MARK: - HaloWindow runtime artwork, ALL resume & lifecycle regressions

    @MainActor
    private func makeVisibleWindow(
        anchor: CGPoint,
        artwork: StudioArtwork = StudioArtwork(),
        screen: NSScreen
    ) -> (HaloState, HaloWindow) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let state = HaloState()
        state.slotCount = 8
        state.artwork = artwork
        state.profilePills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "Default", tint: nil),
            ProfilePill(id: UUID(), name: "Studio", tint: nil),
        ]
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0

        let window = HaloWindow(state: state)
        let scale = state.wheelScale
        let placement = RadialPanelFrame.placement(
            forAnchor: anchor,
            in: screen.visibleFrame,
            panelSize: HaloUI.Geometry.totalDiameter * scale,
            discSize: HaloUI.Geometry.haloDiameter * scale
        )
        window.panel.setFrame(placement.frame, display: false)
        state.edgeAnchor = placement.edgeAnchor
        state.center = placement.center
        window.panel.orderFrontRegardless()
        addTeardownBlock { window.dismiss(animated: false) }
        return (state, window)
    }

    @MainActor
    func test_haloWindow_setArtworkScaleChange_syncsEdgeAnchorAndPreservesSelectionAndArc() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame

        var smallTheme = StudioTheme()
        smallTheme.scale = 0.75
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * smallTheme.scale))
        let smallHalfPanel = HaloUI.Geometry.totalDiameter * smallScale / 2
        // Anchor just far enough below top edge that small theme has .none,
        // while growing to scale 1.25 pushes frame.maxY past visible.maxY - 4 (.top).
        let nearTopAnchor = CGPoint(x: visible.midX, y: visible.maxY - smallHalfPanel - 16)
        let (state, window) = makeVisibleWindow(
            anchor: nearTopAnchor,
            artwork: StudioArtwork(theme: smallTheme),
            screen: screen
        )
        XCTAssertEqual(state.edgeAnchor, .none)

        // Seed keyboard-owned selection and an active Action Arc; live artwork
        // changes must not drop either.
        state.advanceSelection(by: 1)
        let selectedSlot = try XCTUnwrap(state.currentHoverSlot)
        let activeArc = ActiveArc(
            slotIndex: selectedSlot,
            bundleID: "com.apple.Safari",
            appName: "Safari",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )
        state.showArc(activeArc)
        state.arcHoverChip = 1

        var largeTheme = StudioTheme()
        largeTheme.scale = 1.25
        largeTheme.backdrop = .pond
        let expectedLargeScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * largeTheme.scale))
        let updatesBeforeGrow = window.panelFrameUpdateCount
        window.setArtwork(StudioArtwork(theme: largeTheme))

        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeGrow + 1)
        XCTAssertEqual(window.panel.frame.width, HaloUI.Geometry.totalDiameter * expectedLargeScale, accuracy: 1.0)
        XCTAssertEqual(state.edgeAnchor, .top)
        XCTAssertEqual(state.center.x, window.panel.frame.midX, accuracy: 1.0)
        XCTAssertEqual(state.center.y, window.panel.frame.midY, accuracy: 1.0)
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertEqual(state.currentHoverSlot, selectedSlot)
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.activeArc, activeArc)
        XCTAssertEqual(state.arcHoverChip, 1)

        // Same-scale theme edit must NOT redundantly move/resize the panel.
        var sameScaleTheme = largeTheme
        sameScaleTheme.color = "#EF98B5"
        let updatesBeforeSameScale = window.panelFrameUpdateCount
        window.setArtwork(StudioArtwork(theme: sameScaleTheme))
        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeSameScale)
        XCTAssertEqual(state.currentHoverSlot, selectedSlot)
        XCTAssertTrue(state.inputOwnsSelection)

        // Switching back to transparent small theme hides backdrop and clears .top if room permits.
        window.setArtwork(StudioArtwork(theme: smallTheme))
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertEqual(window.panel.frame.width, HaloUI.Geometry.totalDiameter * smallScale, accuracy: 1.0)
        let expectedShrinkPlacement = RadialPanelFrame.placement(
            forAnchor: state.center,
            in: visible,
            panelSize: HaloUI.Geometry.totalDiameter * smallScale,
            discSize: HaloUI.Geometry.haloDiameter * smallScale
        )
        XCTAssertEqual(state.edgeAnchor, expectedShrinkPlacement.edgeAnchor)
    }

    @MainActor
    func test_haloWindow_allGridSkipThenResume_reconcilesFrameEdgeAnchorBackdropAndHitTest() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame

        var initialTheme = StudioTheme()
        initialTheme.scale = 0.75
        initialTheme.backdrop = .pond
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * initialTheme.scale))
        let nearTopAnchor = CGPoint(x: visible.midX, y: visible.maxY - (HaloUI.Geometry.totalDiameter * smallScale / 2) - 16)
        let (state, window) = makeVisibleWindow(
            anchor: nearTopAnchor,
            artwork: StudioArtwork(theme: initialTheme),
            screen: screen
        )
        window.setArtwork(StudioArtwork(theme: initialTheme))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertEqual(state.edgeAnchor, .none)

        // Enter ALL grid: backdrop must hide immediately.
        state.isGridMode = true
        window.pauseCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)

        // Artwork with larger scale arrives while ALL is active: must defer panel
        // resize and must NOT show a backdrop behind ALL.
        var largeTheme = StudioTheme()
        largeTheme.scale = 1.25
        largeTheme.backdrop = .night
        let largeScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * largeTheme.scale))
        let frameBeforeAllUpdate = window.panel.frame
        let updatesBeforeAllUpdate = window.panelFrameUpdateCount
        window.setArtwork(StudioArtwork(theme: largeTheme))

        XCTAssertEqual(window.panel.frame, frameBeforeAllUpdate)
        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeAllUpdate)
        XCTAssertFalse(window.isBackdropPresented)

        // Leave ALL back to wheel: resumeCursorTracking reconciles panel size,
        // center, edgeAnchor, and backdrop without re-summoning.
        state.isGridMode = false
        window.resumeCursorTracking()

        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeAllUpdate + 1)
        XCTAssertEqual(window.panel.frame.width, HaloUI.Geometry.totalDiameter * largeScale, accuracy: 1.0)
        XCTAssertEqual(state.edgeAnchor, .top)
        XCTAssertEqual(state.center.x, window.panel.frame.midX, accuracy: 1.0)
        XCTAssertEqual(state.center.y, window.panel.frame.midY, accuracy: 1.0)
        XCTAssertTrue(window.isBackdropPresented)

        // Verify hit-test coordinates match the reconciled panel frame:
        // panel center → hub nil; 12 o'clock icon radius → slot 0; below rim → strip corridor.
        let hubCentered = RadialGeometry.centeredPoint(
            forScreenCursor: CGPoint(x: window.panel.frame.midX, y: window.panel.frame.midY),
            inPanelFrame: window.panel.frame,
            wheelScale: state.wheelScale
        )
        XCTAssertNil(RadialGeometry.sectorIndex(
            for: hubCentered,
            sectorCount: state.slotCount,
            innerRadius: HaloUI.Geometry.deadzoneDiameter / 2,
            outerRadius: HaloUI.Geometry.reachDiameter / 2
        ))

        let topSlotCursor = CGPoint(
            x: window.panel.frame.midX,
            y: window.panel.frame.midY + HaloUI.Geometry.iconRadius * state.wheelScale
        )
        let topCentered = RadialGeometry.centeredPoint(
            forScreenCursor: topSlotCursor,
            inPanelFrame: window.panel.frame,
            wheelScale: state.wheelScale
        )
        XCTAssertEqual(RadialGeometry.sectorIndex(
            for: topCentered,
            sectorCount: state.slotCount,
            innerRadius: HaloUI.Geometry.deadzoneDiameter / 2,
            outerRadius: HaloUI.Geometry.reachDiameter / 2
        ), 0)

        let belowRimCentered = RadialGeometry.centeredPoint(
            forScreenCursor: CGPoint(
                x: window.panel.frame.midX,
                y: window.panel.frame.midY - (HaloUI.Geometry.visibleOuterRadius + 20) * state.wheelScale
            ),
            inPanelFrame: window.panel.frame,
            wheelScale: state.wheelScale
        )
        XCTAssertTrue(RadialGeometry.isInProfileStripCorridor(
            centeredPoint: belowRimCentered,
            edgeAnchor: state.edgeAnchor,
            visibleOuterRadius: HaloUI.Geometry.visibleOuterRadius,
            profileCount: state.profilePills.count
        ))

        // Fast Tab ALL → built-in transparent theme: backdrop must stay hidden on resume.
        state.isGridMode = true
        window.pauseCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        window.setArtwork(StudioArtwork())
        state.isGridMode = false
        window.resumeCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertEqual(
            window.panel.frame.width,
            HaloUI.Geometry.totalDiameter * state.wheelScale,
            accuracy: 1.0
        )

        // Dismiss tears down backdrop, and late artwork delivery while hidden
        // must never re-present a residual backdrop.
        window.dismiss(animated: false)
        XCTAssertFalse(window.isBackdropPresented)
        window.setArtwork(StudioArtwork(theme: largeTheme))
        XCTAssertFalse(window.isBackdropPresented)
    }

    @MainActor
    func test_haloWindow_setArtworkNearBottomLeftRightEdges_keepsDiscClampedAndAnchorSynced() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame

        var smallTheme = StudioTheme()
        smallTheme.scale = 0.75
        var largeTheme = StudioTheme()
        largeTheme.scale = 1.25
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * smallTheme.scale))
        let largeScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale * largeTheme.scale))
        let largeDiscRadius = HaloUI.Geometry.haloDiameter * largeScale / 2
        let smallHalfPanel = HaloUI.Geometry.totalDiameter * smallScale / 2

        // Bottom edge: .none → .bottom on scale up, disc bottom stays >= visible.minY.
        let nearBottom = CGPoint(x: visible.midX, y: visible.minY + smallHalfPanel + 16)
        let (bottomState, bottomWindow) = makeVisibleWindow(
            anchor: nearBottom,
            artwork: StudioArtwork(theme: smallTheme),
            screen: screen
        )
        XCTAssertEqual(bottomState.edgeAnchor, .none)
        bottomWindow.setArtwork(StudioArtwork(theme: largeTheme))
        XCTAssertEqual(bottomState.edgeAnchor, .bottom)
        XCTAssertGreaterThanOrEqual(bottomWindow.panel.frame.midY - largeDiscRadius, visible.minY - 1.0)

        // Left edge: disc left stays >= visible.minX on scale up.
        let nearLeft = CGPoint(x: visible.minX + 10, y: visible.midY)
        let (_, leftWindow) = makeVisibleWindow(
            anchor: nearLeft,
            artwork: StudioArtwork(theme: smallTheme),
            screen: screen
        )
        leftWindow.setArtwork(StudioArtwork(theme: largeTheme))
        XCTAssertGreaterThanOrEqual(leftWindow.panel.frame.midX - largeDiscRadius, visible.minX - 1.0)

        // Right edge: disc right stays <= visible.maxX on scale up.
        let nearRight = CGPoint(x: visible.maxX - 10, y: visible.midY)
        let (_, rightWindow) = makeVisibleWindow(
            anchor: nearRight,
            artwork: StudioArtwork(theme: smallTheme),
            screen: screen
        )
        rightWindow.setArtwork(StudioArtwork(theme: largeTheme))
        XCTAssertLessThanOrEqual(rightWindow.panel.frame.midX + largeDiscRadius, visible.maxX + 1.0)
    }
}
