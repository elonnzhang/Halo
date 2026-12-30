import XCTest
import AppKit
import Combine
import CoreGraphics
import SwiftUI
import HaloCore
@testable import HaloUI

final class BackdropTransitionTests: XCTestCase {

    // MARK: - Policy invariants

    func test_transitionPolicy_enterLongerThanExit_andReduceMotionCollapses() {
        let enter = StudioBackdropTransitionPolicy.enterDuration(reduceMotion: false)
        let exit = StudioBackdropTransitionPolicy.exitDuration(reduceMotion: false)
        XCTAssertEqual(enter, 0.22, accuracy: 0.0001)
        XCTAssertEqual(exit, 0.16, accuracy: 0.0001)
        XCTAssertGreaterThan(enter, exit)

        let rmEnter = StudioBackdropTransitionPolicy.enterDuration(reduceMotion: true)
        let rmExit = StudioBackdropTransitionPolicy.exitDuration(reduceMotion: true)
        XCTAssertLessThanOrEqual(rmEnter, 0.05)
        XCTAssertLessThanOrEqual(rmExit, 0.05)
        XCTAssertGreaterThan(rmEnter, 0)
        XCTAssertGreaterThan(rmExit, 0)

        XCTAssertEqual(StudioBackdropTransitionPolicy.enterInitialScale(reduceMotion: false), 1.018, accuracy: 0.0001)
        XCTAssertEqual(StudioBackdropTransitionPolicy.enterInitialScale(reduceMotion: true), 1.0, accuracy: 0.0001)
    }

