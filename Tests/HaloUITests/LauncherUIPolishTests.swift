import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class LauncherUIPolishTests: XCTestCase {
    // MARK: - Action Arc origin-anchored entrance & Reduce Motion

    func test_entryPose_normalMotion_fansFromSlotOriginToTarget() {
        let origin = CGPoint(x: 0, y: -124)
        let target = CGPoint(x: 48, y: -226)

        let initial = ActionArcEntryPose.resolve(
            origin: origin,
            target: target,
            shown: false,
            reduceMotion: false
        )
        XCTAssertEqual(initial.offset, origin)
        XCTAssertEqual(initial.scale, 0.84, accuracy: 0.0001)
        XCTAssertEqual(initial.opacity, 0.0, accuracy: 0.0001)

        let settled = ActionArcEntryPose.resolve(
            origin: origin,
            target: target,
            shown: true,
            reduceMotion: false
        )
        XCTAssertEqual(settled.offset, target)
        XCTAssertEqual(settled.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settled.opacity, 1.0, accuracy: 0.0001)
    }

    func test_entryPose_reduceMotion_skipsTranslationAndScale() {
        let origin = CGPoint(x: 80, y: 60)
        let target = CGPoint(x: 190, y: 120)

        let initial = ActionArcEntryPose.resolve(
            origin: origin,
            target: target,
            shown: false,
            reduceMotion: true
        )
        XCTAssertEqual(initial.offset, target, "Reduce Motion must not translate chips from slotOrigin")
        XCTAssertEqual(initial.scale, 1.0, accuracy: 0.0001, "Reduce Motion must not scale chips")
        XCTAssertEqual(initial.opacity, 0.0, accuracy: 0.0001)

        let settled = ActionArcEntryPose.resolve(
            origin: origin,
            target: target,
            shown: true,
            reduceMotion: true
        )
        XCTAssertEqual(settled.offset, target)
        XCTAssertEqual(settled.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settled.opacity, 1.0, accuracy: 0.0001)
    }

    func test_chipPop_reduceMotion_collapsesTo50msEaseOutWithoutStagger() {
        let rm0 = Animation.Halo.chipPop(delay: 0, reduceMotion: true)
        let rmDelayed = Animation.Halo.chipPop(delay: 0.066, reduceMotion: true)
        XCTAssertEqual(rm0, Animation.easeOut(duration: 0.05))
        XCTAssertEqual(rmDelayed, Animation.easeOut(duration: 0.05))

        let normal0 = Animation.Halo.chipPop(delay: 0, reduceMotion: false)
        let normalDelayed = Animation.Halo.chipPop(delay: 0.066, reduceMotion: false)
        XCTAssertNotEqual(normal0, rm0)
        XCTAssertNotEqual(normal0, normalDelayed)
    }

    func test_pillSlide_reduceMotion_collapsesTo50msEaseOut() {
        XCTAssertEqual(
            Animation.Halo.pillSlide(reduceMotion: true),
            Animation.easeOut(duration: 0.05)
        )
        XCTAssertNotEqual(
            Animation.Halo.pillSlide(reduceMotion: false),
            Animation.easeOut(duration: 0.05)
        )
    }

    // MARK: - Action Arc High Contrast tokens

    func test_arcChipChrome_highContrastStrengthensRims() {
        let standardDark = ArcChipChrome(isDark: true, highContrast: false)
        let hcDark = ArcChipChrome(isDark: true, highContrast: true)
        XCTAssertGreaterThan(hcDark.strokeIdleWidth, standardDark.strokeIdleWidth)
        XCTAssertGreaterThan(hcDark.strokeHoverWidth, standardDark.strokeHoverWidth)

        let standardLight = ArcChipChrome(isDark: false, highContrast: false)
        let hcLight = ArcChipChrome(isDark: false, highContrast: true)
        XCTAssertGreaterThan(hcLight.strokeIdleWidth, standardLight.strokeIdleWidth)
        XCTAssertGreaterThan(hcLight.strokeHoverWidth, standardLight.strokeHoverWidth)
    }

    // MARK: - ProfileTabBar zero layout shift

    func test_profileTabBar_zeroWidthShiftAcrossActiveProfileChanges() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "Work", tint: nil),
            ProfilePill(id: UUID(), name: "Communication", tint: nil),
            ProfilePill(id: UUID(), name: "Design & Media", tint: nil),
            ProfilePill(id: UUID(), name: "开发", tint: nil),
        ]

        let hosting = NSHostingView(
            rootView: ProfileTabBar(pills: pills, activeID: pills[0].id, onSwitch: { _ in })
        )
        hosting.layoutSubtreeIfNeeded()
        let baseline = hosting.fittingSize
        XCTAssertGreaterThan(baseline.width, 0)
        XCTAssertGreaterThan(baseline.height, 0)

        for pill in pills {
            hosting.rootView = ProfileTabBar(pills: pills, activeID: pill.id, onSwitch: { _ in })
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            XCTAssertEqual(
                size.width,
                baseline.width,
                accuracy: 0.001,
                "ProfileTabBar width shifted when activating '\(pill.name)'"
            )
            XCTAssertEqual(
                size.height,
                baseline.height,
                accuracy: 0.001,
                "ProfileTabBar height shifted when activating '\(pill.name)'"
            )
        }
    }

    func test_profileTabBar_activeCapsuleAlignsWithActivePill() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let redTint = IdentityColor(lightness: 0.62, chroma: 0.25, hue: 25)
        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: redTint),
            ProfilePill(id: UUID(), name: "Work", tint: redTint),
            ProfilePill(id: UUID(), name: "Communication", tint: redTint),
        ]

        let panel = NSPanel(
            contentRect: NSRect(x: 200, y: 200, width: 320, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let hosting = NSHostingView(
            rootView: ProfileTabBar(pills: pills, activeID: pills[0].id, onSwitch: { _ in })
                .frame(width: 320, height: 60)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        addTeardownBlock { panel.orderOut(nil) }

        func redCenterX() -> CGFloat? {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                return nil
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            var sumX: CGFloat = 0
            var count: CGFloat = 0
            let midY = rep.pixelsHigh / 2
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: midY)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.65 && color.greenComponent < 0.45 && color.blueComponent < 0.45 {
                    sumX += CGFloat(x)
                    count += 1
                }
            }
            return count > 0 ? sumX / count : nil
        }

        let leftX = try XCTUnwrap(redCenterX(), "active capsule should render on leftmost pill")

        hosting.rootView = ProfileTabBar(pills: pills, activeID: pills[2].id, onSwitch: { _ in })
            .frame(width: 320, height: 60)
        let rightX = try XCTUnwrap(redCenterX(), "active capsule should render on rightmost pill")

        XCTAssertGreaterThan(
            rightX - leftX,
            60,
            "active capsule should slide from leftmost pill (\(leftX)) to rightmost pill (\(rightX))"
        )
    }

    func test_actionArcView_rendersCleanlyAcrossAppearancesAndHighContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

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

        let side = HaloUI.Geometry.totalDiameter
        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let view = ActionArcView(arc: arc, hoverChip: 0, isHighContrast: highContrast)
                    .environment(\.colorScheme, scheme)
                let hosting = NSHostingView(rootView: view)
                hosting.frame = NSRect(x: 0, y: 0, width: side, height: side)
                hosting.layoutSubtreeIfNeeded()
                XCTAssertEqual(hosting.fittingSize.width, side, accuracy: 1.0)
                XCTAssertEqual(hosting.fittingSize.height, side, accuracy: 1.0)
            }
        }
    }

    func test_haloWindow_reduceMotionFadeDurationsAndImmediateDismissReset() {
        XCTAssertEqual(HaloWindow.summonFadeDuration(reduceMotion: false), 0.12, accuracy: 0.0001)
        XCTAssertEqual(HaloWindow.summonFadeDuration(reduceMotion: true), 0.05, accuracy: 0.0001)
        XCTAssertEqual(HaloWindow.dismissFadeDuration(reduceMotion: false), 0.18, accuracy: 0.0001)
        XCTAssertEqual(HaloWindow.dismissFadeDuration(reduceMotion: true), 0.05, accuracy: 0.0001)

        XCTAssertEqual(Animation.Halo.summon(reduceMotion: true), .easeOut(duration: 0.05))
        XCTAssertEqual(Animation.Halo.dismiss(reduceMotion: true), .easeIn(duration: 0.05))
        XCTAssertEqual(Animation.Halo.confirmBounce(reduceMotion: true), .easeOut(duration: 0.05))

        let state = HaloState()
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = true
        state.summonProgress = 1
        state.dismissProgress = 0
        window.dismiss(animated: true)
        // Reduce Motion dismiss keeps dismissProgress at 0 (no outward scale zoom).
        XCTAssertEqual(state.dismissProgress, 0)

        // Immediate dismiss interrupts in-flight fade and restores clean alpha/progress state.
        window.dismiss(animated: false)
        XCTAssertEqual(window.panel.alphaValue, 1.0, accuracy: 0.001)
        XCTAssertEqual(state.summonProgress, 0)
        XCTAssertEqual(state.dismissProgress, 0)
    }

    // MARK: - RadialView transformScale Reduce Motion

    func test_radialView_resolvedTransformScale_normalCurveAndReduceMotionFlat() {
        // Normal motion preserves exact 0.40 → 1.00 → 1.55 summon/rest/dismiss curve.
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 0, dismissProgress: 0, reduceMotion: false),
            0.40,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 0.5, dismissProgress: 0, reduceMotion: false),
            0.70,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 1, dismissProgress: 0, reduceMotion: false),
            1.00,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 1, dismissProgress: 0.5, reduceMotion: false),
            1.275,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 1, dismissProgress: 1, reduceMotion: false),
            1.55,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.resolvedTransformScale(summonProgress: 0.5, dismissProgress: 1, reduceMotion: false),
            1.25,
            accuracy: 0.0001
        )

        // Reduce Motion pins scale to 1.0 across all summon/dismiss progress values.
        for (summon, dismiss) in [(0.0, 0.0), (0.5, 0.0), (1.0, 0.0), (1.0, 0.5), (1.0, 1.0), (0.25, 0.75)] {
            XCTAssertEqual(
                RadialView.resolvedTransformScale(
                    summonProgress: summon,
                    dismissProgress: dismiss,
                    reduceMotion: true
                ),
                1.0,
                accuracy: 0.0001,
                "Reduce Motion must keep scale at 1.0 for summon=\(summon), dismiss=\(dismiss)"
            )
        }
    }

    // MARK: - OnboardingOverlay chipFrame geometry

    func test_onboardingOverlay_chipFrame_defaultBelowHaloPlacement() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let halo = NSRect(x: 560, y: 400, width: 320, height: 320)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )

        XCTAssertEqual(frame.size, panelSize)
        XCTAssertEqual(frame.midX, halo.midX, accuracy: 0.001)
        let expectedChipCenterY = halo.minY - chipSize.height / 2 - 18
        XCTAssertEqual(frame.midY, expectedChipCenterY, accuracy: 0.001)
    }

    func test_onboardingOverlay_chipFrame_flipsAboveNearBottomEdge() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let halo = NSRect(x: 560, y: 50, width: 320, height: 320)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )

        XCTAssertEqual(frame.midX, halo.midX, accuracy: 0.001)
        let expectedChipCenterY = halo.maxY + chipSize.height / 2 + 18
        XCTAssertEqual(frame.midY, expectedChipCenterY, accuracy: 0.001)
    }

    func test_onboardingOverlay_chipFrame_clampsVerticallyAtTopEdge() {
        // Short visible screen where a tall halo sits closer to the bottom than top:
        // below overflows bottom with more room above -> flips above -> would overflow top -> must clamp to top - 8.
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 420)
        let halo = NSRect(x: 560, y: 30, width: 320, height: 350)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )

        let chipTop = frame.midY + chipSize.height / 2
        let chipBottom = frame.midY - chipSize.height / 2
        XCTAssertEqual(chipTop, screen.maxY - 8, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(chipBottom, screen.minY + 8)
    }

    func test_onboardingOverlay_chipFrame_clampsHorizontallyLeftAndRight() {
        let screen = NSRect(x: 100, y: 50, width: 1200, height: 800)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let leftHalo = NSRect(x: 110, y: 350, width: 120, height: 120)
        let leftFrame = OnboardingOverlay.chipFrame(
            forHalo: leftHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(leftFrame.midX - chipSize.width / 2, screen.minX + 8, accuracy: 0.001)

        let rightHalo = NSRect(x: 1180, y: 350, width: 120, height: 120)
        let rightFrame = OnboardingOverlay.chipFrame(
            forHalo: rightHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(rightFrame.midX + chipSize.width / 2, screen.maxX - 8, accuracy: 0.001)
    }

    func test_onboardingOverlay_chipFrame_tinyScreenCentersChipOnScreen() {
        // Screen narrower and shorter than chipSize + 16pt inset on both axes.
        let tinyScreen = NSRect(x: 200, y: 150, width: 240, height: 70)
        let halo = NSRect(x: 220, y: 160, width: 100, height: 50)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: tinyScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )

        XCTAssertEqual(frame.midX, tinyScreen.midX, accuracy: 0.001)
        XCTAssertEqual(frame.midY, tinyScreen.midY, accuracy: 0.001)
    }

    func test_onboardingOverlay_chipFrame_zeroScreenSkipsClamping() {
        let halo = NSRect(x: 560, y: 400, width: 320, height: 320)
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        let frame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: .zero,
            chipSize: chipSize,
            panelSize: panelSize
        )

        XCTAssertEqual(frame.size, panelSize)
        XCTAssertEqual(frame.midX, halo.midX, accuracy: 0.001)
        XCTAssertEqual(frame.midY, halo.minY - chipSize.height / 2 - 18, accuracy: 0.001)
    }

    func test_onboardingOverlay_chipFrame_bottomClampAndSingleAxisNarrowScreen() {
        let chipSize = NSSize(width: 368, height: 86)
        let panelSize = NSSize(width: 468, height: 186)

        // Halo far below the visible screen: flips above, then clamps to minY + 8.
        let screen = NSRect(x: 0, y: 100, width: 1440, height: 800)
        let offBottomHalo = NSRect(x: 560, y: -200, width: 320, height: 220)
        let clampedBottom = OnboardingOverlay.chipFrame(
            forHalo: offBottomHalo,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(clampedBottom.midY, screen.minY + chipSize.height / 2 + 8, accuracy: 0.001)

        // Single-axis narrow screen (narrower than chip, tall enough vertically):
        // X centers on screen.midX while Y still positions normally below halo.
        let narrowTallScreen = NSRect(x: 100, y: 0, width: 240, height: 900)
        let halo = NSRect(x: 150, y: 500, width: 120, height: 120)
        let narrowFrame = OnboardingOverlay.chipFrame(
            forHalo: halo,
            in: narrowTallScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(narrowFrame.midX, narrowTallScreen.midX, accuracy: 0.001)
        XCTAssertEqual(narrowFrame.midY, halo.minY - chipSize.height / 2 - 18, accuracy: 0.001)
    }

    // MARK: - B2: OnboardingOverlay dismiss fallback deadline & generation guard

    func test_onboardingOverlay_dismissFallbackDelay_matchesDurationPlusSixtyMs() {
        XCTAssertEqual(
            OnboardingOverlay.dismissFallbackDelay(reduceMotion: false),
            OnboardingOverlay.dismissDuration(reduceMotion: false) + 0.06,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            OnboardingOverlay.dismissFallbackDelay(reduceMotion: true),
            OnboardingOverlay.dismissDuration(reduceMotion: true) + 0.06,
            accuracy: 0.0001
        )
    }

    func test_onboardingOverlay_dismissSchedulesFallbackAndPresentCancelsStaleFallback() async throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let hostPanel = NSPanel(
            contentRect: NSRect(x: 400, y: 400, width: 320, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hostPanel.orderFrontRegardless()
        addTeardownBlock { hostPanel.orderOut(nil) }

        let overlay = OnboardingOverlay()
        overlay.reduceMotionOverride = true
        addTeardownBlock { overlay.dismiss() }

        overlay.present(over: hostPanel, trigger: .leftOption)
        let firstGeneration = overlay.currentGeneration
        XCTAssertTrue(overlay.hasWindow)
        XCTAssertFalse(overlay.isDismissingState)
        XCTAssertFalse(overlay.hasActiveDismissDeadlineTask)

        // Start dismiss: schedules the generation-guarded fallback task.
        overlay.dismiss()
        XCTAssertTrue(overlay.isDismissingState)
        XCTAssertTrue(overlay.hasActiveDismissDeadlineTask)

        // Re-present immediately: cancels the stale fallback task and bumps generation.
        overlay.present(over: hostPanel, trigger: .leftOption)
        XCTAssertEqual(overlay.currentGeneration, firstGeneration &+ 1)
        XCTAssertTrue(overlay.hasWindow)
        XCTAssertFalse(overlay.isDismissingState)
        XCTAssertFalse(overlay.hasActiveDismissDeadlineTask)

        // Wait past the old fallback deadline (0.04s + 0.06s) to verify the
        // cancelled fallback cannot tear down the newly presented panel.
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(overlay.hasWindow)
        XCTAssertTrue(overlay.isWindowVisible)
        XCTAssertFalse(overlay.isDismissingState)

        // Dismiss cleanly and wait until either animation completion or deadline clears it.
        overlay.dismiss()
        let deadline = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < deadline,
              overlay.hasWindow || overlay.isDismissingState || overlay.hasActiveDismissDeadlineTask {
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertFalse(overlay.hasWindow)
        XCTAssertFalse(overlay.isDismissingState)
        XCTAssertFalse(overlay.hasActiveDismissDeadlineTask)
    }

    // MARK: - B3: High Contrast rim sits on visible outer rim outside soft-edge fade

    func test_radialChrome_highContrastRimDiameter_matchesVisibleOuterRimAcrossLayouts() {
        for slotCount in [4, 8, 12, 18, 24] {
            let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
            let rimDiameter = RadialView.highContrastRimDiameter(for: layout)
            XCTAssertEqual(rimDiameter, layout.visibleOuterRadius * 2, accuracy: 0.0001)
            XCTAssertLessThan(
                rimDiameter,
                layout.discDiameter,
                "High Contrast rim must sit inside the outer transparent edge for \(slotCount) slots"
            )
            if let outerRing = layout.rings.last {
                XCTAssertGreaterThan(
                    rimDiameter / 2,
                    outerRing.iconRadius + outerRing.iconSize / 2,
                    "High Contrast rim must clear outer-ring icons for \(slotCount) slots"
                )
            }
        }
    }

    // MARK: - B4: Profile tab strip hidden from VoiceOver while Action Arc is open

    func test_radialView_profileTabStripAccessibilityHidden_tracksActionArcState() {
        XCTAssertFalse(RadialView.isProfileTabStripAccessibilityHidden(arcActive: false))
        XCTAssertTrue(RadialView.isProfileTabStripAccessibilityHidden(arcActive: true))
    }

    // MARK: - B9: StudioBackground isolates AppPreferences observation when opacityOverride is set

    func test_studioBackground_isolatesPreferencesObservationWhenOpacityOverridden() {
        let overridden = StudioBackground(artwork: StudioArtwork(), opacityOverride: 1.0)
        let dynamic = StudioBackground(artwork: StudioArtwork(), opacityOverride: nil)

        XCTAssertFalse(overridden.observesSharedPreferences)
        XCTAssertTrue(dynamic.observesSharedPreferences)

        // Structurally verify StudioBackground itself does not directly hold an
        // ObservedObject<AppPreferences> so thumbnail previews never invalidate
        // on unrelated AppPreferences mutations.
        let mirror = Mirror(reflecting: overridden)
        let holdsPrefsObserver = mirror.children.contains { child in
            String(describing: type(of: child.value)).contains("ObservedObject<AppPreferences>")
        }
        XCTAssertFalse(
            holdsPrefsObserver,
            "StudioBackground must isolate AppPreferences observation to a child view when opacityOverride == nil"
        )
    }

    // MARK: - Live pin indicator & HaloSlot.isPinned propagation

    func test_haloSlot_isPinned_defaultsFalseAndPropagatesTrue() {
        let app = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let color = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 230)

        let defaultSlot = HaloSlot(id: 0, app: app, identityColor: color, runState: .running)
        XCTAssertFalse(defaultSlot.isPinned)

        let empty = HaloSlot.emptySlot(id: 1, fallback: color)
        XCTAssertFalse(empty.isPinned)

        let pinnedSlot = HaloSlot(id: 0, app: app, identityColor: color, runState: .running, isPinned: true)
        XCTAssertTrue(pinnedSlot.isPinned)
        XCTAssertNotEqual(defaultSlot, pinnedSlot)

        XCTAssertTrue(RadialView.showsPinIndicator(for: pinnedSlot, slotSource: .usageAndPins))
        XCTAssertFalse(RadialView.showsPinIndicator(for: defaultSlot, slotSource: .usageAndPins))
        XCTAssertFalse(RadialView.showsPinIndicator(for: pinnedSlot, slotSource: .runningDockApps))
    }

    func test_radialView_rendersPinnedHoveredLabelChipCleanlyAcrossAppearances() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let color = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 240)
        let state = HaloState()
        state.slotCount = 4
        state.summonProgress = 1
        state.slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.apple.Finder", name: "Finder"),
                identityColor: color,
                runState: .running,
                isPinned: true
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                identityColor: color,
                runState: .launchable,
                isPinned: false
            ),
            HaloSlot.emptySlot(id: 2, fallback: color),
            HaloSlot.emptySlot(id: 3, fallback: color),
        ]
        state.phase = .hovering(0)

        let side = HaloUI.Geometry.totalDiameter
        for scheme: ColorScheme in [.dark, .light] {
            let view = RadialView(state: state)
                .environment(\.colorScheme, scheme)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: side, height: side)
            hosting.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(hosting.fittingSize.width, 0)
            XCTAssertGreaterThan(hosting.fittingSize.height, 0)
        }
    }

    // MARK: - Two-stage Esc in ALL Launchpad

    func test_haloState_twoStageEscapeInALL_clearsSearchFirstThenCancels() {
        let state = HaloState()
        let finder = GridState.GridApp(
            bundleID: "com.apple.Finder",
            name: "Finder",
            url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        )
        let safari = GridState.GridApp(
            bundleID: "com.apple.Safari",
            name: "Safari",
            url: URL(fileURLWithPath: "/Applications/Safari.app")
        )
        state.gridState.apps = [finder, safari]
        state.gridState.selectedBundleID = finder.bundleID

        // Wheel mode (not grid): Esc always cancels even if searchQuery is stale.
        state.isGridMode = false
        state.gridState.searchQuery = "saf"
        XCTAssertEqual(state.resolveEscapeAction(), .cancel)
        XCTAssertFalse(state.handleGridEscapeIfSearching())
        XCTAssertEqual(state.gridState.searchQuery, "saf")

        // Grid mode with active search: stage 1 clears search and keeps ALL open.
        state.isGridMode = true
        state.gridState.searchQuery = "saf"
        XCTAssertEqual(state.resolveEscapeAction(), .clearGridSearch)
        XCTAssertTrue(state.handleGridEscapeIfSearching())
        XCTAssertEqual(state.gridState.searchQuery, "")
        XCTAssertTrue(state.isGridMode)
        XCTAssertEqual(state.gridState.filteredApps.count, 2)

        // Grid mode with empty search: stage 2 cancels and dismisses ALL.
        XCTAssertEqual(state.resolveEscapeAction(), .cancel)
        XCTAssertFalse(state.handleGridEscapeIfSearching())
    }

    // MARK: - Wave-21: ALL Launchpad ProfileTabBar width, High Contrast chrome & VoiceOver status

    func test_honeycombGridView_profileTabBarMaxWidth_clampsAcrossViewportsAndScales() {
        // 1280×800 at 1.0× leaves 16pt horizontal margin on each side.
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: 1.0),
            1248.0,
            accuracy: 0.001
        )

        // 1280×800 at 1.15× scale divides available width by 1.15 so the scaled bar fits inside 1248pt.
        let scaled115 = HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: 1.15)
        XCTAssertEqual(scaled115, (1280.0 - 32.0) / 1.15, accuracy: 0.001)
        XCTAssertLessThanOrEqual(scaled115 * 1.15, 1280.0 - 32.0 + 0.001)

        // Scale above 1.15 clamps to 1.15; scale below 0.5 clamps to 0.5.
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: 1.50),
            scaled115,
            accuracy: 0.001
        )
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: 0.25),
            (1280.0 - 32.0) / 0.5,
            accuracy: 0.001
        )

        // Narrow viewports shrink cleanly and clamp at 0 when <= 32pt.
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 400, scale: 1.0),
            368.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 32, scale: 1.0),
            0.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 16, scale: 1.0),
            0.0,
            accuracy: 0.001
        )

        // Non-finite, zero, and negative inputs safely return 0.
        for badViewport: CGFloat in [0, -100, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                HoneycombGridView.profileTabBarMaxWidth(viewportWidth: badViewport, scale: 1.0),
                0.0,
                "Expected 0 for viewportWidth=\(badViewport)"
            )
        }
        for badScale: CGFloat in [0, -1.0, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: badScale),
                0.0,
                "Expected 0 for scale=\(badScale)"
            )
        }
    }

    func test_honeycombGridView_capsuleChromeStyle_highContrastBoostsBordersInkAndBacking() {
        for isDark in [true, false] {
            for isActive in [false, true] {
                let standard = HoneycombGridView.capsuleChromeStyle(
                    highContrast: false,
                    isDark: isDark,
                    isActive: isActive
                )
                let hc = HoneycombGridView.capsuleChromeStyle(
                    highContrast: true,
                    isDark: isDark,
                    isActive: isActive
                )

                XCTAssertGreaterThan(
                    hc.borderOpacity,
                    standard.borderOpacity,
                    "HC border opacity must exceed standard (isDark=\(isDark), isActive=\(isActive))"
                )
                XCTAssertGreaterThan(
                    hc.borderWidth,
                    standard.borderWidth,
                    "HC border width must exceed standard (isDark=\(isDark), isActive=\(isActive))"
                )
                XCTAssertGreaterThanOrEqual(hc.borderWidth, 1.25)
                XCTAssertEqual(
                    hc.containerOpacity,
                    1.0,
                    accuracy: 0.0001,
                    "HC capsules must never be dimmed"
                )
                XCTAssertGreaterThanOrEqual(hc.containerOpacity, standard.containerOpacity)
                XCTAssertGreaterThan(
                    hc.primaryInkOpacity,
                    standard.primaryInkOpacity,
                    "HC primary ink must exceed standard (isDark=\(isDark), isActive=\(isActive))"
                )
                XCTAssertGreaterThan(
                    hc.secondaryInkOpacity,
                    standard.secondaryInkOpacity,
                    "HC idle/placeholder ink must exceed standard (isDark=\(isDark), isActive=\(isActive))"
                )
                XCTAssertGreaterThanOrEqual(
                    hc.secondaryInkOpacity,
                    0.85,
                    "HC idle/placeholder ink must remain crisp and readable"
                )
                XCTAssertGreaterThan(
                    hc.glassBackingOpacity,
                    standard.glassBackingOpacity,
                    "HC must add a backing plate on macOS 26 Liquid Glass"
                )
                XCTAssertGreaterThan(
                    hc.fallbackBackingOpacity,
                    standard.fallbackBackingOpacity,
                    "HC must strengthen the backing plate on macOS 13-25 fallback"
                )
                XCTAssertGreaterThan(
                    hc.activeAccentBorderOpacity,
                    standard.activeAccentBorderOpacity
                )
            }
        }

        // Default idle tokens keep placeholder/filter labels crisp over light desktops
        // while staying cleanly below High Contrast overrides.
        let defaultIdle = HoneycombGridView.capsuleChromeStyle(
            highContrast: false,
            isDark: true,
            isActive: false
        )
        XCTAssertEqual(defaultIdle.borderOpacity, 0.12, accuracy: 0.0001)
        XCTAssertEqual(defaultIdle.secondaryInkOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(defaultIdle.containerOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(defaultIdle.glassBackingOpacity, 0.0, accuracy: 0.0001)
    }

    func test_honeycombGridView_selectionAccessibilityValue_combinesRunningAndPinned() {
        let running = NSLocalizedString("Running", comment: "")
        let pinned = NSLocalizedString("Pinned", comment: "")

        XCTAssertEqual(
            HoneycombGridView.selectionAccessibilityValue(isRunning: false, isPinned: false),
            ""
        )
        XCTAssertEqual(
            HoneycombGridView.selectionAccessibilityValue(isRunning: true, isPinned: false),
            running
        )
        XCTAssertEqual(
            HoneycombGridView.selectionAccessibilityValue(isRunning: false, isPinned: true),
            pinned
        )
        XCTAssertEqual(
            HoneycombGridView.selectionAccessibilityValue(isRunning: true, isPinned: true),
            "\(running), \(pinned)"
        )
    }

    // MARK: - ActionArcView custom SF Symbol fallback (macOS 13 safety)

    func test_actionArcView_resolvedCustomSymbolName_usesAvailableOverrideAndFallsBackToKindDefault() {
        for kind in HaloActionKind.allCases {
            let noOverride = HaloAction(label: "Act", kind: kind, payload: "x", sfSymbol: nil)
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: noOverride, isAvailable: { _ in false }),
                kind.defaultSFSymbol
            )

            let emptyOverride = HaloAction(label: "Act", kind: kind, payload: "x", sfSymbol: "")
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: emptyOverride, isAvailable: { _ in false }),
                kind.defaultSFSymbol
            )

            let whitespaceOverride = HaloAction(label: "Act", kind: kind, payload: "x", sfSymbol: "   ")
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: whitespaceOverride, isAvailable: { _ in true }),
                kind.defaultSFSymbol
            )

            let availableOverride = HaloAction(label: "Act", kind: kind, payload: "x", sfSymbol: "sparkles")
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: availableOverride, isAvailable: { $0 == "sparkles" }),
                "sparkles"
            )

            let paddedOverride = HaloAction(label: "Act", kind: kind, payload: "x", sfSymbol: " star.fill ")
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: paddedOverride, isAvailable: { $0 == "star.fill" }),
                "star.fill"
            )

            let missingOverride = HaloAction(
                label: "Act",
                kind: kind,
                payload: "x",
                sfSymbol: "com.halo.future.symbol.unavailable"
            )
            XCTAssertEqual(
                ActionArcView.resolvedCustomSymbolName(for: missingOverride, isAvailable: { _ in false }),
                kind.defaultSFSymbol
            )
        }

        // Exercise the default AppKit `NSImage(systemSymbolName:)` probe against
        // a guaranteed macOS 13+ symbol (including trimmed padding) and a bogus symbol name.
        let realAction = HaloAction(label: "Star", kind: .openURL, payload: "https://example.com", sfSymbol: "star.fill")
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: realAction), "star.fill")

        let paddedRealAction = HaloAction(label: "Star", kind: .openURL, payload: "https://example.com", sfSymbol: " star.fill ")
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: paddedRealAction), "star.fill")

        let whitespaceRealAction = HaloAction(label: "Space", kind: .openFolder, payload: "~", sfSymbol: "   ")
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: whitespaceRealAction), HaloActionKind.openFolder.defaultSFSymbol)

        let bogusAction = HaloAction(
            label: "Missing",
            kind: .openFolder,
            payload: "~",
            sfSymbol: "com.halo.nonexistent.sf.symbol.v99"
        )
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: bogusAction), HaloActionKind.openFolder.defaultSFSymbol)
    }

    func test_actionArcView_publicResolvedCustomSymbolName_trimsAndFallsBackForEveryKind() {
        // Explicit type annotation confirms the public static API signature
        // shared with `ActionsSettingsTab`.
        let resolver: (HaloAction, (String) -> Bool) -> String = ActionArcView.resolvedCustomSymbolName(for:isAvailable:)

        for kind in HaloActionKind.allCases {
            // Every kind's default symbol must exist on the host macOS and
            // short-circuit without needing an availability probe.
            let defaultAction = HaloAction(label: "Default", kind: kind, payload: "p", sfSymbol: kind.defaultSFSymbol)
            XCTAssertNotNil(
                NSImage(systemSymbolName: kind.defaultSFSymbol, accessibilityDescription: nil),
                "Default SF Symbol '\(kind.defaultSFSymbol)' for \(kind) must be available on macOS 13+"
            )
            XCTAssertEqual(
                resolver(defaultAction, { _ in
                    XCTFail("Default symbol for \(kind) should short-circuit without calling isAvailable")
                    return false
                }),
                kind.defaultSFSymbol
            )

            // Valid custom symbol with surrounding whitespace/newlines is trimmed and preserved.
            let paddedValid = HaloAction(label: "Valid", kind: kind, payload: "p", sfSymbol: "\n  bolt.fill\t ")
            XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: paddedValid), "bolt.fill")

            // Blank / whitespace-only symbols fall back to `kind.defaultSFSymbol`.
            for blank in [nil, "", "   ", "\n\t "] as [String?] {
                let blankAction = HaloAction(label: "Blank", kind: kind, payload: "p", sfSymbol: blank)
                XCTAssertEqual(
                    ActionArcView.resolvedCustomSymbolName(for: blankAction),
                    kind.defaultSFSymbol,
                    "Blank symbol \(String(describing: blank)) must fall back for \(kind)"
                )
            }

            // Unavailable custom symbol falls back to `kind.defaultSFSymbol` using
            // both the default NSImage probe and an injected probe.
            let unavailable = HaloAction(
                label: "Future",
                kind: kind,
                payload: "p",
                sfSymbol: "  com.halo.unavailable.symbol.\(kind.rawValue)  "
            )
            XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: unavailable), kind.defaultSFSymbol)
            XCTAssertEqual(resolver(unavailable, { _ in false }), kind.defaultSFSymbol)
        }
    }

    // MARK: - Practice Arena compact-label isolation from global active profile

    func test_radialView_shouldShowCompactSlotLabels_liveWheelRespectsSpatialMemoryAndPresenterMode() {
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: false,
                presenterMode: false,
                activeProfileSpatialMemory: false,
                practiceOverlay: nil
            )
        )
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: false,
                presenterMode: false,
                activeProfileSpatialMemory: true,
                practiceOverlay: nil
            )
        )
        XCTAssertTrue(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: false,
                activeProfileSpatialMemory: false,
                practiceOverlay: nil
            )
        )
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: false,
                activeProfileSpatialMemory: true,
                practiceOverlay: nil
            ),
            "Live wheel should suppress resting compact labels when Spatial Memory Mode is active"
        )
        XCTAssertTrue(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: false,
                presenterMode: true,
                activeProfileSpatialMemory: true,
                practiceOverlay: nil
            ),
            "Presenter Mode should override Spatial Memory Mode on the live wheel"
        )
        XCTAssertTrue(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: true,
                activeProfileSpatialMemory: true,
                practiceOverlay: nil
            )
        )
    }

    func test_radialView_shouldShowCompactSlotLabels_practiceArenaIsolatesFromGlobalActiveProfile() {
        // Default overlay keeps suppressCompactLabels = false (source-compatible for Onboarding/Studio).
        let defaultOverlay = RadialPracticeOverlay(fitDiameter: 300)
        XCTAssertFalse(defaultOverlay.suppressCompactLabels)

        // Practicing a non-spatial profile while global active profile uses Spatial Memory Mode:
        // compact labels must still appear when alwaysShow is on.
        let nonSpatialPractice = RadialPracticeOverlay(fitDiameter: 300, suppressCompactLabels: false)
        XCTAssertTrue(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: false,
                activeProfileSpatialMemory: true,
                practiceOverlay: nonSpatialPractice
            ),
            "Practice Arena must ignore global active profile Spatial Memory Mode when practicing a non-spatial profile"
        )
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: false,
                presenterMode: false,
                activeProfileSpatialMemory: true,
                practiceOverlay: nonSpatialPractice
            )
        )

        // Practicing a Spatial Memory profile while global active profile is non-spatial:
        // compact labels must be suppressed outside Presenter Mode.
        let spatialPractice = RadialPracticeOverlay(fitDiameter: 300, suppressCompactLabels: true)
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: false,
                activeProfileSpatialMemory: false,
                practiceOverlay: spatialPractice
            ),
            "Practice Arena must suppress compact labels when the practiced profile has Spatial Memory Mode active"
        )
        XCTAssertFalse(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: true,
                presenterMode: true,
                activeProfileSpatialMemory: false,
                practiceOverlay: spatialPractice
            ),
            "Explicit suppressCompactLabels=true on the overlay must suppress compact labels"
        )

        // Presenter Mode override on a Spatial Memory practiced profile:
        // PracticeArenaModel computes suppressCompactLabels = practicedProfile.isSpatialMemoryActive && !presenterMode == false.
        let spatialPracticeInPresenterMode = RadialPracticeOverlay(fitDiameter: 300, suppressCompactLabels: false)
        XCTAssertTrue(
            RadialView.shouldShowCompactSlotLabels(
                alwaysShow: false,
                presenterMode: true,
                activeProfileSpatialMemory: true,
                practiceOverlay: spatialPracticeInPresenterMode
            ),
            "Presenter Mode should show compact labels even when practicing a Spatial Memory profile with alwaysShow off"
        )
    }

    // MARK: - Wave-31: Re-summon context preservation, ALL search width clamping & monogram contrast

    func test_haloWindow_shouldPreservePreviousFrontApp_fullTruthTable() {
        for liveFrontIsSelf in [false, true] {
            for isLauncherActive in [false, true] {
                for existingIsTerminated in [false, true] {
                    let expected = liveFrontIsSelf && isLauncherActive && !existingIsTerminated
                    XCTAssertEqual(
                        HaloWindow.shouldPreservePreviousFrontApp(
                            liveFrontIsSelf: liveFrontIsSelf,
                            isLauncherActive: isLauncherActive,
                            existingIsTerminated: existingIsTerminated
                        ),
                        expected,
                        "liveFrontIsSelf=\(liveFrontIsSelf), isLauncherActive=\(isLauncherActive), existingIsTerminated=\(existingIsTerminated)"
                    )
                }
            }
        }
    }

    func test_honeycombGridView_searchQueryMaxWidth_clampsAcrossViewportsAndInvalidInputs() {
        // Wide displays cap cleanly at 360pt so the search pill stays compact.
        XCTAssertEqual(HoneycombGridView.searchQueryMaxWidth(viewportWidth: 1440), 360, accuracy: 0.001)
        XCTAssertEqual(HoneycombGridView.searchQueryMaxWidth(viewportWidth: 1280), 360, accuracy: 0.001)

        // Mid-width viewports scale between 80pt and 360pt while reserving
        // generous room for runningFilterPill, icon, match badge, clear button, and margins.
        let mid600 = HoneycombGridView.searchQueryMaxWidth(viewportWidth: 600)
        XCTAssertGreaterThan(mid600, 80)
        XCTAssertLessThan(mid600, 360)
        XCTAssertLessThanOrEqual(mid600 + 368, 600 + 0.001)

        let mid500 = HoneycombGridView.searchQueryMaxWidth(viewportWidth: 500)
        XCTAssertGreaterThan(mid500, 80)
        XCTAssertLessThan(mid500, mid600)

        // Narrow viewports clamp at the 80pt floor.
        XCTAssertEqual(HoneycombGridView.searchQueryMaxWidth(viewportWidth: 400), 80, accuracy: 0.001)
        XCTAssertEqual(HoneycombGridView.searchQueryMaxWidth(viewportWidth: 200), 80, accuracy: 0.001)

        // Monotonically non-decreasing across finite positive widths.
        var previous: CGFloat = 0
        for width in stride(from: CGFloat(100), through: 2000, by: 40) {
            let maxW = HoneycombGridView.searchQueryMaxWidth(viewportWidth: width)
            XCTAssertTrue(maxW.isFinite)
            XCTAssertGreaterThanOrEqual(maxW, 80)
            XCTAssertLessThanOrEqual(maxW, 360)
            XCTAssertGreaterThanOrEqual(maxW, previous)
            previous = maxW
        }

        // Non-finite, zero, and negative viewport widths safely return the 80pt floor.
        for badWidth: CGFloat in [0, -1, -500, .nan, .infinity, -.infinity] {
            let maxW = HoneycombGridView.searchQueryMaxWidth(viewportWidth: badWidth)
            XCTAssertTrue(maxW.isFinite)
            XCTAssertEqual(maxW, 80, accuracy: 0.001, "Expected 80 for viewportWidth=\(badWidth)")
        }
    }

    func test_cappedWidthLayout_keepsShortQueriesCompactAndCapsLongQueries() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        final class WidthBox: @unchecked Sendable {
            var width: CGFloat = -1
        }

        // Proposes a concrete 1200pt viewport width (mirroring HoneycombGridView's
        // `.frame(maxWidth: .infinity)` topChrome VStack), where SwiftUI's greedy
        // `.frame(maxWidth: 360)` would stretch short text to 360pt.
        struct ConcreteWidthProposal: Layout {
            let proposedWidth: CGFloat
            let box: WidthBox

            func sizeThatFits(
                proposal: ProposedViewSize,
                subviews: Subviews,
                cache: inout ()
            ) -> CGSize {
                guard let subview = subviews.first else { return .zero }
                let size = subview.sizeThatFits(
                    ProposedViewSize(width: proposedWidth, height: proposal.height)
                )
                box.width = size.width
                return size
            }

            func placeSubviews(
                in bounds: CGRect,
                proposal: ProposedViewSize,
                subviews: Subviews,
                cache: inout ()
            ) {
                subviews.first?.place(
                    at: bounds.origin,
                    anchor: .topLeading,
                    proposal: ProposedViewSize(bounds.size)
                )
            }
        }

        func measuredWidths(for query: String, maxWidth: CGFloat = 360) -> (fitting: CGFloat, under1200Proposal: CGFloat) {
            let box = WidthBox()
            let view = ConcreteWidthProposal(proposedWidth: 1200, box: box) {
                CappedWidthLayout(maxWidth: maxWidth) {
                    Text(query)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 1200, height: 40)
            hosting.layoutSubtreeIfNeeded()
            return (hosting.fittingSize.width, box.width)
        }

        let short = measuredWidths(for: "calc", maxWidth: 360)
        XCTAssertGreaterThan(short.fitting, 0)
        XCTAssertLessThan(
            short.fitting,
            100,
            "Short search query fittingSize must stay compact (got \(short.fitting))"
        )
        XCTAssertGreaterThan(short.under1200Proposal, 0)
        XCTAssertLessThan(
            short.under1200Proposal,
            100,
            "Short search query must not stretch to 360pt under a 1200pt proposal (got \(short.under1200Proposal))"
        )

        let longQuery = String(repeating: "w", count: 80)
        let long = measuredWidths(for: longQuery, maxWidth: 360)
        XCTAssertGreaterThan(long.fitting, short.fitting)
        XCTAssertLessThanOrEqual(
            long.fitting,
            360.5,
            "80-char search query fittingSize must cap at <= 360pt (got \(long.fitting))"
        )
        XCTAssertGreaterThan(long.under1200Proposal, short.under1200Proposal)
        XCTAssertLessThanOrEqual(
            long.under1200Proposal,
            360.5,
            "80-char search query under 1200pt proposal must cap at <= 360pt (got \(long.under1200Proposal))"
        )
    }

    func test_radialView_monogramUsesLightInk_switchesOnRelativeLuminance() {
        let darkColors: [IdentityColor] = [
            IdentityColor(lightness: 0.0, chroma: 0.0, hue: 0),
            IdentityColor(lightness: 0.32, chroma: 0.16, hue: 260),
            IdentityColor(lightness: 0.42, chroma: 0.18, hue: 300),
        ]
        for dark in darkColors {
            XCTAssertTrue(
                RadialView.monogramUsesLightInk(for: dark),
                "Dark accent \(dark) should use crisp white monogram ink"
            )
        }

        let lightColors: [IdentityColor] = [
            IdentityColor(lightness: 1.0, chroma: 0.0, hue: 0),
            IdentityColor(lightness: 0.88, chroma: 0.16, hue: 95),
            IdentityColor(lightness: 0.72, chroma: 0.04, hue: 210),
            IdentityConflictResolver.neutral,
        ]
        for light in lightColors {
            XCTAssertFalse(
                RadialView.monogramUsesLightInk(for: light),
                "Light accent \(light) should use dark monogram ink"
            )
        }
    }

    // MARK: - Wave-32: macOS 13 HaloGridWindow hiddenForSummon deduplicated merge

    func test_haloGridWindow_mergeHiddenWindows_preservesExistingDeduplicatesAndAppendsInOrder() {
        let w1 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let w2 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let w3 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )

        // Preserves existing hidden windows when a re-summon sees no newly visible windows.
        let preserved = HaloGridWindow.mergeHiddenWindows(existing: [w1, w2], newlyVisible: [])
        XCTAssertEqual(preserved.count, 2)
        XCTAssertTrue(preserved[0] === w1)
        XCTAssertTrue(preserved[1] === w2)

        // Deduplicates by object identity (`===`) against both existing and newlyVisible,
        // appending newly seen windows in order.
        let merged = HaloGridWindow.mergeHiddenWindows(
            existing: [w1],
            newlyVisible: [w1, w2, w2, w3, w1]
        )
        XCTAssertEqual(merged.count, 3)
        XCTAssertTrue(merged[0] === w1)
        XCTAssertTrue(merged[1] === w2)
        XCTAssertTrue(merged[2] === w3)

        // Empty existing list deduplicates newlyVisible while preserving order.
        let fromEmpty = HaloGridWindow.mergeHiddenWindows(
            existing: [],
            newlyVisible: [w2, w3, w2]
        )
        XCTAssertEqual(fromEmpty.count, 2)
        XCTAssertTrue(fromEmpty[0] === w2)
        XCTAssertTrue(fromEmpty[1] === w3)
    }

    // MARK: - Wave-41: ProfileTabBar VoiceOver label, ALL emptyRunning canvas guard & Constellation monogram readability

    func test_profileTabBar_pillAccessibilityLabel_includesProfileName() {
        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: UUID(), name: "Work", tint: nil),
            ProfilePill(id: UUID(), name: "开发", tint: nil),
        ]

        for pill in pills {
            let label = ProfileTabBar.pillAccessibilityLabel(for: pill)
            XCTAssertFalse(label.isEmpty)
            XCTAssertTrue(
                label.contains(pill.name),
                "Expected pill accessibility label '\(label)' to include '\(pill.name)'"
            )
            XCTAssertFalse(
                label.contains("%@"),
                "Format specifier must be interpolated in '\(label)'"
            )
        }
    }

    func test_honeycombLensView_shouldRenderLensCanvas_hidesOnEmptySearchAndEmptyRunning() {
        // Non-empty results always render the canvas regardless of query/filter.
        for query in ["", "saf"] {
            for runningOnly in [false, true] {
                for count in [1, 12] {
                    XCTAssertTrue(
                        HoneycombLensView.shouldRenderLensCanvas(
                            searchQuery: query,
                            runningOnlyFilter: runningOnly,
                            filteredCount: count
                        ),
                        "Expected canvas to render for query='\(query)', runningOnly=\(runningOnly), count=\(count)"
                    )
                }
            }
        }

        // Zero filtered apps with no search and no running filter (e.g. initial/empty catalog) still renders.
        XCTAssertTrue(
            HoneycombLensView.shouldRenderLensCanvas(
                searchQuery: "",
                runningOnlyFilter: false,
                filteredCount: 0
            )
        )

        // Zero filtered apps during active search hides the canvas.
        XCTAssertFalse(
            HoneycombLensView.shouldRenderLensCanvas(
                searchQuery: "zzz",
                runningOnlyFilter: false,
                filteredCount: 0
            )
        )

        // Zero filtered apps under running-only filter (emptyRunningView) hides the canvas.
        XCTAssertFalse(
            HoneycombLensView.shouldRenderLensCanvas(
                searchQuery: "",
                runningOnlyFilter: true,
                filteredCount: 0
            )
        )

        // Zero filtered apps with both search query and running-only filter hides the canvas.
        XCTAssertFalse(
            HoneycombLensView.shouldRenderLensCanvas(
                searchQuery: "zzz",
                runningOnlyFilter: true,
                filteredCount: 0
            )
        )
    }

    func test_appConstellationView_fallbackMonogramColor_highContrastAndDarkColorLift() throws {
        // Dark constellation stage (#181B20) relative luminance.
        let stageLuminance = IdentityColor.relativeLuminance(
            srgbR: Double(0x18) / 255.0,
            srgbG: Double(0x1B) / 255.0,
            srgbB: Double(0x20) / 255.0
        )

        func srgbComponents(_ color: Color) throws -> (r: Double, g: Double, b: Double) {
            let resolved = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
            return (
                Double(resolved.redComponent),
                Double(resolved.greenComponent),
                Double(resolved.blueComponent)
            )
        }

        let darkNavy = IdentityColor(lightness: 0.24, chroma: 0.14, hue: 255)
        let charcoal = IdentityColor(lightness: 0.18, chroma: 0.02, hue: 240)
        let neutral = IdentityConflictResolver.neutral // lightness 0.65 < 0.72
        let vividDarkRed = IdentityColor(lightness: 0.35, chroma: 0.24, hue: 25)
        let brightAmber = IdentityColor(lightness: 0.84, chroma: 0.16, hue: 85)

        // High Contrast always returns crisp white regardless of source color.
        for sample in [darkNavy, charcoal, neutral, vividDarkRed, brightAmber] {
            let hcColor = AppConstellationView.fallbackMonogramColor(for: sample, highContrast: true)
            let hcRGB = try srgbComponents(hcColor)
            XCTAssertEqual(hcRGB.r, 1.0, accuracy: 0.002)
            XCTAssertEqual(hcRGB.g, 1.0, accuracy: 0.002)
            XCTAssertEqual(hcRGB.b, 1.0, accuracy: 0.002)
        }

        // Standard mode measurably lifts dark navy, charcoal, neutral, and vivid dark colors
        // to WCAG AA (>= 4.5:1) against the dark #181B20 stage while preserving hue.
        for dark in [darkNavy, charcoal, neutral, vividDarkRed] {
            let rawRGB = dark.toSRGB()
            let rawLum = IdentityColor.relativeLuminance(srgbR: rawRGB.r, srgbG: rawRGB.g, srgbB: rawRGB.b)

            let liftedColor = AppConstellationView.fallbackMonogramColor(for: dark, highContrast: false)
            let liftedRGB = try srgbComponents(liftedColor)
            let liftedLum = IdentityColor.relativeLuminance(
                srgbR: liftedRGB.r,
                srgbG: liftedRGB.g,
                srgbB: liftedRGB.b
            )
            let contrast = IdentityColor.wcagContrastRatio(liftedLum, stageLuminance)

            XCTAssertGreaterThan(
                liftedLum,
                rawLum,
                "Expected lifted monogram luminance to exceed raw luminance for \(dark)"
            )
            XCTAssertGreaterThanOrEqual(
                contrast,
                4.5,
                "Expected WCAG contrast >= 4.5:1 against #181B20 for \(dark) (got \(contrast))"
            )
        }

        // Bright colors (lightness >= 0.72) pass through unchanged.
        let brightColor = AppConstellationView.fallbackMonogramColor(for: brightAmber, highContrast: false)
        let brightRGB = try srgbComponents(brightColor)
        let expectedBrightRGB = brightAmber.toSRGB()
        XCTAssertEqual(brightRGB.r, expectedBrightRGB.r, accuracy: 0.01)
        XCTAssertEqual(brightRGB.g, expectedBrightRGB.g, accuracy: 0.01)
        XCTAssertEqual(brightRGB.b, expectedBrightRGB.b, accuracy: 0.01)

        // Non-finite channels mutated after init sanitize cleanly to finite, readable colors.
        var nonFinite = IdentityColor(lightness: 0.5, chroma: 0.1, hue: 180)
        nonFinite.lightness = .nan
        nonFinite.chroma = .infinity
        nonFinite.hue = -.infinity

        let nonFiniteStdRGB = try srgbComponents(
            AppConstellationView.fallbackMonogramColor(for: nonFinite, highContrast: false)
        )
        XCTAssertTrue(nonFiniteStdRGB.r.isFinite && nonFiniteStdRGB.g.isFinite && nonFiniteStdRGB.b.isFinite)
        let nonFiniteStdLum = IdentityColor.relativeLuminance(
            srgbR: nonFiniteStdRGB.r,
            srgbG: nonFiniteStdRGB.g,
            srgbB: nonFiniteStdRGB.b
        )
        XCTAssertGreaterThanOrEqual(
            IdentityColor.wcagContrastRatio(nonFiniteStdLum, stageLuminance),
            4.5,
            "Sanitized non-finite fallback monogram must still achieve >= 4.5:1 contrast"
        )

        let nonFiniteHCRGB = try srgbComponents(
            AppConstellationView.fallbackMonogramColor(for: nonFinite, highContrast: true)
        )
        XCTAssertEqual(nonFiniteHCRGB.r, 1.0, accuracy: 0.002)
        XCTAssertEqual(nonFiniteHCRGB.g, 1.0, accuracy: 0.002)
        XCTAssertEqual(nonFiniteHCRGB.b, 1.0, accuracy: 0.002)
    }

    // MARK: - Wave-44: Center Hub Monogram Parity

    func test_centerHubPresentation_activeArcMissingIcon_returnsMonogramNeverFallsThrough() {
        let arcColor = IdentityColor(lightness: 0.58, chroma: 0.20, hue: 245)
        let originID = "com.apple.Finder"
        let missingID = "com.example.UninstalledApp"
        let arcSlot = HaloSlot(
            id: 2,
            app: AppRef(bundleID: missingID, name: "Sketchy"),
            identityColor: arcColor,
            runState: .launchable
        )
        let arc = ActiveArc(
            slotIndex: 2,
            bundleID: missingID,
            appName: "Sketchy",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )

        let presentation = RadialView.centerHubPresentation(
            activeArc: arc,
            slots: [arcSlot],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID }
        )

        XCTAssertEqual(presentation, .monogram(letter: "S", color: arcColor))

        // Active Arc with a valid icon returns .icon(bundleID:) for the arc target.
        let withIcon = RadialView.centerHubPresentation(
            activeArc: arc,
            slots: [arcSlot],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == missingID || $0 == originID }
        )
        XCTAssertEqual(withIcon, .icon(bundleID: missingID))

        // Blank appName falls back cleanly to uppercased bundleID initial.
        let blankNameArc = ActiveArc(
            slotIndex: 2,
            bundleID: missingID,
            appName: "   ",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )
        let fallbackPresentation = RadialView.centerHubPresentation(
            activeArc: blankNameArc,
            slots: [arcSlot],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID }
        )
        XCTAssertEqual(fallbackPresentation, .monogram(letter: "C", color: arcColor))

        // Unmatched arc slot falls back to IdentityConflictResolver.neutral; blank name + blank bundleID falls back to "?".
        let orphanBlankArc = ActiveArc(
            slotIndex: 99,
            bundleID: "   ",
            appName: "   ",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )
        let orphanPresentation = RadialView.centerHubPresentation(
            activeArc: orphanBlankArc,
            slots: [],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID }
        )
        XCTAssertEqual(orphanPresentation, .monogram(letter: "?", color: IdentityConflictResolver.neutral))
    }

    func test_centerHubPresentation_hoveredSlotMissingIcon_returnsMonogramNeverOriginIcon() {
        let hoveredColor = IdentityColor(lightness: 0.72, chroma: 0.17, hue: 55)
        let originID = "com.apple.Finder"
        let missingID = "com.example.GhostTool"
        let hovered = HaloSlot(
            id: 0,
            app: AppRef(bundleID: missingID, name: "ghost"),
            identityColor: hoveredColor,
            runState: .launchable
        )

        let presentation = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hovered],
            hoveredSlot: hovered,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID }
        )

        XCTAssertEqual(presentation, .monogram(letter: "G", color: hoveredColor))

        // Hovered slot with a valid icon returns .icon(bundleID:) for the hovered app.
        let hoveredWithIcon = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hovered],
            hoveredSlot: hovered,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == missingID || $0 == originID }
        )
        XCTAssertEqual(hoveredWithIcon, .icon(bundleID: missingID))
    }

    func test_centerHubPresentation_hoveredSlotIdentityHidden_fallsThroughToOriginOrEmpty() {
        let hoveredColor = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 140)
        let originID = "com.apple.Safari"
        let hoveredID = "com.example.SecretApp"
        let hovered = HaloSlot(
            id: 1,
            app: AppRef(bundleID: hoveredID, name: "Secret"),
            identityColor: hoveredColor,
            runState: .running
        )

        // With valid origin icon, Color Memory blind mode skips hovered slot and shows origin icon.
        let withOrigin = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hovered],
            hoveredSlot: hovered,
            isHoveredIdentityHidden: true,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID || $0 == hoveredID }
        )
        XCTAssertEqual(withOrigin, .icon(bundleID: originID))

        // Without valid origin icon, Color Memory blind mode falls through cleanly to .empty.
        let withoutOrigin = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hovered],
            hoveredSlot: hovered,
            isHoveredIdentityHidden: true,
            summonOriginBundleID: originID,
            hasIcon: { $0 == hoveredID }
        )
        XCTAssertEqual(withoutOrigin, .empty)
    }

    func test_centerHubPresentation_noHoverWithValidOriginIcon_returnsOriginIcon() {
        let originID = "com.apple.Finder"

        let presentation = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { $0 == originID }
        )

        XCTAssertEqual(presentation, .icon(bundleID: originID))

        // Missing origin icon falls back to .empty.
        let empty = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { _ in false }
        )
        XCTAssertEqual(empty, .empty)
    }

    // MARK: - Batch 138 / Wave-54: EmptySlotMark scaling on compact & multi-ring wheels

    func test_emptySlotMark_cornerRadiusAndPlusFontSize_scaleCleanlyAcrossWheelSizes() {
        // Default 48pt wheel (drawnIconSize = 42pt) stays pixel-for-pixel identical (11, 20).
        XCTAssertEqual(EmptySlotMark.cornerRadius(forDrawnSize: 42), 11, accuracy: 0.0001)
        XCTAssertEqual(EmptySlotMark.plusFontSize(forDrawnSize: 42), 20, accuracy: 0.0001)

        // Compact 36pt wheel (drawnIconSize = 30pt).
        XCTAssertEqual(EmptySlotMark.cornerRadius(forDrawnSize: 30), 7, accuracy: 0.0001)
        XCTAssertEqual(EmptySlotMark.plusFontSize(forDrawnSize: 30), 14, accuracy: 0.0001)

        // 36-slot multi-ring wheel (drawnIconSize = 22pt).
        XCTAssertEqual(EmptySlotMark.cornerRadius(forDrawnSize: 22), 5, accuracy: 0.0001)
        XCTAssertEqual(EmptySlotMark.plusFontSize(forDrawnSize: 22), 11, accuracy: 0.0001)

        // Floor slot footprint (drawnIconSize = 14pt).
        XCTAssertEqual(EmptySlotMark.cornerRadius(forDrawnSize: 14), 5, accuracy: 0.0001)
        XCTAssertEqual(EmptySlotMark.plusFontSize(forDrawnSize: 14), 10, accuracy: 0.0001)

        // Positive drawn sizes across the full slot range (including extreme < 10pt sizes)
        // never collapse to a circle or overflow the dashed box with the `+` glyph.
        for size: CGFloat in [0.5, 1, 4, 8, 10, 12, 14, 18, 22, 24, 28, 30, 36, 39, 40, 42, 48, 56] {
            let radius = EmptySlotMark.cornerRadius(forDrawnSize: size)
            let glyph = EmptySlotMark.plusFontSize(forDrawnSize: size)
            XCTAssertGreaterThan(radius, 0, "Expected positive cornerRadius for size=\(size)")
            XCTAssertLessThan(
                radius,
                size / 2,
                "cornerRadius (\(radius)) must stay strictly < drawnSize/2 (\(size / 2)) for size=\(size)"
            )
            XCTAssertGreaterThan(glyph, 0, "Expected positive plusFontSize for size=\(size)")
            XCTAssertLessThan(
                glyph,
                size,
                "plusFontSize (\(glyph)) must stay strictly < drawnSize (\(size)) for size=\(size)"
            )
        }

        // Non-finite and non-positive inputs safely fall back to default (11, 20).
        for invalid: CGFloat in [0, -5, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                EmptySlotMark.cornerRadius(forDrawnSize: invalid),
                11,
                accuracy: 0.0001,
                "Expected default cornerRadius for invalid drawnSize=\(invalid)"
            )
            XCTAssertEqual(
                EmptySlotMark.plusFontSize(forDrawnSize: invalid),
                20,
                accuracy: 0.0001,
                "Expected default plusFontSize for invalid drawnSize=\(invalid)"
            )
        }
    }

    // MARK: - Batch 139 / Wave-55: PracticeGuidedPulse live Reduce Motion appearance

    func test_practiceGuidedPulse_resolvedAppearance_coversAllReduceMotionAndPulsingStates() {
        let normalResting = PracticeGuidedPulse.resolvedAppearance(reduceMotion: false, pulsing: false)
        XCTAssertEqual(normalResting.shadowRadius, 4, accuracy: 0.0001)
        XCTAssertEqual(normalResting.opacity, 0.35, accuracy: 0.0001)

        let normalPulsing = PracticeGuidedPulse.resolvedAppearance(reduceMotion: false, pulsing: true)
        XCTAssertEqual(normalPulsing.shadowRadius, 14, accuracy: 0.0001)
        XCTAssertEqual(normalPulsing.opacity, 0.95, accuracy: 0.0001)

        let reducedResting = PracticeGuidedPulse.resolvedAppearance(reduceMotion: true, pulsing: false)
        XCTAssertEqual(reducedResting.shadowRadius, 10, accuracy: 0.0001)
        XCTAssertEqual(reducedResting.opacity, 0.85, accuracy: 0.0001)

        let reducedPulsing = PracticeGuidedPulse.resolvedAppearance(reduceMotion: true, pulsing: true)
        XCTAssertEqual(reducedPulsing.shadowRadius, 10, accuracy: 0.0001)
        XCTAssertEqual(reducedPulsing.opacity, 0.85, accuracy: 0.0001)
    }

    // MARK: - Batch 250 / Wave-110: Pause PracticeGuidedPulse & embedded EmptySlotMark when window is inactive

    func test_practiceGuidedPulse_shouldAnimateAndResolvedAppearance_exhaustiveTruthTables() {
        var animateCases = 0
        var appearanceCases = 0
        for reduceMotion in [false, true] {
            for isWindowActive in [false, true] {
                animateCases += 1
                let expectedAnimate = !reduceMotion && isWindowActive
                XCTAssertEqual(
                    PracticeGuidedPulse.shouldAnimate(
                        reduceMotion: reduceMotion,
                        isWindowActive: isWindowActive
                    ),
                    expectedAnimate,
                    "shouldAnimate mismatch for reduceMotion=\(reduceMotion) isWindowActive=\(isWindowActive)"
                )

                for pulsing in [false, true] {
                    appearanceCases += 1
                    let appearance = PracticeGuidedPulse.resolvedAppearance(
                        reduceMotion: reduceMotion,
                        isWindowActive: isWindowActive,
                        pulsing: pulsing
                    )
                    if expectedAnimate {
                        XCTAssertEqual(
                            appearance.shadowRadius,
                            pulsing ? 14 : 4,
                            accuracy: 0.0001,
                            "shadowRadius mismatch for reduceMotion=\(reduceMotion) isWindowActive=\(isWindowActive) pulsing=\(pulsing)"
                        )
                        XCTAssertEqual(
                            appearance.opacity,
                            pulsing ? 0.95 : 0.35,
                            accuracy: 0.0001,
                            "opacity mismatch for reduceMotion=\(reduceMotion) isWindowActive=\(isWindowActive) pulsing=\(pulsing)"
                        )
                    } else {
                        XCTAssertEqual(
                            appearance.shadowRadius,
                            10,
                            accuracy: 0.0001,
                            "Static shadowRadius expected when paused (reduceMotion=\(reduceMotion) isWindowActive=\(isWindowActive) pulsing=\(pulsing))"
                        )
                        XCTAssertEqual(
                            appearance.opacity,
                            0.85,
                            accuracy: 0.0001,
                            "Static opacity expected when paused (reduceMotion=\(reduceMotion) isWindowActive=\(isWindowActive) pulsing=\(pulsing))"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(animateCases, 4)
        XCTAssertEqual(appearanceCases, 8)
    }

    func test_emptySlotMark_shouldBreathe_exhaustive16CombinationTruthTable() {
        var seen = Set<Int>()
        for active in [false, true] {
            for reduceMotion in [false, true] {
                for isPracticeMode in [false, true] {
                    for isWindowActive in [false, true] {
                        let mask = (active ? 8 : 0)
                            | (reduceMotion ? 4 : 0)
                            | (isPracticeMode ? 2 : 0)
                            | (isWindowActive ? 1 : 0)
                        seen.insert(mask)
                        let expected = active && !reduceMotion && (!isPracticeMode || isWindowActive)
                        XCTAssertEqual(
                            EmptySlotMark.shouldBreathe(
                                active: active,
                                reduceMotion: reduceMotion,
                                isPracticeMode: isPracticeMode,
                                isWindowActive: isWindowActive
                            ),
                            expected,
                            "Mismatch for active=\(active) reduceMotion=\(reduceMotion) isPracticeMode=\(isPracticeMode) isWindowActive=\(isWindowActive)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")

        // Critical invariant: live floating non-activating HaloWindow reports controlActiveState == .inactive,
        // so live Wheel (`isPracticeMode: false`) must still breathe when hovered and Reduce Motion is off.
        XCTAssertTrue(
            EmptySlotMark.shouldBreathe(
                active: true,
                reduceMotion: false,
                isPracticeMode: false,
                isWindowActive: false
            )
        )
        // Embedded windows (`isPracticeMode: true` — Practice Arena, Studio, Onboarding) pause while inactive.
        XCTAssertFalse(
            EmptySlotMark.shouldBreathe(
                active: true,
                reduceMotion: false,
                isPracticeMode: true,
                isWindowActive: false
            )
        )
    }

    // MARK: - Batch 141 / Wave-56: Color Memory feedback keeps unrevealed slots hidden

    func test_isSlotIdentityHidden_respectsHideIdentitiesRegardlessOfInteractiveState() {
        // Live wheel (practice == nil) never hides identities.
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 0, practice: nil))
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 3, practice: nil))

        // hideIdentities == false (e.g. Guided/Speed Drill or unavailable preview) never hides identities.
        let visibleInteractive = RadialPracticeOverlay(
            fitDiameter: 300,
            interactive: true,
            hideIdentities: false,
            revealedSlots: []
        )
        let visibleNonInteractive = RadialPracticeOverlay(
            fitDiameter: 300,
            interactive: false,
            hideIdentities: false,
            revealedSlots: []
        )
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 0, practice: visibleInteractive))
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 0, practice: visibleNonInteractive))

        // Color Memory feedback window: interactive == false, hideIdentities == true.
        // Only revealedSlots (target + chosen) are shown; every other slot stays hidden.
        let colorMemoryFeedback = RadialPracticeOverlay(
            fitDiameter: 300,
            interactive: false,
            hideIdentities: true,
            revealedSlots: [1, 4]
        )
        XCTAssertTrue(RadialView.isSlotIdentityHidden(slotID: 0, practice: colorMemoryFeedback))
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 1, practice: colorMemoryFeedback))
        XCTAssertTrue(RadialView.isSlotIdentityHidden(slotID: 2, practice: colorMemoryFeedback))
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 4, practice: colorMemoryFeedback))

        // Active Color Memory round: interactive == true, hideIdentities == true.
        let colorMemoryActive = RadialPracticeOverlay(
            fitDiameter: 300,
            interactive: true,
            hideIdentities: true,
            revealedSlots: [2]
        )
        XCTAssertTrue(RadialView.isSlotIdentityHidden(slotID: 0, practice: colorMemoryActive))
        XCTAssertTrue(RadialView.isSlotIdentityHidden(slotID: 1, practice: colorMemoryActive))
        XCTAssertFalse(RadialView.isSlotIdentityHidden(slotID: 2, practice: colorMemoryActive))
        XCTAssertTrue(RadialView.isSlotIdentityHidden(slotID: 5, practice: colorMemoryActive))
    }

    // MARK: - Batch 144 / Wave-57: Embedded overlay slotSource override & pin indicator parity

    func test_effectiveSlotSource_usesOverlayOverrideOrFallsBackAndDrivesShowsPinIndicator() {
        let app = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let color = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 230)
        let pinnedSlot = HaloSlot(id: 0, app: app, identityColor: color, runState: .running, isPinned: true)
        let unpinnedSlot = HaloSlot(id: 1, app: app, identityColor: color, runState: .running, isPinned: false)

        // Live wheel (practice == nil) falls back to global slotSource.
        XCTAssertEqual(
            RadialView.effectiveSlotSource(practice: nil, fallback: .usageAndPins),
            .usageAndPins
        )
        XCTAssertEqual(
            RadialView.effectiveSlotSource(practice: nil, fallback: .runningDockApps),
            .runningDockApps
        )

        // Embedded overlay with slotSource == nil also falls back to global slotSource.
        let defaultOverlay = RadialPracticeOverlay(fitDiameter: 300)
        XCTAssertNil(defaultOverlay.slotSource)
        XCTAssertEqual(
            RadialView.effectiveSlotSource(practice: defaultOverlay, fallback: .usageAndPins),
            .usageAndPins
        )
        XCTAssertEqual(
            RadialView.effectiveSlotSource(practice: defaultOverlay, fallback: .runningDockApps),
            .runningDockApps
        )

        // Embedded overlay previewing an inactive .runningDockApps profile while global is .usageAndPins:
        // suppresses both visual pin indicator and VoiceOver pin readout even when slot.isPinned == true.
        let dockOverlay = RadialPracticeOverlay(fitDiameter: 300, slotSource: .runningDockApps)
        let resolvedDock = RadialView.effectiveSlotSource(practice: dockOverlay, fallback: .usageAndPins)
        XCTAssertEqual(resolvedDock, .runningDockApps)
        XCTAssertFalse(RadialView.showsPinIndicator(for: pinnedSlot, slotSource: resolvedDock))
        XCTAssertFalse(RadialView.showsPinIndicator(for: unpinnedSlot, slotSource: resolvedDock))

        // Embedded overlay previewing an inactive .usageAndPins profile while global is .runningDockApps:
        // preserves pin indicator for pinned slots and hides it for unpinned slots.
        let pinsOverlay = RadialPracticeOverlay(fitDiameter: 300, slotSource: .usageAndPins)
        let resolvedPins = RadialView.effectiveSlotSource(practice: pinsOverlay, fallback: .runningDockApps)
        XCTAssertEqual(resolvedPins, .usageAndPins)
        XCTAssertTrue(RadialView.showsPinIndicator(for: pinnedSlot, slotSource: resolvedPins))
        XCTAssertFalse(RadialView.showsPinIndicator(for: unpinnedSlot, slotSource: resolvedPins))
    }

    // MARK: - Batch 145 / Wave-58: Trimmed whitespace searchQuery empty-state routing

    func test_allEmptyStateRouting_treatsWhitespaceOnlySearchQueryIdenticallyToEmpty() {
        let blankQueries = ["", " ", "   ", "\t\n", " \r\n\t "]
        let activeQueries = ["zzz", "  zzz  ", "\tsafari\n"]

        for query in blankQueries {
            // Running-only filter with 0 results and blank/whitespace query -> "No running apps" (never "No matching apps").
            XCTAssertTrue(
                HoneycombGridView.shouldShowEmptyRunningState(
                    runningOnlyFilter: true,
                    searchQuery: query,
                    filteredCount: 0
                ),
                "Expected emptyRunning state for runningOnly=true, query=\(query.debugDescription), count=0"
            )
            XCTAssertFalse(
                HoneycombLensView.shouldShowEmptySearchState(
                    searchQuery: query,
                    filteredCount: 0
                ),
                "Expected emptySearch == false for blank query=\(query.debugDescription)"
            )
            XCTAssertFalse(
                HoneycombLensView.shouldRenderLensCanvas(
                    searchQuery: query,
                    runningOnlyFilter: true,
                    filteredCount: 0
                ),
                "Expected canvas hidden behind emptyRunning for blank query=\(query.debugDescription)"
            )

            // Running-only OFF with 0 results and blank/whitespace query -> renders canvas (no false "No matching apps").
            XCTAssertFalse(
                HoneycombGridView.shouldShowEmptyRunningState(
                    runningOnlyFilter: false,
                    searchQuery: query,
                    filteredCount: 0
                )
            )
            XCTAssertTrue(
                HoneycombLensView.shouldRenderLensCanvas(
                    searchQuery: query,
                    runningOnlyFilter: false,
                    filteredCount: 0
                ),
                "Whitespace-only query with runningOnly=false and count=0 must match empty query and render canvas"
            )

            // Non-zero results never show either empty state and always render the canvas.
            for runningOnly in [false, true] {
                XCTAssertFalse(
                    HoneycombGridView.shouldShowEmptyRunningState(
                        runningOnlyFilter: runningOnly,
                        searchQuery: query,
                        filteredCount: 3
                    )
                )
                XCTAssertFalse(
                    HoneycombLensView.shouldShowEmptySearchState(
                        searchQuery: query,
                        filteredCount: 3
                    )
                )
                XCTAssertTrue(
                    HoneycombLensView.shouldRenderLensCanvas(
                        searchQuery: query,
                        runningOnlyFilter: runningOnly,
                        filteredCount: 3
                    )
                )
            }
        }

        for query in activeQueries {
            // Active query with 0 results routes to "No matching apps" regardless of runningOnlyFilter.
            for runningOnly in [false, true] {
                XCTAssertFalse(
                    HoneycombGridView.shouldShowEmptyRunningState(
                        runningOnlyFilter: runningOnly,
                        searchQuery: query,
                        filteredCount: 0
                    )
                )
                XCTAssertTrue(
                    HoneycombLensView.shouldShowEmptySearchState(
                        searchQuery: query,
                        filteredCount: 0
                    )
                )
                XCTAssertFalse(
                    HoneycombLensView.shouldRenderLensCanvas(
                        searchQuery: query,
                        runningOnlyFilter: runningOnly,
                        filteredCount: 0
                    )
                )

                // Active query with matches renders the canvas and neither empty state.
                XCTAssertFalse(
                    HoneycombGridView.shouldShowEmptyRunningState(
                        runningOnlyFilter: runningOnly,
                        searchQuery: query,
                        filteredCount: 2
                    )
                )
                XCTAssertFalse(
                    HoneycombLensView.shouldShowEmptySearchState(
                        searchQuery: query,
                        filteredCount: 2
                    )
                )
                XCTAssertTrue(
                    HoneycombLensView.shouldRenderLensCanvas(
                        searchQuery: query,
                        runningOnlyFilter: runningOnly,
                        filteredCount: 2
                    )
                )
            }
        }
    }

    // MARK: - Batch 166 / Wave-68: Bounded thread-safe SF Symbol availability cache

    func test_actionArcView_cachedSymbolAvailability_cachesHitsEnforcesBoundAndIsolatesCustomProbe() {
        ActionArcView.resetSymbolAvailabilityCache()
        addTeardownBlock { ActionArcView.resetSymbolAvailabilityCache() }

        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, 0)

        // 1. Repeated lookups for both valid and invalid symbols hit the cache after the first probe.
        var probeCalls: [String: Int] = [:]
        let countingProbe: (String) -> Bool = { name in
            probeCalls[name, default: 0] += 1
            return name == "star.fill"
        }

        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("star.fill", probe: countingProbe))
        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("star.fill", probe: countingProbe))
        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("star.fill", probe: countingProbe))
        XCTAssertEqual(probeCalls["star.fill"], 1)

        XCTAssertFalse(ActionArcView.cachedSymbolAvailability("com.halo.bogus.symbol", probe: countingProbe))
        XCTAssertFalse(ActionArcView.cachedSymbolAvailability("com.halo.bogus.symbol", probe: countingProbe))
        XCTAssertEqual(probeCalls["com.halo.bogus.symbol"], 1)
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, 2)

        // 2. Explicit `isAvailable` closure bypasses and never pollutes the cache.
        var customProbeCount = 0
        let cachedAction = HaloAction(label: "Star", kind: .openURL, payload: "https://example.com", sfSymbol: "star.fill")
        XCTAssertEqual(
            ActionArcView.resolvedCustomSymbolName(for: cachedAction, isAvailable: { _ in
                customProbeCount += 1
                return false
            }),
            HaloActionKind.openURL.defaultSFSymbol
        )
        XCTAssertEqual(customProbeCount, 1)

        let uncachedCustomAction = HaloAction(label: "Custom", kind: .openURL, payload: "https://example.com", sfSymbol: "com.halo.uncached.custom")
        XCTAssertEqual(
            ActionArcView.resolvedCustomSymbolName(for: uncachedCustomAction, isAvailable: { _ in true }),
            "com.halo.uncached.custom"
        )
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, 2)

        // 3. Default `resolvedCustomSymbolName(for:)` uses the cache and matches expected fallbacks.
        ActionArcView.resetSymbolAvailabilityCache()
        let realValid = HaloAction(label: "Bolt", kind: .openFolder, payload: "~", sfSymbol: "bolt.fill")
        let realMissing = HaloAction(label: "Missing", kind: .openFolder, payload: "~", sfSymbol: "com.halo.nonexistent.symbol.cachetest")
        let defaultSym = HaloAction(label: "Default", kind: .openFolder, payload: "~", sfSymbol: HaloActionKind.openFolder.defaultSFSymbol)

        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: defaultSym), HaloActionKind.openFolder.defaultSFSymbol)
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, 0, "Kind default should short-circuit before cache")

        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: realValid), "bolt.fill")
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: realValid), "bolt.fill")
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: realMissing), HaloActionKind.openFolder.defaultSFSymbol)
        XCTAssertEqual(ActionArcView.resolvedCustomSymbolName(for: realMissing), HaloActionKind.openFolder.defaultSFSymbol)
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, 2)

        // Subsequent probe for already-cached symbols does not invoke a new probe closure.
        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("bolt.fill", probe: { _ in
            XCTFail("Expected cache hit for bolt.fill")
            return false
        }))
        XCTAssertFalse(ActionArcView.cachedSymbolAvailability("com.halo.nonexistent.symbol.cachetest", probe: { _ in
            XCTFail("Expected cache hit for negative symbol entry")
            return true
        }))

        // 4. Cache enforces its upper bound (256 entries) via LRU eviction.
        ActionArcView.resetSymbolAvailabilityCache()
        let limit = ActionArcView.symbolAvailabilityCacheLimit
        for i in 0..<limit {
            _ = ActionArcView.cachedSymbolAvailability("sym.\(i)", probe: { _ in true })
        }
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, limit)

        // Touch sym.0 so it becomes MRU while sym.1 remains LRU.
        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("sym.0", probe: { _ in
            XCTFail("sym.0 should still be cached")
            return false
        }))

        // Insert 10 more unique symbols; count stays capped at limit.
        for i in limit..<(limit + 10) {
            _ = ActionArcView.cachedSymbolAvailability("sym.\(i)", probe: { _ in true })
        }
        XCTAssertEqual(ActionArcView.symbolAvailabilityCacheCount, limit)

        // sym.0 survived eviction; sym.1 was evicted and triggers a fresh probe.
        XCTAssertTrue(ActionArcView.cachedSymbolAvailability("sym.0", probe: { _ in
            XCTFail("Recently accessed sym.0 should survive LRU eviction")
            return false
        }))
        var reprobedEvicted = false
        XCTAssertFalse(ActionArcView.cachedSymbolAvailability("sym.1", probe: { _ in
            reprobedEvicted = true
            return false
        }))
        XCTAssertTrue(reprobedEvicted)
    }

    // MARK: - Batch 271 / Wave-121: Whitespace-only searchQuery Escape & Space routing

    func test_resolveEscapeAction_treatsWhitespaceOnlyGridSearchAsInactive() {
        let state = HaloState()
        let finder = GridState.GridApp(
            bundleID: "com.apple.Finder",
            name: "Finder",
            url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        )
        let studio = GridState.GridApp(
            bundleID: "com.microsoft.VSCode",
            name: "Visual Studio Code",
            url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        )
        state.isGridMode = true
        state.gridState.apps = [finder, studio]
        state.gridState.selectedBundleID = finder.bundleID

        // Whitespace-only searchQuery must dismiss ALL on Esc and commit on bare Space,
        // matching hasActiveSearchQuery == false.
        for blank in ["", " ", "   ", "\t\n\r "] {
            state.gridState.searchQuery = blank
            XCTAssertFalse(state.gridState.hasActiveSearchQuery)
            XCTAssertEqual(state.resolveEscapeAction(), .cancel)
            XCTAssertFalse(state.handleGridEscapeIfSearching())
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: 49,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: !state.gridState.hasActiveSearchQuery
                ),
                .commit
            )
        }

        // Active query (even with surrounding spaces) still uses two-stage Esc to clear first.
        state.gridState.searchQuery = "  Visual "
        XCTAssertTrue(state.gridState.hasActiveSearchQuery)
        XCTAssertEqual(state.resolveEscapeAction(), .clearGridSearch)
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: false,
                searchIsEmpty: !state.gridState.hasActiveSearchQuery
            ),
            .continueHandling
        )
        XCTAssertTrue(state.handleGridEscapeIfSearching())
        XCTAssertEqual(state.gridState.searchQuery, "")
        XCTAssertEqual(state.resolveEscapeAction(), .cancel)
    }

    // MARK: - Batch 282 / Wave-126: Explicit isAnimationPaused gating for EmptySlotMark & PracticeGuidedPulse

    func test_emptySlotMark_isBreathingSuspendedAndShouldBreathe_withAnimationPausedTruthTables() {
        var suspendedMasks = Set<Int>()
        for reduceMotion in [false, true] {
            for isPracticeMode in [false, true] {
                for isWindowActive in [false, true] {
                    for isAnimationPaused in [false, true] {
                        let mask = (reduceMotion ? 8 : 0)
                            | (isPracticeMode ? 4 : 0)
                            | (isWindowActive ? 2 : 0)
                            | (isAnimationPaused ? 1 : 0)
                        suspendedMasks.insert(mask)
                        let expectedSuspended = reduceMotion
                            || isAnimationPaused
                            || (isPracticeMode && !isWindowActive)
                        XCTAssertEqual(
                            EmptySlotMark.isBreathingSuspended(
                                reduceMotion: reduceMotion,
                                isPracticeMode: isPracticeMode,
                                isWindowActive: isWindowActive,
                                isAnimationPaused: isAnimationPaused
                            ),
                            expectedSuspended,
                            "isBreathingSuspended mismatch for reduceMotion=\(reduceMotion) practice=\(isPracticeMode) activeWin=\(isWindowActive) paused=\(isAnimationPaused)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(suspendedMasks.count, 16)

        var breatheMasks = Set<Int>()
        for active in [false, true] {
            for reduceMotion in [false, true] {
                for isPracticeMode in [false, true] {
                    for isWindowActive in [false, true] {
                        for isAnimationPaused in [false, true] {
                            let mask = (active ? 16 : 0)
                                | (reduceMotion ? 8 : 0)
                                | (isPracticeMode ? 4 : 0)
                                | (isWindowActive ? 2 : 0)
                                | (isAnimationPaused ? 1 : 0)
                            breatheMasks.insert(mask)
                            let expected = active
                                && !reduceMotion
                                && !isAnimationPaused
                                && (!isPracticeMode || isWindowActive)
                            XCTAssertEqual(
                                EmptySlotMark.shouldBreathe(
                                    active: active,
                                    reduceMotion: reduceMotion,
                                    isPracticeMode: isPracticeMode,
                                    isWindowActive: isWindowActive,
                                    isAnimationPaused: isAnimationPaused
                                ),
                                expected,
                                "shouldBreathe mismatch for active=\(active) reduceMotion=\(reduceMotion) practice=\(isPracticeMode) activeWin=\(isWindowActive) paused=\(isAnimationPaused)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(breatheMasks.count, 32)

        // Live floating Wheel (`isPracticeMode: false`, `isWindowActive: false`, `isAnimationPaused: false`)
        // keeps `isBreathingSuspended == false` so hover exit settles smoothly without view recreation.
        XCTAssertFalse(
            EmptySlotMark.isBreathingSuspended(
                reduceMotion: false,
                isPracticeMode: false,
                isWindowActive: false,
                isAnimationPaused: false
            )
        )
        // Embedded wheel paused on close/minimize/suspend suspends breathing even while active.
        XCTAssertTrue(
            EmptySlotMark.isBreathingSuspended(
                reduceMotion: false,
                isPracticeMode: true,
                isWindowActive: true,
                isAnimationPaused: true
            )
        )
        XCTAssertFalse(
            EmptySlotMark.shouldBreathe(
                active: true,
                reduceMotion: false,
                isPracticeMode: true,
                isWindowActive: true,
                isAnimationPaused: true
            )
        )
    }

    func test_practiceGuidedPulse_shouldAnimateAndResolvedAppearance_withAnimationPausedTruthTables() {
        var animateMasks = Set<Int>()
        var appearanceCases = 0
        for reduceMotion in [false, true] {
            for isWindowActive in [false, true] {
                for isAnimationPaused in [false, true] {
                    let mask = (reduceMotion ? 4 : 0)
                        | (isWindowActive ? 2 : 0)
                        | (isAnimationPaused ? 1 : 0)
                    animateMasks.insert(mask)
                    let expectedAnimate = !reduceMotion && isWindowActive && !isAnimationPaused
                    XCTAssertEqual(
                        PracticeGuidedPulse.shouldAnimate(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isAnimationPaused: isAnimationPaused
                        ),
                        expectedAnimate,
                        "shouldAnimate mismatch for reduceMotion=\(reduceMotion) activeWin=\(isWindowActive) paused=\(isAnimationPaused)"
                    )

                    for pulsing in [false, true] {
                        appearanceCases += 1
                        let appearance = PracticeGuidedPulse.resolvedAppearance(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isAnimationPaused: isAnimationPaused,
                            pulsing: pulsing
                        )
                        if expectedAnimate {
                            XCTAssertEqual(
                                appearance.shadowRadius,
                                pulsing ? 14 : 4,
                                accuracy: 0.0001
                            )
                            XCTAssertEqual(
                                appearance.opacity,
                                pulsing ? 0.95 : 0.35,
                                accuracy: 0.0001
                            )
                        } else {
                            XCTAssertEqual(appearance.shadowRadius, 10, accuracy: 0.0001)
                            XCTAssertEqual(appearance.opacity, 0.85, accuracy: 0.0001)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(animateMasks.count, 8)
        XCTAssertEqual(appearanceCases, 16)
    }

    // MARK: - Batch 299: Public CappedWidthLayout(maxWidth: 440) Settings Toast sizing regression

    func test_cappedWidthLayout_440ptToast_hugsShortTextAndClampsLongTextIn700ptContainer() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        final class WidthBox: @unchecked Sendable {
            var width: CGFloat = 0
        }

        struct FiniteWidthProbe: Layout {
            let containerWidth: CGFloat
            let box: WidthBox

            func sizeThatFits(
                proposal: ProposedViewSize,
                subviews: Subviews,
                cache: inout ()
            ) -> CGSize {
                guard let subview = subviews.first else { return .zero }
                let size = subview.sizeThatFits(
                    ProposedViewSize(width: containerWidth, height: proposal.height)
                )
                box.width = size.width
                return size
            }

            func placeSubviews(
                in bounds: CGRect,
                proposal: ProposedViewSize,
                subviews: Subviews,
                cache: inout ()
            ) {
                subviews.first?.place(
                    at: bounds.origin,
                    anchor: .topLeading,
                    proposal: ProposedViewSize(bounds.size)
                )
            }
        }

        func measureToastCardWidth(for message: String) -> (fitting: CGFloat, under700Proposal: CGFloat) {
            let box = WidthBox()
            let view = FiniteWidthProbe(containerWidth: 700, box: box) {
                CappedWidthLayout(maxWidth: 440) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text(message)
                            .font(.system(size: 13, weight: .regular))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .padding(.vertical, 9)
                }
            }
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 700, height: 80)
            hosting.layoutSubtreeIfNeeded()
            return (hosting.fittingSize.width, box.width)
        }

        let short = measureToastCardWidth(for: "Copied")
        XCTAssertGreaterThan(short.fitting, 0)
        XCTAssertLessThan(
            short.fitting,
            160,
            "Short toast 'Copied' fittingSize must hug text tightly (< 160pt, got \(short.fitting))"
        )
        XCTAssertGreaterThan(short.under700Proposal, 0)
        XCTAssertLessThan(
            short.under700Proposal,
            160,
            "Short toast 'Copied' must not stretch toward 440pt inside a 700pt container (got \(short.under700Proposal))"
        )

        let longMessage = "Diagnostic log exported to Downloads/Halo-diagnostic-2026-12-29-114219.log and revealed in Finder for sharing with support."
        let long = measureToastCardWidth(for: longMessage)
        XCTAssertGreaterThan(long.fitting, short.fitting)
        XCTAssertLessThanOrEqual(
            long.fitting,
            440.5,
            "Long toast fittingSize must clamp cleanly within 440pt (got \(long.fitting))"
        )
        XCTAssertGreaterThan(long.under700Proposal, short.under700Proposal)
        XCTAssertLessThanOrEqual(
            long.under700Proposal,
            440.5,
            "Long toast inside a 700pt container must clamp cleanly within 440pt (got \(long.under700Proposal))"
        )
    }

    // MARK: - Batch 366: HaloWindow.isSelfApplication PID-first & case-insensitive matching

    func test_haloWindow_isSelfApplication_matchesPIDFirstThenCaseInsensitiveBundleID() {
        // Matching positive PID returns true even when selfBundleID is nil (e.g. unbundled binary).
        XCTAssertTrue(
            HaloWindow.isSelfApplication(
                frontmostPID: 4242,
                frontmostBundleID: nil,
                selfPID: 4242,
                selfBundleID: nil
            )
        )

        // Matching positive PID returns true even if bundle IDs differ.
        XCTAssertTrue(
            HaloWindow.isSelfApplication(
                frontmostPID: 4242,
                frontmostBundleID: "com.other.app",
                selfPID: 4242,
                selfBundleID: "com.halo.launcher"
            )
        )

        // Different PID falls back to case-insensitive, whitespace-trimmed bundle ID match.
        XCTAssertTrue(
            HaloWindow.isSelfApplication(
                frontmostPID: 9999,
                frontmostBundleID: "  Com.Halo.Launcher \n",
                selfPID: 4242,
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertTrue(
            HaloWindow.isSelfApplication(
                frontmostPID: nil,
                frontmostBundleID: "COM.HALO.LAUNCHER",
                selfPID: 4242,
                selfBundleID: "  com.halo.launcher\t"
            )
        )

        // Non-positive PIDs (0, -1) never count as a PID match.
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: 0,
                frontmostBundleID: "com.apple.Safari",
                selfPID: 0,
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: -1,
                frontmostBundleID: nil,
                selfPID: -1,
                selfBundleID: nil
            )
        )

        // Blank or nil bundle IDs with non-matching PIDs return false.
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: 9999,
                frontmostBundleID: "   \n\t ",
                selfPID: 4242,
                selfBundleID: "   "
            )
        )
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: 9999,
                frontmostBundleID: nil,
                selfPID: 4242,
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: 9999,
                frontmostBundleID: "com.halo.launcher",
                selfPID: 4242,
                selfBundleID: nil
            )
        )

        // Distinct external application returns false.
        XCTAssertFalse(
            HaloWindow.isSelfApplication(
                frontmostPID: 9999,
                frontmostBundleID: "com.apple.Safari",
                selfPID: 4242,
                selfBundleID: "com.halo.launcher"
            )
        )
    }
}
