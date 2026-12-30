import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class ReduceTransparencyGridAndBackdropTests: XCTestCase {
    // MARK: - Helpers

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

    // MARK: - HoneycombGridView.backdropStyle

    func test_honeycombGridView_backdropStyle_standardVsReduceTransparency() {
        let standard = HoneycombGridView.backdropStyle(
            opacity: 0.72,
            reduceTransparency: false,
            highContrast: false
        )
        XCTAssertTrue(standard.usesVisualEffect)
        XCTAssertEqual(standard.visualEffectAlpha, 0.72, accuracy: 0.0001)
        XCTAssertEqual(standard.solidBaseOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.radialInnerOpacity, 0.28 * 0.72, accuracy: 0.0001)
        XCTAssertEqual(standard.radialMidOpacity, 0.42 * 0.72, accuracy: 0.0001)
        XCTAssertEqual(standard.radialOuterOpacity, 0.58 * 0.72, accuracy: 0.0001)

        // Even at low user backdropOpacity (0.20), Reduce Transparency stays opaque (0.98).
        let rtLow = HoneycombGridView.backdropStyle(
            opacity: 0.20,
            reduceTransparency: true,
            highContrast: false
        )
        XCTAssertFalse(rtLow.usesVisualEffect)
        XCTAssertEqual(rtLow.visualEffectAlpha, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtLow.solidBaseOpacity, 0.98, accuracy: 0.0001)
        XCTAssertGreaterThan(rtLow.radialOuterOpacity, rtLow.radialInnerOpacity)

        let rtHC = HoneycombGridView.backdropStyle(
            opacity: 0.20,
            reduceTransparency: true,
            highContrast: true
        )
        XCTAssertFalse(rtHC.usesVisualEffect)
        XCTAssertEqual(rtHC.solidBaseOpacity, 0.98, accuracy: 0.0001)
        XCTAssertGreaterThan(rtHC.radialOuterOpacity, rtLow.radialOuterOpacity)
    }

    // MARK: - HoneycombGridView.showsAtmosphereOverlay

    func test_honeycombGridView_showsAtmosphereOverlay_disablesUnderReduceTransparency() throws {
        XCTAssertTrue(HoneycombGridView.showsAtmosphereOverlay(reduceTransparency: false))
        XCTAssertFalse(HoneycombGridView.showsAtmosphereOverlay(reduceTransparency: true))

        let gridState = GridState()
        let size = CGSize(width: 200, height: 200)

        func visibleAlphaPixels(reduceTransparency: Bool) throws -> Int {
            let view = GridAtmosphereOverlay(
                gridState: gridState,
                selection: gridState.selection,
                viewSize: size,
                topSafeInset: 0,
                reduceTransparency: reduceTransparency
            )
            .frame(width: size.width, height: size.height)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            var renderedSize: CGSize = .zero
            var visible = 0
            var createdContext = false
            renderer.render(rasterizationScale: 1) { rendered, draw in
                renderedSize = rendered
                let width = max(1, Int(rendered.width.rounded()))
                let height = max(1, Int(rendered.height.rounded()))
                var rgba = [UInt8](repeating: 0, count: width * height * 4)
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                rgba.withUnsafeMutableBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress,
                          let ctx = CGContext(
                              data: baseAddress,
                              width: width,
                              height: height,
                              bitsPerComponent: 8,
                              bytesPerRow: width * 4,
                              space: colorSpace,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                          ) else { return }
                    createdContext = true
                    draw(ctx)
                }
                for alphaIndex in stride(from: 3, to: rgba.count, by: 4) where rgba[alphaIndex] > 0 {
                    visible += 1
                }
            }
            XCTAssertTrue(createdContext, "Expected CGContext for GridAtmosphereOverlay render")
            XCTAssertEqual(renderedSize.width, size.width, accuracy: 0.5)
            XCTAssertEqual(renderedSize.height, size.height, accuracy: 0.5)
            return visible
        }

        let standardVisible = try visibleAlphaPixels(reduceTransparency: false)
        let reducedVisible = try visibleAlphaPixels(reduceTransparency: true)

        XCTAssertGreaterThan(
            standardVisible,
            0,
            "GridAtmosphereOverlay with reduceTransparency=false must render visible glow pixels"
        )
        XCTAssertEqual(
            reducedVisible,
            0,
            "GridAtmosphereOverlay with reduceTransparency=true must render 0 visible alpha pixels"
        )
    }

    // MARK: - HoneycombGridView.capsuleChromeStyle

    func test_honeycombGridView_capsuleChromeStyle_reduceTransparencySwitchesToOpaqueDarkCapsule() {
        for isDark in [true, false] {
            for isActive in [false, true] {
                for highContrast in [false, true] {
                    let standard = HoneycombGridView.capsuleChromeStyle(
                        highContrast: highContrast,
                        reduceTransparency: false,
                        isDark: isDark,
                        isActive: isActive
                    )
                    let rt = HoneycombGridView.capsuleChromeStyle(
                        highContrast: highContrast,
                        reduceTransparency: true,
                        isDark: isDark,
                        isActive: isActive
                    )

                    XCTAssertTrue(standard.usesTranslucentMaterial)
                    XCTAssertEqual(standard.opaqueBackingOpacity, 0.0, accuracy: 0.0001)

                    XCTAssertFalse(rt.usesTranslucentMaterial)
                    XCTAssertEqual(rt.opaqueBackingOpacity, isActive ? 0.96 : 0.94, accuracy: 0.0001)
                    XCTAssertEqual(
                        rt.borderWidth,
                        highContrast ? (isActive ? 1.5 : 1.25) : 1.0,
                        accuracy: 0.0001
                    )
                    XCTAssertGreaterThanOrEqual(rt.borderOpacity, isActive ? 0.42 : 0.34)
                    XCTAssertGreaterThanOrEqual(rt.borderOpacity, standard.borderOpacity)
                }
            }
        }
    }

    // MARK: - HoneycombLensView.emptyStateChromeStyle

    func test_honeycombLensView_emptyStateChromeStyle_reduceTransparencyUsesOpaqueActionCapsule() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = HoneycombLensView.emptyStateChromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isDark: isDark
                )
                let rt = HoneycombLensView.emptyStateChromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isDark: isDark
                )

                XCTAssertTrue(standard.usesTranslucentMaterial)
                XCTAssertEqual(standard.actionOpaqueBackingOpacity, 0.0, accuracy: 0.0001)

                XCTAssertFalse(rt.usesTranslucentMaterial)
                XCTAssertGreaterThanOrEqual(rt.actionOpaqueBackingOpacity, 0.94)
                XCTAssertGreaterThanOrEqual(rt.actionBorderOpacity, standard.actionBorderOpacity)
                XCTAssertGreaterThanOrEqual(rt.actionBorderWidth, standard.actionBorderWidth)
            }
        }
    }

    // MARK: - StudioBackground & StudioWidgets

    func test_studioBackground_blurBackdropUsesVisualEffectPolicy() {
        XCTAssertTrue(StudioBackground.blurBackdropUsesVisualEffect(reduceTransparency: false))
        XCTAssertFalse(StudioBackground.blurBackdropUsesVisualEffect(reduceTransparency: true))
    }

    func test_studioWidgets_clockAndAgentPillChromeStyle_reduceTransparency() {
        let clockStd = StudioWidgets.clockChromeStyle(highContrast: false, reduceTransparency: false)
        XCTAssertEqual(clockStd.backingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(clockStd.borderOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(clockStd.borderWidth, 0.0, accuracy: 0.0001)

        let clockRT = StudioWidgets.clockChromeStyle(highContrast: false, reduceTransparency: true)
        XCTAssertEqual(clockRT.backingOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(clockRT.borderOpacity, 0.36, accuracy: 0.0001)
        XCTAssertEqual(clockRT.borderWidth, 1.0, accuracy: 0.0001)

        let clockRTHC = StudioWidgets.clockChromeStyle(highContrast: true, reduceTransparency: true)
        XCTAssertEqual(clockRTHC.backingOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(clockRTHC.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(clockRTHC.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertTrue(clockRTHC.usesMediumWeight)

        for highContrast in [false, true] {
            let pillStd = StudioWidgets.agentPillChromeStyle(highContrast: highContrast, reduceTransparency: false)
            let pillRT = StudioWidgets.agentPillChromeStyle(highContrast: highContrast, reduceTransparency: true)

            XCTAssertTrue(pillStd.usesTranslucentMaterial)
            XCTAssertEqual(pillStd.opaqueBackingOpacity, 0.0, accuracy: 0.0001)

            XCTAssertFalse(pillRT.usesTranslucentMaterial)
            XCTAssertEqual(pillRT.opaqueBackingOpacity, 0.96, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(pillRT.borderOpacity, pillStd.borderOpacity)
            XCTAssertGreaterThanOrEqual(pillRT.borderWidth, pillStd.borderWidth)
        }
    }

    // MARK: - CompatGlassPolicy

    func test_compatGlassPolicy_usesOpaqueSurfaceAndGlassEffectContainer() {
        XCTAssertFalse(CompatGlassPolicy.usesOpaqueSurface(reduceTransparency: false))
        XCTAssertTrue(CompatGlassPolicy.usesOpaqueSurface(reduceTransparency: true))
        XCTAssertTrue(CompatGlassPolicy.usesGlassEffectContainer(reduceTransparency: false))
        XCTAssertFalse(CompatGlassPolicy.usesGlassEffectContainer(reduceTransparency: true))
    }

    // MARK: - Off-screen NSHostingView rendering smoke tests

    func test_honeycombGridAndEmptyStates_reduceTransparency_renderCleanly() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let state = HaloState()
        state.isGridMode = true
        let workID = UUID()
        state.profilePills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: workID, name: "Work", tint: nil),
        ]
        state.activeProfileID = GridProfile.id
        state.gridState.apps = [
            GridState.GridApp(
                bundleID: "com.apple.Safari",
                name: "Safari",
                url: URL(fileURLWithPath: "/Applications/Safari.app")
            ),
            GridState.GridApp(
                bundleID: "com.apple.Terminal",
                name: "Terminal",
                url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            ),
        ]
        state.gridState.runningBundleIDs = ["com.apple.Safari"]
        state.gridState.selectedBundleID = "com.apple.Safari"
        state.gridState.lens.zoomBy(factor: 1.2)

        // Standard populated grid + selection badge + zoom badge + search pill + running pill
        let (gridFit, gridRep) = try renderHostedBitmap(
            HoneycombGridView(state: state, reduceTransparencyOverride: true),
            size: NSSize(width: 640, height: 420),
            colorScheme: .dark
        )
        XCTAssertGreaterThan(gridFit.width, 0)
        XCTAssertGreaterThan(gridFit.height, 0)
        let centerColor = try XCTUnwrap(gridRep.colorAt(x: 320, y: 210)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThanOrEqual(
            centerColor.alphaComponent,
            0.95,
            "Reduce Transparency ALL backdrop must render an opaque dark slate plate"
        )

        // Empty search results state
        state.gridState.searchQuery = "zzzz-no-match"
        let (emptySearchFit, emptySearchRep) = try renderHostedBitmap(
            HoneycombGridView(state: state, reduceTransparencyOverride: true),
            size: NSSize(width: 640, height: 420),
            colorScheme: .dark
        )
        XCTAssertGreaterThan(emptySearchFit.width, 0)
        let emptySearchMetrics = measureContrast(in: emptySearchRep)
        XCTAssertGreaterThan(emptySearchMetrics.visiblePixels, 500)

        // Empty running-only state
        state.gridState.searchQuery = ""
        state.gridState.runningBundleIDs = []
        state.gridState.runningOnlyFilter = true
        let (emptyRunFit, emptyRunRep) = try renderHostedBitmap(
            HoneycombGridView(state: state, reduceTransparencyOverride: true),
            size: NSSize(width: 640, height: 420),
            colorScheme: .dark
        )
        XCTAssertGreaterThan(emptyRunFit.width, 0)
        let emptyRunMetrics = measureContrast(in: emptyRunRep)
        XCTAssertGreaterThan(emptyRunMetrics.visiblePixels, 500)
    }

    func test_studioBackdropAndWidgets_reduceTransparency_renderOpaqueSurfaces() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        // 1. StudioBackground with .blur at low opacity (0.20) must render opaque dark gradient
        var blurTheme = StudioTheme()
        blurTheme.backdrop = .blur
        blurTheme.dim = 0.0
        let blurArtwork = StudioArtwork(theme: blurTheme, image: nil, texture: nil)
        let (_, blurRep) = try renderHostedBitmap(
            StudioBackground(
                artwork: blurArtwork,
                live: false,
                animateTransitions: false,
                opacityOverride: 0.20,
                reduceTransparencyOverride: true
            ),
            size: NSSize(width: 120, height: 80),
            colorScheme: .dark
        )
        let blurPixel = try XCTUnwrap(blurRep.colorAt(x: 60, y: 40)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThanOrEqual(
            blurPixel.alphaComponent,
            0.94,
            "StudioBackground .blur under Reduce Transparency must render opaque dark gradient even at low opacity"
        )

        // 2. StudioClockWidget under Reduce Transparency — sample strictly
        // inside the dark rounded backing plate to verify opaque non-bleed
        // against the pure-white outer canvas AND crisp white digit contrast.
        let clockView = ZStack {
            Color.white
            StudioClockWidget(
                date: Date(timeIntervalSince1970: 1_700_000_000),
                highContrastOverride: false,
                reduceTransparencyOverride: true
            )
            .foregroundStyle(.white)
        }
        .frame(width: 240, height: 90)
        let (clockFit, clockRep) = try renderHostedBitmap(
            clockView,
            size: NSSize(width: 240, height: 90),
            colorScheme: .dark
        )
        XCTAssertGreaterThan(clockFit.width, 0)
        let clockInterior = CGRect(x: 72, y: 24, width: 96, height: 42)
        let clockMetrics = measureContrast(in: clockRep, rect: clockInterior)
        XCTAssertGreaterThan(clockMetrics.visiblePixels, 500)
        XCTAssertLessThan(
            clockMetrics.minLum,
            0.05,
            "StudioClockWidget under Reduce Transparency must render a dark opaque plate blocking white bleed"
        )
        XCTAssertGreaterThanOrEqual(
            IdentityColor.wcagContrastRatio(clockMetrics.maxLum, clockMetrics.minLum),
            4.5,
            "StudioClockWidget interior digits must keep crisp contrast over dark backing"
        )

        // 3. StudioAgentPill under Reduce Transparency — sample strictly inside
        // the 220×50 pill bounds to verify opaque non-bleed and text contrast.
        let pillView = ZStack {
            Color.white
            StudioAgentPill(
                toolName: "Codex",
                statusColor: .green,
                statusText: Text("Generating…"),
                live: false,
                highContrastOverride: false,
                reduceTransparencyOverride: true
            )
            .frame(width: 220)
        }
        .frame(width: 260, height: 76)
        let (pillFit, pillRep) = try renderHostedBitmap(
            pillView,
            size: NSSize(width: 260, height: 76),
            colorScheme: .dark
        )
        XCTAssertGreaterThan(pillFit.width, 0)
        let pillInterior = CGRect(x: 34, y: 20, width: 192, height: 36)
        let pillMetrics = measureContrast(in: pillRep, rect: pillInterior)
        XCTAssertGreaterThan(pillMetrics.visiblePixels, 500)
        XCTAssertLessThan(
            pillMetrics.minLum,
            0.05,
            "StudioAgentPill under Reduce Transparency must render a dark opaque capsule blocking white bleed"
        )
        XCTAssertGreaterThanOrEqual(
            IdentityColor.wcagContrastRatio(pillMetrics.maxLum, pillMetrics.minLum),
            4.5,
            "StudioAgentPill interior text must keep crisp contrast over dark backing"
        )
    }

    func test_compatGlassBackground_reduceTransparency_rendersOpaqueAdaptiveSurfaceAndTint() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        for scheme: ColorScheme in [.dark, .light] {
            let view = ZStack {
                Color(red: 0.15, green: 0.45, blue: 0.85)
                HStack(spacing: 8) {
                    Text("Opaque")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .compatGlassBackground(
                            .regularMaterial,
                            in: Capsule(style: .continuous),
                            tint: nil,
                            interactive: true,
                            reduceTransparencyOverride: true
                        )
                }
                .compatGlassEffectContainer(spacing: 8, reduceTransparencyOverride: true)
            }
            .frame(width: 140, height: 48)
            let (fit, rep) = try renderHostedBitmap(
                view,
                size: NSSize(width: 140, height: 48),
                colorScheme: scheme
            )
            XCTAssertGreaterThan(fit.width, 0)
            let interior = CGRect(x: 42, y: 15, width: 56, height: 18)
            let interiorMetrics = measureContrast(in: rep, rect: interior)
            XCTAssertGreaterThan(interiorMetrics.visiblePixels, 200)
            XCTAssertGreaterThanOrEqual(
                IdentityColor.wcagContrastRatio(interiorMetrics.maxLum, interiorMetrics.minLum),
                2.5,
                "compatGlassBackground + compatGlassEffectContainer under Reduce Transparency must maintain crisp interior contrast (scheme=\(scheme))"
            )
            let center = try XCTUnwrap(rep.colorAt(x: 70, y: 24)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThanOrEqual(
                center.alphaComponent,
                0.95,
                "compatGlassBackground under Reduce Transparency must render opaque surface (scheme=\(scheme))"
            )
            XCTAssertLessThan(
                Double(center.blueComponent - center.redComponent),
                0.20,
                "compatGlassBackground under Reduce Transparency must block saturated blue outer backdrop (scheme=\(scheme))"
            )
        }

        // Verify optional tint still composites over the opaque surface.
        func centerPixel(tint: Color?) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            let view = Color.clear
                .frame(width: 48, height: 28)
                .compatGlassBackground(
                    .regularMaterial,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous),
                    tint: tint,
                    interactive: false,
                    reduceTransparencyOverride: true
                )
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cg = try XCTUnwrap(renderer.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let ctx = try XCTUnwrap(CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.draw(cg, in: CGRect(x: -24, y: -14, width: 48, height: 28))
            return (pixel[0], pixel[1], pixel[2], pixel[3])
        }

        let untinted = try centerPixel(tint: nil)
        let tinted = try centerPixel(tint: Color(red: 0, green: 0, blue: 1).opacity(0.5))
        XCTAssertGreaterThanOrEqual(untinted.a, 248)
        XCTAssertGreaterThan(untinted.r, 230)
        XCTAssertGreaterThan(tinted.b, tinted.r + 50, "Non-nil tint must composite over opaque Reduce Transparency fill")
    }
}
