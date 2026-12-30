import AppKit
import SwiftUI
import XCTest
@testable import HaloCore
@testable import HaloUI

final class Wave173ActionArcUnavailableChromeTests: XCTestCase {

    // MARK: - Helpers

    private func rgba(_ color: Color) -> ProfileCardRGBA {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        return ProfileCardRGBA(
            r: Double(ns.redComponent),
            g: Double(ns.greenComponent),
            b: Double(ns.blueComponent),
            a: Double(ns.alphaComponent)
        )
    }

    // MARK: - 1. Exhaustive 8-mode matrix for dimmed chipLabel & digitBadge tokens

    func test_arcChipChrome_unavailableDimmedTokens_exhaustiveMatrix() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    let chrome = ArcChipChrome(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency)"

                    // Reduce Transparency must NEVER punch holes through the 0.98 opaque plate.
                    if reduceTransparency {
                        XCTAssertEqual(
                            chrome.labelDimmedContainerOpacity,
                            1.0,
                            accuracy: 1e-6,
                            "RT labelDimmedContainerOpacity must be 1.0 (\(ctx))"
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeDimmedContainerOpacity,
                            1.0,
                            accuracy: 1e-6,
                            "RT digitBadgeDimmedContainerOpacity must be 1.0 (\(ctx))"
                        )
                    } else {
                        XCTAssertEqual(
                            chrome.labelDimmedContainerOpacity,
                            highContrast ? 0.94 : 0.88,
                            accuracy: 1e-6,
                            ctx
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeDimmedContainerOpacity,
                            highContrast ? 0.92 : 0.78,
                            accuracy: 1e-6,
                            ctx
                        )
                    }

                    // Dimmed foregrounds must remain strictly dimmer than idle/active counterparts.
                    let labelIdleRGBA = rgba(chrome.labelIdle)
                    let labelDimmedRGBA = rgba(chrome.labelDimmed)
                    XCTAssertEqual(
                        labelDimmedRGBA.a,
                        chrome.labelDimmedForegroundOpacity,
                        accuracy: 0.005,
                        "labelDimmed alpha should match labelDimmedForegroundOpacity (\(ctx))"
                    )
                    XCTAssertLessThan(
                        chrome.labelDimmedForegroundOpacity,
                        labelIdleRGBA.a,
                        "labelDimmedForegroundOpacity must stay strictly below labelIdle alpha (\(ctx))"
                    )
                    XCTAssertLessThan(
                        chrome.digitBadgeDimmedForegroundOpacity,
                        chrome.digitBadgeForegroundOpacity,
                        "digitBadgeDimmedForegroundOpacity must stay strictly below digitBadgeForegroundOpacity (\(ctx))"
                    )

