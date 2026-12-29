import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class CompatGlassHighContrastTests: XCTestCase {
    // MARK: - Helpers

    private struct PixelRGBA {
        let r: Double
        let g: Double
        let b: Double
        let a: Double

        var luminance: Double {
            IdentityColor.relativeLuminance(srgbR: r, srgbG: g, srgbB: b)
        }
    }

    private func renderImageBuffer<V: View>(
        _ view: V,
        pointSize: CGSize,
        scale: CGFloat = 2.0
    ) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let cgImage = try XCTUnwrap(renderer.cgImage)
        let width = Int((pointSize.width * scale).rounded())
        let height = Int((pointSize.height * scale).rounded())
        XCTAssertEqual(cgImage.width, width)
        XCTAssertEqual(cgImage.height, height)

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (width, height, bytes)
    }

    /// Reads top-down sRGB pixel `(x, y)` (unpremultiplied) from a CGContext buffer.
    private func pixel(
        atX x: Int,
        y: Int,
        in buffer: (width: Int, height: Int, bytes: [UInt8])
    ) -> PixelRGBA {
        let offset = (y * buffer.width + x) * 4
        let a = Double(buffer.bytes[offset + 3]) / 255.0
        guard a > 0 else {
            return PixelRGBA(r: 0, g: 0, b: 0, a: 0)
        }
        let r = min(1.0, (Double(buffer.bytes[offset]) / 255.0) / a)
        let g = min(1.0, (Double(buffer.bytes[offset + 1]) / 255.0) / a)
        let b = min(1.0, (Double(buffer.bytes[offset + 2]) / 255.0) / a)
        return PixelRGBA(r: r, g: g, b: b, a: a)
    }

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        colorScheme: ColorScheme,
        scale: Int = 2,
        settleDuration: TimeInterval = 0.05
    ) throws -> NSBitmapImageRep {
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

        let pixelW = max(1, Int(size.width.rounded()) * scale)
        let pixelH = max(1, Int(size.height.rounded()) * scale)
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
        return rep
    }

    // MARK: - Surface Style Policy

    func test_surfaceStyleMatrix_allEightCombinations() {
        struct Expected {
            let isDark: Bool
            let highContrast: Bool
            let reduceTransparency: Bool
            let usesOpaqueSurface: Bool
            let opaqueFillWhite: Double
            let opaqueFillOpacity: Double
            let highContrastBackingOpacity: Double
            let borderOpacity: Double
            let borderWidth: CGFloat
        }

        let cases: [Expected] = [
            // Standard + Translucent (pixel-identical to existing behavior)
            Expected(
                isDark: true, highContrast: false, reduceTransparency: false,
                usesOpaqueSurface: false, opaqueFillWhite: 0.16, opaqueFillOpacity: 0.0,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.0, borderWidth: 0.0
            ),
            Expected(
                isDark: false, highContrast: false, reduceTransparency: false,
                usesOpaqueSurface: false, opaqueFillWhite: 0.95, opaqueFillOpacity: 0.0,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.0, borderWidth: 0.0
            ),
            // High Contrast + Translucent
            Expected(
                isDark: true, highContrast: true, reduceTransparency: false,
                usesOpaqueSurface: false, opaqueFillWhite: 0.16, opaqueFillOpacity: 0.0,
                highContrastBackingOpacity: 0.28, borderOpacity: 0.56, borderWidth: 1.5
            ),
            Expected(
                isDark: false, highContrast: true, reduceTransparency: false,
                usesOpaqueSurface: false, opaqueFillWhite: 0.95, opaqueFillOpacity: 0.0,
                highContrastBackingOpacity: 0.22, borderOpacity: 0.46, borderWidth: 1.5
            ),
            // Standard + Reduce Transparency
            Expected(
                isDark: true, highContrast: false, reduceTransparency: true,
                usesOpaqueSurface: true, opaqueFillWhite: 0.16, opaqueFillOpacity: 0.98,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.22, borderWidth: 1.5
            ),
            Expected(
                isDark: false, highContrast: false, reduceTransparency: true,
                usesOpaqueSurface: true, opaqueFillWhite: 0.95, opaqueFillOpacity: 0.98,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.16, borderWidth: 1.5
            ),
            // High Contrast + Reduce Transparency
            Expected(
                isDark: true, highContrast: true, reduceTransparency: true,
                usesOpaqueSurface: true, opaqueFillWhite: 0.11, opaqueFillOpacity: 1.0,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.62, borderWidth: 1.5
            ),
            Expected(
                isDark: false, highContrast: true, reduceTransparency: true,
                usesOpaqueSurface: true, opaqueFillWhite: 0.99, opaqueFillOpacity: 1.0,
                highContrastBackingOpacity: 0.0, borderOpacity: 0.52, borderWidth: 1.5
            ),
        ]

        XCTAssertEqual(cases.count, 8)
        for entry in cases {
            let actual = CompatGlassPolicy.surfaceStyle(
                isDark: entry.isDark,
                highContrast: entry.highContrast,
                reduceTransparency: entry.reduceTransparency
            )
            let label = "(isDark=\(entry.isDark), hc=\(entry.highContrast), rt=\(entry.reduceTransparency))"
            XCTAssertEqual(actual.usesOpaqueSurface, entry.usesOpaqueSurface, label)
            XCTAssertEqual(actual.opaqueFillWhite, entry.opaqueFillWhite, accuracy: 0.0001, label)
            XCTAssertEqual(actual.opaqueFillOpacity, entry.opaqueFillOpacity, accuracy: 0.0001, label)
            XCTAssertEqual(actual.highContrastBackingOpacity, entry.highContrastBackingOpacity, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderOpacity, entry.borderOpacity, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderWidth, entry.borderWidth, accuracy: 0.0001, label)
        }
    }

    // MARK: - Reduce Transparency + High Contrast & Full-Width Inner Border

    func test_compatGlassBackground_reduceTransparencyHighContrast_rendersFullWidthCrispBorderAndOpaqueBacking() throws {
        // 40×40 pt shape centered inside a 60×60 pt transparent canvas at 2x scale
        // (120×120 px). The shape spans x,y ∈ [20, 100); a full 1.5 pt inner border
        // occupies 3 full pixels: x = 20, 21, 22 (and x = 97, 98, 99), whereas the
        // pre-fix halved 0.75 pt border would vanish before x = 22.
        let canvasSize = CGSize(width: 60, height: 60)

        func renderRect(scheme: ColorScheme, highContrast: Bool) throws -> (width: Int, height: Int, bytes: [UInt8]) {
            let view = ZStack {
                Color.clear
                    .frame(width: 40, height: 40)
                    .compatGlassBackground(
                        .regularMaterial,
                        in: Rectangle(),
                        tint: nil,
                        interactive: false,
                        reduceTransparencyOverride: true,
                        highContrastOverride: highContrast
                    )
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, scheme)
            return try renderImageBuffer(view, pointSize: canvasSize, scale: 2.0)
        }

        for scheme: ColorScheme in [.dark, .light] {
            let stdBuf = try renderRect(scheme: scheme, highContrast: false)
            let hcBuf = try renderRect(scheme: scheme, highContrast: true)

            let stdInterior = pixel(atX: 60, y: 60, in: stdBuf)
            let hcInterior = pixel(atX: 60, y: 60, in: hcBuf)

            XCTAssertGreaterThanOrEqual(hcInterior.a, 0.99, "HC+RT interior must be fully opaque (scheme=\(scheme))")
            XCTAssertGreaterThanOrEqual(stdInterior.a, 0.96, "Std+RT interior must be opaque (scheme=\(scheme))")

            if scheme == .dark {
                XCTAssertLessThan(
                    hcInterior.r,
                    stdInterior.r - 0.03,
                    "Dark HC+RT backing must be darker than Standard+RT"
                )
            } else {
                XCTAssertGreaterThan(
                    hcInterior.r,
                    stdInterior.r + 0.02,
                    "Light HC+RT backing must be brighter than Standard+RT"
                )
            }

            // Zero bleed outside shape bounds on left/right/top/bottom.
            for (bx, by) in [(19, 60), (100, 60), (60, 19), (60, 100)] {
                let outsideStd = pixel(atX: bx, y: by, in: stdBuf)
                let outsideHC = pixel(atX: bx, y: by, in: hcBuf)
                XCTAssertEqual(outsideStd.a, 0.0, accuracy: 0.001, "Std+RT must not bleed outside shape at (\(bx),\(by))")
                XCTAssertEqual(outsideHC.a, 0.0, accuracy: 0.001, "HC+RT must not bleed outside shape at (\(bx),\(by))")
            }

            // All 3 inner border pixels (0..1.5 pt at 2x scale: x = 20, 21, 22) must
            // carry the full border delta, and x = 23 (1.5..2.0 pt) must return to interior.
            let stdBorderPx0 = pixel(atX: 20, y: 60, in: stdBuf)
            let stdBorderPx2 = pixel(atX: 22, y: 60, in: stdBuf)
            let stdAfterBorder = pixel(atX: 23, y: 60, in: stdBuf)

            let hcBorderPx0 = pixel(atX: 20, y: 60, in: hcBuf)
            let hcBorderPx1 = pixel(atX: 21, y: 60, in: hcBuf)
            let hcBorderPx2 = pixel(atX: 22, y: 60, in: hcBuf)
            let hcAfterBorder = pixel(atX: 23, y: 60, in: hcBuf)

            let stdDelta0 = abs(stdBorderPx0.r - stdInterior.r)
            let stdDelta2 = abs(stdBorderPx2.r - stdInterior.r)
            let hcDelta0 = abs(hcBorderPx0.r - hcInterior.r)
            let hcDelta1 = abs(hcBorderPx1.r - hcInterior.r)
            let hcDelta2 = abs(hcBorderPx2.r - hcInterior.r)

            XCTAssertGreaterThan(
                stdDelta2,
                0.10,
                "Std+RT 3rd inner pixel (1.0–1.5 pt) must still carry full border width (scheme=\(scheme))"
            )
            XCTAssertEqual(
                stdDelta2,
                stdDelta0,
                accuracy: 0.03,
                "Std+RT inner border must stay uniform across all 1.5 pt (scheme=\(scheme))"
            )
            XCTAssertLessThan(
                abs(stdAfterBorder.r - stdInterior.r),
                0.02,
                "Std+RT border must end cleanly after 1.5 pt (scheme=\(scheme))"
            )

            XCTAssertGreaterThan(
                hcDelta0,
                stdDelta0 + 0.20,
                "HC+RT border must be markedly stronger than Std+RT (scheme=\(scheme))"
            )
            XCTAssertGreaterThan(
                hcDelta2,
                0.35,
                "HC+RT 3rd inner pixel (1.0–1.5 pt) must carry full crisp border (scheme=\(scheme))"
            )
            XCTAssertEqual(hcDelta1, hcDelta0, accuracy: 0.03, "HC+RT border must be uniform at pixel 1 (scheme=\(scheme))")
            XCTAssertEqual(hcDelta2, hcDelta0, accuracy: 0.03, "HC+RT border must be uniform at pixel 2 (scheme=\(scheme))")
            XCTAssertLessThan(
                abs(hcAfterBorder.r - hcInterior.r),
                0.02,
                "HC+RT border must end cleanly after 1.5 pt (scheme=\(scheme))"
            )
        }
    }

    // MARK: - Translucent + High Contrast (macOS 13–25 Fallback & Live Liquid Glass)

    func test_compatGlassBackground_translucentHighContrast_addsBorderAndBackingWithoutBreakingStandard() throws {
        // Part 1: Deterministic macOS 13–25 fallback styling path via ImageRenderer.
        let canvasSize = CGSize(width: 60, height: 60)

        func renderFallback(scheme: ColorScheme, highContrast: Bool) throws -> (width: Int, height: Int, bytes: [UInt8]) {
            let view = ZStack {
                Color.clear
                    .frame(width: 40, height: 40)
                    .compatGlassFallbackBackground(
                        Color(.sRGB, white: 0.5, opacity: 1.0),
                        in: Rectangle(),
                        tint: nil,
                        highContrastOverride: highContrast
                    )
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, scheme)
            return try renderImageBuffer(view, pointSize: canvasSize, scale: 2.0)
        }

        for scheme: ColorScheme in [.dark, .light] {
            let stdBuf = try renderFallback(scheme: scheme, highContrast: false)
            let hcBuf = try renderFallback(scheme: scheme, highContrast: true)

            let stdInterior = pixel(atX: 60, y: 60, in: stdBuf)
            let stdEdge = pixel(atX: 20, y: 60, in: stdBuf)
            let hcInterior = pixel(atX: 60, y: 60, in: hcBuf)
            let hcEdgePx0 = pixel(atX: 20, y: 60, in: hcBuf)
            let hcEdgePx2 = pixel(atX: 22, y: 60, in: hcBuf)
            let hcOutside = pixel(atX: 19, y: 60, in: hcBuf)

            // Standard translucent fallback stays unmodified (no backing shift, no border).
            XCTAssertEqual(stdInterior.r, 0.5, accuracy: 0.02, "Std fallback interior unchanged (scheme=\(scheme))")
            XCTAssertEqual(stdEdge.r, stdInterior.r, accuracy: 0.02, "Std fallback adds no border (scheme=\(scheme))")

            // High Contrast translucent fallback layers dark/light backing + full 1.5 pt inner border.
            XCTAssertEqual(hcOutside.a, 0.0, accuracy: 0.001, "HC fallback border must not bleed outside shape")
            if scheme == .dark {
                XCTAssertLessThan(
                    hcInterior.r,
                    stdInterior.r - 0.10,
                    "Dark HC fallback must darken interior with high-contrast backing"
                )
                XCTAssertGreaterThan(
                    hcEdgePx0.r,
                    hcInterior.r + 0.25,
                    "Dark HC fallback must render visible bright inner border at edge"
                )
                XCTAssertGreaterThan(
                    hcEdgePx2.r,
                    hcInterior.r + 0.25,
                    "Dark HC fallback must preserve full 1.5 pt border width at pixel 2"
                )
            } else {
                XCTAssertGreaterThan(
                    hcInterior.r,
                    stdInterior.r + 0.08,
                    "Light HC fallback must lighten interior with high-contrast backing"
                )
                XCTAssertLessThan(
                    hcEdgePx0.r,
                    hcInterior.r - 0.20,
                    "Light HC fallback must render visible dark inner border at edge"
                )
                XCTAssertLessThan(
                    hcEdgePx2.r,
                    hcInterior.r - 0.20,
                    "Light HC fallback must preserve full 1.5 pt border width at pixel 2"
                )
            }
        }

        // Part 2: Live `compatGlassBackground(..., reduceTransparencyOverride: false, highContrastOverride:)`
        // hosted inside `compatGlassEffectContainer` (exercises macOS 26+ Liquid Glass on macOS 26).
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let hostSize = NSSize(width: 80, height: 80)

        func renderLiveGlass(scheme: ColorScheme, highContrast: Bool) throws -> NSBitmapImageRep {
            let view = ZStack {
                Color(.sRGB, white: 0.5, opacity: 1.0)
                HStack(spacing: 0) {
                    Color.clear
                        .frame(width: 48, height: 48)
                        .compatGlassBackground(
                            .regularMaterial,
                            in: Rectangle(),
                            tint: nil,
                            interactive: false,
                            reduceTransparencyOverride: false,
                            highContrastOverride: highContrast
                        )
                }
                .compatGlassEffectContainer(reduceTransparencyOverride: false)
            }
            .frame(width: hostSize.width, height: hostSize.height)
            return try renderHostedBitmap(view, size: hostSize, colorScheme: scheme, scale: 2)
        }

        // At 2x scale (160×160 px), the 48×48 pt centered rectangle occupies x,y ∈ [32, 128).
        for scheme: ColorScheme in [.dark, .light] {
            let stdRep = try renderLiveGlass(scheme: scheme, highContrast: false)
            let hcRep = try renderLiveGlass(scheme: scheme, highContrast: true)

            let stdInterior = try XCTUnwrap(stdRep.colorAt(x: 80, y: 80)?.usingColorSpace(.sRGB))
            let hcInterior = try XCTUnwrap(hcRep.colorAt(x: 80, y: 80)?.usingColorSpace(.sRGB))
            let stdEdge = try XCTUnwrap(stdRep.colorAt(x: 33, y: 80)?.usingColorSpace(.sRGB))
            let hcEdge = try XCTUnwrap(hcRep.colorAt(x: 33, y: 80)?.usingColorSpace(.sRGB))

            let stdInteriorLum = IdentityColor.relativeLuminance(
                srgbR: Double(stdInterior.redComponent),
                srgbG: Double(stdInterior.greenComponent),
                srgbB: Double(stdInterior.blueComponent)
            )
            let hcInteriorLum = IdentityColor.relativeLuminance(
                srgbR: Double(hcInterior.redComponent),
                srgbG: Double(hcInterior.greenComponent),
                srgbB: Double(hcInterior.blueComponent)
            )
            let stdEdgeLum = IdentityColor.relativeLuminance(
                srgbR: Double(stdEdge.redComponent),
                srgbG: Double(stdEdge.greenComponent),
                srgbB: Double(stdEdge.blueComponent)
            )
            let hcEdgeLum = IdentityColor.relativeLuminance(
                srgbR: Double(hcEdge.redComponent),
                srgbG: Double(hcEdge.greenComponent),
                srgbB: Double(hcEdge.blueComponent)
            )

            if scheme == .dark {
                XCTAssertLessThan(
                    hcInteriorLum,
                    stdInteriorLum,
                    "Dark HC translucent glass must lower interior luminance via dark backing"
                )
                XCTAssertGreaterThan(
                    hcEdgeLum - hcInteriorLum,
                    stdEdgeLum - stdInteriorLum + 0.05,
                    "Dark HC translucent glass must elevate bright border contrast over standard"
                )
            } else {
                XCTAssertGreaterThan(
                    hcInteriorLum,
                    stdInteriorLum,
                    "Light HC translucent glass must raise interior luminance via light backing"
                )
                XCTAssertGreaterThan(
                    hcInteriorLum - hcEdgeLum,
                    stdInteriorLum - stdEdgeLum + 0.05,
                    "Light HC translucent glass must elevate dark border contrast over standard"
                )
            }
        }
    }
}
