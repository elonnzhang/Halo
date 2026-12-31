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

    // Single-slot SectorShape renders a seamless circle without a 6 o'clock gap notch.
    func test_sectorShape_singleSlot_containsSixOClockWithoutNotch() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let path = SectorShape(index: 0, sectorCount: 1, gapDegrees: 1.4).path(in: rect)
        XCTAssertTrue(path.contains(CGPoint(x: 100, y: 195)), "6 o'clock must be inside a 1-slot circle")
        XCTAssertTrue(path.contains(CGPoint(x: 100, y: 5)), "12 o'clock must be inside a 1-slot circle")
        XCTAssertTrue(path.contains(CGPoint(x: 100, y: 100)), "center must be inside a 1-slot circle")
        XCTAssertFalse(path.contains(CGPoint(x: 5, y: 5)), "corner must stay outside the circle")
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
    func test_haloWindow_setArtworkDoesNotChangeWheelScaleOrResizePanel_andPanelScaleChangeSyncsEdgeAnchor() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame
        let savedPanelScale = AppPreferences.shared.panelScale
        addTeardownBlock { AppPreferences.shared.panelScale = savedPanelScale }

        AppPreferences.shared.panelScale = 0.80
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale))
        let smallHalfPanel = HaloUI.Geometry.totalDiameter * smallScale / 2
        let nearTopAnchor = CGPoint(x: visible.midX, y: visible.maxY - smallHalfPanel - 16)
        let (state, window) = makeVisibleWindow(
            anchor: nearTopAnchor,
            artwork: StudioArtwork(),
            screen: screen
        )
        XCTAssertEqual(state.edgeAnchor, .none)

        // Seed keyboard-owned selection and an active Action Arc; live artwork
        // changes must not drop either or resize the panel even if a saved theme
        // carries a non-1.0 `scale`.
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

        var themed = StudioTheme()
        themed.scale = 1.25
        themed.backdrop = .pond
        let frameBeforeTheme = window.panel.frame
        let updatesBeforeTheme = window.panelFrameUpdateCount
        window.setArtwork(StudioArtwork(theme: themed))

        XCTAssertEqual(state.wheelScale, smallScale, accuracy: 0.0001)
        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeTheme)
        XCTAssertEqual(window.panel.frame, frameBeforeTheme)
        XCTAssertEqual(state.edgeAnchor, .none)
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertEqual(state.currentHoverSlot, selectedSlot)
        XCTAssertTrue(state.inputOwnsSelection)
        XCTAssertEqual(state.activeArc, activeArc)
        XCTAssertEqual(state.arcHoverChip, 1)

        // Global Panel size change (Settings → Appearance) resizes the panel and updates edgeAnchor.
        AppPreferences.shared.panelScale = 1.25
        let expectedLargeScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale))
        window.setArtwork(StudioArtwork(theme: themed))
        XCTAssertEqual(window.panelFrameUpdateCount, updatesBeforeTheme + 1)
        XCTAssertEqual(window.panel.frame.width, HaloUI.Geometry.totalDiameter * expectedLargeScale, accuracy: 1.0)
        XCTAssertEqual(state.edgeAnchor, .top)
        XCTAssertEqual(state.center.x, window.panel.frame.midX, accuracy: 1.0)
        XCTAssertEqual(state.center.y, window.panel.frame.midY, accuracy: 1.0)

        // Switching back to transparent built-in theme hides backdrop without resizing panel.
        window.setArtwork(StudioArtwork())
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertEqual(window.panel.frame.width, HaloUI.Geometry.totalDiameter * expectedLargeScale, accuracy: 1.0)
    }

    @MainActor
    func test_haloWindow_allGridSkipThenResume_reconcilesFrameEdgeAnchorBackdropAndHitTest() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame
        let savedPanelScale = AppPreferences.shared.panelScale
        addTeardownBlock { AppPreferences.shared.panelScale = savedPanelScale }

        AppPreferences.shared.panelScale = 0.80
        var initialTheme = StudioTheme()
        initialTheme.backdrop = .pond
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale))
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

        // Panel scale + artwork change arrive while ALL is active: must defer panel
        // resize and must NOT show a backdrop behind ALL.
        AppPreferences.shared.panelScale = 1.25
        var nightTheme = StudioTheme()
        nightTheme.backdrop = .night
        let largeScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale))
        let frameBeforeAllUpdate = window.panel.frame
        let updatesBeforeAllUpdate = window.panelFrameUpdateCount
        window.setArtwork(StudioArtwork(theme: nightTheme))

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

        // Verify hit-test coordinates match the reconciled panel frame.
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
        window.setArtwork(StudioArtwork(theme: nightTheme))
        XCTAssertFalse(window.isBackdropPresented)
    }

    @MainActor
    func test_haloWindow_setArtworkNearBottomLeftRightEdges_keepsDiscClampedAndAnchorSynced() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame
        let savedPanelScale = AppPreferences.shared.panelScale
        addTeardownBlock { AppPreferences.shared.panelScale = savedPanelScale }

        AppPreferences.shared.panelScale = 0.80
        let smallScale = min(1.5, max(0.65, HaloUI.Geometry.panelScale))
        let largeScale: CGFloat = 1.25
        let largeDiscRadius = HaloUI.Geometry.haloDiameter * largeScale / 2
        let smallHalfPanel = HaloUI.Geometry.totalDiameter * smallScale / 2

        // Bottom edge: .none → .bottom on global panelScale up, disc bottom stays >= visible.minY.
        let nearBottom = CGPoint(x: visible.midX, y: visible.minY + smallHalfPanel + 16)
        let (bottomState, bottomWindow) = makeVisibleWindow(
            anchor: nearBottom,
            artwork: StudioArtwork(),
            screen: screen
        )
        XCTAssertEqual(bottomState.edgeAnchor, .none)
        AppPreferences.shared.panelScale = largeScale
        bottomWindow.setArtwork(StudioArtwork())
        XCTAssertEqual(bottomState.edgeAnchor, .bottom)
        XCTAssertGreaterThanOrEqual(bottomWindow.panel.frame.midY - largeDiscRadius, visible.minY - 1.0)

        // Left edge: disc left stays >= visible.minX on scale up.
        AppPreferences.shared.panelScale = smallScale
        let nearLeft = CGPoint(x: visible.minX + 10, y: visible.midY)
        let (_, leftWindow) = makeVisibleWindow(
            anchor: nearLeft,
            artwork: StudioArtwork(),
            screen: screen
        )
        AppPreferences.shared.panelScale = largeScale
        leftWindow.setArtwork(StudioArtwork())
        XCTAssertGreaterThanOrEqual(leftWindow.panel.frame.midX - largeDiscRadius, visible.minX - 1.0)

        // Right edge: disc right stays <= visible.maxX on scale up.
        AppPreferences.shared.panelScale = smallScale
        let nearRight = CGPoint(x: visible.maxX - 10, y: visible.midY)
        let (_, rightWindow) = makeVisibleWindow(
            anchor: nearRight,
            artwork: StudioArtwork(),
            screen: screen
        )
        AppPreferences.shared.panelScale = largeScale
        rightWindow.setArtwork(StudioArtwork())
        XCTAssertLessThanOrEqual(rightWindow.panel.frame.midX + largeDiscRadius, visible.maxX + 1.0)
    }

    @MainActor
    func test_haloWindow_activeSummon_preservesTabStripSideAndSizeAcrossThemedProfileSwitch() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let visible = screen.visibleFrame

        let state = HaloState()
        state.slotCount = 6
        state.profilePills = [
            ProfilePill(id: UUID(), name: "日常", tint: nil),
            ProfilePill(id: UUID(), name: "开发", tint: nil),
        ]
        let window = HaloWindow(state: state)
        addTeardownBlock { window.dismiss(animated: false) }

        let baseHalf = HaloUI.Geometry.totalDiameter * HaloUI.Geometry.panelScale / 2
        let nearTop = CGPoint(x: visible.midX, y: visible.maxY - baseHalf - 12)
        window.summon(at: nearTop)
        let initialFrame = window.panel.frame
        let initialEdge = state.edgeAnchor

        var themed = StudioTheme()
        themed.shape = .leaf
        themed.backdrop = .blur
        themed.scale = 1.25
        window.setArtwork(StudioArtwork(theme: themed))

        // Theme must never alter panel size or flip the tab strip side.
        XCTAssertEqual(window.panel.frame, initialFrame)
        XCTAssertEqual(state.edgeAnchor, initialEdge)

        window.setArtwork(StudioArtwork())
        XCTAssertEqual(window.panel.frame, initialFrame)
        XCTAssertEqual(state.edgeAnchor, initialEdge)
    }

    // MARK: - Action Arc 2.0: 4–6 chips on single- and multi-ring wheels

    @MainActor
    func test_actionArc_fourToSixChips_hitTestMatchesRenderOnSingleAndMultiRing() {
        for n in [8, 12, 18, 36] {
            let layout = RadialGeometry.liveRingLayout(slotCount: n)
            let radius = ActionArcGeometry.arcRadius(for: layout)
            let probeSlots = layout.rings.flatMap { ring -> [Int] in
                ring.count > 1 ? [ring.startIndex, ring.endIndex - 1] : [ring.startIndex]
            }
            for slot in probeSlots {
                for count in 4...6 {
                    let centers = (0..<count).map {
                        ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, layout: layout, chipCount: count)
                    }
                    for (idx, center) in centers.enumerated() {
                        let context = "n=\(n) slot=\(slot) count=\(count) chip=\(idx)"
                        XCTAssertEqual(hypot(center.x, center.y), radius, accuracy: 0.001, context)
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(forCenteredPoint: center, slotIndex: slot, layout: layout, chipCount: count),
                            idx,
                            context
                        )
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(forCenteredPoint: center, slotIndex: slot, sectorCount: n, chipCount: count),
                            idx,
                            context
                        )
                        for other in centers.indices where other != idx {
                            let distance = hypot(center.x - centers[other].x, center.y - centers[other].y)
                            XCTAssertGreaterThan(distance, ActionArcGeometry.minChipSpacing, context)
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func test_actionArc_sixChips_outsideHitRadiusReturnsNil() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let radius = ActionArcGeometry.arcRadius(for: layout)
        let hitR = ActionArcGeometry.chipDiameter / 2 + ActionArcGeometry.hitPadding
        // Directly opposite the anchored slot: far from every chip.
        let opposite = CGPoint(x: 0, y: -radius)
        XCTAssertNil(ActionArcGeometry.chipIndex(forCenteredPoint: opposite, slotIndex: 0, layout: layout, chipCount: 6))
        // Radially just past the hit radius of the first chip.
        let first = ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, layout: layout, chipCount: 6)
        let scale = (radius + hitR + 1) / radius
        let beyond = CGPoint(x: first.x * scale, y: first.y * scale)
        XCTAssertNil(ActionArcGeometry.chipIndex(forCenteredPoint: beyond, slotIndex: 0, layout: layout, chipCount: 6))
    }

    // MARK: - Exhaustive 1...36 multi-ring layout & hit-test round-trip invariants

    @MainActor
    func test_liveRingLayout_allSlotCounts1To36_stayWithinCompactScreenCapAndRoundTripHitTest() throws {
        for slotCount in 1...WheelSlotResolver.maxDynamicSlotCount {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            XCTAssertLessThanOrEqual(
                layout.totalDiameter,
                RadialGeometry.maxLiveTotalDiameter + 0.01,
                "slotCount=\(slotCount) exceeded compact-display totalDiameter cap"
            )
            XCTAssertEqual(layout.rings.map(\.count).reduce(0, +), slotCount)

            // Adjacent concentric rings must never overlap radially.
            for (innerRing, outerRing) in zip(layout.rings, layout.rings.dropFirst()) {
                XCTAssertLessThanOrEqual(
                    innerRing.outerRadius,
                    outerRing.innerRadius + 0.01,
                    "slotCount=\(slotCount) concentric rings overlapped"
                )
            }

            // Every slot's icon center must hit-test back to that exact slot index.
            for slot in 0..<slotCount {
                let ring = try XCTUnwrap(layout.ring(forSlot: slot))
                let localIndex = try XCTUnwrap(layout.localIndex(forSlot: slot))
                let center = RadialGeometry.center(
                    of: localIndex,
                    sectorCount: ring.count,
                    radius: ring.iconRadius
                )
                let hit = layout.sectorIndex(for: center, outerReachRadius: layout.reachRadius)
                XCTAssertEqual(hit, slot, "slotCount=\(slotCount) slot=\(slot) failed icon-center round-trip")
            }
        }
    }

    // MARK: - Non-finite & degenerate input hardening

    @MainActor
    func test_sectorIndex_nonFiniteInputs_returnNilOnSingleAndMultiRing() {
        let badPoints: [CGPoint] = [
            CGPoint(x: CGFloat.infinity, y: 0),
            CGPoint(x: -CGFloat.infinity, y: 0),
            CGPoint(x: 0, y: CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: 100),
            CGPoint(x: 100, y: CGFloat.nan),
        ]
        for pt in badPoints {
            XCTAssertNil(
                RadialGeometry.sectorIndex(for: pt, sectorCount: 8, innerRadius: inner, outerRadius: outer),
                "finite outerRadius must reject \(pt)"
            )
            XCTAssertNil(
                RadialGeometry.sectorIndex(for: pt, sectorCount: 8, innerRadius: 0, outerRadius: .infinity),
                "infinite outerRadius must reject \(pt)"
            )
        }

        let validPoint = CGPoint(x: 0, y: 120)
        XCTAssertNil(RadialGeometry.sectorIndex(for: validPoint, sectorCount: 8, innerRadius: .nan, outerRadius: outer))
        XCTAssertNil(RadialGeometry.sectorIndex(for: validPoint, sectorCount: 8, innerRadius: .infinity, outerRadius: .infinity))
        XCTAssertNil(RadialGeometry.sectorIndex(for: validPoint, sectorCount: 8, innerRadius: -.infinity, outerRadius: outer))
        XCTAssertNil(RadialGeometry.sectorIndex(for: validPoint, sectorCount: 8, innerRadius: inner, outerRadius: .nan))

        for slotCount in [8, 18] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            for pt in badPoints {
                XCTAssertNil(
                    layout.sectorIndex(for: pt, outerReachRadius: layout.reachRadius),
                    "slotCount=\(slotCount) must reject \(pt)"
                )
            }
            for badReach in [CGFloat.nan, .infinity, -.infinity, -1] {
                XCTAssertNil(
                    layout.sectorIndex(for: validPoint, outerReachRadius: badReach),
                    "slotCount=\(slotCount) must reject outerReachRadius=\(badReach)"
                )
            }
        }
    }

    @MainActor
    func test_gestureLocationAndCenteredPoint_nonFiniteGuards() {
        let validLoc = CGPoint(x: 290, y: 156)
        for badScale in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertNil(RadialGeometry.sectorIndex(
                forGestureLocation: validLoc,
                panelScale: badScale,
                totalDiameter: totalDiameter,
                sectorCount: 8,
                innerRadius: inner,
                outerRadius: outer
            ))
        }
        for badLoc in [CGPoint(x: CGFloat.nan, y: 156), CGPoint(x: 290, y: CGFloat.infinity), CGPoint(x: -CGFloat.infinity, y: 156)] {
            XCTAssertNil(RadialGeometry.sectorIndex(
                forGestureLocation: badLoc,
                panelScale: 1.0,
                totalDiameter: totalDiameter,
                sectorCount: 8,
                innerRadius: inner,
                outerRadius: outer
            ))
        }
        for badDiameter in [CGFloat(0), -100, .nan, .infinity, -.infinity] {
            XCTAssertNil(RadialGeometry.sectorIndex(
                forGestureLocation: validLoc,
                panelScale: 1.0,
                totalDiameter: badDiameter,
                sectorCount: 8,
                innerRadius: inner,
                outerRadius: outer
            ))
        }

        let multiLayout = RadialGeometry.liveRingLayout(slotCount: 18)
        for badScale in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertNil(multiLayout.sectorIndex(
                forGestureLocation: validLoc,
                panelScale: badScale,
                outerReachRadius: multiLayout.reachRadius
            ))
        }
        for badLoc in [CGPoint(x: CGFloat.nan, y: 156), CGPoint(x: CGFloat.infinity, y: 156)] {
            XCTAssertNil(multiLayout.sectorIndex(
                forGestureLocation: badLoc,
                panelScale: 1.0,
                outerReachRadius: multiLayout.reachRadius
            ))
        }
        for badCanvas in [CGFloat(0), -50, .nan, .infinity] {
            XCTAssertNil(multiLayout.sectorIndex(
                forGestureLocation: validLoc,
                panelScale: 1.0,
                outerReachRadius: multiLayout.reachRadius,
                canvasDiameter: badCanvas
            ))
        }
        // Finite non-positive panelScale remains clamped without crashing.
        _ = multiLayout.sectorIndex(forGestureLocation: validLoc, panelScale: 0, outerReachRadius: multiLayout.reachRadius)

        let panel = CGRect(x: 100, y: 200, width: 400, height: 400)
        let cursor = CGPoint(x: panel.midX + 2, y: panel.midY - 3)
        let expected = RadialGeometry.centeredPoint(forScreenCursor: cursor, inPanelFrame: panel, wheelScale: 0.001)
        for badScale in [CGFloat.nan, .infinity, -.infinity] {
            let actual = RadialGeometry.centeredPoint(forScreenCursor: cursor, inPanelFrame: panel, wheelScale: badScale)
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.001)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.001)
        }
    }

    func test_shapes_zeroAndNonFiniteRectsOrParameters_returnEmptyPaths() {
        let badRects: [CGRect] = [
            .zero,
            CGRect(x: 0, y: 0, width: 0, height: 200),
            CGRect(x: 0, y: 0, width: 200, height: 0),
            CGRect(x: 0, y: 0, width: -100, height: 200),
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
            CGRect(x: 0, y: CGFloat.infinity, width: 200, height: 200),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 200),
            CGRect(x: 0, y: 0, width: 200, height: CGFloat.infinity),
        ]
        for rect in badRects {
            XCTAssertTrue(SectorShape(index: 0, sectorCount: 1).path(in: rect).isEmpty, "SectorShape(1) rect=\(rect)")
            XCTAssertTrue(SectorShape(index: 0, sectorCount: 8).path(in: rect).isEmpty, "SectorShape(8) rect=\(rect)")
            XCTAssertTrue(
                AnnularSectorShape(index: 0, sectorCount: 1, innerRadius: 20, outerRadius: 80).path(in: rect).isEmpty,
                "AnnularSectorShape(1) rect=\(rect)"
            )
            XCTAssertTrue(
                AnnularSectorShape(index: 0, sectorCount: 8, innerRadius: 20, outerRadius: 80).path(in: rect).isEmpty,
                "AnnularSectorShape(8) rect=\(rect)"
            )
            XCTAssertTrue(
                SpecularArc(startAngleDegrees: -135, endAngleDegrees: -45).path(in: rect).isEmpty,
                "SpecularArc rect=\(rect)"
            )
        }

        let validRect = CGRect(x: 0, y: 0, width: 200, height: 200)
        XCTAssertTrue(SectorShape(index: 0, sectorCount: 8, gapDegrees: .nan).path(in: validRect).isEmpty)
        XCTAssertTrue(SectorShape(index: 0, sectorCount: 8, gapDegrees: .infinity).path(in: validRect).isEmpty)
        XCTAssertTrue(AnnularSectorShape(index: 0, sectorCount: 8, innerRadius: .nan, outerRadius: 80).path(in: validRect).isEmpty)
        XCTAssertTrue(AnnularSectorShape(index: 0, sectorCount: 8, innerRadius: 20, outerRadius: .infinity).path(in: validRect).isEmpty)
        XCTAssertTrue(AnnularSectorShape(index: 0, sectorCount: 8, innerRadius: 20, outerRadius: 80, gapDegrees: .nan).path(in: validRect).isEmpty)
        XCTAssertTrue(AnnularSectorShape(index: 0, sectorCount: 8, innerRadius: -20, outerRadius: -5).path(in: validRect).isEmpty)
        XCTAssertTrue(SpecularArc(startAngleDegrees: .nan, endAngleDegrees: -45).path(in: validRect).isEmpty)
        XCTAssertTrue(SpecularArc(startAngleDegrees: -135, endAngleDegrees: .infinity).path(in: validRect).isEmpty)
    }

    func test_panelFrame_nonFiniteCursorAndSizes_fallBackCleanly() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 860)
        let panelSize: CGFloat = 720
        let discSize: CGFloat = 440

        let badCursors: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 400),
            CGPoint(x: 400, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 400),
            CGPoint(x: 400, y: -CGFloat.infinity),
        ]
        for cursor in badCursors {
            let rect = RadialPanelFrame.frame(forCursor: cursor, in: visible, panelSize: panelSize, discSize: discSize)
            XCTAssertEqual(rect.midX, visible.midX, accuracy: 0.01, "cursor=\(cursor)")
            XCTAssertEqual(rect.midY, visible.midY, accuracy: 0.01, "cursor=\(cursor)")
            XCTAssertEqual(rect.width, panelSize, accuracy: 0.01)
            XCTAssertEqual(rect.height, panelSize, accuracy: 0.01)
        }

        for (pSize, dSize) in [(CGFloat.nan, discSize), (panelSize, .nan), (.infinity, -10), (-100, .infinity)] {
            let rect = RadialPanelFrame.frame(
                forCursor: CGPoint(x: 500, y: 500),
                in: visible,
                panelSize: pSize,
                discSize: dSize
            )
            XCTAssertTrue(rect.origin.x.isFinite && rect.origin.y.isFinite)
            XCTAssertTrue(rect.width.isFinite && rect.height.isFinite)
            XCTAssertGreaterThanOrEqual(rect.width, 0)
            XCTAssertGreaterThanOrEqual(rect.height, 0)
        }

        let badVisibleFrames: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 1440, height: 860),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 860),
            CGRect(x: 1.2e308, y: 0, width: 1.1e308, height: 860),
        ]
        for badVisible in badVisibleFrames {
            let rect = RadialPanelFrame.frame(
                forCursor: CGPoint(x: 500, y: 500),
                in: badVisible,
                panelSize: panelSize,
                discSize: discSize
            )
            XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: panelSize, height: panelSize), "visible=\(badVisible)")
        }
    }

    func test_panelFrame_singleAxisOverflow_centersOnlyOverflowingAxisAndPreservesCursorOnFittingAxis() {
        let discSize: CGFloat = 570
        let panelSize: CGFloat = 990

        // 1. Short-wide viewport (height 500 < discSize 570; width 1280 fits).
        let shortWide = CGRect(x: 0, y: 40, width: 1280, height: 500)
        let shortInteriorCursor = CGPoint(x: 420, y: 180)
        let shortInterior = RadialPanelFrame.frame(
            forCursor: shortInteriorCursor,
            in: shortWide,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(shortInterior.midX, shortInteriorCursor.x, accuracy: 0.01)
        XCTAssertEqual(shortInterior.midY, shortWide.midY, accuracy: 0.01)
        XCTAssertEqual(shortInterior.size, CGSize(width: panelSize, height: panelSize))

        let shortRightEdgeCursor = CGPoint(x: shortWide.maxX - 10, y: 180)
        let shortRightEdge = RadialPanelFrame.frame(
            forCursor: shortRightEdgeCursor,
            in: shortWide,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(shortRightEdge.midX + discSize / 2, shortWide.maxX, accuracy: 0.01)
        XCTAssertEqual(shortRightEdge.midY, shortWide.midY, accuracy: 0.01)

        // 2. Narrow-tall portrait viewport (width 500 < discSize 570; height 1280 fits).
        let narrowTall = CGRect(x: 100, y: 0, width: 500, height: 1280)
        let portraitInteriorCursor = CGPoint(x: 220, y: 440)
        let portraitInterior = RadialPanelFrame.frame(
            forCursor: portraitInteriorCursor,
            in: narrowTall,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(portraitInterior.midX, narrowTall.midX, accuracy: 0.01)
        XCTAssertEqual(portraitInterior.midY, portraitInteriorCursor.y, accuracy: 0.01)
        XCTAssertEqual(portraitInterior.size, CGSize(width: panelSize, height: panelSize))

        let portraitTopEdgeCursor = CGPoint(x: 220, y: narrowTall.maxY - 10)
        let portraitTopEdge = RadialPanelFrame.frame(
            forCursor: portraitTopEdgeCursor,
            in: narrowTall,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(portraitTopEdge.midX, narrowTall.midX, accuracy: 0.01)
        XCTAssertEqual(portraitTopEdge.midY + discSize / 2, narrowTall.maxY, accuracy: 0.01)

        // 3. Both axes too small (400×400 < discSize 570): centers both X and Y.
        let tiny = CGRect(x: 50, y: 60, width: 400, height: 400)
        let tinyFrame = RadialPanelFrame.frame(
            forCursor: CGPoint(x: 80, y: 430),
            in: tiny,
            panelSize: panelSize,
            discSize: discSize
        )
        XCTAssertEqual(tinyFrame.midX, tiny.midX, accuracy: 0.01)
        XCTAssertEqual(tinyFrame.midY, tiny.midY, accuracy: 0.01)
    }

    func test_isInProfileStripCorridor_nonFiniteInputs_returnFalse() {
        let visibleOuter: CGFloat = 185
        for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
            for pt in [CGPoint(x: CGFloat.nan, y: 300), CGPoint(x: 0, y: CGFloat.nan), CGPoint(x: 0, y: CGFloat.infinity), CGPoint(x: 0, y: -CGFloat.infinity)] {
                XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: pt,
                    edgeAnchor: anchor,
                    visibleOuterRadius: visibleOuter,
                    profileCount: 2
                ))
            }
            for radius in [CGFloat.nan, .infinity, -.infinity] {
                XCTAssertFalse(RadialGeometry.isInProfileStripCorridor(
                    centeredPoint: CGPoint(x: 0, y: 300),
                    edgeAnchor: anchor,
                    visibleOuterRadius: radius,
                    profileCount: 2
                ))
            }
        }
    }

    // MARK: - Inclusive multi-display screen routing

    func test_containsInclusive_acceptsAllEdgesAndRejectsOutsideOrDegenerateInputs() {
        let screen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

        // Interior and all four edges + corners (including maxX / maxY where CGRect.contains is false).
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: 2400, y: 540)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.minX, y: screen.minY)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.maxX, y: screen.minY)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.minX, y: screen.maxY)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.maxX, y: screen.maxY)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: 2400, y: screen.maxY)))
        XCTAssertTrue(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.maxX, y: 540)))

        // Outside by a fraction of a point.
        XCTAssertFalse(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.minX - 0.1, y: 540)))
        XCTAssertFalse(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: screen.maxX + 0.1, y: 540)))
        XCTAssertFalse(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: 2400, y: screen.minY - 0.1)))
        XCTAssertFalse(RadialPanelFrame.containsInclusive(screen, point: CGPoint(x: 2400, y: screen.maxY + 0.1)))

        // Non-finite points.
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 540),
            CGPoint(x: 2400, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 540),
            CGPoint(x: 2400, y: -CGFloat.infinity),
        ] {
            XCTAssertFalse(RadialPanelFrame.containsInclusive(screen, point: badPoint))
        }

        // Degenerate / non-finite / overflow rects.
        let validPoint = CGPoint(x: 100, y: 100)
        let badRects: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: 0, height: 1080),
            CGRect(x: 0, y: 0, width: 1920, height: 0),
            CGRect(x: 200, y: 200, width: -150, height: -150),
            CGRect(x: CGFloat.nan, y: 0, width: 1920, height: 1080),
            CGRect(x: 0, y: CGFloat.infinity, width: 1920, height: 1080),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 1080),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 1080),
        ]
        for badRect in badRects {
            XCTAssertFalse(RadialPanelFrame.containsInclusive(badRect, point: validPoint), "rect=\(badRect)")
        }
    }

    func test_screenIndex_handlesEdgesSharedBordersNearestFallbackAndDegenerateInputs() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondaryRight = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let sideBySide = [primary, secondaryRight]

        // Top and right edges on primary and secondary displays (Tier 2 inclusive).
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: primary.maxY), in: [primary]), 0)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: primary.maxX, y: 450), in: [primary]), 0)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: primary.maxX, y: primary.maxY), in: [primary]), 0)

        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: primary.maxY), in: sideBySide), 0)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 2400, y: secondaryRight.maxY), in: sideBySide), 1)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: secondaryRight.maxX, y: 540), in: sideBySide), 1)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: secondaryRight.maxX, y: secondaryRight.maxY), in: sideBySide), 1)

        // Shared vertical border between side-by-side displays: Tier 1 half-open gives ownership to secondaryRight.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 1440, y: 450), in: sideBySide), 1)

        // Vertically stacked displays: shared horizontal border y == 900 belongs to the upper display (Tier 1).
        let upper = CGRect(x: 0, y: 900, width: 1440, height: 900)
        let stacked = [primary, upper]
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: 900), in: stacked), 1)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: 1800), in: stacked), 1)

        // Slightly out-of-bounds points fall back to nearest screen (Tier 3 clamped squared distance).
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: -5, y: 450), in: sideBySide), 0)
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 3365, y: 540), in: sideBySide), 1)
        // Above primary's top edge (y=900) and left of secondaryRight (x=1440):
        // (1430, 1000) is 10pt from secondaryRight vs 100pt from primary → secondaryRight wins.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 1430, y: 1000), in: sideBySide), 1)
        // (1300, 920) is 20pt from primary vs 140pt from secondaryRight → primary wins.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 1300, y: 920), in: sideBySide), 0)

        // Equidistant out-of-bounds tie-break: lower screen index wins deterministically.
        let leftGapScreen = CGRect(x: -1000, y: 0, width: 900, height: 900)  // maxX = -100
        let rightGapScreen = CGRect(x: 100, y: 0, width: 900, height: 900)   // minX = +100
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: 0, y: 450), in: [leftGapScreen, rightGapScreen]),
            0
        )
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: 0, y: 450), in: [rightGapScreen, leftGapScreen]),
            0
        )

        // Extreme finite coordinates must not overflow distance computation to .infinity.
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: 1e200, y: 0), in: [primary]),
            0
        )
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: -1e200, y: 0), in: [primary]),
            0
        )
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0), in: [primary]),
            0
        )
        let farRight = CGRect(x: 5e199, y: 0, width: 1e199, height: 900)
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: 1e200, y: 0), in: [primary, farRight]),
            1
        )
        XCTAssertEqual(
            RadialPanelFrame.screenIndex(containing: CGPoint(x: -1e200, y: 0), in: [farRight, primary]),
            1
        )

        // Skips invalid rects while preserving original indices.
        XCTAssertEqual(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: 450), in: [.null, .zero, primary]), 2)

        // Empty / all-invalid / non-finite points return nil.
        XCTAssertNil(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: 450), in: []))
        XCTAssertNil(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: 450), in: [.zero, .null, .infinite]))
        XCTAssertNil(RadialPanelFrame.screenIndex(containing: CGPoint(x: CGFloat.nan, y: 450), in: sideBySide))
        XCTAssertNil(RadialPanelFrame.screenIndex(containing: CGPoint(x: CGFloat.infinity, y: 450), in: sideBySide))
        XCTAssertNil(RadialPanelFrame.screenIndex(containing: CGPoint(x: 720, y: -CGFloat.infinity), in: sideBySide))
    }

    // MARK: - Batch 166 / Wave-68: RadialPanelFrame.edgeAnchor degenerate guards & tolerance sanitization

    func test_edgeAnchor_degenerateRectsAndNonFiniteOrNegativeTolerance() {
        let validVisible = CGRect(x: 0, y: 40, width: 1440, height: 860) // minY=40, maxY=900
        let centeredFrame = CGRect(x: 360, y: 200, width: 720, height: 500) // minY=200, maxY=700
        let nearTopFrame = CGRect(x: 360, y: 398, width: 720, height: 500) // maxY=898 (2pt from maxY=900)
        let exactTopFrame = CGRect(x: 360, y: 400, width: 720, height: 500) // maxY=900 (flush)
        let nearBottomFrame = CGRect(x: 360, y: 42, width: 720, height: 500) // minY=42 (2pt from minY=40)
        let exactBottomFrame = CGRect(x: 360, y: 40, width: 720, height: 500) // minY=40 (flush)

        // Invalid visibleFrame rects always return .none.
        let badVisibleFrames: [CGRect] = [
            .null,
            .infinite,
            .zero,
            CGRect(x: 0, y: 0, width: 0, height: 860),
            CGRect(x: 0, y: 0, width: 1440, height: -100),
            CGRect(x: CGFloat.nan, y: 40, width: 1440, height: 860),
            CGRect(x: 0, y: CGFloat.nan, width: 1440, height: 860),
            CGRect(x: 0, y: 40, width: CGFloat.nan, height: 860),
            CGRect(x: 0, y: 40, width: 1440, height: CGFloat.infinity),
            CGRect(x: 0, y: CGFloat.greatestFiniteMagnitude, width: 1440, height: CGFloat.greatestFiniteMagnitude),
        ]
        for badVisible in badVisibleFrames {
            XCTAssertEqual(
                RadialPanelFrame.edgeAnchor(for: exactTopFrame, in: badVisible),
                .none,
                "bad visibleFrame=\(badVisible)"
            )
        }

        // Invalid panel frame rects always return .none.
        let badFrames: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 400, width: 720, height: 500),
            CGRect(x: 360, y: CGFloat.nan, width: 720, height: 500),
            CGRect(x: 360, y: 400, width: CGFloat.nan, height: 500),
            CGRect(x: 360, y: 400, width: 720, height: CGFloat.nan),
            CGRect(x: 360, y: CGFloat.infinity, width: 720, height: 500),
            CGRect(x: 360, y: -CGFloat.infinity, width: 720, height: 500),
            CGRect(x: 360, y: CGFloat.greatestFiniteMagnitude, width: 720, height: CGFloat.greatestFiniteMagnitude),
        ]
        for badFrame in badFrames {
            XCTAssertEqual(
                RadialPanelFrame.edgeAnchor(for: badFrame, in: validVisible),
                .none,
                "bad frame=\(badFrame)"
            )
        }

        // Negative tolerance clamps to 0: 2pt gap is .none, exact flush stays .top / .bottom.
        for negativeTol: CGFloat in [-0.5, -4, -100] {
            XCTAssertEqual(RadialPanelFrame.edgeAnchor(for: nearTopFrame, in: validVisible, tolerance: negativeTol), .none)
            XCTAssertEqual(RadialPanelFrame.edgeAnchor(for: nearBottomFrame, in: validVisible, tolerance: negativeTol), .none)
            XCTAssertEqual(RadialPanelFrame.edgeAnchor(for: exactTopFrame, in: validVisible, tolerance: negativeTol), .top)
            XCTAssertEqual(RadialPanelFrame.edgeAnchor(for: exactBottomFrame, in: validVisible, tolerance: negativeTol), .bottom)
        }

        // Non-finite tolerances (.nan, +.infinity, -.infinity) fall back to edgeAnchorTolerance (4pt).
        for nonFiniteTol: CGFloat in [.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                RadialPanelFrame.edgeAnchor(for: centeredFrame, in: validVisible, tolerance: nonFiniteTol),
                .none,
                "centered frame with tolerance=\(nonFiniteTol)"
            )
            XCTAssertEqual(
                RadialPanelFrame.edgeAnchor(for: nearTopFrame, in: validVisible, tolerance: nonFiniteTol),
                .top,
                "near-top frame with tolerance=\(nonFiniteTol)"
            )
            XCTAssertEqual(
                RadialPanelFrame.edgeAnchor(for: nearBottomFrame, in: validVisible, tolerance: nonFiniteTol),
                .bottom,
                "near-bottom frame with tolerance=\(nonFiniteTol)"
            )
        }
    }

    // MARK: - Batch 419: RadialView gesture validation & AnnularSectorShape inner radius bounds

    @MainActor
    func test_radialView_centeredPoint_invalidAndOverflowInputsReturnZeroAndValidInputsMapAccurately() {
        let validLocation = CGPoint(x: 120, y: 80)

        // Invalid panelScale values return .zero.
        for badScale: CGFloat in [0, -1, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                RadialView.centeredPoint(
                    forGestureLocation: validLocation,
                    panelScale: badScale,
                    canvasDiameter: 580
                ),
                .zero,
                "panelScale=\(badScale) must return .zero"
            )
        }

        // Invalid canvasDiameter values return .zero.
        for badDiameter: CGFloat in [0, -100, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                RadialView.centeredPoint(
                    forGestureLocation: validLocation,
                    panelScale: 1.0,
                    canvasDiameter: badDiameter
                ),
                .zero,
                "canvasDiameter=\(badDiameter) must return .zero"
            )
        }

        // Non-finite location values return .zero.
        for badLoc in [
            CGPoint(x: CGFloat.nan, y: 80),
            CGPoint(x: 120, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 80),
            CGPoint(x: 120, y: -CGFloat.infinity),
        ] {
            XCTAssertEqual(
                RadialView.centeredPoint(
                    forGestureLocation: badLoc,
                    panelScale: 1.0,
                    canvasDiameter: 580
                ),
                .zero,
                "location=\(badLoc) must return .zero"
            )
        }

        // Overflow during division returns .zero instead of ±infinity.
        XCTAssertEqual(
            RadialView.centeredPoint(
                forGestureLocation: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0),
                panelScale: 1e-300,
                canvasDiameter: 580
            ),
            .zero
        )
        XCTAssertEqual(
            RadialView.centeredPoint(
                forGestureLocation: CGPoint(x: 0, y: CGFloat.greatestFiniteMagnitude),
                panelScale: 1e-300,
                canvasDiameter: 580
            ),
            .zero
        )

        // Valid inputs map accurately (y-down top-left → y-up centered).
        let centerPt = RadialView.centeredPoint(
            forGestureLocation: CGPoint(x: 290 * 1.25, y: 290 * 1.25),
            panelScale: 1.25,
            canvasDiameter: 580
        )
        XCTAssertEqual(centerPt.x, 0, accuracy: 0.001)
        XCTAssertEqual(centerPt.y, 0, accuracy: 0.001)

        let topRightPt = RadialView.centeredPoint(
            forGestureLocation: CGPoint(x: 390 * 1.5, y: 140 * 1.5),
            panelScale: 1.5,
            canvasDiameter: 580
        )
        XCTAssertEqual(topRightPt.x, 100, accuracy: 0.001)
        XCTAssertEqual(topRightPt.y, 150, accuracy: 0.001)
    }

    @MainActor
    func test_radialView_arcChipAndWindowIndex_rejectInvalidScaleDiameterAndLocationEvenAtTopLeftCorner() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let badScales: [CGFloat] = [.infinity, -.infinity, 0, -1, .nan]
        let badDiameters: [CGFloat] = [0, -100, .nan, .infinity, -.infinity]
        let badLocations: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 0),
            CGPoint(x: 0, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 0),
            CGPoint(x: 0, y: -CGFloat.infinity),
        ]

        // 1. arcChipIndex: place chip 2 of slot 7 (bearing 135°, top-left diagonal)
        // directly at the top-left corner (-canvasDiameter/2, +canvasDiameter/2).
        let chipArc = ActiveArc(
            slotIndex: 7,
            bundleID: "com.test.app",
            appName: "Test",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom, .emptyCustom],
            appIsFullscreen: false,
            axGranted: true
        )
        let middleChipCenter = ActionArcGeometry.chipCenter(
            chipIndex: 2,
            slotIndex: 7,
            layout: layout,
            chipCount: 5
        )
        XCTAssertEqual(-middleChipCenter.x, middleChipCenter.y, accuracy: 0.01)
        let chipCanvas = 2 * abs(middleChipCenter.x)

        // Confirm a valid gesture at top-left (0, 0) actually hits chip 2.
        XCTAssertEqual(
            RadialView.arcChipIndex(
                atGestureLocation: .zero,
                for: chipArc,
                layout: layout,
                panelScale: 1.0,
                canvasDiameter: chipCanvas
            ),
            2
        )

        // Invalid panelScale (including .infinity / 0 / -1 / .nan) must return nil
        // for both top-left (0, 0) and interior (100, 100) gesture locations.
        for badScale in badScales {
            for loc in [CGPoint.zero, CGPoint(x: 100, y: 100)] {
                XCTAssertNil(
                    RadialView.arcChipIndex(
                        atGestureLocation: loc,
                        for: chipArc,
                        layout: layout,
                        panelScale: badScale,
                        canvasDiameter: chipCanvas
                    ),
                    "arcChipIndex must reject panelScale=\(badScale) loc=\(loc)"
                )
            }
        }
        for badDiameter in badDiameters {
            XCTAssertNil(
                RadialView.arcChipIndex(
                    atGestureLocation: .zero,
                    for: chipArc,
                    layout: layout,
                    panelScale: 1.0,
                    canvasDiameter: badDiameter
                ),
                "arcChipIndex must reject canvasDiameter=\(badDiameter)"
            )
        }
        for badLoc in badLocations {
            XCTAssertNil(
                RadialView.arcChipIndex(
                    atGestureLocation: badLoc,
                    for: chipArc,
                    layout: layout,
                    panelScale: 1.0,
                    canvasDiameter: chipCanvas
                ),
                "arcChipIndex must reject location=\(badLoc)"
            )
        }

        // 2. arcWindowIndex: configure a compact canvas (20pt) where fallback shelf
        // capsule 0 covers (-canvasDiameter/2, +canvasDiameter/2) = (-10, +10).
        var windowArc = chipArc
        windowArc.windows = [
            AppWindowSummary(id: 0, title: "Window One", isMinimized: false),
            AppWindowSummary(id: 1, title: "Window Two", isMinimized: false),
        ]
        let windowCanvas: CGFloat = 20

        // Confirm a valid gesture at top-left (0, 0) actually hits capsule 0.
        XCTAssertEqual(
            RadialView.arcWindowIndex(
                atGestureLocation: .zero,
                for: windowArc,
                layout: layout,
                panelScale: 1.0,
                canvasDiameter: windowCanvas
            ),
            0
        )

        for badScale in badScales {
            for loc in [CGPoint.zero, CGPoint(x: 100, y: 100)] {
                XCTAssertNil(
                    RadialView.arcWindowIndex(
                        atGestureLocation: loc,
                        for: windowArc,
                        layout: layout,
                        panelScale: badScale,
                        canvasDiameter: windowCanvas
                    ),
                    "arcWindowIndex must reject panelScale=\(badScale) loc=\(loc)"
                )
            }
        }
        for badDiameter in badDiameters {
            XCTAssertNil(
                RadialView.arcWindowIndex(
                    atGestureLocation: .zero,
                    for: windowArc,
                    layout: layout,
                    panelScale: 1.0,
                    canvasDiameter: badDiameter
                ),
                "arcWindowIndex must reject canvasDiameter=\(badDiameter)"
            )
        }
        for badLoc in badLocations {
            XCTAssertNil(
                RadialView.arcWindowIndex(
                    atGestureLocation: badLoc,
                    for: windowArc,
                    layout: layout,
                    panelScale: 1.0,
                    canvasDiameter: windowCanvas
                ),
                "arcWindowIndex must reject location=\(badLoc)"
            )
        }
    }

    func test_annularSectorShape_emptyWhenMaxRadiusAtOrBelowInnerRadiusOrNonFiniteRadii() {
        // maxR <= innerRadius (exact equality 100 == 100 and strictly smaller 80 < 100, 10 < 100)
        // must produce an empty path for both single-sector and multi-sector rings.
        let smallRects = [
            CGRect(x: 0, y: 0, width: 200, height: 200), // maxR = 100 == innerRadius
            CGRect(x: 0, y: 0, width: 160, height: 160), // maxR = 80 < innerRadius
            CGRect(x: 0, y: 0, width: 20, height: 20),   // maxR = 10 < innerRadius
        ]
        for sectorCount in [1, 6] {
            for rect in smallRects {
                let path = AnnularSectorShape(
                    index: 0,
                    sectorCount: sectorCount,
                    innerRadius: 100,
                    outerRadius: 150
                ).path(in: rect)
                XCTAssertTrue(
                    path.isEmpty,
                    "sectorCount=\(sectorCount) rect=\(rect) with maxR <= innerRadius must be empty"
                )
            }

            let validRect = CGRect(x: 0, y: 0, width: 400, height: 400)
            for badInner: CGFloat in [.nan, .infinity, -.infinity] {
                XCTAssertTrue(
                    AnnularSectorShape(
                        index: 0,
                        sectorCount: sectorCount,
                        innerRadius: badInner,
                        outerRadius: 150
                    ).path(in: validRect).isEmpty,
                    "sectorCount=\(sectorCount) innerRadius=\(badInner) must be empty"
                )
            }
            for badOuter: CGFloat in [.nan, .infinity, -.infinity] {
                XCTAssertTrue(
                    AnnularSectorShape(
                        index: 0,
                        sectorCount: sectorCount,
                        innerRadius: 50,
                        outerRadius: badOuter
                    ).path(in: validRect).isEmpty,
                    "sectorCount=\(sectorCount) outerRadius=\(badOuter) must be empty"
                )
            }
        }
    }

    func test_annularSectorShape_preservesInnerRadiusOnSubHalfPointClippedBand() {
        let rect = CGRect(x: 0, y: 0, width: 200.6, height: 200.6) // maxR = 100.3
        let center = CGPoint(x: rect.midX, y: rect.midY)

        for sectorCount in [1, 6] {
            let path = AnnularSectorShape(
                index: 0,
                sectorCount: sectorCount,
                innerRadius: 100,
                outerRadius: 150
            ).path(in: rect)
            XCTAssertFalse(
                path.isEmpty,
                "sectorCount=\(sectorCount) with 0 < rOut - innerRadius < 0.5 must be non-empty"
            )

            var pointCount = 0
            var minRadius = CGFloat.greatestFiniteMagnitude
            path.cgPath.applyWithBlock { elementPointer in
                let element = elementPointer.pointee
                let count: Int
                switch element.type {
                case .moveToPoint, .addLineToPoint:
                    count = 1
                case .addQuadCurveToPoint:
                    count = 2
                case .addCurveToPoint:
                    count = 3
                case .closeSubpath:
                    count = 0
                @unknown default:
                    count = 0
                }
                for i in 0..<count {
                    let pt = element.points[i]
                    let r = hypot(pt.x - center.x, pt.y - center.y)
                    minRadius = min(minRadius, r)
                    pointCount += 1
                    XCTAssertGreaterThanOrEqual(
                        r,
                        100 - 1e-3,
                        "sectorCount=\(sectorCount) point \(pt) bled inward past innerRadius=100 (r=\(r))"
                    )
                }
            }
            XCTAssertGreaterThan(pointCount, 0, "sectorCount=\(sectorCount) must emit path points")
            XCTAssertGreaterThanOrEqual(minRadius, 100 - 1e-3, "sectorCount=\(sectorCount)")
        }
    }
}

