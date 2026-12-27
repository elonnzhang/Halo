import AppKit
import XCTest
@testable import HaloCore
@testable import HaloUI

@MainActor
final class HaloWindowRefitTests: XCTestCase {
    func test_refitAnchor_unpluggedExternalDisplayAboveMainScreen_centersOntoMainVisibleFrame() {
        let mainVisible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let unpluggedTopAnchor = CGPoint(x: 720, y: 1500)

        let refitted = HaloWindow.refitAnchor(
            currentAnchor: unpluggedTopAnchor,
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )

        XCTAssertEqual(refitted.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(refitted.y, mainVisible.midY, accuracy: 0.001)
    }

    func test_refitAnchor_unpluggedExternalDisplayBesideMainScreen_centersOntoMainVisibleFrame() {
        let mainVisible = CGRect(x: 0, y: 40, width: 1440, height: 835)

        let fromRight = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 2200, y: 420),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        XCTAssertEqual(fromRight.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(fromRight.y, mainVisible.midY, accuracy: 0.001)

        let fromLeft = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: -900, y: 420),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        XCTAssertEqual(fromLeft.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(fromLeft.y, mainVisible.midY, accuracy: 0.001)
    }

    func test_refitAnchor_resizedSameDisplay_clampsInsideNewVisibleFrame() {
        let newVisible = CGRect(x: 0, y: 48, width: 1280, height: 720)

        let topRightClamped = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 1500, y: 820),
            containingScreenExists: true,
            targetVisibleFrame: newVisible
        )
        XCTAssertEqual(topRightClamped, CGPoint(x: newVisible.maxX, y: newVisible.maxY))

