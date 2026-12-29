import XCTest
@testable import HaloUI

final class OnboardingSubSurfaceReduceTransparencyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_onboardingSubSurfaceStyle_exhaustive16CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    for isEmphasized in [false, true] {
                        casesChecked += 1
                        let style = OnboardingGeometry.onboardingSubSurfaceStyle(
                            isDark: isDark,
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency,
                            isEmphasized: isEmphasized
                        )
                        let context = "isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency) emphasized=\(isEmphasized)"

                        if reduceTransparency {
                            XCTAssertTrue(style.usesOpaqueBase, "RT must use opaque base (\(context))")
                            XCTAssertGreaterThanOrEqual(
                                style.baseOpacity,
                                0.96,
                                "RT baseOpacity must be >= 0.96 (\(context))"
                            )
                            XCTAssertLessThanOrEqual(style.baseOpacity, 1.0, context)
                            let expectedBaseWhite: Double = isDark
                                ? (highContrast ? 0.12 : 0.18)
                                : (highContrast ? 1.0 : 0.94)
                            XCTAssertEqual(style.baseWhite, expectedBaseWhite, accuracy: accuracy, context)

                            XCTAssertGreaterThanOrEqual(
                                style.borderWidth,
                                1.0,
                                "RT borderWidth must be >= 1.0 (\(context))"
                            )
                            XCTAssertGreaterThanOrEqual(
                                style.borderOpacity,
                                0.24,
                                "RT borderOpacity must be >= 0.24 (\(context))"
                            )

                            if highContrast {
                                XCTAssertEqual(style.borderWidth, 1.5, accuracy: cgAccuracy, context)
                            } else {
                                XCTAssertEqual(
                                    style.borderWidth,
                                    isEmphasized ? 1.25 : 1.0,
                                    accuracy: cgAccuracy,
                                    context
                                )
                            }

                            if isEmphasized {
                                XCTAssertGreaterThan(
                                    style.tintOverlayOpacity,
                                    0.0,
                                    "RT emphasized sub-surface must preserve accent tint overlay (\(context))"
                                )
                            } else {
                                XCTAssertEqual(style.tintOverlayOpacity, 0.0, accuracy: accuracy, context)
                            }
                        } else {
                            XCTAssertFalse(
                                style.usesOpaqueBase,
                                "Standard transparency mode must preserve translucent visuals (\(context))"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }

    func test_onboardingSubSurfaceStyle_reduceTransparencyHighContrastStrictlyStrengthensBorder() {
        for isDark in [false, true] {
            for isEmphasized in [false, true] {
                let standard = OnboardingGeometry.onboardingSubSurfaceStyle(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: true,
                    isEmphasized: isEmphasized
                )
                let highContrast = OnboardingGeometry.onboardingSubSurfaceStyle(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: true,
                    isEmphasized: isEmphasized
                )

                XCTAssertGreaterThan(
                    highContrast.borderOpacity,
                    standard.borderOpacity,
                    "HC borderOpacity must be strictly stronger than Standard under RT (isDark=\(isDark), emphasized=\(isEmphasized))"
                )
                XCTAssertGreaterThan(
                    highContrast.borderWidth,
                    standard.borderWidth,
                    "HC borderWidth must be strictly stronger than Standard under RT (isDark=\(isDark), emphasized=\(isEmphasized))"
                )
                XCTAssertEqual(highContrast.borderWidth, 1.5, accuracy: cgAccuracy)
                XCTAssertGreaterThanOrEqual(highContrast.baseOpacity, standard.baseOpacity)
            }
        }
    }

    func test_onboardingSubSurfaceStyle_reduceTransparencyEmphasizedPreservesSemanticTint() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let neutral = OnboardingGeometry.onboardingSubSurfaceStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isEmphasized: false
                )
                let emphasized = OnboardingGeometry.onboardingSubSurfaceStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isEmphasized: true
                )

                XCTAssertEqual(neutral.tintOverlayOpacity, 0.0, accuracy: accuracy)
                XCTAssertGreaterThan(emphasized.tintOverlayOpacity, 0.0)
                XCTAssertLessThan(emphasized.tintOverlayOpacity, 0.5)
            }
        }
    }
}