    // MARK: - StudioBackdropPanel rapid transitions & generation guard

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(1.5),
        pollInterval: Duration = .milliseconds(10),
        condition: () -> Bool
    ) async throws -> Bool {
        try Task.checkCancellation()
        if condition() { return true }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: pollInterval)
            if condition() { return true }
        }
        return condition()
    }

    @MainActor
    private func makeWheelPanel(on screen: NSScreen) -> NSPanel {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let rect = NSRect(x: screen.visibleFrame.midX - 240, y: screen.visibleFrame.midY - 240, width: 480, height: 480)
        let panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.orderFrontRegardless()
        addTeardownBlock { panel.orderOut(nil) }
        return panel
    }

    @MainActor
    func test_backdropPanel_reusesPersistentHostingView_andResetsDwellTokenOnSwitch() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)

        let initialPanelID = try XCTUnwrap(backdrop.panelObjectID)
        let initialHostID = try XCTUnwrap(backdrop.hostingViewObjectID)
        let initialDwell = backdrop.model.dwellToken
        let initialGen = backdrop.transitionGeneration

        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .pond)
        XCTAssertEqual(backdrop.model.enterScale, 1.018, accuracy: 0.0001)

        // Backdrop A -> Backdrop B reuses the same NSPanel + NSHostingView and bumps dwellToken.
        var night = StudioTheme()
        night.backdrop = .night
        state.artwork = StudioArtwork(theme: night)
        backdrop.present(behind: wheel, on: screen, state: state)

        XCTAssertEqual(backdrop.panelObjectID, initialPanelID)
        XCTAssertEqual(backdrop.hostingViewObjectID, initialHostID)
        XCTAssertEqual(backdrop.model.dwellToken, initialDwell + 1)
        XCTAssertEqual(backdrop.transitionGeneration, initialGen + 1)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .night)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
    }

    @MainActor
    func test_backdropPanel_rapidTransitions_generationPreventsStaleHideOrderOut() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        // 1. No-backdrop (hide on never-presented panel is a clean no-op).
        backdrop.hide(animated: true)
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertNil(backdrop.panelObjectID)

        // 2. No-backdrop -> Backdrop A (.pond)
        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        let genAfterA = backdrop.transitionGeneration

        // 3. Backdrop A -> No-backdrop (starts animated 0.16s hide)
        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        let genAfterHide = backdrop.transitionGeneration
        XCTAssertGreaterThan(genAfterHide, genAfterA)

        // 4. Immediately interrupt animated hide with Backdrop B (.night)
        var night = StudioTheme()
        night.backdrop = .night
        state.artwork = StudioArtwork(theme: night)
        backdrop.present(behind: wheel, on: screen, state: state)
        let genAfterB = backdrop.transitionGeneration
        XCTAssertGreaterThan(genAfterB, genAfterHide)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .night)

        // Wait past the 0.16s hide duration (and 0.22s cancelled deadline) so the
        // stale hide completion handler has definitely fired, then poll until
        // re-entry enterScale settles cleanly under host load.
        try await Task.sleep(for: .milliseconds(260))
        let settled = try await waitUntil {
            abs(backdrop.model.enterScale - 1.0) < 0.0001
        }
        XCTAssertTrue(settled, "re-entry enterScale should settle to 1.0 before timeout")

        XCTAssertTrue(backdrop.isWindowVisible, "stale hide completion must not orderOut newly presented backdrop")
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertEqual(backdrop.transitionGeneration, genAfterB)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .night)
        XCTAssertNotNil(backdrop.model.state)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
    }

    @MainActor
    func test_backdropPanel_hideNonAnimatedOrdersOutImmediately_andAnimatedHideCompletes() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = true
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var blur = StudioTheme()
        blur.backdrop = .blur
        state.artwork = StudioArtwork(theme: blur)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        // Under Reduce Motion, enterScale stays 1.0 (pure opacity fade only).
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)

        // Non-animated hide cuts immediately.
        backdrop.hide(animated: false)
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertNil(backdrop.model.state)

        // Present again, then verify animated hide finishes and orders out cleanly.
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)

        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)

        // Under Reduce Motion exitDuration is 0.05s (+0.06s deadline); poll until
        // animated hide finishes so CPU contention never flakes this assertion.
        let hideCompleted = try await waitUntil {
            !backdrop.isWindowVisible && !backdrop.isHiding
        }
        XCTAssertTrue(hideCompleted, "animated hide should complete before timeout")
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertNil(backdrop.model.state)
        XCTAssertEqual(backdrop.currentAlphaValue, 1.0, accuracy: 0.0001)
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)

        // Redundant animated hide when already hidden is a clean no-op.
        let genAfterHidden = backdrop.transitionGeneration
        backdrop.hide(animated: true)
        XCTAssertEqual(backdrop.transitionGeneration, genAfterHidden)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)
    }

    @MainActor
    func test_backdropPanel_immediateHideAfterAnimatedHide_cancelsDeadlineAndResetsAlpha() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)

        // Start an animated hide, then immediately cut with a non-animated hide.
        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        XCTAssertTrue(backdrop.hasActiveHideDeadlineTask)

        backdrop.hide(animated: false)
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.currentAlphaValue, 1.0, accuracy: 0.0001)
        XCTAssertNil(backdrop.model.state)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .transparent)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)

        // Wait past the original animated hide deadline (0.16s + 0.06s) and
        // verify neither the cancelled deadline nor the interrupted alpha fade
        // mutates the panel state.
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.currentAlphaValue, 1.0, accuracy: 0.0001)
        XCTAssertNil(backdrop.model.state)
    }

    @MainActor
    func test_backdropPanel_presentInterruptingAnimatedHide_cancelsDeadlineAndKeepsVisible() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)

        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        XCTAssertTrue(backdrop.hasActiveHideDeadlineTask)

        var night = StudioTheme()
        night.backdrop = .night
        state.artwork = StudioArtwork(theme: night)
        backdrop.present(behind: wheel, on: screen, state: state)

        let genAfterInterrupt = backdrop.transitionGeneration
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .night)
        XCTAssertNotNil(backdrop.model.state)

        // Wait past both the cancelled hide deadline (0.16s + 0.06s) and the
        // 0.22s re-entry fade, then poll until enterScale settles cleanly under load.
        try await Task.sleep(for: .milliseconds(260))
        let settled = try await waitUntil {
            abs(backdrop.model.enterScale - 1.0) < 0.0001
        }
        XCTAssertTrue(settled, "re-entry enterScale should settle to 1.0 before timeout")
        XCTAssertFalse(backdrop.hasActiveHideDeadlineTask)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.transitionGeneration, genAfterInterrupt)
        XCTAssertEqual(backdrop.model.artwork.theme.backdrop, .night)
        XCTAssertNotNil(backdrop.model.state)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
    }

    // MARK: - HaloWindow profile switching & dismiss sync

    @MainActor
    func test_backdropPanel_syncGeometry_followsWheelFrameWithoutReplayingEntrance() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle
        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)

        let generation = backdrop.transitionGeneration
        let dwell = backdrop.model.dwellToken
        let enterScale = backdrop.model.enterScale
        let alpha = backdrop.currentAlphaValue
        let oldReserved = backdrop.model.reserved

        let grown = NSRect(
            x: screen.visibleFrame.midX - 380,
            y: screen.visibleFrame.midY - 300,
            width: 760,
            height: 760
        )
        wheel.setFrame(grown, display: false)
        backdrop.syncGeometry(behind: wheel, on: screen)

        let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let expectedReservedFrame = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: grown,
            discDiameter: layout.discDiameter,
            wheelScale: state.wheelScale,
            hasProfileStrip: state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor
        )
        let expected = StudioBackdropGeometry(
            wheelFrame: grown,
            reservedFrame: expectedReservedFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        XCTAssertNotEqual(backdrop.model.reserved, oldReserved)
        XCTAssertEqual(backdrop.model.reserved, expected.reserved)
        XCTAssertEqual(backdrop.model.center, expected.center)
        XCTAssertEqual(backdrop.model.frameSize, screen.frame.size)
        XCTAssertEqual(backdrop.transitionGeneration, generation, "geometry sync must not start a new transition")
        XCTAssertEqual(backdrop.model.dwellToken, dwell, "geometry sync must not reset the dwell timer")
        XCTAssertEqual(backdrop.model.enterScale, enterScale, accuracy: 0.0001)
        XCTAssertEqual(backdrop.currentAlphaValue, alpha, accuracy: 0.0001)
        XCTAssertTrue(backdrop.isWindowVisible)

        // Hidden backdrops ignore geometry sync.
        backdrop.hide(animated: false)
        wheel.setFrame(NSRect(x: grown.minX + 40, y: grown.minY, width: 500, height: 500), display: false)
        backdrop.syncGeometry(behind: wheel, on: screen)
        XCTAssertFalse(backdrop.isWindowVisible)
        XCTAssertNil(backdrop.model.state)
    }

    @MainActor
    func test_haloWindow_envelopeGrowth_resyncsBackdropGeometryWithoutReplay() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.slotCount = 8
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0

        let window = HaloWindow(state: state)
        window.backdrop.reduceMotionOverride = true
        addTeardownBlock { window.dismiss(animated: false) }

        let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
        let placement = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY),
            in: screen.visibleFrame,
            panelSize: singleLayout.totalDiameter * state.wheelScale,
            discSize: singleLayout.discDiameter * state.wheelScale
        )
        window.panel.setFrame(placement.frame, display: false)
        state.center = placement.center
        state.edgeAnchor = placement.edgeAnchor
        window.panel.orderFrontRegardless()

        var pond = StudioTheme()
        pond.backdrop = .pond
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        let generation = window.backdrop.transitionGeneration
        let dwell = window.backdrop.model.dwellToken
        let initialFrame = window.panel.frame

        state.layoutEnvelopeSlotCount = 18
        let resized = try await waitUntil {
            window.panel.frame.width > initialFrame.width + 1
        }
        XCTAssertTrue(resized, "envelope growth should resize the wheel panel before timeout")

        let grownFrame = window.panel.frame
        XCTAssertGreaterThan(grownFrame.width, initialFrame.width + 1, "envelope growth should resize the wheel panel")
        let expectedReservedFrame = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: grownFrame,
            slotCount: state.slotCount,
            envelopeSlotCount: state.effectiveEnvelopeSlotCount,
            wheelScale: state.wheelScale,
            hasProfileStrip: state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor,
            visibleBounds: state.visibleCanvasBounds
        )
        let expected = StudioBackdropGeometry(
            wheelFrame: grownFrame,
            reservedFrame: expectedReservedFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        XCTAssertEqual(window.backdrop.model.reserved, expected.reserved)
        XCTAssertEqual(window.backdrop.model.center, expected.center)
        XCTAssertEqual(window.backdrop.transitionGeneration, generation)
        XCTAssertEqual(window.backdrop.model.dwellToken, dwell)
        XCTAssertTrue(window.backdrop.isWindowVisible)
    }

    @MainActor
    func test_haloWindow_profileSwitchBackdropToPlainToBackdrop_updatesIsBackdropPresentedSynchronously() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.slotCount = 8
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0

        let window = HaloWindow(state: state)
        window.backdrop.reduceMotionOverride = true
        addTeardownBlock { window.dismiss(animated: false) }

        let placement = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY),
            in: screen.visibleFrame,
            panelSize: HaloUI.Geometry.totalDiameter * state.wheelScale,
            discSize: HaloUI.Geometry.haloDiameter * state.wheelScale
        )
        window.panel.setFrame(placement.frame, display: false)
        state.center = placement.center
        state.edgeAnchor = placement.edgeAnchor
        window.panel.orderFrontRegardless()

        // Plain -> Backdrop A (.pond)
        var pond = StudioTheme()
        pond.backdrop = .pond
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertFalse(window.backdrop.isHiding)

        // Backdrop A -> Plain (.transparent): isBackdropPresented flips synchronously while animated fade runs.
        window.setArtwork(StudioArtwork())
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)

        // Plain -> Backdrop B (.night) immediately interrupts the fade-out.
        var night = StudioTheme()
        night.backdrop = .night
        window.setArtwork(StudioArtwork(theme: night))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertFalse(window.backdrop.isHiding)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertEqual(window.backdrop.model.artwork.theme.backdrop, .night)

        // Entering ALL grid dissolves backdrop softly while syncing flag synchronously.
        state.isGridMode = true
        window.pauseCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)

        // Returning from ALL restores backdrop cleanly.
        state.isGridMode = false
        window.resumeCursorTracking()
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertFalse(window.backdrop.isHiding)

        // Animated dismiss fades wheel and backdrop together.
        window.dismiss(animated: true)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)

        // Non-animated dismiss cuts backdrop immediately.
        window.dismiss(animated: false)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertFalse(window.backdrop.isWindowVisible)
        XCTAssertFalse(window.backdrop.isHiding)
    }

    // MARK: - StudioBackground transitions & hosting

    @MainActor
    func test_studioBackground_transitionKeyAndAnimationPolicy() {
        let transparent = StudioArtwork(theme: StudioTheme())
        var pondTheme = StudioTheme()
        pondTheme.backdrop = .pond
        let pond = StudioArtwork(theme: pondTheme)

        var pondDimmedTheme = pondTheme
        pondDimmedTheme.dim = 0.72
        let pondDimmed = StudioArtwork(theme: pondDimmedTheme)

        var nightTheme = StudioTheme()
        nightTheme.backdrop = .night
        let night = StudioArtwork(theme: nightTheme)

        var imageATheme = StudioTheme()
        imageATheme.backdrop = .image
        imageATheme.picture = UUID()
        let imageA = StudioArtwork(theme: imageATheme)

        var imageACroppedTheme = imageATheme
        imageACroppedTheme.cropX = 0.2
        imageACroppedTheme.cropY = 0.8
        let imageACropped = StudioArtwork(theme: imageACroppedTheme)

        var imageBTheme = StudioTheme()
        imageBTheme.backdrop = .image
        imageBTheme.picture = UUID()
        let imageB = StudioArtwork(theme: imageBTheme)

        let transparentKey = StudioBackground(artwork: transparent).backdropTransitionKey
        let pondKey = StudioBackground(artwork: pond).backdropTransitionKey
        let pondDimmedKey = StudioBackground(artwork: pondDimmed).backdropTransitionKey
        let nightKey = StudioBackground(artwork: night).backdropTransitionKey
        let imageAKey = StudioBackground(artwork: imageA).backdropTransitionKey
        let imageACroppedKey = StudioBackground(artwork: imageACropped).backdropTransitionKey
        let imageBKey = StudioBackground(artwork: imageB).backdropTransitionKey

        // Distinct backdrops produce distinct transition keys.
        XCTAssertNotEqual(transparentKey, pondKey)
        XCTAssertNotEqual(pondKey, nightKey)
        XCTAssertNotEqual(imageAKey, imageBKey)

        // Continuous slider edits (dim, cropX, cropY) preserve transition key for 60fps smoothness.
        XCTAssertEqual(pondKey, pondDimmedKey)
        XCTAssertEqual(imageAKey, imageACroppedKey)

        // Animation policy respects animateTransitions and reduceMotion.
        let normalAnim = StudioBackground.transitionAnimation(animateTransitions: true, reduceMotion: false)
        let rmAnim = StudioBackground.transitionAnimation(animateTransitions: true, reduceMotion: true)
        let disabledNormal = StudioBackground.transitionAnimation(animateTransitions: false, reduceMotion: false)
        let disabledRM = StudioBackground.transitionAnimation(animateTransitions: false, reduceMotion: true)
        XCTAssertEqual(normalAnim, Animation.Halo.surface(reduceMotion: false))
        XCTAssertEqual(rmAnim, Animation.Halo.surface(reduceMotion: true))
        XCTAssertNotEqual(normalAnim, rmAnim)
        XCTAssertNil(disabledNormal)
        XCTAssertNil(disabledRM)
    }

    @MainActor
    func test_studioBackground_hostingAcrossBackdrops_normalAndNonAnimated() {
        _ = NSApplication.shared
        let sequence: [StudioTheme.Backdrop] = [.transparent, .pond, .night, .blur, .dim, .transparent]

        for animate in [true, false] {
            let host = NSHostingView(
                rootView: StudioBackground(artwork: StudioArtwork(), center: .center, live: false, animateTransitions: animate)
            )
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 200)

            for style in sequence {
                var theme = StudioTheme()
                theme.backdrop = style
                theme.dim = 0.35
                host.rootView = StudioBackground(
                    artwork: StudioArtwork(theme: theme),
                    center: .center,
                    live: false,
                    animateTransitions: animate
                )
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.rootView.backdropTransitionKey.backdrop, style)
            }
        }
    }

    @MainActor
    func test_gridWindow_summonCoversFullScreenIncludingMenuBar() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }

        gridWindow.summon()

        let expectedScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? screen
        XCTAssertEqual(gridWindow.panel.frame.minX, expectedScreen.frame.minX, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.minY, expectedScreen.frame.minY, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.width, expectedScreen.frame.width, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.height, expectedScreen.frame.height, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(gridWindow.panel.frame.maxY, expectedScreen.frame.maxY - 0.5)
        XCTAssertEqual(
            state.gridState.menuBarInset,
            max(0, expectedScreen.frame.maxY - expectedScreen.visibleFrame.maxY),
            accuracy: 0.5
        )
    }

    @MainActor
    func test_blurBackdrop_skipsEnterScaleAndAvoidsTransformOnVisualEffectView() throws {
        XCTAssertEqual(
            StudioBackdropTransitionPolicy.enterInitialScale(reduceMotion: false, backdrop: .blur),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            StudioBackdropTransitionPolicy.enterInitialScale(reduceMotion: false, backdrop: .pond),
            StudioBackdropTransitionPolicy.normalEnterInitialScale,
            accuracy: 0.0001
        )

        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle
        var blur = StudioTheme()
        blur.backdrop = .blur
        state.artwork = StudioArtwork(theme: blur)

        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
    }

    // MARK: - RippleView Reduce Motion helpers

    func test_rippleView_initialScaleAndTimings_normalAndReduceMotion() {
        XCTAssertEqual(RippleView.initialScale(reduceMotion: false), 280.0 / 600.0, accuracy: 0.0001)
        XCTAssertEqual(RippleView.initialScale(reduceMotion: true), 1.0, accuracy: 0.0001)

        let normal = RippleView.timings(reduceMotion: false)
        XCTAssertEqual(normal.rise, 0.18, accuracy: 0.0001)
        XCTAssertEqual(normal.fade, 0.06, accuracy: 0.0001)

        let reduced = RippleView.timings(reduceMotion: true)
        XCTAssertEqual(reduced.rise, 0.05, accuracy: 0.0001)
        XCTAssertEqual(reduced.fade, 0.04, accuracy: 0.0001)
        XCTAssertLessThan(reduced.rise, normal.rise)
        XCTAssertLessThan(reduced.fade, normal.fade)
    }

    // MARK: - StudioActivity per-profile isolation

    @MainActor
    func test_studioActivity_perProfileStatusIsolation() {
        let activity = StudioActivity()
        let profileA = UUID()
        let profileB = UUID()
        let profileC = UUID()

        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")
        XCTAssertNil(activity.entry(for: nil))
        XCTAssertNil(activity.entry(for: profileA))
        XCTAssertNil(activity.entry(for: profileB))

        // Reporting against active profile A updates published state without leaking to B.
        activity.selectProfile(profileA)
        activity.report(.running, tool: "Codex")
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertNil(activity.entry(for: profileB))

        // Reporting against background profile B stores its entry without clobbering active A.
        activity.report(.needsInput, tool: "Claude", for: profileB)
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))

        // Switching to B surfaces B's status; A remains intact.
        activity.selectProfile(profileB)
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Claude")
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))

        // Switching to untouched profile C clears published state without erasing A or B.
        activity.selectProfile(profileC)
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")
        XCTAssertNil(activity.entry(for: profileC))
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))

        // Clearing A while B is active only clears A.
        activity.selectProfile(profileB)
        activity.report(nil, tool: "", for: profileA)
        XCTAssertNil(activity.entry(for: profileA))
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Claude")

        // Clearing active profile B clears both its stored entry and published state.
        activity.report(nil, tool: "")
        XCTAssertNil(activity.entry(for: profileB))
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        // Switching back to A reflects cleared status, and new updates on A stay isolated from B.
        activity.selectProfile(profileA)
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        activity.report(.done, tool: "Halo", for: profileA)
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.tool, "Halo")
        XCTAssertNil(activity.entry(for: profileB))

        activity.selectProfile(profileB)
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")
        activity.selectProfile(profileA)
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.tool, "Halo")

        // Fallback branch when no profile is selected yet (`activeProfileID == nil`).
        let globalActivity = StudioActivity()
        globalActivity.report(.running, tool: "Codex")
        XCTAssertEqual(globalActivity.status, .running)
        XCTAssertEqual(globalActivity.tool, "Codex")
        XCTAssertEqual(globalActivity.entry(for: nil), StudioActivity.Entry(status: .running, tool: "Codex"))
        globalActivity.report(nil, tool: "")
        XCTAssertNil(globalActivity.status)
        XCTAssertEqual(globalActivity.tool, "")
        XCTAssertNil(globalActivity.entry(for: nil))
    }

    // MARK: - Fade-out click-through & dismiss deadline fallback

    @MainActor
    func test_haloWindow_animatedDismissSetsClickThroughAndDeadline_andResummonRestoresInteractivity() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        // Prevent `HaloWindow.summon` from warping the host's physical mouse cursor.
        let priorVirtualPointer = getenv("HALO_VIRTUAL_POINTER").map { String(cString: $0) }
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

        let anchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: anchor)
        XCTAssertTrue(window.panel.isVisible)
        XCTAssertFalse(window.panel.ignoresMouseEvents, "summoned wheel must accept mouse events")
        XCTAssertFalse(window.hasActiveDismissDeadlineTask)

        // Animated dismiss immediately passes clicks through and arms the deadline fallback.
        window.dismiss(animated: true)
        XCTAssertTrue(window.panel.ignoresMouseEvents, "fading wheel must immediately ignore mouse events")
        XCTAssertTrue(window.hasActiveDismissDeadlineTask)

        // Rapid re-summon interrupts the fade, cancels the deadline, and restores interactivity.
        window.summon(at: anchor)
        XCTAssertFalse(window.panel.ignoresMouseEvents, "re-summon must restore mouse interactivity")
        XCTAssertFalse(window.hasActiveDismissDeadlineTask, "re-summon must cancel stale dismiss deadline")
        XCTAssertTrue(window.panel.isVisible)

        // Wait past the superseded 50ms fade + 60ms deadline to ensure stale callbacks are no-ops.
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(window.panel.isVisible, "stale dismiss must not orderOut re-summoned wheel")
        XCTAssertFalse(window.panel.ignoresMouseEvents)

        // Returning from grid mode restores interactivity on resumeCursorTracking.
        window.panel.ignoresMouseEvents = true
        window.resumeCursorTracking()
        XCTAssertFalse(window.panel.ignoresMouseEvents)

        // Animated dismiss finishes cleanly, clears deadline task, and resets alpha/progress.
        window.dismiss(animated: true)
        XCTAssertTrue(window.panel.ignoresMouseEvents)
        XCTAssertTrue(window.hasActiveDismissDeadlineTask)

        let dismissed = try await waitUntil {
            !window.panel.isVisible && !window.hasActiveDismissDeadlineTask
        }
        XCTAssertTrue(dismissed, "animated wheel dismiss should complete before timeout")
        XCTAssertEqual(window.panel.alphaValue, 1.0, accuracy: 0.0001)
        XCTAssertEqual(state.summonProgress, 0, accuracy: 0.0001)
        XCTAssertEqual(state.dismissProgress, 0, accuracy: 0.0001)
    }

    @MainActor
    func test_gridWindow_animatedDismissSetsClickThroughAndDeadline_andResummonCancelsCleanly() async throws {
        _ = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)
        gridWindow.reduceMotionOverride = true
        addTeardownBlock { gridWindow.dismiss(animated: false) }

        gridWindow.summon()
        XCTAssertTrue(gridWindow.panel.isVisible)
        XCTAssertFalse(gridWindow.panel.ignoresMouseEvents)
        XCTAssertFalse(gridWindow.hasActiveDismissDeadlineTask)

        // Animated dismiss immediately passes clicks through and arms the deadline fallback.
        gridWindow.dismiss(animated: true)
        XCTAssertTrue(gridWindow.panel.ignoresMouseEvents)
        XCTAssertTrue(gridWindow.hasActiveDismissDeadlineTask)

        // Rapid re-summon interrupts the fade, cancels the deadline, and restores mouse events.
        gridWindow.summon()
        XCTAssertFalse(gridWindow.panel.ignoresMouseEvents)
        XCTAssertFalse(gridWindow.hasActiveDismissDeadlineTask)
        XCTAssertTrue(gridWindow.panel.isVisible)

        try await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(gridWindow.panel.isVisible, "stale dismiss must not orderOut re-summoned grid")
        XCTAssertFalse(gridWindow.panel.ignoresMouseEvents)

        // Immediate non-animated dismiss cancels any in-flight deadline synchronously.
        gridWindow.dismiss(animated: true)
        XCTAssertTrue(gridWindow.hasActiveDismissDeadlineTask)
        gridWindow.dismiss(animated: false)
        XCTAssertFalse(gridWindow.hasActiveDismissDeadlineTask)
        XCTAssertFalse(gridWindow.panel.isVisible)

        // Full animated dismiss completes cleanly and resets alpha.
        gridWindow.summon()
        gridWindow.dismiss(animated: true)
        let dismissed = try await waitUntil {
            !gridWindow.panel.isVisible && !gridWindow.hasActiveDismissDeadlineTask
        }
        XCTAssertTrue(dismissed, "animated grid dismiss should complete before timeout")
        XCTAssertEqual(gridWindow.panel.alphaValue, 1.0, accuracy: 0.0001)
    }

    // MARK: - Zero-size StudioBackground Canvas guard & strict studioHex parsing

    @MainActor
    func test_studioBackground_zeroSizeCanvasRendersCleanlyForPondDawnAndNight() {
        _ = NSApplication.shared
        for style in [StudioTheme.Backdrop.pond, .dawn, .night] {
            var theme = StudioTheme()
            theme.backdrop = style
            let view = StudioBackground(
                artwork: StudioArtwork(theme: theme),
                center: .center,
                live: false,
                animateTransitions: false,
                opacityOverride: 1.0
            )
            .frame(width: 0, height: 0)

            let host = NSHostingView(rootView: view)
            host.frame = .zero
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            _ = renderer.cgImage
        }
    }

    func test_identityColor_fromStudioHex_rejectsSignedStringsAndParsesValidHex() throws {
        XCTAssertNil(IdentityColor.fromStudioHex("#+12345"))
        XCTAssertNil(IdentityColor.fromStudioHex("#-12345"))
        XCTAssertNil(IdentityColor.fromStudioHex("3A86FF"))
        XCTAssertNil(IdentityColor.fromStudioHex("#3A86F"))
        XCTAssertNil(IdentityColor.fromStudioHex("#3A86FFF"))
        XCTAssertNil(IdentityColor.fromStudioHex("#GGGGGG"))
        XCTAssertNil(IdentityColor.fromStudioHex("#１２３４５６"))
        XCTAssertNil(IdentityColor.fromStudioHex("#1\u{0301}234"))

        let expected = IdentityColor.fromSRGB(
            r: Double(0x3A) / 255.0,
            g: Double(0x86) / 255.0,
            b: Double(0xFF) / 255.0
        )
        for valid in ["#3A86FF", "#3a86ff"] {
            let parsed = try XCTUnwrap(IdentityColor.fromStudioHex(valid))
            XCTAssertEqual(parsed.lightness, expected.lightness, accuracy: 0.0001)
            XCTAssertEqual(parsed.chroma, expected.chroma, accuracy: 0.0001)
            XCTAssertEqual(parsed.hue, expected.hue, accuracy: 0.0001)
        }
    }

    // MARK: - StudioAgentPill macOS 13-25 fallback blending mode & chrome invariants

    @MainActor
    func test_studioWidgets_agentPillFallbackBlendingModeAndChromeInvariants() {
        XCTAssertEqual(StudioWidgets.agentPillFallbackBlendingMode(live: true), .behindWindow)
        XCTAssertEqual(StudioWidgets.agentPillFallbackBlendingMode(live: false), .withinWindow)

        let standard = StudioWidgets.agentPillChromeStyle(highContrast: false)
        let highContrast = StudioWidgets.agentPillChromeStyle(highContrast: true)

        XCTAssertEqual(standard.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.fallbackBackingOpacity, 0.48, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.8, accuracy: 0.0001)
        XCTAssertEqual(standard.statusTextOpacity, 0.88, accuracy: 0.0001)

        XCTAssertGreaterThan(highContrast.glassBackingOpacity, standard.glassBackingOpacity)
        XCTAssertGreaterThan(highContrast.fallbackBackingOpacity, standard.fallbackBackingOpacity)
        XCTAssertGreaterThan(highContrast.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThan(highContrast.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(highContrast.statusTextOpacity, standard.statusTextOpacity)
    }

    // MARK: - StudioBackground .blur transition suppression & injected AppPreferences

    func test_shouldAnimateBackdropTransition_suppressesEnterExitBlurAndHonorsAnimateFlag() {
        // Entering, exiting, or staying on .blur must never animate so NSVisualEffectView
        // never freezes opaque during a cross-fade transition.
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .blur, to: .transparent, animateTransitions: true))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .blur, to: .gradient, animateTransitions: true))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .blur, to: .pond, animateTransitions: true))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .gradient, to: .blur, animateTransitions: true))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .pond, to: .blur, animateTransitions: true))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .blur, to: .blur, animateTransitions: true))

        // Non-blur transitions animate when animateTransitions is true, and never when false.
        XCTAssertTrue(StudioBackground.shouldAnimateBackdropTransition(from: .pond, to: .night, animateTransitions: true))
        XCTAssertTrue(StudioBackground.shouldAnimateBackdropTransition(from: .gradient, to: .pond, animateTransitions: true))
        XCTAssertTrue(StudioBackground.shouldAnimateBackdropTransition(from: .transparent, to: .gradient, animateTransitions: true))
        XCTAssertTrue(StudioBackground.shouldAnimateBackdropTransition(from: .image, to: .image, animateTransitions: true))

        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .pond, to: .night, animateTransitions: false))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .gradient, to: .pond, animateTransitions: false))
        XCTAssertFalse(StudioBackground.shouldAnimateBackdropTransition(from: .blur, to: .gradient, animateTransitions: false))
    }

    @MainActor
    func test_studioBackground_acceptsIsolatedCustomPreferences() throws {
        _ = NSApplication.shared
        let suite = "com.halo.tests.studioBackground.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        let customPrefs = AppPreferences(defaults: defaults)
        customPrefs.backdropOpacity = 0.45

        var theme = StudioTheme()
        theme.backdrop = .gradient
        let view = StudioBackground(
            artwork: StudioArtwork(theme: theme),
            center: .center,
            live: false,
            animateTransitions: true,
            opacityOverride: nil,
            prefs: customPrefs
        )

        XCTAssertTrue(view.prefs === customPrefs)
        XCTAssertFalse(view.prefs === AppPreferences.shared)
        XCTAssertTrue(view.observesSharedPreferences)

        let host = NSHostingView(rootView: view.frame(width: 120, height: 80))
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 80)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    // MARK: - StudioActivity test-run isolation & profile pruning

    @MainActor
    func test_studioActivity_shouldReport_excludesTestDryRuns() {
        XCTAssertFalse(StudioActivity.shouldReport(isTest: true))
        XCTAssertTrue(StudioActivity.shouldReport(isTest: false))
    }

    @MainActor
    func test_studioActivity_prune_removesDeletedProfilesAndClearsPublishedWhenActivePruned() {
        let activity = StudioActivity()
        let profileA = UUID()
        let profileB = UUID()
        let profileC = UUID()

        activity.selectProfile(profileA)
        activity.report(.running, tool: "Codex", for: profileA)
        activity.report(.needsInput, tool: "Claude", for: profileB)
        activity.report(.failed, tool: "sd-cli", for: profileC)

        // Pruning only C keeps A (active) and B intact, including published status/tool.
        activity.prune(keeping: [profileA, profileB])
        XCTAssertNil(activity.entry(for: profileC))
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")

        // Pruning the active profile A removes A and clears published status/tool while retaining B.
        activity.prune(keeping: [profileB])
        XCTAssertNil(activity.entry(for: profileA))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        // Selecting remaining live profile B restores B's published status/tool.
        activity.selectProfile(profileB)
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Claude")
    }

    @MainActor
    func test_studioActivity_prune_activeDeletedClearsActiveProfilePreservesSiblingsAndNoOpEmitsZeroChanges() {
        let activity = StudioActivity()
        let profileA = UUID()
        let profileB = UUID()
        let profileC = UUID()

        var changeCount = 0
        let cancellable = activity.objectWillChange.sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        activity.selectProfile(profileA)
        activity.report(.running, tool: "Codex", for: profileA)
        activity.report(.needsInput, tool: "Claude", for: profileB)

        // Steady-state preference edit (all tracked profiles remain live) must emit zero objectWillChange.
        changeCount = 0
        activity.prune(keeping: [profileA, profileB, profileC])
        XCTAssertEqual(changeCount, 0, "steady-state prune with active profile must emit zero objectWillChange")
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))

        // Deleting active profile A while Studio is closed clears A's entry, published status/tool, and activeProfileID,
        // while preserving surviving sibling profile B.
        changeCount = 0
        activity.prune(keeping: [profileB, profileC])
        XCTAssertGreaterThan(changeCount, 0)
        XCTAssertNil(activity.entry(for: profileA))
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")
        XCTAssertNil(activity.entry(for: nil))

        // Repeated steady-state prune after active profile deletion emits zero objectWillChange.
        changeCount = 0
        activity.prune(keeping: [profileB, profileC])
        XCTAssertEqual(changeCount, 0, "no-op prune after deleting active profile must emit zero objectWillChange")

        // Verify activeProfileID was cleared: an unscoped report must not write back into deleted profile A.
        activity.report(.done, tool: "Unscoped")
        XCTAssertNil(activity.entry(for: profileA), "deleted activeProfileID must not be resurrected by unscoped report")
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.tool, "Unscoped")
        activity.report(nil, tool: "")
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        // Deleting an active profile that has no stored entry clears activeProfileID with zero objectWillChange,
        // preserving sibling B.
        activity.selectProfile(profileC)
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")
        changeCount = 0
        activity.prune(keeping: [profileB])
        XCTAssertEqual(changeCount, 0, "pruning an idle active profile with no stored entry must emit zero objectWillChange")
        XCTAssertEqual(activity.entry(for: profileB), StudioActivity.Entry(status: .needsInput, tool: "Claude"))

        activity.report(.failed, tool: "Unscoped")
        XCTAssertNil(activity.entry(for: profileC), "deleted idle activeProfileID must not be resurrected")
        activity.selectProfile(profileB)
        XCTAssertEqual(activity.status, .needsInput)
        XCTAssertEqual(activity.tool, "Claude")
    }

    // MARK: - Batch 139: Re-entrant StudioBackdropPanel.present Reduce Motion enterScale settle

    @MainActor
    func test_backdropPanel_reentrantPresentUnderReduceMotion_snapsEnterScaleWithoutAnimation() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var pond = StudioTheme()
        pond.backdrop = .pond
        var night = StudioTheme()
        night.backdrop = .night

        // 1. Already-visible branch: start under normal motion so enterScale == 1.018,
        // then enable Reduce Motion and re-enter present(...) while visible.
        backdrop.reduceMotionOverride = false
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        backdrop.reduceMotionOverride = true
        state.artwork = StudioArtwork(theme: night)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            backdrop.lastEnterScaleSettleWasAnimated,
            false,
            "already-visible re-entry under Reduce Motion must snap enterScale without scale animation"
        )

        // 2. wasHiding branch: reset cleanly, present under normal motion (enterScale == 1.018),
        // start an animated hide, then enable Reduce Motion and interrupt via present(...).
        backdrop.hide(animated: false)
        backdrop.reduceMotionOverride = false
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        backdrop.reduceMotionOverride = true
        state.artwork = StudioArtwork(theme: night)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            backdrop.lastEnterScaleSettleWasAnimated,
            false,
            "wasHiding re-entry under Reduce Motion must snap enterScale without scale animation"
        )
    }

    // MARK: - Batch 162: Non-scaling backdrop enterScale snap & StudioActivity nil-activeProfile isolation

    @MainActor
    func test_backdropPanel_switchAndHideInterruptOntoBlurOrDim_snapsEnterScaleWithoutAnimation() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle

        var pond = StudioTheme()
        pond.backdrop = .pond
        var blur = StudioTheme()
        blur.backdrop = .blur
        var dim = StudioTheme()
        dim.backdrop = .dim

        // 1. Mid-enter switch `.pond -> .blur` while already visible must snap enterScale synchronously without animation.
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        state.artwork = StudioArtwork(theme: blur)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            backdrop.lastEnterScaleSettleWasAnimated,
            false,
            "switching mid-enter from .pond to .blur must snap enterScale with animations disabled"
        )

        // 2. Mid-enter switch `.pond -> .dim` must also snap enterScale without animation.
        backdrop.hide(animated: false)
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        state.artwork = StudioArtwork(theme: dim)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            backdrop.lastEnterScaleSettleWasAnimated,
            false,
            "switching mid-enter from .pond to .dim must snap enterScale with animations disabled"
        )

        // 3. Hide-interrupt `.pond -> .blur` (wasHiding branch) must snap enterScale without animation.
        backdrop.hide(animated: false)
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        XCTAssertEqual(backdrop.model.enterScale, StudioBackdropTransitionPolicy.normalEnterInitialScale, accuracy: 0.0001)

        state.artwork = StudioArtwork(theme: blur)
        backdrop.present(behind: wheel, on: screen, state: state)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)
        XCTAssertEqual(backdrop.model.enterScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            backdrop.lastEnterScaleSettleWasAnimated,
            false,
            "interrupting hide from .pond onto .blur must snap enterScale with animations disabled"
        )
    }

    @MainActor
    func test_studioActivity_nilActiveProfile_crossProfileClearPruneAndNoOpSuppression() {
        let activity = StudioActivity()
        let profileA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let profileB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let profileC = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

        var changeCount = 0
        let cancellable = activity.objectWillChange.sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // Profile A starts running with activeProfileID == nil.
        activity.report(.running, tool: "Codex", for: profileA)
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")

        // No-op repeat report for A emits zero objectWillChange notifications.
        changeCount = 0
        activity.report(.running, tool: "Codex", for: profileA)
        XCTAssertEqual(changeCount, 0, "identical report must not emit redundant objectWillChange")

        // Another profile B reporting nil must NOT clobber A's active .running status and must emit zero changes.
        changeCount = 0
        activity.report(nil, tool: "", for: profileB)
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")
        XCTAssertEqual(activity.entry(for: profileA), StudioActivity.Entry(status: .running, tool: "Codex"))
        XCTAssertEqual(changeCount, 0, "clearing an absent background profile must not emit objectWillChange")

        // Profile B reports .failed (becomes published), then Profile B clears -> deterministically falls back to A (.running).
        activity.report(.failed, tool: "Claude", for: profileB)
        XCTAssertEqual(activity.status, .failed)
        XCTAssertEqual(activity.tool, "Claude")

        activity.report(nil, tool: "", for: profileB)
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")
        XCTAssertNil(activity.entry(for: profileB))

        // Add B (.failed) and C (.done); clearing C falls back to A (.running preferred over .failed).
        activity.report(.failed, tool: "sd-cli", for: profileB)
        activity.report(.done, tool: "Halo", for: profileC)
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.tool, "Halo")

        activity.report(nil, tool: "", for: profileC)
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")

        // Pruning B while A is published keeps A published (does not clear A).
        activity.prune(keeping: [profileA])
        XCTAssertNil(activity.entry(for: profileB))
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex")

        // No-op prune emits zero objectWillChange notifications.
        changeCount = 0
        activity.prune(keeping: [profileA])
        XCTAssertEqual(changeCount, 0, "no-op prune must not emit objectWillChange")

        // When two live profiles remain and the published one is pruned, fallback prefers .running over .failed,
        // and ties break deterministically by uuidString.
        activity.report(.running, tool: "WorkerB", for: profileB)
        activity.report(.done, tool: "WorkerC", for: profileC)
        XCTAssertEqual(activity.status, .done)
        XCTAssertEqual(activity.tool, "WorkerC")

        activity.prune(keeping: [profileA, profileB])
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.tool, "Codex", "profileA uuidString sorts before profileB")

        // Pruning all remaining profiles clears published status/tool cleanly.
        activity.prune(keeping: [])
        XCTAssertNil(activity.status)
        XCTAssertEqual(activity.tool, "")

        // No-op clear when already empty emits zero objectWillChange notifications.
        changeCount = 0
        activity.report(nil, tool: "")
        activity.report(nil, tool: "", for: profileA)
        XCTAssertEqual(changeCount, 0, "redundant nil reports must not emit objectWillChange")

        // With activeProfileID selected, redundant report and selectProfile also emit zero objectWillChange.
        activity.selectProfile(profileA)
        activity.report(.needsInput, tool: "Codex", for: profileA)
        changeCount = 0
        activity.report(.needsInput, tool: "Codex", for: profileA)
        activity.selectProfile(profileA)
        XCTAssertEqual(changeCount, 0, "identical report/selectProfile on active profile must emit zero objectWillChange")
    }

    // MARK: - Batch 179: StudioBackdropPanel.syncGeometry level, frame, and Z-order re-assertion

    @MainActor
    func test_backdropPanel_syncGeometry_resyncsLevelAndFrameWithoutResettingTransitionState() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main)
        let wheel = makeWheelPanel(on: screen)
        let backdrop = StudioBackdropPanel()
        backdrop.reduceMotionOverride = false
        addTeardownBlock { backdrop.hide(animated: false) }

        let state = HaloState()
        state.phase = .idle
        var pond = StudioTheme()
        pond.backdrop = .pond
        state.artwork = StudioArtwork(theme: pond)
        backdrop.present(behind: wheel, on: screen, state: state)

        let generation = backdrop.transitionGeneration
        let dwell = backdrop.model.dwellToken
        let enterScale = backdrop.model.enterScale
        let alpha = backdrop.currentAlphaValue
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertEqual(backdrop.panelLevel, NSWindow.Level(rawValue: wheel.level.rawValue - 1))

        // Simulate display topology / level drift while visible: move the backdrop
        // panel away from `screen.frame` and raise `wheel.level`.
        let shiftedWheel = NSRect(
            x: screen.visibleFrame.midX - 310,
            y: screen.visibleFrame.midY - 290,
            width: 620,
            height: 620
        )
        wheel.setFrame(shiftedWheel, display: false)
        let raisedLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 4)
        wheel.level = raisedLevel

        let staleBackdropFrame = NSRect(
            x: screen.frame.minX + 60,
            y: screen.frame.minY + 40,
            width: max(320, screen.frame.width - 120),
            height: max(240, screen.frame.height - 80)
        )
        backdrop._setPanelFrameForTests(staleBackdropFrame)
        XCTAssertNotEqual(backdrop.panelFrame, screen.frame)
        XCTAssertNotEqual(backdrop.panelLevel, NSWindow.Level(rawValue: raisedLevel.rawValue - 1))

        backdrop.syncGeometry(behind: wheel, on: screen)

        XCTAssertEqual(backdrop.panelLevel, NSWindow.Level(rawValue: raisedLevel.rawValue - 1))
        XCTAssertEqual(backdrop.panelFrame, screen.frame)
        let layout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
        let expectedReservedFrame = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: shiftedWheel,
            discDiameter: layout.discDiameter,
            wheelScale: state.wheelScale,
            hasProfileStrip: state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor
        )
        let expected = StudioBackdropGeometry(
            wheelFrame: shiftedWheel,
            reservedFrame: expectedReservedFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        XCTAssertEqual(backdrop.model.reserved, expected.reserved)
        XCTAssertEqual(backdrop.model.center, expected.center)
        XCTAssertEqual(backdrop.model.frameSize, screen.frame.size)
        XCTAssertEqual(backdrop.transitionGeneration, generation)
        XCTAssertEqual(backdrop.model.dwellToken, dwell)
        XCTAssertEqual(backdrop.model.enterScale, enterScale, accuracy: 0.0001)
        XCTAssertEqual(backdrop.currentAlphaValue, alpha, accuracy: 0.0001)
        XCTAssertFalse(backdrop.isHiding)
        XCTAssertTrue(backdrop.isWindowVisible)

        // While hiding (`isHiding == true`), syncGeometry remains a complete no-op
        // and must not mutate level, frame, or in-flight transition state.
        backdrop.hide(animated: true)
        XCTAssertTrue(backdrop.isHiding)
        let hidingGen = backdrop.transitionGeneration
        let hidingDwell = backdrop.model.dwellToken
        let hidingEnterScale = backdrop.model.enterScale
        let hidingLevel = backdrop.panelLevel
        let hidingAlpha = backdrop.currentAlphaValue

        wheel.level = NSWindow.Level(rawValue: raisedLevel.rawValue + 5)
        backdrop._setPanelFrameForTests(staleBackdropFrame)
        backdrop.syncGeometry(behind: wheel, on: screen)

        XCTAssertTrue(backdrop.isHiding)
        XCTAssertEqual(backdrop.panelLevel, hidingLevel)
        XCTAssertEqual(backdrop.panelFrame, staleBackdropFrame)
        XCTAssertEqual(backdrop.transitionGeneration, hidingGen)
        XCTAssertEqual(backdrop.model.dwellToken, hidingDwell)
        XCTAssertEqual(backdrop.model.enterScale, hidingEnterScale, accuracy: 0.0001)
        XCTAssertEqual(backdrop.currentAlphaValue, hidingAlpha, accuracy: 0.0001)
    }

    // MARK: - Batch 224 / Wave-97: Preserve in-flight backdrop fade-out when HaloWindow is inactive

    @MainActor
    func test_haloWindow_shouldImmediatelyHideBackdropWhenInactive_truthTable() {
        XCTAssertFalse(HaloWindow.shouldImmediatelyHideBackdropWhenInactive(isBackdropHiding: true))
        XCTAssertTrue(HaloWindow.shouldImmediatelyHideBackdropWhenInactive(isBackdropHiding: false))
    }

    @MainActor
    func test_haloWindow_setArtworkAndResumeCursorTracking_preserveInFlightFadeOut_andHideStaticResidualBackdrop() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.slotCount = 8
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0

        let window = HaloWindow(state: state)
        window.reduceMotionOverride = false
        window.backdrop.reduceMotionOverride = false
        addTeardownBlock { window.dismiss(animated: false) }

        let placement = RadialPanelFrame.placement(
            forAnchor: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY),
            in: screen.visibleFrame,
            panelSize: HaloUI.Geometry.totalDiameter * state.wheelScale,
            discSize: HaloUI.Geometry.haloDiameter * state.wheelScale
        )
        window.panel.setFrame(placement.frame, display: false)
        state.center = placement.center
        state.edgeAnchor = placement.edgeAnchor
        window.panel.orderFrontRegardless()

        var pond = StudioTheme()
        pond.backdrop = .pond
        var night = StudioTheme()
        night.backdrop = .night

        // 1. Present pond backdrop, then start animated dismiss (160ms backdrop fade-out).
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertFalse(window.backdrop.isHiding)

        window.dismiss(animated: true)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        let dismissHideGen = window.backdrop.transitionGeneration

        // Concurrent setArtwork(_:) while dismissing must update state.artwork WITHOUT hard-cutting fade-out.
        window.setArtwork(StudioArtwork(theme: night))
        XCTAssertEqual(state.artwork.theme.backdrop, .night)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding, "setArtwork must preserve in-flight dismiss backdrop fade-out")
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertEqual(window.backdrop.transitionGeneration, dismissHideGen)

        // Stray resumeCursorTracking() while dismissed must also preserve in-flight fade-out.
        window.resumeCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding, "resumeCursorTracking must preserve in-flight dismiss backdrop fade-out")
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertEqual(window.backdrop.transitionGeneration, dismissHideGen)

        // 2. Re-present cleanly, enter ALL grid via pauseCursorTracking() (animated fade-out).
        window.dismiss(animated: false)
        state.phase = .idle
        state.isGridMode = false
        window.panel.orderFrontRegardless()
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isWindowVisible)

        state.isGridMode = true
        window.pauseCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)
        let pauseHideGen = window.backdrop.transitionGeneration

        // setArtwork(_:) while ALL grid is active must NOT hard-cut pauseCursorTracking()'s fade-out.
        window.setArtwork(StudioArtwork(theme: night))
        XCTAssertEqual(state.artwork.theme.backdrop, .night)
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding, "setArtwork must preserve pauseCursorTracking backdrop fade-out")
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertEqual(window.backdrop.transitionGeneration, pauseHideGen)

        // resumeCursorTracking() while isGridMode is still true must NOT hard-cut fade-out.
        window.resumeCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isHiding)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertEqual(window.backdrop.transitionGeneration, pauseHideGen)

        // 3. Static non-hiding residual backdrop when wheel becomes inactive MUST still be hidden immediately.
        window.dismiss(animated: false)
        state.phase = .idle
        state.isGridMode = false
        window.panel.orderFrontRegardless()
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertFalse(window.backdrop.isHiding)

        // Simulate wheel turning inactive without starting an animated hide (static residual backdrop).
        state.phase = .hidden
        window.setArtwork(StudioArtwork(theme: night))
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertFalse(window.backdrop.isWindowVisible, "static residual backdrop must hide immediately on inactive setArtwork")
        XCTAssertFalse(window.backdrop.isHiding)

        // Repeat residual check for resumeCursorTracking().
        state.phase = .idle
        window.setArtwork(StudioArtwork(theme: pond))
        XCTAssertTrue(window.isBackdropPresented)
        XCTAssertTrue(window.backdrop.isWindowVisible)
        XCTAssertFalse(window.backdrop.isHiding)

        state.phase = .hidden
        window.resumeCursorTracking()
        XCTAssertFalse(window.isBackdropPresented)
        XCTAssertFalse(window.backdrop.isWindowVisible, "static residual backdrop must hide immediately on inactive resumeCursorTracking")
        XCTAssertFalse(window.backdrop.isHiding)
    }

    // MARK: - DwellWidgets post-sleep guard

    func test_dwellWidgets_shouldMarkReady_truthTable() {
        let cases: [(isCancelled: Bool, isIdle: Bool, expected: Bool)] = [
            (false, true, true),
            (false, false, false),
            (true, true, false),
            (true, false, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                DwellWidgets.shouldMarkReady(
                    isCancelled: entry.isCancelled,
                    isIdle: entry.isIdle
                ),
                entry.expected,
                "isCancelled=\(entry.isCancelled), isIdle=\(entry.isIdle)"
            )
        }
    }

    // MARK: - Multi-display Wheel -> ALL screen parity (HaloGridWindow.resolveTargetScreenIndex)

    func test_gridWindow_resolveTargetScreenIndex_preferredScreenWinsOverCursorAndMain() {
        let displayA = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayB = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let screens = [displayA, displayB]

        // Wheel is on Display A while cursor moved across onto Display B (which is also main).
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: displayA,
                cursor: CGPoint(x: 2100, y: 500),
                screenFrames: screens,
                mainScreenFrame: displayB
            ),
            0
        )

        // Wheel is on Display B while cursor moved onto Display A.
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: displayB,
                cursor: CGPoint(x: 400, y: 400),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            1
        )

        // Sub-point rounding drift (<= 0.5pt) on preferredScreenFrame still matches Display B.
        let slightlyShiftedB = CGRect(x: 1440.25, y: -0.25, width: 1920.25, height: 1079.75)
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: slightlyShiftedB,
                cursor: CGPoint(x: 200, y: 200),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            1
        )
    }

    func test_gridWindow_resolveTargetScreenIndex_disconnectedOrInvalidPreferredFallsBackToCursor() {
        let displayA = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayB = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let disconnectedC = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let screens = [displayA, displayB]

        // Disconnected preferred screen falls back to Display B containing cursor.
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: disconnectedC,
                cursor: CGPoint(x: 2000, y: 400),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            1
        )

        // Invalid / non-finite preferred frames also fall back cleanly to cursor screen.
        let invalidRects: [CGRect] = [
            .null,
            .zero,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: 0, height: 900),
        ]
        for invalid in invalidRects {
            XCTAssertEqual(
                HaloGridWindow.resolveTargetScreenIndex(
                    preferredScreenFrame: invalid,
                    cursor: CGPoint(x: 2000, y: 400),
                    screenFrames: screens,
                    mainScreenFrame: displayA
                ),
                1
            )
        }

        // Shared border (x == 1440) preserves RadialPanelFrame half-open ownership (Display B).
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: 1440, y: 450),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            1
        )

        // Outer top-right inclusive edge of Display B resolves to Display B.
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: 3360, y: 1080),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            1
        )
    }

    func test_gridWindow_resolveTargetScreenIndex_offScreenCursorFallsBackToMainThenZeroThenNil() {
        let displayA = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayB = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let disconnectedMain = CGRect(x: 5000, y: 0, width: 1280, height: 800)
        let screens = [displayA, displayB]

        // Off-screen finite cursor (even though closer to Display A) falls back to mainScreenFrame (Display B).
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: -500, y: -500),
                screenFrames: screens,
                mainScreenFrame: displayB
            ),
            1
        )

        // Off-screen finite cursor closer to Display B still falls back to mainScreenFrame (Display A).
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: 9999, y: 9999),
                screenFrames: screens,
                mainScreenFrame: displayA
            ),
            0
        )

        // Non-finite cursor falls back to mainScreenFrame.
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: CGFloat.nan, y: 200),
                screenFrames: screens,
                mainScreenFrame: displayB
            ),
            1
        )

        // Missing or unmatched mainScreenFrame falls back to index 0.
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: 9999, y: 9999),
                screenFrames: screens,
                mainScreenFrame: nil
            ),
            0
        )
        XCTAssertEqual(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: nil,
                cursor: CGPoint(x: 9999, y: 9999),
                screenFrames: screens,
                mainScreenFrame: disconnectedMain
            ),
            0
        )

        // Empty screenFrames returns nil regardless of preferred/cursor/main inputs.
        XCTAssertNil(
            HaloGridWindow.resolveTargetScreenIndex(
                preferredScreenFrame: displayA,
                cursor: CGPoint(x: 200, y: 200),
                screenFrames: [],
                mainScreenFrame: displayA
            )
        )
    }

    @MainActor
    func test_gridWindow_summonWithPreferredScreen_coversPreferredScreenFrame() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)
        addTeardownBlock { gridWindow.dismiss(animated: false) }

        gridWindow.summon(preferredScreen: screen)
        XCTAssertEqual(gridWindow.panel.frame.minX, screen.frame.minX, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.minY, screen.frame.minY, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.width, screen.frame.width, accuracy: 0.5)
        XCTAssertEqual(gridWindow.panel.frame.height, screen.frame.height, accuracy: 0.5)
    }

    // MARK: - StudioBackdropGeometry.visibleReservedFrame (Batch 328 / F3)

    func test_visibleReservedFrame_topCenterClockStaysAtPreferredOn1440x820WithAndWithoutProfileStrip() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let area = CGRect(origin: .zero, size: visible.size)
        let discDiameter: CGFloat = 380
        let panelDiameter: CGFloat = discDiameter + 280
        let wheelScale: CGFloat = 1.0
        let panelFrame = CGRect(
            x: visible.midX - panelDiameter / 2,
            y: visible.midY - panelDiameter / 2,
            width: panelDiameter,
            height: panelDiameter
        )

        let clock = StudioTheme.Widget(x: 0.5, y: 0.02)
        let clockSize = CGSize(width: 166, height: 72)
        // Exact expected preferred top-center coordinates inside `area.insetBy(dx: 10, dy: 10)`:
        // x = 10 + (1420 - 166) * 0.5 = 637
        // y = 10 + (800 - 72) * 0.02 = 24.56 (maxY = 96.56)
        let expectedPreferred = CGRect(x: 637, y: 24.56, width: 166, height: 72)

        for hasProfileStrip in [false, true] {
            let reservedScreen = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: hasProfileStrip,
                edgeAnchor: .none
            )
            let geometry = StudioBackdropGeometry(
                wheelFrame: panelFrame,
                reservedFrame: reservedScreen,
                screenFrame: screen,
                visibleFrame: visible
            )

            // Exact top margin math in visible-frame y-down coordinates:
            // panelFrame.maxY = 740 -> without strip disc top is 410 + 190 = 600 -> y-down minY = 220;
            // with strip top extends to 740 - 38 = 702 -> y-down minY = 118 (inflated minY = 110 > 96.56).
            let expectedReservedMinY: CGFloat = hasProfileStrip ? 118 : 220
            XCTAssertEqual(geometry.reserved.minY, expectedReservedMinY, accuracy: 0.001)
            XCTAssertGreaterThan(
                geometry.reserved.insetBy(dx: -8, dy: -8).minY,
                expectedPreferred.maxY,
                "Clock bottom (\(expectedPreferred.maxY)) must clear inflated reserved top (hasProfileStrip=\(hasProfileStrip))"
            )

            let placed = try XCTUnwrap(
                StudioGeometry.widget(clock, size: clockSize, in: area, avoiding: [geometry.reserved]),
                "Clock must remain visible (hasProfileStrip=\(hasProfileStrip))"
            )
            XCTAssertEqual(placed.minX, expectedPreferred.minX, accuracy: 0.01)
            XCTAssertEqual(placed.minY, expectedPreferred.minY, accuracy: 0.01)
            XCTAssertEqual(placed.width, expectedPreferred.width, accuracy: 0.01)
            XCTAssertEqual(placed.height, expectedPreferred.height, accuracy: 0.01)
        }
    }

    func test_visibleReservedFrame_agentStatusAndScaledClockRemainVisibleOn1280x720At135Percent() throws {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let area = CGRect(origin: .zero, size: visible.size)
        let discDiameter: CGFloat = 380
        let panelDiameter: CGFloat = discDiameter + 280
        let wheelScale: CGFloat = 1.35
        let scaledPanel = panelDiameter * wheelScale
        let panelFrame = CGRect(
            x: visible.midX - scaledPanel / 2,
            y: visible.midY - scaledPanel / 2,
            width: scaledPanel,
            height: scaledPanel
        )

        let clock = StudioTheme.Widget(x: 0.5, y: 0.02)
        let clockSize = CGSize(width: 232, height: 101)
        let agent = StudioTheme.Widget(x: 0.96, y: 0.06)
        let agentSize = CGSize(width: 214, height: 54)

        for hasProfileStrip in [false, true] {
            let reservedScreen = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: hasProfileStrip,
                edgeAnchor: .none
            )
            let geometry = StudioBackdropGeometry(
                wheelFrame: panelFrame,
                reservedFrame: reservedScreen,
                screenFrame: screen,
                visibleFrame: visible
            )
            let inflatedReserved = geometry.reserved.insetBy(dx: -8, dy: -8)

            let clockFrame = try XCTUnwrap(
                StudioGeometry.widget(clock, size: clockSize, in: area, avoiding: [geometry.reserved]),
                "Scaled clock must stay visible on 1280x720 at 1.35x (hasProfileStrip=\(hasProfileStrip))"
            )
            XCTAssertFalse(
                inflatedReserved.intersects(clockFrame),
                "Clock frame must not overlap inflated reserved rect"
            )

            let agentFrame = try XCTUnwrap(
                StudioGeometry.widget(agent, size: agentSize, in: area, avoiding: [geometry.reserved, clockFrame]),
                "Agent status pill must stay visible on 1280x720 at 1.35x (hasProfileStrip=\(hasProfileStrip))"
            )
            XCTAssertFalse(
                inflatedReserved.intersects(agentFrame),
                "Agent status frame must not overlap inflated reserved rect"
            )
            XCTAssertFalse(
                clockFrame.insetBy(dx: -8, dy: -8).intersects(agentFrame),
                "Agent status frame must not overlap clock frame"
            )
        }
    }

    func test_visibleReservedFrame_profileStripExpandsVerticallyOnly_andPreservesBackdropCenter() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let discDiameter: CGFloat = 380
        let wheelScale: CGFloat = 1.1
        let scaledDisc = discDiameter * wheelScale
        let panelFrame = CGRect(x: 320, y: 90, width: 726, height: 726)

        let bare = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: false,
            edgeAnchor: .none
        )
        let topStrip = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none
        )
        let bottomAnchorTopStrip = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .bottom
        )
        let topAnchorBottomStrip = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .top
        )

        // Width never widens beyond discDiameter * wheelScale.
        XCTAssertEqual(bare.width, scaledDisc, accuracy: 0.001)
        XCTAssertEqual(topStrip.width, scaledDisc, accuracy: 0.001)
        XCTAssertEqual(bottomAnchorTopStrip.width, scaledDisc, accuracy: 0.001)
        XCTAssertEqual(topAnchorBottomStrip.width, scaledDisc, accuracy: 0.001)
        XCTAssertEqual(topStrip.minX, bare.minX, accuracy: 0.001)
        XCTAssertEqual(topAnchorBottomStrip.minX, bare.minX, accuracy: 0.001)

        // edgeAnchor != .top expands toward top of panelFrame (larger y in AppKit y-up).
        let stripInset = 38 * wheelScale
        XCTAssertEqual(topStrip.minY, bare.minY, accuracy: 0.001)
        XCTAssertEqual(topStrip.maxY, panelFrame.maxY - stripInset, accuracy: 0.001)
        XCTAssertGreaterThan(topStrip.maxY, bare.maxY)
        XCTAssertEqual(bottomAnchorTopStrip, topStrip)

        // edgeAnchor == .top expands toward bottom of panelFrame (smaller y in AppKit y-up).
        XCTAssertEqual(topAnchorBottomStrip.maxY, bare.maxY, accuracy: 0.001)
        XCTAssertEqual(topAnchorBottomStrip.minY, panelFrame.minY + stripInset, accuracy: 0.001)
        XCTAssertLessThan(topAnchorBottomStrip.minY, bare.minY)

        // Backdrop radial gradient center remains anchored on wheelFrame center despite asymmetric reserved rect.
        let bareGeo = StudioBackdropGeometry(
            wheelFrame: panelFrame,
            reservedFrame: bare,
            screenFrame: screen,
            visibleFrame: visible
        )
        let topStripGeo = StudioBackdropGeometry(
            wheelFrame: panelFrame,
            reservedFrame: topStrip,
            screenFrame: screen,
            visibleFrame: visible
        )
        let bottomStripGeo = StudioBackdropGeometry(
            wheelFrame: panelFrame,
            reservedFrame: topAnchorBottomStrip,
            screenFrame: screen,
            visibleFrame: visible
        )

        XCTAssertEqual(topStripGeo.center.x, bareGeo.center.x, accuracy: 0.0001)
        XCTAssertEqual(topStripGeo.center.y, bareGeo.center.y, accuracy: 0.0001)
        XCTAssertEqual(bottomStripGeo.center.x, bareGeo.center.x, accuracy: 0.0001)
        XCTAssertEqual(bottomStripGeo.center.y, bareGeo.center.y, accuracy: 0.0001)
        XCTAssertNotEqual(topStripGeo.reserved.midY, bareGeo.reserved.midY)
        XCTAssertNotEqual(bottomStripGeo.reserved.midY, bareGeo.reserved.midY)

        // Disc larger than panel clamps cleanly to panel's shorter side.
        let oversized = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: 900,
            wheelScale: 1.5,
            hasProfileStrip: false,
            edgeAnchor: .none
        )
        XCTAssertEqual(oversized.width, panelFrame.width, accuracy: 0.001)
        XCTAssertEqual(oversized.height, panelFrame.height, accuracy: 0.001)
    }

    func test_visibleReservedFrame_invalidInputsFallbackToPanelFrame() {
        let validPanel = CGRect(x: 200, y: 120, width: 660, height: 660)

        let invalidPanels: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: -100, height: 400),
            CGRect(x: 0, y: 0, width: 400, height: 0),
            CGRect(x: CGFloat.nan, y: 0, width: 400, height: 400),
            CGRect(x: 0, y: CGFloat.infinity, width: 400, height: 400),
        ]
        for panel in invalidPanels {
            let result = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panel,
                discDiameter: 380,
                wheelScale: 1.0,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            if panel.isNull {
                XCTAssertTrue(result.isNull)
            } else if panel.origin.x.isNaN {
                XCTAssertTrue(result.origin.x.isNaN)
            } else {
                XCTAssertEqual(result, panel)
            }
        }

        for invalidDisc: CGFloat in [0, -1, .nan, .infinity, -.infinity] {
            let result = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: validPanel,
                discDiameter: invalidDisc,
                wheelScale: 1.0,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(result, validPanel, "Invalid discDiameter=\(invalidDisc) should fallback to panelFrame")
        }

        for invalidScale: CGFloat in [0, -0.5, .nan, .infinity, -.infinity] {
            let result = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: validPanel,
                discDiameter: 380,
                wheelScale: invalidScale,
                hasProfileStrip: true,
                edgeAnchor: .top
            )
            XCTAssertEqual(result, validPanel, "Invalid wheelScale=\(invalidScale) should fallback to panelFrame")
        }

        // Overflowing discDiameter * wheelScale also safely falls back to panelFrame.
        let overflowResult = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: validPanel,
            discDiameter: .greatestFiniteMagnitude,
            wheelScale: 2.0,
            hasProfileStrip: true,
            edgeAnchor: .none
        )
        XCTAssertEqual(overflowResult, validPanel)
    }
}