// MARK: - Action Arc click hit-test & window shelf vs. screen edges

@MainActor
extension ActionArcGeometryTests {
    private static func shelfOverlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        a.intersects(b) && !a.intersection(b).isEmpty
    }

    private static func arc(slot: Int, chipCount: Int) -> ActiveArc {
        let builtins: [ArcChip] = [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide)]
        let chips = builtins + Array(repeating: ArcChip.emptyCustom, count: max(chipCount - builtins.count, 0))
        return ActiveArc(
            slotIndex: slot,
            bundleID: "com.test.app",
            appName: "Test",
            chips: Array(chips.prefix(chipCount)),
            appIsFullscreen: false,
            axGranted: true
        )
    }

    /// Inverse of `RadialView.centeredPoint(forGestureLocation:…)`: y-up
    /// wheel-centre point → scaled y-down SwiftUI gesture location.
    private static func gestureLocation(for centered: CGPoint, scale: CGFloat, canvasDiameter: CGFloat) -> CGPoint {
        CGPoint(
            x: (centered.x + canvasDiameter / 2) * scale,
            y: (canvasDiameter / 2 - centered.y) * scale
        )
    }

    func test_arcClick_gestureAtChipCenters_hitsThatChip() {
        for slotCount in [8, 12, 18, 36] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            // A larger session envelope canvas (multi-ring profile) keeps the
            // wheel centred in a bigger frame.
            let envelope = RadialGeometry.liveRingLayout(slotCount: 36).totalDiameter
            for canvas in [layout.totalDiameter, max(envelope, layout.totalDiameter)] {
                for scale in [CGFloat(1.0), 1.3, 0.8] {
                    for slot in [0, slotCount / 3, slotCount - 1] {
                        for count in 4...6 {
                            let arc = Self.arc(slot: slot, chipCount: count)
                            for chip in 0..<count {
                                let center = ActionArcGeometry.chipCenter(
                                    chipIndex: chip, slotIndex: slot, layout: layout, chipCount: count
                                )
                                let location = Self.gestureLocation(for: center, scale: scale, canvasDiameter: canvas)
                                let roundTrip = RadialView.centeredPoint(
                                    forGestureLocation: location, panelScale: scale, canvasDiameter: canvas
                                )
                                let context = "n=\(slotCount) canvas=\(canvas) scale=\(scale) slot=\(slot) count=\(count) chip=\(chip)"
                                XCTAssertEqual(roundTrip.x, center.x, accuracy: 0.001, context)
                                XCTAssertEqual(roundTrip.y, center.y, accuracy: 0.001, context)
                                XCTAssertEqual(
                                    RadialView.arcChipIndex(
                                        atGestureLocation: location,
                                        for: arc,
                                        layout: layout,
                                        panelScale: scale,
                                        canvasDiameter: canvas
                                    ),
                                    chip,
                                    context
                                )
                                // The arc-mode slot path alone can't reach the
                                // chip, which is why the chip test must run first.
                                XCTAssertNil(
                                    layout.sectorIndex(
                                        forGestureLocation: location,
                                        panelScale: scale,
                                        outerReachRadius: layout.visibleOuterRadius,
                                        canvasDiameter: canvas
                                    ),
                                    context
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func test_arcClick_gapBetweenWindowCapsules_hitsNeitherChipNorSlot() {
        for slotCount in [8, 12, 24] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            for scale in [CGFloat(1.0), 1.3] {
                for slot in 0..<slotCount {
                    let windowCount = 3
                    let shelf = ArcWindowShelfLayout.resolve(
                        slotAngle: layout.bearingRadians(forSlot: slot),
                        windowCount: windowCount,
                        canvasDiameter: layout.totalDiameter
                    )
                    // Gap between the first and second capsule (y-up stack,
                    // first capsule on top).
                    let gapY = shelf.center.y + shelf.size.height / 2
                        - ArcWindowShelfLayout.capsuleHeight - ArcWindowShelfLayout.capsuleSpacing / 2
                    let probes = [
                        CGPoint(x: shelf.center.x, y: gapY),
                        shelf.innerCorner,
                    ]
                    for count in 4...6 {
                        let arc = Self.arc(slot: slot, chipCount: count)
                        for probe in probes {
                            let location = Self.gestureLocation(for: probe, scale: scale, canvasDiameter: layout.totalDiameter)
                            let context = "n=\(slotCount) scale=\(scale) slot=\(slot) count=\(count) probe=\(probe)"
                            XCTAssertNil(
                                RadialView.arcChipIndex(
                                    atGestureLocation: location,
                                    for: arc,
                                    layout: layout,
                                    panelScale: scale,
                                    canvasDiameter: layout.totalDiameter
                                ),
                                context
                            )
                            XCTAssertNil(
                                layout.sectorIndex(
                                    forGestureLocation: location,
                                    panelScale: scale,
                                    outerReachRadius: layout.visibleOuterRadius,
                                    canvasDiameter: layout.totalDiameter
                                ),
                                context
                            )
                        }
                    }
                }
            }
        }
    }

    func test_visibleCanvasBounds_mapsScreenEdgeOverhangIntoCanvasSpace() {
        let visible = CGRect(x: 0, y: 0, width: 1800, height: 1200)
        let canvas: CGFloat = 660
        for scale in [CGFloat(1.0), 1.3] {
            let side = canvas * scale
            let overhang: CGFloat = 100 * scale
            // Centred panel: whole canvas visible.
            XCTAssertNil(HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: CGRect(x: 400, y: 100, width: side, height: side),
                wheelScale: scale,
                canvasDiameter: canvas
            ))
            // Top edge (Cocoa y-up maxY) → canvas y-down minY.
            let top = HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: CGRect(x: 400, y: visible.maxY - side + overhang, width: side, height: side),
                wheelScale: scale,
                canvasDiameter: canvas
            )
            XCTAssertEqual(top?.minY ?? 0, -canvas / 2 + 100, accuracy: 0.001)
            XCTAssertEqual(top?.maxY ?? 0, canvas / 2, accuracy: 0.001)
            XCTAssertEqual(top?.width ?? 0, canvas, accuracy: 0.001)
            let bottom = HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: CGRect(x: 400, y: visible.minY - overhang, width: side, height: side),
                wheelScale: scale,
                canvasDiameter: canvas
            )
            XCTAssertEqual(bottom?.maxY ?? 0, canvas / 2 - 100, accuracy: 0.001)
            XCTAssertEqual(bottom?.minY ?? 0, -canvas / 2, accuracy: 0.001)
            let left = HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: CGRect(x: visible.minX - overhang, y: 100, width: side, height: side),
                wheelScale: scale,
                canvasDiameter: canvas
            )
            XCTAssertEqual(left?.minX ?? 0, -canvas / 2 + 100, accuracy: 0.001)
            XCTAssertEqual(left?.maxX ?? 0, canvas / 2, accuracy: 0.001)
            let right = HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: CGRect(x: visible.maxX - side + overhang, y: 100, width: side, height: side),
                wheelScale: scale,
                canvasDiameter: canvas
            )
            XCTAssertEqual(right?.maxX ?? 0, canvas / 2 - 100, accuracy: 0.001)
            XCTAssertEqual(right?.minX ?? 0, -canvas / 2, accuracy: 0.001)
        }
    }

    func test_windowShelf_screenEdgeOverhang_staysOnScreenAndClearsWheelAndChips() {
        enum Edge: CaseIterable { case top, bottom, left, right }
        for slotCount in [4, 6, 8, 12, 18, 24, 36] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            let canvas = layout.totalDiameter
            let half = canvas / 2
            let maxOverhang = (layout.totalDiameter - layout.discDiameter) / 2
            for overhang in [CGFloat(100), 130] where overhang <= maxOverhang {
                for edge in Edge.allCases {
                    // Visible canvas part in SwiftUI y-down space.
                    let visible: CGRect
                    switch edge {
                    case .top:    visible = CGRect(x: -half, y: -half + overhang, width: canvas, height: canvas - overhang)
                    case .bottom: visible = CGRect(x: -half, y: -half, width: canvas, height: canvas - overhang)
                    case .left:   visible = CGRect(x: -half + overhang, y: -half, width: canvas - overhang, height: canvas)
                    case .right:  visible = CGRect(x: -half, y: -half, width: canvas - overhang, height: canvas)
                    }
                    let visibleUp = CGRect(x: visible.minX, y: -visible.maxY, width: visible.width, height: visible.height)
                    for slot in 0..<slotCount {
                        for chipCount in 4...6 {
                            let chips = (0..<chipCount).map {
                                ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, layout: layout, chipCount: chipCount)
                            }
                            for windowCount in 2...WindowSwitcher.maxDisplayedWindows {
                                let shelf = ArcWindowShelfLayout.resolve(
                                    slotAngle: layout.bearingRadians(forSlot: slot),
                                    windowCount: windowCount,
                                    canvasDiameter: canvas,
                                    visibleBounds: visible,
                                    discRadius: layout.visibleOuterRadius,
                                    chipCenters: chips
                                )
                                let rect = shelf.frame
                                let context = "slots=\(slotCount) edge=\(edge) overhang=\(overhang) slot=\(slot) chips=\(chipCount) windows=\(windowCount)"
                                XCTAssertTrue(visibleUp.insetBy(dx: -0.01, dy: -0.01).contains(rect), context)
                                let nearest = CGPoint(
                                    x: min(max(0, rect.minX), rect.maxX),
                                    y: min(max(0, rect.minY), rect.maxY)
                                )
                                XCTAssertGreaterThan(hypot(nearest.x, nearest.y), layout.visibleOuterRadius + 8, context)
                                XCTAssertGreaterThanOrEqual(shelf.size.width, ArcWindowShelfLayout.capsuleWidthSteps.last!, context)
                                for (idx, chip) in chips.enumerated() {
                                    let exclusions = ArcWindowShelfLayout.chipExclusionRects(
                                        center: chip,
                                        canvasDiameter: canvas,
                                        visibleBounds: visible
                                    )
                                    for exclusion in exclusions {
                                        XCTAssertFalse(
                                            Self.shelfOverlaps(rect, exclusion),
                                            "\(context) chip=\(idx)"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func test_windowShelf_unclippedVisibleBounds_matchesLegacyCornerPlacement() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let half = layout.totalDiameter / 2
        for slot in 0..<8 {
            let angle = layout.bearingRadians(forSlot: slot)
            let legacy = ArcWindowShelfLayout.resolve(slotAngle: angle, windowCount: 3, canvasDiameter: layout.totalDiameter)
            let withBounds = ArcWindowShelfLayout.resolve(
                slotAngle: angle,
                windowCount: 3,
                canvasDiameter: layout.totalDiameter,
                visibleBounds: CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half),
                discRadius: layout.visibleOuterRadius,
                chipCenters: (0..<4).map {
                    ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, layout: layout, chipCount: 4)
                }
            )
            XCTAssertEqual(legacy, withBounds, "slot=\(slot)")
        }
    }

    // MARK: - RadialGeometry.center & ringLayout non-finite / degenerate hardening

    func test_center_nonFiniteRadius_returnsZero() {
        for badRadius in [CGFloat.nan, .infinity, -.infinity] {
            for sectorCount in [0, 1, 8, 12] {
                let pt = RadialGeometry.center(of: 0, sectorCount: sectorCount, radius: badRadius)
                XCTAssertEqual(pt, .zero, "radius=\(badRadius) sectorCount=\(sectorCount)")
                XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
            }
        }
    }

    func test_ringLayout_degenerateAndNonFiniteInputs_returnPositiveFiniteLayoutsWithoutHanging() {
        let badValues: [CGFloat] = [0, -1, -250, .nan, .infinity, -.infinity]
        let slotCounts = [1, 2, 4, 12, 13, 18, 24, 36]

        for slotCount in slotCounts {
            for bad in badValues {
                for maxDisc in [nil, Optional(bad)] {
                    let layout = RadialGeometry.ringLayout(
                        slotCount: slotCount,
                        baseDiscDiameter: bad,
                        baseTotalDiameter: bad,
                        deadzoneRadius: bad,
                        baseIconSize: bad,
                        baseIconRadius: bad,
                        visibleOuterFactor: bad,
                        softEdgeStart: bad,
                        baseGapDegrees: Double(bad),
                        maxDiscDiameter: maxDisc
                    )
                    let context = "slotCount=\(slotCount) bad=\(bad) maxDisc=\(String(describing: maxDisc))"
                    XCTAssertEqual(layout.slotCount, slotCount, context)
                    XCTAssertFalse(layout.rings.isEmpty, context)
                    XCTAssertTrue(layout.discDiameter.isFinite && layout.discDiameter > 0, context)
                    XCTAssertTrue(layout.totalDiameter.isFinite && layout.totalDiameter > 0, context)
                    XCTAssertTrue(layout.deadzoneRadius.isFinite && layout.deadzoneRadius > 0, context)
                    XCTAssertTrue(layout.visibleOuterRadius.isFinite && layout.visibleOuterRadius > 0, context)
                    XCTAssertTrue(layout.ringGap.isFinite && layout.ringGap >= 0, context)
                    XCTAssertGreaterThanOrEqual(layout.totalDiameter, layout.discDiameter, context)
                    for ring in layout.rings {
                        XCTAssertTrue(ring.innerRadius.isFinite && ring.innerRadius > 0, context)
                        XCTAssertTrue(ring.outerRadius.isFinite && ring.outerRadius > ring.innerRadius, context)
                        XCTAssertTrue(ring.bandWidth.isFinite && ring.bandWidth > 0, context)
                        XCTAssertTrue(ring.iconRadius.isFinite && ring.iconRadius > 0, context)
                        XCTAssertTrue(ring.iconSize.isFinite && ring.iconSize > 0, context)
                        XCTAssertTrue(ring.gapDegrees.isFinite && ring.gapDegrees >= 0, context)
                    }
                }
            }
        }
    }

    func test_ringLayout_singleParameterCorruptionAndExtremeFiniteInputs_produceValidFiniteLayouts() {
        func assertValid(_ layout: RadialRingLayout, expectedSlots: Int, context: String) {
            XCTAssertEqual(layout.slotCount, expectedSlots, context)
            XCTAssertFalse(layout.rings.isEmpty, context)
            XCTAssertTrue(layout.discDiameter.isFinite && layout.discDiameter > 0, context)
            XCTAssertTrue(layout.totalDiameter.isFinite && layout.totalDiameter > 0, context)
            XCTAssertGreaterThanOrEqual(layout.totalDiameter, layout.discDiameter, context)
            XCTAssertTrue(layout.deadzoneRadius.isFinite && layout.deadzoneRadius > 0, context)
            XCTAssertTrue(layout.visibleOuterRadius.isFinite && layout.visibleOuterRadius > 0, context)
            XCTAssertTrue(layout.ringGap.isFinite && layout.ringGap >= 0, context)
            for ring in layout.rings {
                XCTAssertTrue(ring.innerRadius.isFinite && ring.innerRadius > 0, context)
                XCTAssertTrue(ring.outerRadius.isFinite && ring.outerRadius > ring.innerRadius, context)
                XCTAssertTrue(ring.bandWidth.isFinite && ring.bandWidth > 0, context)
                XCTAssertTrue(ring.iconRadius.isFinite && ring.iconRadius > 0, context)
                XCTAssertTrue(ring.iconSize.isFinite && ring.iconSize > 0, context)
                XCTAssertTrue(ring.gapDegrees.isFinite && ring.gapDegrees >= 0, context)
            }
        }

        let probeCounts = [8, 18, 28]

        // 1. Huge finite `baseIconSize` (both inside and above `maxSafeDimension`) must terminate immediately.
        for slotCount in probeCounts {
            for iconSize in [CGFloat(50_000), 1e7, 1e16, .greatestFiniteMagnitude] {
                let layout = RadialGeometry.ringLayout(
                    slotCount: slotCount,
                    baseDiscDiameter: 380,
                    baseTotalDiameter: 660,
                    deadzoneRadius: 56,
                    baseIconSize: iconSize,
                    baseIconRadius: 114
                )
                assertValid(layout, expectedSlots: slotCount, context: "iconSize=\(iconSize) n=\(slotCount)")
            }
        }

        // 2. Out-of-range `softEdgeStart` must still yield `discDiameter >= 2 * visibleOuterRadius > 0`.
        for slotCount in probeCounts {
            for edge in [CGFloat(0), -0.5, 1.0, 1.5, 1e308, .nan, .infinity] {
                let layout = RadialGeometry.ringLayout(
                    slotCount: slotCount,
                    baseDiscDiameter: 380,
                    baseTotalDiameter: 660,
                    deadzoneRadius: 56,
                    baseIconSize: 48,
                    baseIconRadius: 114,
                    softEdgeStart: edge
                )
                assertValid(layout, expectedSlots: slotCount, context: "softEdgeStart=\(edge) n=\(slotCount)")
                XCTAssertGreaterThanOrEqual(layout.discDiameter, 2 * layout.visibleOuterRadius, "softEdgeStart=\(edge) n=\(slotCount)")
            }
        }

        // 3. Out-of-range `visibleOuterFactor` must yield `visibleOuterRadius <= discDiameter / 2`.
        for slotCount in probeCounts {
            for factor in [CGFloat(0), -0.2, 2.0, 1e308, .nan, .infinity] {
                let layout = RadialGeometry.ringLayout(
                    slotCount: slotCount,
                    baseDiscDiameter: 380,
                    baseTotalDiameter: 660,
                    deadzoneRadius: 56,
                    baseIconSize: 48,
                    baseIconRadius: 114,
                    visibleOuterFactor: factor
                )
                assertValid(layout, expectedSlots: slotCount, context: "visibleOuterFactor=\(factor) n=\(slotCount)")
                XCTAssertLessThanOrEqual(layout.visibleOuterRadius, layout.discDiameter / 2 + 0.001, "visibleOuterFactor=\(factor) n=\(slotCount)")
            }
        }

        // 4. `deadzoneRadius` >= baseVisibleOuter or extreme finite must never invert `outerRadius <= innerRadius`.
        for slotCount in probeCounts {
            for dz in [CGFloat(0), -20, 200, 1e200, .nan, .infinity] {
                let layout = RadialGeometry.ringLayout(
                    slotCount: slotCount,
                    baseDiscDiameter: 380,
                    baseTotalDiameter: 660,
                    deadzoneRadius: dz,
                    baseIconSize: 48,
                    baseIconRadius: 114
                )
                assertValid(layout, expectedSlots: slotCount, context: "deadzoneRadius=\(dz) n=\(slotCount)")
            }
        }

        // 5. Degenerate / extreme `maxDiscDiameter`.
        for slotCount in probeCounts {
            for maxDisc in [CGFloat(0), -10, 1e200, .nan, .infinity] {
                let layout = RadialGeometry.ringLayout(
                    slotCount: slotCount,
                    baseDiscDiameter: 380,
                    baseTotalDiameter: 660,
                    deadzoneRadius: 56,
                    baseIconSize: 48,
                    baseIconRadius: 114,
                    maxDiscDiameter: maxDisc
                )
                assertValid(layout, expectedSlots: slotCount, context: "maxDiscDiameter=\(maxDisc) n=\(slotCount)")
            }
        }

        // 6. Extreme `baseDiscDiameter` and undersized `baseTotalDiameter` must keep `totalDiameter >= discDiameter`.
        for slotCount in probeCounts {
            let layout = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 1e308,
                baseTotalDiameter: 10,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            assertValid(layout, expectedSlots: slotCount, context: "baseDisc=1e308 baseTotal=10 n=\(slotCount)")

            let tinyTotal = RadialGeometry.ringLayout(
                slotCount: slotCount,
                baseDiscDiameter: 380,
                baseTotalDiameter: 10,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            assertValid(tinyTotal, expectedSlots: slotCount, context: "baseDisc=380 baseTotal=10 n=\(slotCount)")
        }

        // 7. Non-positive `slotCount` clamps cleanly to 1 slot without hanging.
        for badSlots in [0, -1, -5] {
            let layout = RadialGeometry.ringLayout(
                slotCount: badSlots,
                baseDiscDiameter: 380,
                baseTotalDiameter: 660,
                deadzoneRadius: 56,
                baseIconSize: 48,
                baseIconRadius: 114
            )
            assertValid(layout, expectedSlots: 1, context: "slotCount=\(badSlots)")
        }
    }

    func test_sectorShape_clampsNegativeExcessiveAndGuardsNonFiniteGapDegrees() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let sectorCount = 12
        let slice = 360.0 / Double(sectorCount) // 30°
        let maxClampedGap = slice * 0.4         // 12°

        // Negative gap clamps to 0° (matches gapDegrees = 0, never expands into neighbors).
        let zeroGap = SectorShape(index: 0, sectorCount: sectorCount, gapDegrees: 0).path(in: rect)
        let negGap = SectorShape(index: 0, sectorCount: sectorCount, gapDegrees: -15).path(in: rect)
        XCTAssertFalse(negGap.isEmpty)
        XCTAssertEqual(negGap.cgPath, zeroGap.cgPath)
        let negBounds = negGap.boundingRect
        XCTAssertTrue(negBounds.origin.x.isFinite && negBounds.origin.y.isFinite)
        XCTAssertTrue(negBounds.size.width.isFinite && negBounds.size.height.isFinite)
        XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(negBounds))

        // Excessive gap (>= slice) clamps to slice * 0.4 instead of inverting into a reflex arc.
        let clampedRef = SectorShape(index: 0, sectorCount: sectorCount, gapDegrees: maxClampedGap).path(in: rect)
        for excessive in [30.0, 45.0, 180.0] {
            let path = SectorShape(index: 0, sectorCount: sectorCount, gapDegrees: excessive).path(in: rect)
            XCTAssertFalse(path.isEmpty, "gapDegrees=\(excessive)")
            XCTAssertEqual(path.cgPath, clampedRef.cgPath, "gapDegrees=\(excessive) should clamp to \(maxClampedGap)")
            let bounds = path.boundingRect
            XCTAssertTrue(bounds.origin.x.isFinite && bounds.origin.y.isFinite, "gapDegrees=\(excessive)")
            XCTAssertTrue(bounds.size.width.isFinite && bounds.size.height.isFinite, "gapDegrees=\(excessive)")
            XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(bounds), "gapDegrees=\(excessive)")
            // Midpoint of slot 0 (12 o'clock) is inside; opposite/orthogonal sectors are outside (not inverted).
            XCTAssertTrue(path.contains(CGPoint(x: 100, y: 40)), "gapDegrees=\(excessive) must contain 12 o'clock")
            XCTAssertFalse(path.contains(CGPoint(x: 100, y: 160)), "gapDegrees=\(excessive) must not invert over 6 o'clock")
            XCTAssertFalse(path.contains(CGPoint(x: 160, y: 100)), "gapDegrees=\(excessive) must not invert over 3 o'clock")
            XCTAssertFalse(path.contains(CGPoint(x: 40, y: 100)), "gapDegrees=\(excessive) must not invert over 9 o'clock")
        }

        // Non-finite gapDegrees returns empty path (no NaN/infinite path elements) on both shapes.
        for badGap in [Double.nan, .infinity, -.infinity] {
            XCTAssertTrue(
                SectorShape(index: 0, sectorCount: sectorCount, gapDegrees: badGap).path(in: rect).isEmpty,
                "SectorShape(12) gapDegrees=\(badGap)"
            )
            XCTAssertTrue(
                SectorShape(index: 0, sectorCount: 1, gapDegrees: badGap).path(in: rect).isEmpty,
                "SectorShape(1) gapDegrees=\(badGap)"
            )
            XCTAssertTrue(
                AnnularSectorShape(index: 0, sectorCount: sectorCount, innerRadius: 30, outerRadius: 90, gapDegrees: badGap).path(in: rect).isEmpty,
                "AnnularSectorShape(12) gapDegrees=\(badGap)"
            )
        }
    }
}
