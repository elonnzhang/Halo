import AppKit
import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ArcWindowCapsuleSelectionChromeTests: XCTestCase {

    // MARK: - 1. Full 16-combination matrix for selectionChromeStyle

    func test_selectionChromeStyle_full16CombinationMatrix() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    // Idle state: never renders selected wash or selected border.
                    let idle = ArcWindowCapsule.selectionChromeStyle(
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency,
                        isDark: isDark,
                        isSelected: false
                    )
                    let idleContext = "idle isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency)"
                    XCTAssertEqual(idle.selectedFillOpacity, 0.0, accuracy: 1e-6, idleContext)
                    XCTAssertEqual(idle.selectedBorderOpacity, 0.0, accuracy: 1e-6, idleContext)
                    XCTAssertFalse(idle.layersSelectedWashOverBackingPlate, idleContext)

                    // Selected state: every visual mode gets a positive accent fill and border.
                    let selected = ArcWindowCapsule.selectionChromeStyle(
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency,
                        isDark: isDark,
                        isSelected: true
                    )
                    let selContext = "selected isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency)"
                    XCTAssertGreaterThan(selected.selectedFillOpacity, 0.0, selContext)
                    XCTAssertGreaterThan(selected.selectedBorderOpacity, 0.0, selContext)

                    if reduceTransparency {
                        XCTAssertEqual(
                            selected.selectedFillOpacity,
                            isDark ? 0.28 : 0.20,
                            accuracy: 1e-6,
                            selContext
                        )
                        XCTAssertEqual(
                            selected.selectedBorderOpacity,
                            highContrast ? 1.0 : 0.92,
                            accuracy: 1e-6,
                            selContext
                        )
                        XCTAssertTrue(selected.layersSelectedWashOverBackingPlate, selContext)
                    } else if highContrast {
                        XCTAssertEqual(
                            selected.selectedFillOpacity,
                            isDark ? 0.28 : 0.22,
                            accuracy: 1e-6,
                            selContext
                        )
                        XCTAssertEqual(selected.selectedBorderOpacity, 1.0, accuracy: 1e-6, selContext)
                        XCTAssertTrue(selected.layersSelectedWashOverBackingPlate, selContext)
                    } else {
                        XCTAssertEqual(
                            selected.selectedFillOpacity,
                            isDark ? 0.24 : 0.18,
                            accuracy: 1e-6,
                            selContext
                        )
                        XCTAssertEqual(selected.selectedBorderOpacity, 0.85, accuracy: 1e-6, selContext)
                        XCTAssertFalse(selected.layersSelectedWashOverBackingPlate, selContext)
                    }
                }
            }
        }
    }

    func test_selectionChromeStyle_highContrastDominatesStandardInBothAppearances() {
        for isDark in [false, true] {
            let standard = ArcWindowCapsule.selectionChromeStyle(
                highContrast: false,
                reduceTransparency: false,
                isDark: isDark,
                isSelected: true
            )
            let hc = ArcWindowCapsule.selectionChromeStyle(
                highContrast: true,
                reduceTransparency: false,
                isDark: isDark,
                isSelected: true
            )
            let rt = ArcWindowCapsule.selectionChromeStyle(
                highContrast: false,
                reduceTransparency: true,
                isDark: isDark,
                isSelected: true
            )
            let hcRT = ArcWindowCapsule.selectionChromeStyle(
                highContrast: true,
                reduceTransparency: true,
                isDark: isDark,
                isSelected: true
            )

            XCTAssertTrue(hc.layersSelectedWashOverBackingPlate)
            XCTAssertEqual(hc.selectedBorderOpacity, 1.0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(hc.selectedFillOpacity, standard.selectedFillOpacity)
            XCTAssertGreaterThan(hc.selectedBorderOpacity, standard.selectedBorderOpacity)

            XCTAssertTrue(hcRT.layersSelectedWashOverBackingPlate)
            XCTAssertEqual(hcRT.selectedBorderOpacity, 1.0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(hcRT.selectedFillOpacity, standard.selectedFillOpacity)
            XCTAssertGreaterThan(hcRT.selectedBorderOpacity, rt.selectedBorderOpacity)
        }
    }

    // MARK: - 2. Offscreen rendering across Dark/Light × Standard/HC/RT × Selected/Idle

    private func renderHostedBitmap<V: View>(
        _ rootView: V,
        on panel: NSPanel,
        size: NSSize,
        colorScheme: ColorScheme
    ) throws -> (fittingSize: NSSize, bitmap: NSBitmapImageRep) {
        let appearanceName: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        let appearance = NSAppearance(named: appearanceName)

        let themed = rootView
            .environment(\.colorScheme, colorScheme)
            .frame(width: size.width, height: size.height)

        let hosting = NSHostingView(rootView: themed)
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)

        panel.appearance = appearance
        panel.contentView = hosting
        defer {
            panel.contentView = nil
        }

        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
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

    private func meanAbsoluteRGBDifference(
        _ a: NSBitmapImageRep,
        _ b: NSBitmapImageRep
    ) -> Double {
        let w = min(a.pixelsWide, b.pixelsWide)
        let h = min(a.pixelsHigh, b.pixelsHigh)
        guard w > 0, h > 0 else { return 0 }
        var total = 0.0
        var count = 0
        for y in 0..<h {
            for x in 0..<w {
                guard let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += abs(Double(ca.redComponent - cb.redComponent))
                    + abs(Double(ca.greenComponent - cb.greenComponent))
                    + abs(Double(ca.blueComponent - cb.blueComponent))
                count += 3
            }
        }
        return count > 0 ? total / Double(count) : 0
    }

    private func measureContrast(in rep: NSBitmapImageRep) -> (minLum: Double, maxLum: Double, visiblePixels: Int) {
        var minLum = Double.greatestFiniteMagnitude
        var maxLum = -Double.greatestFiniteMagnitude
        var visiblePixels = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.1 else { continue }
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

    func test_arcWindowCapsule_offscreenRendering_distinctSelectedStateAndReadableAcrossAllModes() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let window = AppWindowSummary(id: 77, title: "ActionArcView.swift — Halo", isMinimized: false)
        let modes: [(label: String, highContrast: Bool, reduceTransparency: Bool)] = [
            ("standard", false, false),
            ("highContrast", true, false),
            ("reduceTransparency", false, true),
            ("highContrast+reduceTransparency", true, true),
        ]
        let renderSize = NSSize(width: 220, height: 48)
        // Reuse a single non-animated offscreen panel across all 16 renders so
        // repeated `orderBack`/`orderOut` transitions on locked displays cannot
        // accumulate AppKit `NSAnimation` worker threads.
        let panel = NSPanel(
            contentRect: NSRect(x: -10_000, y: -10_000, width: renderSize.width, height: renderSize.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.orderBack(nil)
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }

        for scheme: ColorScheme in [.dark, .light] {
            let isDark = scheme == .dark
            let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)

            for mode in modes {
                let chrome = ArcChipChrome(
                    isDark: isDark,
                    highContrast: mode.highContrast,
                    reduceTransparency: mode.reduceTransparency
                )

                func buildView(isSelected: Bool) -> some View {
                    ZStack {
                        backdrop
                        Group {
                            if chrome.usesTranslucentMaterial {
                                ArcWindowCapsule(
                                    window: window,
                                    chrome: chrome,
                                    isSelected: isSelected,
                                    width: 196,
                                    action: {}
                                )
                                .compatGlassEffectContainer(spacing: ArcWindowShelfLayout.capsuleSpacing)
                            } else {
                                ArcWindowCapsule(
                                    window: window,
                                    chrome: chrome,
                                    isSelected: isSelected,
                                    width: 196,
                                    action: {}
                                )
                            }
                        }
                    }
                    .frame(width: renderSize.width, height: renderSize.height)
                }

                let (idleFitting, idleRep) = try renderHostedBitmap(
                    buildView(isSelected: false),
                    on: panel,
                    size: renderSize,
                    colorScheme: scheme
                )
                let (selectedFitting, selectedRep) = try renderHostedBitmap(
                    buildView(isSelected: true),
                    on: panel,
                    size: renderSize,
                    colorScheme: scheme
                )

                let ctx = "scheme=\(scheme) mode=\(mode.label)"
                XCTAssertGreaterThan(idleFitting.width, 0, ctx)
                XCTAssertGreaterThan(idleFitting.height, 0, ctx)
                XCTAssertGreaterThan(selectedFitting.width, 0, ctx)
                XCTAssertGreaterThan(selectedFitting.height, 0, ctx)

                let idleContrast = measureContrast(in: idleRep)
                let selectedContrast = measureContrast(in: selectedRep)
                XCTAssertGreaterThan(idleContrast.visiblePixels, 100, ctx)
                XCTAssertGreaterThan(selectedContrast.visiblePixels, 100, ctx)
                XCTAssertGreaterThanOrEqual(
                    IdentityColor.wcagContrastRatio(idleContrast.maxLum, idleContrast.minLum),
                    2.0,
                    "idle contrast \(ctx)"
                )
                XCTAssertGreaterThanOrEqual(
                    IdentityColor.wcagContrastRatio(selectedContrast.maxLum, selectedContrast.minLum),
                    2.0,
                    "selected contrast \(ctx)"
                )

                let diff = meanAbsoluteRGBDifference(idleRep, selectedRep)
                XCTAssertGreaterThan(
                    diff,
                    0.002,
                    "Selected ArcWindowCapsule must render visibly distinct chrome from idle (\(ctx), diff=\(diff))"
                )
            }
        }
    }
}