                    // Verify WCAG 2.1 contrast against labelPlateFill composited over:
                    // - solid plate base (no wallpaper bleed)
                    // - mid-gray backdrop
                    // - worst-case opposite-polarity backdrop (white behind dark, black behind light)
                    let plate = rgba(chrome.labelPlateFill)
                    let solidPlate = ProfileCardRGBA(r: plate.r, g: plate.g, b: plate.b, a: 1.0)
                    let midBackdrop = ProfileCardRGBA(r: 0.5, g: 0.5, b: 0.5, a: 1.0)
                    let worstBackdrop = isDark
                        ? ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 1.0)
                        : ProfileCardRGBA(r: 0.0, g: 0.0, b: 0.0, a: 1.0)
                    let plateOverMid = plate.composited(over: midBackdrop)
                    let plateOverWorst = plate.composited(over: worstBackdrop)

                    let ink = isDark
                        ? ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 1.0)
                        : ProfileCardRGBA(r: 0.0, g: 0.0, b: 0.0, a: 1.0)
                    let digitDimmedFG = ProfileCardRGBA(
                        r: ink.r,
                        g: ink.g,
                        b: ink.b,
                        a: chrome.digitBadgeDimmedForegroundOpacity
                    )

                    let requiredContrast: Double = (highContrast || reduceTransparency) ? 7.0 : 4.5

                    for (surfaceName, surface) in [
                        ("solidPlate", solidPlate),
                        ("plateOverMid", plateOverMid),
                        ("plateOverWorst", plateOverWorst),
                    ] {
                        let labelContrast = labelDimmedRGBA.wcagContrast(against: surface)
                        XCTAssertGreaterThanOrEqual(
                            labelContrast,
                            requiredContrast,
                            "Dimmed chipLabel contrast on \(surfaceName) must be >= \(requiredContrast):1 (\(ctx), got \(labelContrast))"
                        )

                        let digitContrast = digitDimmedFG.wcagContrast(against: surface)
                        XCTAssertGreaterThanOrEqual(
                            digitContrast,
                            requiredContrast,
                            "Dimmed digitBadge contrast on \(surfaceName) must be >= \(requiredContrast):1 (\(ctx), got \(digitContrast))"
                        )
                    }

                    // Standard mode dimmed chipLabel against solid plate clears 5.4:1; HC+RT clears 8.0:1.
                    if !highContrast && !reduceTransparency {
                        XCTAssertGreaterThanOrEqual(
                            labelDimmedRGBA.wcagContrast(against: solidPlate),
                            5.4,
                            "Standard dimmed chipLabel on solid labelPlateFill must clear 5.4:1 (\(ctx))"
                        )
                    }
                    if highContrast && reduceTransparency {
                        XCTAssertGreaterThanOrEqual(
                            labelDimmedRGBA.wcagContrast(against: solidPlate),
                            8.0,
                            "HC+RT dimmed chipLabel on solid labelPlateFill must clear 8.0:1 (\(ctx))"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 2. ImageRenderer pixel verification (ZERO NSPanel) under Reduce Transparency

    @MainActor
    func test_unavailableChipLabelAndDigitBadge_reduceTransparency_plateOpacityAtLeast95Percent() throws {
        let arc = ActiveArc(
            slotIndex: 0,
            bundleID: "com.apple.TextEdit",
            appName: "TextEdit",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide)],
            appIsFullscreen: false,
            axGranted: false,
            isAppRunning: false
        )
        let arcView = ActionArcView(
            arc: arc,
            hoverChip: nil,
            reduceTransparencyOverride: true
        )

        for isDark in [false, true] {
            for highContrast in [false, true] {
                let chrome = ArcChipChrome(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                let ctx = "isDark=\(isDark) hc=\(highContrast)"

                // Render dimmed chipLabel onto a transparent canvas so pixel alpha
                // directly reflects the rendered capsule plate opacity.
                let labelView = arcView
                    .chipLabel("Quit", isHovered: false, dimmed: true, accent: .red, chrome: chrome)
                    .padding(12)
                    .environment(\.colorScheme, isDark ? .dark : .light)

                let labelRenderer = ImageRenderer(content: labelView)
                labelRenderer.scale = 2.0
                let labelCG = try XCTUnwrap(
                    labelRenderer.cgImage,
                    "Expected CGImage for RT dimmed chipLabel (\(ctx))"
                )
                let labelAlpha = try sampleCenterBandAlpha(in: labelCG)
                XCTAssertGreaterThanOrEqual(
                    labelAlpha.minAlpha,
                    0.95,
                    "RT dimmed chipLabel plate center must stay >= 0.95 opaque (\(ctx), min=\(labelAlpha.minAlpha))"
                )
                XCTAssertGreaterThan(
                    labelAlpha.sampledCount,
                    0,
                    "Expected sampled interior pixels in RT dimmed chipLabel (\(ctx))"
                )

                // Render dimmed digitBadge onto a transparent canvas and verify its
                // circular backing plate stays >= 0.95 opaque at center.
                let badgeView = arcView
                    .digitBadge(1, dimmed: true, chrome: chrome)
                    .padding(6)
                    .environment(\.colorScheme, isDark ? .dark : .light)

                let badgeRenderer = ImageRenderer(content: badgeView)
                badgeRenderer.scale = 2.0
                let badgeCG = try XCTUnwrap(
                    badgeRenderer.cgImage,
                    "Expected CGImage for RT dimmed digitBadge (\(ctx))"
                )
                let badgeAlpha = try sampleCenterPatchAlpha(in: badgeCG, radius: 4)
                XCTAssertGreaterThanOrEqual(
                    badgeAlpha.minAlpha,
                    0.95,
                    "RT dimmed digitBadge plate center must stay >= 0.95 opaque (\(ctx), min=\(badgeAlpha.minAlpha))"
                )
            }
        }
    }

    // MARK: - Bitmap alpha sampling helpers

    private func rgbaBuffer(from cgImage: CGImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drew = bytes.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drew, "Failed to draw CGImage into RGBA buffer")
        return (bytes, width, height)
    }

    /// Samples the horizontal center band well inside the pill capsule interior
    /// (excluding the 12pt outer padding and rounded endcaps).
    private func sampleCenterBandAlpha(in cgImage: CGImage) throws -> (minAlpha: Double, sampledCount: Int) {
        let (bytes, width, height) = try rgbaBuffer(from: cgImage)
        let midY = height / 2
        let insetX = max(width / 3, 1)
        let startX = insetX
        let endX = max(startX + 1, width - insetX)

        var minAlpha = 1.0
        var count = 0
        for y in max(0, midY - 2)...min(height - 1, midY + 2) {
            for x in startX..<endX {
                let a = Double(bytes[(y * width + x) * 4 + 3]) / 255.0
                minAlpha = min(minAlpha, a)
                count += 1
            }
        }
        return (minAlpha, count)
    }

    /// Samples a small square patch at the center of a circular badge.
    private func sampleCenterPatchAlpha(
        in cgImage: CGImage,
        radius: Int
    ) throws -> (minAlpha: Double, sampledCount: Int) {
        let (bytes, width, height) = try rgbaBuffer(from: cgImage)
        let cx = width / 2
        let cy = height / 2
        var minAlpha = 1.0
        var count = 0
        for y in max(0, cy - radius)...min(height - 1, cy + radius) {
            for x in max(0, cx - radius)...min(width - 1, cx + radius) {
                let a = Double(bytes[(y * width + x) * 4 + 3]) / 255.0
                minAlpha = min(minAlpha, a)
                count += 1
            }
        }
        return (minAlpha, count)
    }
}
