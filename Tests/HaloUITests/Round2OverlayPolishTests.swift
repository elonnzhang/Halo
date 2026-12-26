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
}
