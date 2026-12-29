import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class ReduceTransparencyPrimaryHUDTests: XCTestCase {
    // MARK: - Helpers

    private func sRGB(_ color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        return (
            Double(ns.redComponent),
            Double(ns.greenComponent),
            Double(ns.blueComponent),
            Double(ns.alphaComponent)
        )
    }

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        colorScheme: ColorScheme,
        settleDuration: TimeInterval = 0.05
    ) throws -> (fittingSize: NSSize, rep: NSBitmapImageRep) {
        let appearanceName: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        let appearance = NSAppearance(named: appearanceName)
        let panel = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: -2000, y: -2000), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.appearance = appearance

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, colorScheme))
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }

        panel.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settleDuration))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let pixelW = max(1, Int(size.width.rounded()))
        let pixelH = max(1, Int(size.height.rounded()))
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelW,
                pixelsHigh: pixelH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: pixelW * 4,
                bitsPerPixel: 32
            )
        )
        rep.size = size
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
            }
        } else {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
        return (hosting.fittingSize, rep)
    }

    private func measureContrast(
        in rep: NSBitmapImageRep,
        rect: CGRect? = nil
    ) -> (minLum: Double, maxLum: Double, visiblePixels: Int) {
        let minX = max(0, Int((rect?.minX ?? 0).rounded(.down)))
        let maxX = min(rep.pixelsWide, Int((rect?.maxX ?? CGFloat(rep.pixelsWide)).rounded(.up)))
        let minY = max(0, Int((rect?.minY ?? 0).rounded(.down)))
        let maxY = min(rep.pixelsHigh, Int((rect?.maxY ?? CGFloat(rep.pixelsHigh)).rounded(.up)))
        var minLum = Double.greatestFiniteMagnitude
        var maxLum = -Double.greatestFiniteMagnitude
        var visiblePixels = 0
        for y in minY..<maxY {
            for x in minX..<maxX {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                guard color.alphaComponent > 0.1 else { continue }
                visiblePixels += 1
                let lum = IdentityColor.relativeLuminance(
                    srgbR: Double(color.redComponent),
                    srgbG: Double(color.greenComponent),
                    srgbB: Double(color.blueComponent)
                )
                minLum = min(minLum, lum)
                maxLum = max(maxLum, lum)
            }
        }
        return (minLum, maxLum, visiblePixels)
    }

    /// Samples the interior region and returns the maximum blue-over-red channel
    /// excess `(b - r)` across pixels, verifying an opaque neutral surface does
    /// not bleed a saturated blue outer backdrop through its interior.
    private func maxBlueExcess(in rep: NSBitmapImageRep, rect: CGRect) -> Double {
        let minX = max(0, Int(rect.minX.rounded(.down)))
        let maxX = min(rep.pixelsWide, Int(rect.maxX.rounded(.up)))
        let minY = max(0, Int(rect.minY.rounded(.down)))
        let maxY = min(rep.pixelsHigh, Int(rect.maxY.rounded(.up)))
        var maxExcess = -Double.greatestFiniteMagnitude
        for y in minY..<maxY {
            for x in minX..<maxX {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let excess = Double(color.blueComponent - color.redComponent)
                maxExcess = max(maxExcess, excess)
            }
        }
        return maxExcess
    }

    // MARK: - WheelChrome

    func test_wheelChrome_reduceTransparencyFalse_preservesDefaultsBitForBit() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let defaultInit = WheelChrome(isDark: isDark, highContrast: highContrast)
                let explicitOff = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: false)

                XCTAssertFalse(defaultInit.reduceTransparency)
                XCTAssertTrue(defaultInit.usesTranslucentBackdrop)
                XCTAssertFalse(explicitOff.reduceTransparency)
                XCTAssertTrue(explicitOff.usesTranslucentBackdrop)

                XCTAssertEqual(sRGB(defaultInit.hubFill).a, sRGB(explicitOff.hubFill).a, accuracy: 0.0001)
                XCTAssertEqual(sRGB(defaultInit.hubRimTop).a, sRGB(explicitOff.hubRimTop).a, accuracy: 0.0001)
                XCTAssertEqual(sRGB(defaultInit.hubRimBottom).a, sRGB(explicitOff.hubRimBottom).a, accuracy: 0.0001)
                XCTAssertEqual(sRGB(defaultInit.ringDividerStroke).a, sRGB(explicitOff.ringDividerStroke).a, accuracy: 0.0001)
                XCTAssertEqual(sRGB(defaultInit.keyHintIdle).a, sRGB(explicitOff.keyHintIdle).a, accuracy: 0.0001)
            }
        }

        // Verify exact legacy standard alphas remain untouched.
        XCTAssertEqual(sRGB(WheelChrome(isDark: true, highContrast: false).hubFill).a, 0.32, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: false, highContrast: false).hubFill).a, 0.10, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: true, highContrast: false).hubRimTop).a, 0.24, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: false, highContrast: false).hubRimTop).a, 0.18, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: true, highContrast: false).hubRimBottom).a, 0.06, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: false, highContrast: false).hubRimBottom).a, 0.04, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: true, highContrast: false).ringDividerStroke).a, 0.09, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: true, highContrast: false).keyHintIdle).a, 0.52, accuracy: 0.01)
        XCTAssertEqual(sRGB(WheelChrome(isDark: false, highContrast: false).keyHintIdle).a, 0.48, accuracy: 0.01)
    }

    func test_wheelChrome_reduceTransparencyTrue_elevatesDiscHubAndRimContrast() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: false)
                let rt = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: true)

                XCTAssertTrue(rt.reduceTransparency)
                XCTAssertFalse(rt.usesTranslucentBackdrop)
                XCTAssertEqual(rt.opaqueRimWidth, highContrast ? 1.5 : 1.0, accuracy: 0.0001)

                let disc = sRGB(rt.opaqueDiscFill)
                XCTAssertEqual(disc.a, 0.98, accuracy: 0.01)
                if isDark {
                    XCTAssertEqual(disc.r, 0.12, accuracy: 0.01)
                    XCTAssertEqual(disc.g, 0.13, accuracy: 0.01)
                    XCTAssertEqual(disc.b, 0.16, accuracy: 0.01)
                } else {
                    XCTAssertEqual(disc.r, 0.95, accuracy: 0.01)
                    XCTAssertEqual(disc.g, 0.96, accuracy: 0.01)
                    XCTAssertEqual(disc.b, 0.98, accuracy: 0.01)
                }

                let rim = sRGB(rt.opaqueRimStroke)
                XCTAssertGreaterThan(rim.a, 0.15)

                let hub = sRGB(rt.hubFill)
                XCTAssertEqual(hub.a, isDark ? 0.94 : 0.96, accuracy: 0.01)
                XCTAssertGreaterThan(hub.a, sRGB(standard.hubFill).a)

                XCTAssertGreaterThan(sRGB(rt.hubRimTop).a, sRGB(standard.hubRimTop).a)
                XCTAssertGreaterThan(sRGB(rt.hubRimBottom).a, sRGB(standard.hubRimBottom).a)
                XCTAssertGreaterThan(sRGB(rt.ringDividerStroke).a, sRGB(standard.ringDividerStroke).a)
                XCTAssertGreaterThan(sRGB(rt.keyHintIdle).a, sRGB(standard.keyHintIdle).a)
            }
        }
    }

    // MARK: - GlassChipBackground

    func test_glassChipBackground_chromeStyle_reduceTransparencySwitchesToOpaqueSurface() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = GlassChipBackground.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isDark: isDark
                )
                let rt = GlassChipBackground.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isDark: isDark
                )

                XCTAssertTrue(standard.usesTranslucentMaterial)
                XCTAssertEqual(standard.opaqueFillOpacity, 0.0, accuracy: 0.0001)

                XCTAssertFalse(rt.usesTranslucentMaterial)
                XCTAssertEqual(rt.opaqueFillOpacity, isDark ? 0.96 : 0.98, accuracy: 0.0001)
                XCTAssertEqual(rt.backingIsDark, isDark)
                XCTAssertEqual(rt.borderWidth, highContrast ? 1.25 : 1.0, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(rt.rimTopOpacity, standard.rimTopOpacity)
            }
        }
    }

    // MARK: - ProfileTabBar

    func test_profileTabBar_chromeStyle_reduceTransparencySwitchesToOpaqueCapsule() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = ProfileTabBar.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isDark: isDark
                )
                let rt = ProfileTabBar.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isDark: isDark
                )

                XCTAssertTrue(standard.usesTranslucentMaterial)
                XCTAssertEqual(standard.opaqueBackingOpacity, 0.0, accuracy: 0.0001)

                XCTAssertFalse(rt.usesTranslucentMaterial)
                XCTAssertEqual(rt.opaqueBackingOpacity, isDark ? 0.96 : 0.98, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(rt.inactiveLabelOpacity, 0.88)
                XCTAssertGreaterThanOrEqual(rt.borderWidth, standard.borderWidth)
                XCTAssertEqual(rt.borderUsesLightInk, isDark)
            }
        }
    }

    // MARK: - ActionArcView / ArcChipChrome / ArcWindowCapsule

    func test_arcChipChrome_reduceTransparencyElevatesDiscAndLabelPlateOpacities() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = ArcChipChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: false)
                let rt = ArcChipChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: true)

                XCTAssertTrue(standard.usesTranslucentMaterial)
                XCTAssertFalse(rt.usesTranslucentMaterial)

                XCTAssertEqual(rt.glassOverlayFillAlpha, 0.97, accuracy: 0.0001)
                XCTAssertEqual(rt.legacyFillAlpha, 0.97, accuracy: 0.0001)
                XCTAssertEqual(rt.glassOverlayFillGatedAlpha, 0.90, accuracy: 0.0001)
                XCTAssertEqual(rt.legacyFillGatedAlpha, 0.90, accuracy: 0.0001)
                XCTAssertEqual(sRGB(rt.labelPlateFill).a, 0.98, accuracy: 0.01)

                XCTAssertGreaterThan(rt.strokeIdleAlpha, standard.strokeIdleAlpha)
                XCTAssertGreaterThan(rt.glyphGatedAlpha, standard.glyphGatedAlpha)
            }
        }

        let capsuleStd = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            reduceTransparency: false,
            isSelected: false,
            isMinimized: true
        )
        let capsuleRT = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isSelected: false,
            isMinimized: true
        )
        XCTAssertGreaterThan(capsuleRT.borderWidth, capsuleStd.borderWidth)
        XCTAssertGreaterThan(capsuleRT.foregroundOpacity, capsuleStd.foregroundOpacity)
    }

    // MARK: - OnboardingChip

    func test_onboardingChip_resolvedReduceTransparencyAndChromeStyle() {
        XCTAssertTrue(OnboardingChip.resolvedReduceTransparency(override: true, systemReduceTransparency: false))
        XCTAssertFalse(OnboardingChip.resolvedReduceTransparency(override: false, systemReduceTransparency: true))
        XCTAssertTrue(OnboardingChip.resolvedReduceTransparency(override: nil, systemReduceTransparency: true))
        XCTAssertFalse(OnboardingChip.resolvedReduceTransparency(override: nil, systemReduceTransparency: false))

        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = OnboardingChip.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isDark: isDark
                )
                let rt = OnboardingChip.chromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isDark: isDark
                )

                XCTAssertTrue(standard.usesTranslucentMaterial)
                XCTAssertEqual(standard.opaqueFillOpacity, 0.0, accuracy: 0.0001)

                XCTAssertFalse(rt.usesTranslucentMaterial)
                XCTAssertEqual(rt.opaqueFillOpacity, isDark ? 0.96 : 0.98, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(rt.borderWidth, standard.borderWidth)
                XCTAssertGreaterThanOrEqual(rt.borderOpacity, standard.borderOpacity)
            }
        }
    }

    // MARK: - Off-screen NSHostingView rendering smoke tests

    private struct ReduceTransparencyChipHarness: View {
        let highContrast: Bool
        let isDark: Bool
        @Namespace private var namespace

        var body: some View {
            let chrome = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: true)
            ZStack {
                Color(red: 0.15, green: 0.45, blue: 0.85)
                Text("Finder")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(chrome.labelText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .modifier(
                        GlassChipBackground(
                            namespace: namespace,
                            slotID: 0,
                            isPracticeMode: false,
                            isHighContrast: highContrast,
                            isReduceTransparency: true
                        )
                    )
            }
            .frame(width: 160, height: 56)
        }
    }

    func test_primaryHUD_reduceTransparency_rendersOpaqueSurfacesWithVisibleContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let workID = UUID()
        let personalID = UUID()
        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: workID, name: "Work", tint: nil),
            ProfilePill(id: personalID, name: "Personal", tint: nil),
        ]

        // 1. RadialView with hovered slot, ProfileTabBar, and Action Arc + window capsules
        let state = HaloState()
        state.phase = .hovering(0)
        state.summonProgress = 1
        state.dismissProgress = 0
        state.profilePills = pills
        state.activeProfileID = workID
        state.slots = (0..<8).map { i in
            HaloSlot(
                id: i,
                app: AppRef(bundleID: "com.apple.app\(i)", name: "App \(i)"),
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.18, hue: Double(i) * 45),
                runState: i == 0 ? .running : .launchable,
                isPinned: i == 0
            )
        }
        var arc = ActiveArc(
            slotIndex: 0,
            bundleID: "com.apple.app0",
            appName: "App 0",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )
        arc.windows = [
            AppWindowSummary(id: 1, title: "Main Window", isMinimized: false),
            AppWindowSummary(id: 2, title: "Secondary Notes", isMinimized: true),
        ]
        state.activeArc = arc

        for scheme: ColorScheme in [.dark, .light] {
            let radial = RadialView(state: state, reduceTransparencyOverride: true)
            let (radialFit, radialRep) = try renderHostedBitmap(
                radial,
                size: NSSize(width: 520, height: 520),
                colorScheme: scheme
            )
            XCTAssertGreaterThan(radialFit.width, 0)
            XCTAssertGreaterThan(radialFit.height, 0)
            let radialMetrics = measureContrast(in: radialRep)
            XCTAssertGreaterThan(radialMetrics.visiblePixels, 500)

            // 2. GlassChipBackground — sample strictly inside the centered pill
            // bounds to verify both non-bleed of the blue outer backdrop and
            // crisp foreground-vs-interior-backing contrast.
            let (chipFit, chipRep) = try renderHostedBitmap(
                ReduceTransparencyChipHarness(highContrast: false, isDark: scheme == .dark),
                size: NSSize(width: 160, height: 56),
                colorScheme: scheme
            )
            XCTAssertGreaterThan(chipFit.width, 0)
            let chipInterior = CGRect(x: 56, y: 18, width: 48, height: 20)
            let chipMetrics = measureContrast(in: chipRep, rect: chipInterior)
            XCTAssertGreaterThan(chipMetrics.visiblePixels, 200)
            XCTAssertLessThan(
                maxBlueExcess(in: chipRep, rect: chipInterior),
                0.20,
                "Opaque GlassChipBackground interior must not bleed the saturated blue backdrop (scheme=\(scheme))"
            )
            XCTAssertGreaterThanOrEqual(
                IdentityColor.wcagContrastRatio(chipMetrics.maxLum, chipMetrics.minLum),
                2.5,
                "Opaque GlassChipBackground interior text must maintain crisp contrast (scheme=\(scheme))"
            )

            // 3. ProfileTabBar — sample strictly inside the centered capsule strip.
            let tabView = ZStack {
                Color(red: 0.2, green: 0.5, blue: 0.8)
                ProfileTabBar(
                    pills: pills,
                    activeID: workID,
                    onSwitch: { _ in },
                    reduceTransparencyOverride: true
                )
            }
            .frame(width: 280, height: 56)
            let (tabFit, tabRep) = try renderHostedBitmap(
                tabView,
                size: NSSize(width: 280, height: 56),
                colorScheme: scheme
            )
            XCTAssertGreaterThan(tabFit.width, 0)
            let tabInterior = CGRect(x: 72, y: 19, width: 136, height: 18)
            let tabMetrics = measureContrast(in: tabRep, rect: tabInterior)
            XCTAssertGreaterThan(tabMetrics.visiblePixels, 500)
            XCTAssertLessThan(
                maxBlueExcess(in: tabRep, rect: tabInterior),
                0.20,
                "Opaque ProfileTabBar interior must not bleed the saturated blue backdrop (scheme=\(scheme))"
            )
            XCTAssertGreaterThanOrEqual(
                IdentityColor.wcagContrastRatio(tabMetrics.maxLum, tabMetrics.minLum),
                2.5,
                "Opaque ProfileTabBar interior pills must maintain crisp contrast (scheme=\(scheme))"
            )

            // 4. OnboardingChip — settle >= 0.35s so the 0.22s entry animation
            // finishes deterministically on busy CI, and sample strictly inside
            // the 368×86 chip interior.
            let chipView = ZStack {
                Color(red: 0.2, green: 0.5, blue: 0.8)
                OnboardingChip(
                    gestureFlow: "Double-tap ⌥ · Glide · Release",
                    isReduceTransparency: true
                )
            }
            .frame(width: 420, height: 120)
            let (obFit, obRep) = try renderHostedBitmap(
                chipView,
                size: NSSize(width: 420, height: 120),
                colorScheme: scheme,
                settleDuration: 0.40
            )
            XCTAssertGreaterThan(obFit.width, 0)
            let obInterior = CGRect(x: 42, y: 28, width: 336, height: 64)
            let obMetrics = measureContrast(in: obRep, rect: obInterior)
            XCTAssertGreaterThan(obMetrics.visiblePixels, 1000)
            // Sample a padding region on the trailing edge of the chip (away
            // from the accent hand icon) to verify opaque non-bleed.
            let obBackingSample = CGRect(x: 350, y: 36, width: 24, height: 24)
            XCTAssertLessThan(
                maxBlueExcess(in: obRep, rect: obBackingSample),
                0.20,
                "Opaque OnboardingChip interior must not bleed the saturated blue backdrop (scheme=\(scheme))"
            )
            XCTAssertGreaterThanOrEqual(
                IdentityColor.wcagContrastRatio(obMetrics.maxLum, obMetrics.minLum),
                2.5,
                "Opaque OnboardingChip interior copy must maintain crisp contrast (scheme=\(scheme))"
            )
        }
    }
}
