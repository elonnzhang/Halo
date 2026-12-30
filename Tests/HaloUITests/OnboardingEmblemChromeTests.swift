import XCTest
@testable import HaloUI

final class OnboardingEmblemChromeTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_onboardingEmblemChromeStyle_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = OnboardingGeometry.onboardingEmblemChromeStyle(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    let expectedPlateWhite: Double = isDark
                        ? (highContrast ? 0.12 : 0.18)
                        : (highContrast ? 1.0 : 0.96)
                    XCTAssertEqual(style.badgePlateWhite, expectedPlateWhite, accuracy: accuracy, ctx)
                    XCTAssertEqual(style.allowsGlowBlur, !reduceTransparency, ctx)
                    XCTAssertEqual(style.usesOpaqueBadgePlate, reduceTransparency, ctx)

                    if reduceTransparency {
                        XCTAssertFalse(style.allowsGlowBlur, "RT must disable glow blur \(ctx)")
                        XCTAssertTrue(style.usesOpaqueBadgePlate, "RT must use opaque badge plate \(ctx)")
                        XCTAssertGreaterThanOrEqual(style.badgePlateOpacity, 0.96, ctx)
                        XCTAssertLessThanOrEqual(style.badgePlateOpacity, 1.0, ctx)
                        XCTAssertGreaterThan(style.badgeTintOverlayOpacity, 0.0, ctx)
                        XCTAssertGreaterThanOrEqual(style.badgeBorderWidth, 1.0, ctx)
                        XCTAssertEqual(style.symbolShadowOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.symbolShadowRadius, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.stepDotActiveShadowRadius, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertGreaterThanOrEqual(style.stepDotPendingOpacity, 0.38, ctx)
                        XCTAssertGreaterThan(style.stepDotCompletedOpacity, style.stepDotPendingOpacity, ctx)
                        XCTAssertGreaterThanOrEqual(style.stepDotBorderWidth, 0.75, ctx)
                        XCTAssertGreaterThanOrEqual(style.stepDotBorderOpacity, 0.34, ctx)

                        if highContrast {
                            XCTAssertEqual(style.badgePlateOpacity, 1.0, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.badgeTintOverlayOpacity, isDark ? 0.26 : 0.18, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.badgeBorderWidth, 1.5, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.badgeBorderOpacity, 0.85, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.guideRingOpacity, 0.52, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.guideRingWidth, 1.5, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.stepDotCompletedOpacity, 0.78, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.stepDotPendingOpacity, 0.58, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.stepDotBorderWidth, 1.0, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.stepDotBorderOpacity, 0.72, accuracy: accuracy, ctx)
                        } else {
                            XCTAssertEqual(style.badgePlateOpacity, isDark ? 0.96 : 0.98, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.badgeTintOverlayOpacity, isDark ? 0.20 : 0.14, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.badgeBorderWidth, 1.0, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.badgeBorderOpacity, 0.45, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.guideRingOpacity, 0.24, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.guideRingWidth, 1.0, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.stepDotCompletedOpacity, 0.58, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.stepDotPendingOpacity, 0.38, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.stepDotBorderWidth, 0.75, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(style.stepDotBorderOpacity, 0.34, accuracy: accuracy, ctx)
                        }
                    } else if highContrast {
                        XCTAssertTrue(style.allowsGlowBlur, ctx)
                        XCTAssertFalse(style.usesOpaqueBadgePlate, ctx)
                        XCTAssertEqual(style.badgePlateOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.badgeTintOverlayOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.badgeBorderWidth, 1.25, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.badgeBorderOpacity, 0.65, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.guideRingOpacity, 0.36, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.guideRingWidth, 1.25, accuracy: cgAccuracy, ctx)
                        XCTAssertGreaterThan(style.symbolShadowRadius, 0.0, ctx)
                        XCTAssertEqual(style.stepDotCompletedOpacity, 0.62, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.stepDotPendingOpacity, 0.42, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.stepDotActiveShadowRadius, 4.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.stepDotBorderWidth, 0.75, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.stepDotBorderOpacity, 0.50, accuracy: accuracy, ctx)
                    } else {
                        // Exact standard-mode parity.
                        XCTAssertTrue(style.allowsGlowBlur, ctx)
                        XCTAssertFalse(style.usesOpaqueBadgePlate, ctx)
                        XCTAssertEqual(style.badgePlateOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.badgeTintOverlayOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.badgeBorderWidth, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.badgeBorderOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.guideRingOpacity, 0.10, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.guideRingWidth, 0.8, accuracy: cgAccuracy, ctx)
                        XCTAssertGreaterThan(style.symbolShadowOpacity, 0.0, ctx)
                        XCTAssertGreaterThan(style.symbolShadowRadius, 0.0, ctx)
                        XCTAssertEqual(style.stepDotCompletedOpacity, 0.35, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.stepDotPendingOpacity, 0.14, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.stepDotActiveShadowRadius, 4.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.stepDotBorderWidth, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.stepDotBorderOpacity, 0.0, accuracy: accuracy, ctx)
                    }

                    for value in [
                        style.badgePlateWhite,
                        style.badgePlateOpacity,
                        style.badgeTintOverlayOpacity,
                        style.badgeBorderOpacity,
                        style.guideRingOpacity,
                        style.symbolShadowOpacity,
                        style.stepDotCompletedOpacity,
                        style.stepDotPendingOpacity,
                        style.stepDotBorderOpacity,
                    ] {
                        XCTAssertTrue((0.0...1.0).contains(value), "Out-of-bounds value \(value) \(ctx)")
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_onboardingEmblemChromeStyle_highContrastStrictMonotonicity() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = OnboardingGeometry.onboardingEmblemChromeStyle(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = OnboardingGeometry.onboardingEmblemChromeStyle(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                let ctx = "(isDark=\(isDark), rt=\(reduceTransparency))"

                XCTAssertGreaterThan(highContrast.guideRingOpacity, standard.guideRingOpacity, ctx)
                XCTAssertGreaterThan(highContrast.guideRingWidth, standard.guideRingWidth, ctx)
                XCTAssertGreaterThan(highContrast.badgeBorderWidth, standard.badgeBorderWidth, ctx)
                XCTAssertGreaterThan(highContrast.badgeBorderOpacity, standard.badgeBorderOpacity, ctx)
                XCTAssertGreaterThan(highContrast.stepDotCompletedOpacity, standard.stepDotCompletedOpacity, ctx)
                XCTAssertGreaterThan(highContrast.stepDotPendingOpacity, standard.stepDotPendingOpacity, ctx)
                XCTAssertGreaterThan(highContrast.stepDotBorderWidth, standard.stepDotBorderWidth, ctx)
                XCTAssertGreaterThan(highContrast.stepDotBorderOpacity, standard.stepDotBorderOpacity, ctx)

                if reduceTransparency {
                    XCTAssertGreaterThanOrEqual(highContrast.badgePlateOpacity, standard.badgePlateOpacity, ctx)
                    XCTAssertGreaterThan(highContrast.badgeTintOverlayOpacity, standard.badgeTintOverlayOpacity, ctx)
                }
            }
        }
    }
}
