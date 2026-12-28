import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class Round2OverlayPolishTests: XCTestCase {
    // MARK: - Light-mode ArcChipChrome gated & idle contrast thresholds

    func test_arcChipChrome_lightModeGatedAndIdleContrastThresholds() {
        let lightNormal = ArcChipChrome(isDark: false, highContrast: false)
        let lightHC = ArcChipChrome(isDark: false, highContrast: true)

        // Gated glyph in Light mode must clear legibility floor (>= 0.44) while
        // remaining clearly dimmer than active/idle glyphs.
        XCTAssertGreaterThanOrEqual(lightNormal.glyphGatedAlpha, 0.44)
        XCTAssertLessThan(lightNormal.glyphGatedAlpha, lightNormal.idleGlyphLightAlpha)
        XCTAssertGreaterThanOrEqual(lightNormal.idleGlyphLightAlpha - lightNormal.glyphGatedAlpha, 0.18)

        // Idle rim in Light mode must remain visible over bright desktops (>= 0.18).
        XCTAssertGreaterThanOrEqual(lightNormal.strokeIdleAlpha, 0.18)
        XCTAssertLessThan(lightNormal.strokeIdleAlpha, lightHC.strokeIdleAlpha)

        // Legacy (macOS 13-25) Light gated fill clears 0.56 floor while staying
        // dimmer than non-gated and High Contrast fills.
        XCTAssertGreaterThanOrEqual(lightNormal.legacyFillGatedAlpha, 0.54)
        XCTAssertLessThan(lightNormal.legacyFillGatedAlpha, lightNormal.legacyFillAlpha)
        XCTAssertLessThan(lightNormal.legacyFillGatedAlpha, lightHC.legacyFillGatedAlpha)

        // Liquid Glass (macOS 26+) Light overlay fill clears floor while staying
        // dimmer than non-gated and High Contrast overlays.
        XCTAssertGreaterThanOrEqual(lightNormal.glassOverlayFillGatedAlpha, 0.20)
        XCTAssertLessThan(lightNormal.glassOverlayFillGatedAlpha, lightNormal.glassOverlayFillAlpha)
        XCTAssertLessThan(lightNormal.glassOverlayFillGatedAlpha, lightHC.glassOverlayFillGatedAlpha)

        // High Contrast strictly reinforces Light-mode gated glyph & shadow.
        XCTAssertGreaterThan(lightHC.glyphGatedAlpha, lightNormal.glyphGatedAlpha)
        XCTAssertGreaterThan(lightHC.dropShadowAlpha, lightNormal.dropShadowAlpha)
    }

    // MARK: - OnboardingOverlay window level, exit timing, Reduce Motion & hosting

    func test_onboardingOverlay_panelLevelSitsAboveHaloAndStudioBackdrop() {
        let overPopUp = OnboardingOverlay.panelLevel(over: .popUpMenu)
        XCTAssertGreaterThan(overPopUp.rawValue, NSWindow.Level.popUpMenu.rawValue)
        XCTAssertEqual(overPopUp.rawValue, NSWindow.Level.popUpMenu.rawValue + 1)

        let overNormal = OnboardingOverlay.panelLevel(over: .normal)
        XCTAssertGreaterThanOrEqual(overNormal.rawValue, NSWindow.Level.floating.rawValue + 1)
        XCTAssertEqual(overNormal.rawValue, NSWindow.Level.floating.rawValue + 1)

        let overFloating = OnboardingOverlay.panelLevel(over: .floating)
        XCTAssertEqual(overFloating.rawValue, NSWindow.Level.floating.rawValue + 1)

        let overMax = OnboardingOverlay.panelLevel(over: NSWindow.Level(rawValue: .max))
        XCTAssertEqual(overMax.rawValue, .max)
    }

    func test_onboardingOverlay_presentOverPopUpMenuAnchorUsesElevatedLevel() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let anchor = NSPanel(
            contentRect: NSRect(x: 300, y: 300, width: 320, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        anchor.level = .popUpMenu
        addTeardownBlock { anchor.orderOut(nil) }

        let overlay = OnboardingOverlay()
        overlay.present(over: anchor, trigger: .leftOption)
        defer { overlay.dismiss() }

        let level = try XCTUnwrap(overlay.windowLevel)
        XCTAssertGreaterThan(level.rawValue, NSWindow.Level.popUpMenu.rawValue)

        let behavior = try XCTUnwrap(overlay.windowCollectionBehavior)
        XCTAssertTrue(behavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(behavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(behavior.contains(.ignoresCycle))
    }

    func test_onboardingOverlay_panelDisablesHidesOnDeactivateAndCanHide() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let anchor = NSPanel(
            contentRect: NSRect(x: 300, y: 300, width: 320, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        anchor.level = .popUpMenu
        addTeardownBlock { anchor.orderOut(nil) }

        let overlay = OnboardingOverlay()
        overlay.reduceMotionOverride = true
        addTeardownBlock {
            overlay.dismiss()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }

        overlay.present(over: anchor, trigger: .leftOption)

        XCTAssertEqual(overlay.windowHidesOnDeactivate, false)
        XCTAssertEqual(overlay.windowCanHide, false)
    }

    func test_onboardingOverlay_exitIsShorterThanEntranceAndRespectsReduceMotion() {
        let normalEnter = OnboardingOverlay.entranceDuration(reduceMotion: false)
        let normalExit = OnboardingOverlay.dismissDuration(reduceMotion: false)
        XCTAssertEqual(normalExit, 0.11, accuracy: 0.0001)
        XCTAssertLessThan(normalExit, normalEnter)

        let rmEnter = OnboardingOverlay.entranceDuration(reduceMotion: true)
        let rmExit = OnboardingOverlay.dismissDuration(reduceMotion: true)
        XCTAssertEqual(rmEnter, 0.05, accuracy: 0.0001)
        XCTAssertEqual(rmExit, 0.04, accuracy: 0.0001)
        XCTAssertLessThan(rmExit, rmEnter)
        XCTAssertLessThan(rmExit, normalExit)
    }

    func test_onboardingChip_reduceMotionDropsOffsetAndCollapsesFade() {
        XCTAssertEqual(OnboardingChip.initialOffsetY(reduceMotion: false), -4)
        XCTAssertEqual(OnboardingChip.initialOffsetY(reduceMotion: true), 0)
        XCTAssertEqual(OnboardingChip.entryDuration(reduceMotion: false), 0.22, accuracy: 0.0001)
        XCTAssertEqual(OnboardingChip.entryDuration(reduceMotion: true), 0.05, accuracy: 0.0001)
    }

    func test_onboardingChip_hostsCleanlyAcrossAppearancesAndHighContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let chip = OnboardingChip(
                    gestureFlow: "Double-tap ⌥ · move · release",
                    isHighContrast: highContrast
                )
                .environment(\.colorScheme, scheme)

                let hosting = NSHostingView(rootView: chip)
                hosting.frame = NSRect(x: 0, y: 0, width: 468, height: 186)
                hosting.layoutSubtreeIfNeeded()
                XCTAssertGreaterThanOrEqual(hosting.fittingSize.width, 368)
                XCTAssertGreaterThanOrEqual(hosting.fittingSize.height, 86)
            }
        }
    }

    func test_onboardingOverlay_rapidDismissAndRepresentDoesNotRace() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let anchor = NSPanel(
            contentRect: NSRect(x: 300, y: 300, width: 320, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        addTeardownBlock { anchor.orderOut(nil) }

        let overlay = OnboardingOverlay()
        overlay.present(over: anchor, trigger: .leftOption)
        // Double dismiss should be idempotent via `isDismissing` guard.
        overlay.dismiss()
        overlay.dismiss()
        // Immediate re-present before the first fade completes must not be
        // ordered out by the stale completion handler.
        overlay.present(over: anchor, trigger: .command)
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
        overlay.dismiss()
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
    }

    // MARK: - HoneycombGridView empty search & hosting

    func test_honeycombGridView_emptySearchStateAndClearSearchHostsCleanly() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        state.gridState.apps = [
            GridState.GridApp(
                bundleID: "com.apple.Finder",
                name: "Finder",
                url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
            ),
            GridState.GridApp(
                bundleID: "com.apple.Safari",
                name: "Safari",
                url: URL(fileURLWithPath: "/Applications/Safari.app")
            ),
        ]
        state.gridState.searchQuery = "zzzz-no-match"
        XCTAssertTrue(state.gridState.filteredApps.isEmpty)

        for scheme: ColorScheme in [.dark, .light] {
            let view = HoneycombGridView(state: state)
                .environment(\.colorScheme, scheme)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 960, height: 640)
            hosting.layoutSubtreeIfNeeded()
            XCTAssertEqual(hosting.bounds.width, 960, accuracy: 0.5)
            XCTAssertEqual(hosting.bounds.height, 640, accuracy: 0.5)
        }

        // Verify the CTA action (`clearSearch`) restores the full app list.
        state.gridState.clearSearch()
        XCTAssertEqual(state.gridState.searchQuery, "")
        XCTAssertEqual(state.gridState.filteredApps.count, 2)
    }

    // MARK: - RadialView label chip rim & Action Arc hosting

    func test_radialView_hostsCleanlyAcrossDarkLightAndHighContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let previousHC = AppPreferences.shared.highContrastWheel
        addTeardownBlock {
            AppPreferences.shared.highContrastWheel = previousHC
        }

        let state = HaloState()
        state.slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.18, hue: 230),
                runState: .running
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.apple.Finder", name: "Finder"),
                identityColor: IdentityColor(lightness: 0.66, chroma: 0.14, hue: 210),
                runState: .launchable
            ),
        ]
        state.phase = .hovering(0)
        state.summonProgress = 1

        let side = HaloUI.Geometry.totalDiameter
        for highContrast in [false, true] {
            AppPreferences.shared.highContrastWheel = highContrast
            for scheme: ColorScheme in [.dark, .light] {
                let view = RadialView(state: state)
                    .environment(\.colorScheme, scheme)
                let hosting = NSHostingView(rootView: view)
                hosting.frame = NSRect(x: 0, y: 0, width: side, height: side)
                hosting.layoutSubtreeIfNeeded()
                XCTAssertEqual(hosting.fittingSize.width, side, accuracy: 1.0)
                XCTAssertEqual(hosting.fittingSize.height, side, accuracy: 1.0)
            }
        }
    }

    // MARK: - Live screen-parameter refit on HaloWindow & HaloGridWindow

    func test_haloWindow_screenParametersChange_refitsWhenVisibleAndIsNoOpWhenHidden() async throws {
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

        // Hidden before summon: screen parameter notification must be a no-op.
        let hiddenSentinel = NSRect(x: 42, y: 84, width: window.panel.frame.width, height: window.panel.frame.height)
        window.panel.setFrame(hiddenSentinel, display: false)
        let frameBeforeHiddenNotification = window.panel.frame
        let updatesWhileHidden = window.panelFrameUpdateCount
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(window.panelFrameUpdateCount, updatesWhileHidden)
        XCTAssertEqual(window.panel.frame, frameBeforeHiddenNotification)

        // Visible: posting screen parameter notification refits the panel back to the live screen.
        let anchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: anchor)
        XCTAssertTrue(window.panel.isVisible)
        let expectedFrame = window.panel.frame

        let driftedFrame = NSRect(
            x: screen.visibleFrame.minX - 500,
            y: screen.visibleFrame.minY - 500,
            width: expectedFrame.width,
            height: expectedFrame.height
        )
        window.panel.setFrame(driftedFrame, display: false)
        let updatesBeforeRefit = window.panelFrameUpdateCount
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertGreaterThan(window.panelFrameUpdateCount, updatesBeforeRefit)
        XCTAssertEqual(window.panel.frame.origin.x, expectedFrame.origin.x, accuracy: 1.0)
        XCTAssertEqual(window.panel.frame.origin.y, expectedFrame.origin.y, accuracy: 1.0)
        XCTAssertEqual(window.panel.frame.size.width, expectedFrame.size.width, accuracy: 1.0)
        XCTAssertEqual(window.panel.frame.size.height, expectedFrame.size.height, accuracy: 1.0)

        // Hidden again after dismiss: notification is a no-op again.
        window.dismiss(animated: false)
        let updatesAfterDismiss = window.panelFrameUpdateCount
        window.panel.setFrame(hiddenSentinel, display: false)
        let frameBeforePostDismissNotification = window.panel.frame
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(window.panelFrameUpdateCount, updatesAfterDismiss)
        XCTAssertEqual(window.panel.frame, frameBeforePostDismissNotification)
    }

    func test_haloGridWindow_screenParametersChange_refitsFrameAndMenuBarInsetWhenVisibleAndIsNoOpWhenHidden() async throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)
        gridWindow.reduceMotionOverride = true
        addTeardownBlock { gridWindow.dismiss(animated: false) }

        // Hidden before summon: screen parameter notification must be a no-op.
        let hiddenSentinel = NSRect(x: 24, y: 48, width: 240, height: 180)
        gridWindow.panel.setFrame(hiddenSentinel, display: false)
        state.gridState.menuBarInset = 123
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(gridWindow.panel.frame, hiddenSentinel)
        XCTAssertEqual(state.gridState.menuBarInset, 123)

        // Visible: posting screen parameter notification refits frame and menuBarInset.
        state.isGridMode = true
        gridWindow.summon()
        XCTAssertTrue(gridWindow.panel.isVisible)
        let activeScreen = gridWindow.panel.screen ?? screen
        let expectedFrame = activeScreen.frame
        let expectedMenuBarInset = max(0, activeScreen.frame.maxY - activeScreen.visibleFrame.maxY)

        let visibleSentinel = NSRect(
            x: activeScreen.frame.minX + 24,
            y: activeScreen.frame.minY + 48,
            width: 240,
            height: 180
        )
        gridWindow.panel.setFrame(visibleSentinel, display: false)
        state.gridState.menuBarInset = 123
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(gridWindow.panel.frame, expectedFrame)
        XCTAssertEqual(state.gridState.menuBarInset, expectedMenuBarInset, accuracy: 0.5)

        // Hidden again after dismiss: notification is a no-op again.
        state.isGridMode = false
        gridWindow.dismiss(animated: false)
        gridWindow.panel.setFrame(hiddenSentinel, display: false)
        state.gridState.menuBarInset = 77
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(gridWindow.panel.frame, hiddenSentinel)
        XCTAssertEqual(state.gridState.menuBarInset, 77)
    }

    // MARK: - Live AppPreferences reactivity on OnboardingChip & ActionArcView

    func test_onboardingChip_resolvesAndObservesAppPreferencesHighContrast() throws {
        XCTAssertFalse(
            OnboardingChip.resolvedHighContrast(
                override: nil,
                prefsHighContrast: false,
                systemContrast: .standard
            )
        )
        XCTAssertTrue(
            OnboardingChip.resolvedHighContrast(
                override: nil,
                prefsHighContrast: true,
                systemContrast: .standard
            )
        )
        XCTAssertTrue(
            OnboardingChip.resolvedHighContrast(
                override: nil,
                prefsHighContrast: false,
                systemContrast: .increased
            )
        )
        XCTAssertFalse(
            OnboardingChip.resolvedHighContrast(
                override: false,
                prefsHighContrast: true,
                systemContrast: .increased
            )
        )
        XCTAssertTrue(
            OnboardingChip.resolvedHighContrast(
                override: true,
                prefsHighContrast: false,
                systemContrast: .standard
            )
        )

        let chip = OnboardingChip(gestureFlow: "Double-tap ⌥ · move · release")
        let observesPrefs = Mirror(reflecting: chip).children.contains {
            $0.value is ObservedObject<AppPreferences>
        }
        XCTAssertTrue(
            observesPrefs,
            "OnboardingChip must observe AppPreferences so toggling highContrastWheel re-renders live"
        )

        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let previousHC = AppPreferences.shared.highContrastWheel
        addTeardownBlock { AppPreferences.shared.highContrastWheel = previousHC }

        AppPreferences.shared.highContrastWheel = false
        let hosting = NSHostingView(rootView: chip)
        hosting.frame = NSRect(x: 0, y: 0, width: 468, height: 186)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(hosting.fittingSize.width, 368)

        AppPreferences.shared.highContrastWheel = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(hosting.fittingSize.width, 368)
        XCTAssertGreaterThanOrEqual(hosting.fittingSize.height, 86)
    }

    func test_actionArcView_resolvesAndObservesAppPreferencesLive() throws {
        XCTAssertEqual(ActionArcView.resolvedSectorCount(override: nil, prefsSlotCount: 8), 8)
        XCTAssertEqual(ActionArcView.resolvedSectorCount(override: nil, prefsSlotCount: 18), 18)
        XCTAssertEqual(ActionArcView.resolvedSectorCount(override: 6, prefsSlotCount: 18), 6)

        XCTAssertFalse(
            ActionArcView.resolvedHighContrast(
                override: nil,
                prefsHighContrast: false,
                systemContrast: .standard
            )
        )
        XCTAssertTrue(
            ActionArcView.resolvedHighContrast(
                override: nil,
                prefsHighContrast: true,
                systemContrast: .standard
            )
        )
        XCTAssertTrue(
            ActionArcView.resolvedHighContrast(
                override: nil,
                prefsHighContrast: false,
                systemContrast: .increased
            )
        )
        XCTAssertFalse(
            ActionArcView.resolvedHighContrast(
                override: false,
                prefsHighContrast: true,
                systemContrast: .increased
            )
        )

        let arc = ActiveArc(
            slotIndex: 0,
            bundleID: "com.apple.Finder",
            appName: "Finder",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: false
        )
        let arcView = ActionArcView(arc: arc, hoverChip: 0)
        let observesPrefs = Mirror(reflecting: arcView).children.contains {
            $0.value is ObservedObject<AppPreferences>
        }
        XCTAssertTrue(
            observesPrefs,
            "ActionArcView must observe AppPreferences so toggling slotCount or highContrastWheel re-renders live"
        )

        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let previousHC = AppPreferences.shared.highContrastWheel
        let previousSlotCount = AppPreferences.shared.slotCount
        let previousHaloDiameter = AppPreferences.shared.haloDiameter
        let previousProfilesData = UserDefaults.standard.data(forKey: "halo.prefs.profiles.v1")
        addTeardownBlock {
            AppPreferences.shared.highContrastWheel = previousHC
            AppPreferences.shared.slotCount = previousSlotCount
            AppPreferences.shared.haloDiameter = previousHaloDiameter
            if let previousProfilesData {
                UserDefaults.standard.set(previousProfilesData, forKey: "halo.prefs.profiles.v1")
            } else {
                UserDefaults.standard.removeObject(forKey: "halo.prefs.profiles.v1")
            }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        }

        AppPreferences.shared.highContrastWheel = false
        AppPreferences.shared.slotCount = 8
        AppPreferences.shared.haloDiameter = 280
        let expectedInitial = RadialGeometry.liveRingLayout(slotCount: 8).totalDiameter

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: expectedInitial + 120, height: expectedInitial + 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(rootView: arcView)
        hosting.frame = NSRect(x: 0, y: 0, width: expectedInitial + 120, height: expectedInitial + 120)
        window.contentView = hosting
        addTeardownBlock { window.orderOut(nil) }
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosting.fittingSize.width, expectedInitial, accuracy: 1.0)
        XCTAssertEqual(hosting.fittingSize.height, expectedInitial, accuracy: 1.0)

        // Toggle highContrastWheel, slotCount, and haloDiameter live and confirm
        // the hosted ActionArcView recomputes its layout without re-summoning.
        AppPreferences.shared.highContrastWheel = true
        AppPreferences.shared.slotCount = 12
        AppPreferences.shared.haloDiameter = 320
        let expectedUpdated = RadialGeometry.liveRingLayout(slotCount: 12).totalDiameter
        XCTAssertNotEqual(expectedInitial, expectedUpdated)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosting.fittingSize.width, expectedUpdated, accuracy: 1.0)
        XCTAssertEqual(hosting.fittingSize.height, expectedUpdated, accuracy: 1.0)
    }
}
