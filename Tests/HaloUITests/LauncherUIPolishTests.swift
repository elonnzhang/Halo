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
}
