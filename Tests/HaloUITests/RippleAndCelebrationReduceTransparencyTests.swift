import CoreGraphics
import SwiftUI
import XCTest
@testable import HaloCore
@testable import HaloUI

final class RippleAndCelebrationReduceTransparencyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    // MARK: - 1. RippleView.shouldRender exhaustive 8-case matrix

    func test_rippleView_shouldRender_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for rippleEnabled in [false, true] {
            for reduceMotion in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let actual = RippleView.shouldRender(
                        rippleEnabled: rippleEnabled,
                        reduceMotion: reduceMotion,
                        reduceTransparency: reduceTransparency
                    )
                    let expected = rippleEnabled && !reduceMotion && !reduceTransparency
                    XCTAssertEqual(
                        actual,
                        expected,
                        "rippleEnabled=\(rippleEnabled), reduceMotion=\(reduceMotion), reduceTransparency=\(reduceTransparency)"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    // MARK: - 2. RippleView ImageRenderer zero-alpha under Reduce Transparency + standard timings

    @MainActor
    func test_rippleView_imageRenderer_emitsZeroAlphaPixelsUnderReduceTransparency() {
        let sampleColor = IdentityColor(lightness: 0.68, chroma: 0.16, hue: 250)

        // Unframed EmptyView should either produce no CGImage (0x0) or zero non-transparent pixels.
        let bareRenderer = ImageRenderer(
            content: RippleView(color: sampleColor, reduceTransparencyOverride: true)
        )
        bareRenderer.scale = 1.0
        if let bareImage = bareRenderer.cgImage, bareImage.width > 0, bareImage.height > 0 {
            XCTAssertEqual(
                Self.countNonZeroAlphaPixels(in: bareImage),
                0,
                "Bare RippleView under Reduce Transparency must emit zero opaque/translucent pixels"
            )
        }

        // Framed render verifies an explicit 120x120 bitmap contains strictly zero-alpha pixels.
        let framedRenderer = ImageRenderer(
            content: RippleView(color: sampleColor, reduceTransparencyOverride: true)
                .frame(width: 120, height: 120)
        )
        framedRenderer.scale = 1.0
        let framedImage = framedRenderer.cgImage
        XCTAssertNotNil(framedImage, "Framed ImageRenderer should produce a bitmap to inspect")
        if let framedImage {
            XCTAssertEqual(framedImage.width, 120)
            XCTAssertEqual(framedImage.height, 120)
            XCTAssertEqual(
                Self.countNonZeroAlphaPixels(in: framedImage),
                0,
                "Framed RippleView under Reduce Transparency must emit strictly zero-alpha pixels"
            )
        }

        // Standard RippleView animation constants and timings remain unchanged.
        XCTAssertEqual(
            RippleView.initialScale(reduceMotion: false),
            280.0 / 600.0,
            accuracy: cgAccuracy
        )
        XCTAssertEqual(
            RippleView.initialScale(reduceMotion: true),
            1.0,
            accuracy: cgAccuracy
        )
        let standardTimings = RippleView.timings(reduceMotion: false)
        XCTAssertEqual(standardTimings.rise, 0.18, accuracy: accuracy)
        XCTAssertEqual(standardTimings.fade, 0.06, accuracy: accuracy)
        let reducedMotionTimings = RippleView.timings(reduceMotion: true)
        XCTAssertEqual(reducedMotionTimings.rise, 0.05, accuracy: accuracy)
        XCTAssertEqual(reducedMotionTimings.fade, 0.04, accuracy: accuracy)
    }

    // MARK: - 3. Practice commit ripple & Onboarding celebration exhaustive 4-case matrices

    func test_practiceAllowsCommitRipple_andOnboardingCelebrationStyle_exhaustive4CaseMatrices() {
        var casesChecked = 0
        for reduceMotion in [false, true] {
            for reduceTransparency in [false, true] {
                casesChecked += 1
                let ctx = "(reduceMotion=\(reduceMotion), reduceTransparency=\(reduceTransparency))"

                let allowsPracticeRipple = PracticeChromeStyle.allowsCommitRipple(
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency
                )
                XCTAssertEqual(
                    allowsPracticeRipple,
                    !reduceMotion && !reduceTransparency,
                    "PracticeChromeStyle.allowsCommitRipple \(ctx)"
                )

                let celebration = OnboardingGeometry.onboardingCelebrationStyle(
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency
                )
                XCTAssertEqual(
                    celebration.showsRipple,
                    !reduceMotion && !reduceTransparency,
                    "OnboardingCelebrationStyle.showsRipple \(ctx)"
                )
                XCTAssertEqual(
                    celebration.showsParticleBurst,
                    !reduceMotion,
                    "OnboardingCelebrationStyle.showsParticleBurst \(ctx)"
                )
                XCTAssertEqual(
                    celebration.particleShadowRadius,
                    reduceTransparency ? 0.0 : 4.0,
                    accuracy: cgAccuracy,
                    "OnboardingCelebrationStyle.particleShadowRadius \(ctx)"
                )

                if reduceTransparency {
                    XCTAssertFalse(allowsPracticeRipple, "Practice ripple must be suppressed under RT \(ctx)")
                    XCTAssertFalse(celebration.showsRipple, "Onboarding ripple must be suppressed under RT \(ctx)")
                    XCTAssertEqual(celebration.particleShadowRadius, 0.0, accuracy: cgAccuracy, ctx)
                    XCTAssertEqual(celebration.showsParticleBurst, !reduceMotion, ctx)
                }
            }
        }
        XCTAssertEqual(casesChecked, 4)
    }

    // MARK: - 4. WheelStageSurfaceStyle exhaustive 8-case matrix and monotonicity

    func test_wheelStageSurfaceStyle_exhaustive8CaseMatrixAndMonotonicity() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = PracticeChromeStyle.wheelStageSurface(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    // Dark opaque slate sRGB values align with AppConstellationView.stageBackground.
                    let expectedRed = highContrast ? 0.11 : 0.14
                    let expectedGreen = highContrast ? 0.12 : 0.155
                    let expectedBlue = highContrast ? 0.15 : 0.19
                    XCTAssertEqual(style.plateRed, expectedRed, accuracy: accuracy, ctx)
                    XCTAssertEqual(style.plateGreen, expectedGreen, accuracy: accuracy, ctx)
                    XCTAssertEqual(style.plateBlue, expectedBlue, accuracy: accuracy, ctx)

                    if reduceTransparency {
                        XCTAssertTrue(style.usesFlatOpaquePlate, ctx)
                        XCTAssertFalse(style.showsRadialSheen, ctx)
                        XCTAssertEqual(style.radialSheenOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertFalse(style.showsAmbientTintGlow, ctx)
                        XCTAssertEqual(style.ambientTintGlowOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertTrue(style.usesSolidBorder, ctx)
                        XCTAssertEqual(style.borderWidth, highContrast ? 1.5 : 1.25, accuracy: cgAccuracy, ctx)
                        let expectedSolidOpacity = isDark
                            ? (highContrast ? 0.72 : 0.36)
                            : (highContrast ? 0.68 : 0.32)
                        XCTAssertEqual(style.borderOpacity, expectedSolidOpacity, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderMidOpacity, expectedSolidOpacity, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderBottomOpacity, expectedSolidOpacity, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderUsesLightInk, isDark, ctx)
                        XCTAssertEqual(style.borderBottomUsesLightInk, isDark, ctx)
                        XCTAssertEqual(style.shadowOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.shadowRadius, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.shadowY, 0.0, accuracy: cgAccuracy, ctx)
                    } else {
                        // Exact standard-mode / High Contrast parity with existing HaloWheelStageSurface.
                        XCTAssertFalse(style.usesFlatOpaquePlate, ctx)
                        XCTAssertTrue(style.showsRadialSheen, ctx)
                        XCTAssertEqual(style.radialSheenOpacity, 0.075, accuracy: accuracy, ctx)
                        XCTAssertTrue(style.showsAmbientTintGlow, ctx)
                        XCTAssertEqual(style.ambientTintGlowOpacity, 0.14, accuracy: accuracy, ctx)
                        XCTAssertFalse(style.usesSolidBorder, ctx)
                        XCTAssertEqual(style.borderWidth, highContrast ? 1.5 : 1.0, accuracy: cgAccuracy, ctx)
                        XCTAssertTrue(style.borderUsesLightInk, ctx)
                        XCTAssertEqual(style.shadowOpacity, 0.14, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.shadowRadius, 10.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.shadowY, 4.0, accuracy: cgAccuracy, ctx)

                        if highContrast {
                            XCTAssertEqual(style.borderOpacity, isDark ? 0.62 : 0.54, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderMidOpacity, isDark ? 0.44 : 0.38, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderBottomOpacity, isDark ? 0.40 : 0.48, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderBottomUsesLightInk, isDark, ctx)
                        } else {
                            XCTAssertEqual(style.borderOpacity, 0.22, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderMidOpacity, 0.08, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderBottomOpacity, 0.22, accuracy: accuracy, ctx)
                            XCTAssertFalse(style.borderBottomUsesLightInk, ctx)
                        }
                    }

                    for channel in [
                        style.plateRed,
                        style.plateGreen,
                        style.plateBlue,
                        style.radialSheenOpacity,
                        style.ambientTintGlowOpacity,
                        style.borderOpacity,
                        style.borderMidOpacity,
                        style.borderBottomOpacity,
                        style.shadowOpacity,
                    ] {
                        XCTAssertTrue((0.0...1.0).contains(channel), "Out-of-bounds value \(channel) \(ctx)")
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)

        // Monotonicity checks: highContrast strictly increases border width & opacity;
        // Reduce Transparency stays >= non-RT for both border width & opacity.
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = PracticeChromeStyle.wheelStageSurface(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = PracticeChromeStyle.wheelStageSurface(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                let ctx = "(isDark=\(isDark), rt=\(reduceTransparency))"
                XCTAssertGreaterThan(highContrast.borderWidth, standard.borderWidth, ctx)
                XCTAssertGreaterThan(highContrast.borderOpacity, standard.borderOpacity, ctx)
            }

            for highContrast in [false, true] {
                let nonRT = PracticeChromeStyle.wheelStageSurface(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let rt = PracticeChromeStyle.wheelStageSurface(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                let ctx = "(isDark=\(isDark), hc=\(highContrast))"
                XCTAssertGreaterThanOrEqual(rt.borderWidth, nonRT.borderWidth, ctx)
                XCTAssertGreaterThanOrEqual(rt.borderOpacity, nonRT.borderOpacity, ctx)
            }
        }
    }

    // MARK: - Helpers

    private static func countNonZeroAlphaPixels(in image: CGImage) -> Int {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return 0 }
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            XCTFail("Failed to create CGContext for bitmap inspection")
            return -1
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var nonZero = 0
        var offset = 3
        while offset < buffer.count {
            if buffer[offset] != 0 {
                nonZero += 1
            }
            offset += 4
        }
        return nonZero
    }
}