        let bottomLeftClamped = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: -40, y: 12),
            containingScreenExists: true,
            targetVisibleFrame: newVisible
        )
        XCTAssertEqual(bottomLeftClamped, CGPoint(x: newVisible.minX, y: newVisible.minY))
    }

    func test_refitAnchor_interiorAnchorOnExistingScreen_remainsExact() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let interior = CGPoint(x: 612.5, y: 340.25)

        let refitted = HaloWindow.refitAnchor(
            currentAnchor: interior,
            containingScreenExists: true,
            targetVisibleFrame: visible
        )

        XCTAssertEqual(refitted, interior)
    }

    func test_refitAnchor_nonFiniteAnchor_centersOntoValidVisibleFrame() {
        let visible = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let expectedCenter = CGPoint(x: visible.midX, y: visible.midY)

        let nonFiniteAnchors: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 200),
            CGPoint(x: 200, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 200),
            CGPoint(x: 200, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        ]

        for anchor in nonFiniteAnchors {
            let refittedWhilePresent = HaloWindow.refitAnchor(
                currentAnchor: anchor,
                containingScreenExists: true,
                targetVisibleFrame: visible
            )
            XCTAssertEqual(refittedWhilePresent, expectedCenter)

            let refittedWhileAbsent = HaloWindow.refitAnchor(
                currentAnchor: anchor,
                containingScreenExists: false,
                targetVisibleFrame: visible
            )
            XCTAssertEqual(refittedWhileAbsent, expectedCenter)
        }
    }

    func test_refitAnchor_degenerateTargetVisibleFrame_staysFinite() {
        let finiteAnchor = CGPoint(x: 420, y: 310)
        let nonFiniteAnchor = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        let degenerateFrames: [CGRect] = [
            .null,
            .infinite,
            .zero,
            CGRect(x: 0, y: 0, width: -100, height: 500),
            CGRect(x: 0, y: 0, width: 500, height: 0),
            CGRect(x: CGFloat.nan, y: 0, width: 500, height: 500),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 500)
        ]

        for frame in degenerateFrames {
            let kept = HaloWindow.refitAnchor(
                currentAnchor: finiteAnchor,
                containingScreenExists: false,
                targetVisibleFrame: frame
            )
            XCTAssertTrue(kept.x.isFinite && kept.y.isFinite)
            XCTAssertEqual(kept, finiteAnchor)

            let fallback = HaloWindow.refitAnchor(
                currentAnchor: nonFiniteAnchor,
                containingScreenExists: true,
                targetVisibleFrame: frame
            )
            XCTAssertTrue(fallback.x.isFinite && fallback.y.isFinite)
            XCTAssertEqual(fallback, .zero)
        }
    }

    func test_placementAfterRefit_reEvaluatesEdgeAnchorWithoutInversion() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let mainVisible = CGRect(x: 0, y: 0, width: 1440, height: 875)

        // 1. External display above main screen unplugged -> refit centers onto
        // mainVisible, producing a centered `.none` edge anchor rather than
        // pinning to `.top` or keeping a stale `.bottom` lock.
        let unpluggedRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 1500),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        let centeredPlacement = RadialPanelFrame.placement(
            forAnchor: unpluggedRefit,
            in: mainVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(centeredPlacement.edgeAnchor, .none)
        XCTAssertEqual(centeredPlacement.frame.midX, mainVisible.midX, accuracy: 0.5)
        XCTAssertEqual(centeredPlacement.frame.midY, mainVisible.midY, accuracy: 0.5)

        // 2. Anchor on same screen clamped to top edge of visibleFrame ->
        // edgeAnchor must be `.top`, never inverted `.bottom`.
        let topEdgeRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 900),
            containingScreenExists: true,
            targetVisibleFrame: mainVisible
        )
        let topPlacement = RadialPanelFrame.placement(
            forAnchor: topEdgeRefit,
            in: mainVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(topPlacement.edgeAnchor, .top)
        XCTAssertNotEqual(topPlacement.edgeAnchor, .bottom)
        XCTAssertEqual(
            topPlacement.frame.midY + layout.discDiameter / 2,
            mainVisible.maxY,
            accuracy: 1.0
        )

        // 3. Anchor on same screen clamped to bottom edge of visibleFrame
        // (e.g. Dock appeared/grew) -> edgeAnchor must be `.bottom`.
        let dockVisible = CGRect(x: 0, y: 72, width: 1440, height: 803)
        let bottomEdgeRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 20),
            containingScreenExists: true,
            targetVisibleFrame: dockVisible
        )
        let bottomPlacement = RadialPanelFrame.placement(
            forAnchor: bottomEdgeRefit,
            in: dockVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(bottomPlacement.edgeAnchor, .bottom)
        XCTAssertEqual(
            bottomPlacement.frame.midY - layout.discDiameter / 2,
            dockVisible.minY,
            accuracy: 1.0
        )
    }

    func test_prepareForGridReturn_refitsHiddenWheelFromStaleOffscreenAnchorAndUnlocksEdgeAnchor() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        var theme = StudioTheme()
        theme.backdrop = .dim
        state.artwork = StudioArtwork(theme: theme)
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = true
        window.backdrop.reduceMotionOverride = true
        addTeardownBlock { window.dismiss(animated: false) }

        // Simulate a wheel that was summoned on a now-disconnected external display,
        // entered ALL (so `panel` was ordered out), and is now leaving ALL
        // (`state.isGridMode = false` while `state.phase != .hidden` and `!panel.isVisible`).
        state.phase = .idle
        state.isGridMode = false
        let staleOffscreenAnchor = CGPoint(x: 25_000, y: 25_000)
        window.summonAnchor = staleOffscreenAnchor
        window.summonEdgeAnchor = .top
        state.edgeAnchor = .top

        let staleSize = window.panel.frame.size
        let staleFrame = NSRect(
            x: staleOffscreenAnchor.x - staleSize.width / 2,
            y: staleOffscreenAnchor.y - staleSize.height / 2,
            width: staleSize.width,
            height: staleSize.height
        )
        window.panel.orderOut(nil)
        window.panel.setFrame(staleFrame, display: false)
        XCTAssertFalse(window.panel.isVisible)

        let updatesBefore = window.panelFrameUpdateCount
        window.prepareForGridReturn()

        // Must refit while still hidden (before orderFrontRegardless) without presenting backdrop early.
        XCTAssertFalse(window.panel.isVisible)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertGreaterThan(window.panelFrameUpdateCount, updatesBefore)

        // Anchor must recenter onto a live screen's visibleFrame, unlocking stale `.top`.
        let refittedAnchor = try XCTUnwrap(window.summonAnchor)
        let targetScreen = try XCTUnwrap(
            NSScreen.screens.first { RadialPanelFrame.containsInclusive($0.frame, point: refittedAnchor) } ?? screen
        )
        let visible = targetScreen.visibleFrame
        XCTAssertEqual(refittedAnchor.x, visible.midX, accuracy: 1.0)
        XCTAssertEqual(refittedAnchor.y, visible.midY, accuracy: 1.0)
        XCTAssertEqual(window.summonEdgeAnchor, SummonEdgeAnchor.none)
        XCTAssertEqual(state.edgeAnchor, .none)

        // Panel frame, state.center, and state.visibleCanvasBounds must all match live placement.
        XCTAssertEqual(window.panel.frame.midX, visible.midX, accuracy: 1.0)
        XCTAssertEqual(window.panel.frame.midY, visible.midY, accuracy: 1.0)
        XCTAssertEqual(state.center.x, window.panel.frame.midX, accuracy: 0.5)
        XCTAssertEqual(state.center.y, window.panel.frame.midY, accuracy: 0.5)

        let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let expectedBounds = HaloWindow.visibleCanvasBounds(
            visibleFrame: visible,
            panelFrame: window.panel.frame,
            wheelScale: state.wheelScale,
            canvasDiameter: layout.totalDiameter
        )
        XCTAssertEqual(state.visibleCanvasBounds, expectedBounds)

        // Ordering the wheel front and resuming cursor tracking must now present the deferred backdrop.
        window.panel.orderFrontRegardless()
        window.resumeCursorTracking()
        XCTAssertTrue(window.isBackdropPresented)
    }

    func test_prepareForGridReturn_isNoOpWhenHiddenOrStillInGridMode() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = true
        window.backdrop.reduceMotionOverride = true
        addTeardownBlock { window.dismiss(animated: false) }

        let sentinel = NSRect(x: 120, y: 140, width: window.panel.frame.width, height: window.panel.frame.height)
        window.panel.setFrame(sentinel, display: false)
        let staleAnchor = CGPoint(x: 25_000, y: 25_000)

        // 1. Session hidden (`state.phase == .hidden`) → no-op.
        state.phase = .hidden
        state.isGridMode = false
        window.summonAnchor = staleAnchor
        let updatesWhileHidden = window.panelFrameUpdateCount
        window.prepareForGridReturn()
        XCTAssertEqual(window.panelFrameUpdateCount, updatesWhileHidden)
        XCTAssertEqual(window.panel.frame, sentinel)
        XCTAssertEqual(window.summonAnchor, staleAnchor)

        // 2. Still in ALL grid mode (`state.isGridMode == true`) → no-op.
        state.phase = .idle
        state.isGridMode = true
        let updatesWhileGrid = window.panelFrameUpdateCount
        window.prepareForGridReturn()
        XCTAssertEqual(window.panelFrameUpdateCount, updatesWhileGrid)
        XCTAssertEqual(window.panel.frame, sentinel)
        XCTAssertEqual(window.summonAnchor, staleAnchor)
    }

    func test_resumeCursorTracking_refitsVisibleWheelFromStaleOffscreenAnchor() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let priorVirtualPointer = ProcessInfo.processInfo.environment["HALO_VIRTUAL_POINTER"]
        setenv("HALO_VIRTUAL_POINTER", "1", 1)
        addTeardownBlock {
            if let priorVirtualPointer {
                setenv("HALO_VIRTUAL_POINTER", priorVirtualPointer, 1)
            } else {
                unsetenv("HALO_VIRTUAL_POINTER")
            }
        }

        let state = HaloState()
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = true
        window.backdrop.reduceMotionOverride = true
        addTeardownBlock { window.dismiss(animated: false) }

        let initialAnchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: initialAnchor)
        XCTAssertTrue(window.panel.isVisible)

        // Simulate a visible wheel whose anchor/frame were stranded off-screen
        // without going through `prepareForGridReturn()`.
        window.summonAnchor = CGPoint(x: 25_000, y: 25_000)
        window.summonEdgeAnchor = .bottom
        state.edgeAnchor = .bottom
        let driftedFrame = NSRect(
            x: 24_500,
            y: 24_500,
            width: window.panel.frame.width,
            height: window.panel.frame.height
        )
        window.panel.setFrame(driftedFrame, display: false)
        let updatesBefore = window.panelFrameUpdateCount

        window.resumeCursorTracking()

        XCTAssertGreaterThan(window.panelFrameUpdateCount, updatesBefore)
        let refittedAnchor = try XCTUnwrap(window.summonAnchor)
        let targetScreen = try XCTUnwrap(
            NSScreen.screens.first { RadialPanelFrame.containsInclusive($0.frame, point: refittedAnchor) } ?? screen
        )
        let visible = targetScreen.visibleFrame
        XCTAssertEqual(refittedAnchor.x, visible.midX, accuracy: 1.0)
        XCTAssertEqual(refittedAnchor.y, visible.midY, accuracy: 1.0)
        XCTAssertEqual(window.summonEdgeAnchor, SummonEdgeAnchor.none)
        XCTAssertEqual(state.edgeAnchor, .none)
        XCTAssertEqual(window.panel.frame.midX, visible.midX, accuracy: 1.0)
        XCTAssertEqual(window.panel.frame.midY, visible.midY, accuracy: 1.0)
        XCTAssertEqual(state.center.x, window.panel.frame.midX, accuracy: 0.5)
        XCTAssertEqual(state.center.y, window.panel.frame.midY, accuracy: 0.5)
    }
}
