import XCTest
@testable import HaloUI

final class OnboardingKeycapAndDemoReduceTransparencyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    // MARK: - OnboardingKeycapChromeStyle (16-case matrix)

    func test_onboardingKeycapChromeStyle_exhaustive16CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    for lit in [false, true] {
                        casesChecked += 1
                        let style = OnboardingGeometry.onboardingKeycapChromeStyle(
                            isDark: isDark,
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency,
                            lit: lit
                        )
                        let context = "isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency) lit=\(lit)"

                        if reduceTransparency {
                            XCTAssertTrue(style.usesOpaqueSurface, "RT keycap must use opaque surface (\(context))")
                            XCTAssertEqual(style.surfaceOpacity, 1.0, accuracy: accuracy, context)
                            XCTAssertGreaterThanOrEqual(style.surfaceOpacity, 0.96, context)
                            XCTAssertEqual(style.shadowRadius, 0, accuracy: cgAccuracy, "RT keycap must omit halo shadow (\(context))")

                            if lit {
                                XCTAssertEqual(
                                    style.borderWidth,
                                    highContrast ? 1.5 : 1.25,
                                    accuracy: cgAccuracy,
                                    context
                                )
                                XCTAssertEqual(
                                    style.borderOpacity,
                                    highContrast ? 0.90 : 0.45,
                                    accuracy: accuracy,
                                    context
                                )
                                XCTAssertEqual(style.foregroundOpacity, 1.0, accuracy: accuracy, context)
                            } else {
                                let expectedTopWhite: Double = isDark
                                    ? (highContrast ? 0.14 : 0.20)
                                    : (highContrast ? 1.0 : 0.96)
                                let expectedBottomWhite: Double = isDark
                                    ? (highContrast ? 0.10 : 0.15)
                                    : (highContrast ? 0.92 : 0.90)
                                XCTAssertEqual(style.topWhite, expectedTopWhite, accuracy: accuracy, context)
                                XCTAssertEqual(style.bottomWhite, expectedBottomWhite, accuracy: accuracy, context)
                                XCTAssertEqual(
                                    style.borderWidth,
                                    highContrast ? 1.5 : 1.0,
                                    accuracy: cgAccuracy,
                                    context
                                )
                                let expectedBorderOpacity: Double = isDark
                                    ? (highContrast ? 0.72 : 0.34)
                                    : (highContrast ? 0.62 : 0.26)
                                XCTAssertEqual(style.borderOpacity, expectedBorderOpacity, accuracy: accuracy, context)
                                XCTAssertEqual(
                                    style.foregroundOpacity,
                                    highContrast ? 1.0 : 0.94,
                                    accuracy: accuracy,
                                    context
                                )
                            }
                            XCTAssertGreaterThan(style.skirtOpacity, 0.0, context)
                            XCTAssertLessThanOrEqual(style.skirtOpacity, 1.0, context)
                        } else {
                            XCTAssertFalse(
                                style.usesOpaqueSurface,
                                "Standard transparency mode must preserve existing translucent keycap visuals (\(context))"
                            )
                            XCTAssertEqual(
                                style.shadowRadius,
                                lit ? 12 : 0,
                                accuracy: cgAccuracy,
                                context
                            )
                            if !highContrast {
                                XCTAssertEqual(style.borderWidth, 0.8, accuracy: cgAccuracy, context)
                                XCTAssertEqual(style.borderOpacity, 0.35, accuracy: accuracy, context)
                                XCTAssertEqual(style.skirtOpacity, 0.35, accuracy: accuracy, context)
                                XCTAssertEqual(
                                    style.foregroundOpacity,
                                    lit ? 1.0 : 0.88,
                                    accuracy: accuracy,
                                    context
                                )
                            } else {
                                XCTAssertEqual(style.borderWidth, 1.5, accuracy: cgAccuracy, context)
                                XCTAssertEqual(style.skirtOpacity, 0.48, accuracy: accuracy, context)
                                XCTAssertEqual(style.foregroundOpacity, 1.0, accuracy: accuracy, context)
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }

    func test_onboardingKeycapChromeStyle_highContrastStrictlyStrengthensBorders() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                for lit in [false, true] {
                    let standard = OnboardingGeometry.onboardingKeycapChromeStyle(
                        isDark: isDark,
                        highContrast: false,
                        reduceTransparency: reduceTransparency,
                        lit: lit
                    )
                    let highContrast = OnboardingGeometry.onboardingKeycapChromeStyle(
                        isDark: isDark,
                        highContrast: true,
                        reduceTransparency: reduceTransparency,
                        lit: lit
                    )
                    let context = "isDark=\(isDark) rt=\(reduceTransparency) lit=\(lit)"

                    XCTAssertGreaterThan(
                        highContrast.borderWidth,
                        standard.borderWidth,
                        "HC keycap borderWidth must be strictly stronger than Standard (\(context))"
                    )
                    XCTAssertGreaterThan(
                        highContrast.borderOpacity,
                        standard.borderOpacity,
                        "HC keycap borderOpacity must be strictly stronger than Standard (\(context))"
                    )
                    XCTAssertGreaterThanOrEqual(
                        highContrast.foregroundOpacity,
                        standard.foregroundOpacity,
                        context
                    )
                }
            }
        }
    }

    // MARK: - OnboardingDemoChromeStyle (8-case matrix)

    func test_onboardingDemoChromeStyle_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = OnboardingGeometry.onboardingDemoChromeStyle(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let context = "isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency)"

                    XCTAssertEqual(
                        style.elevatesSecondaryInkToPrimary,
                        highContrast,
                        "Secondary ink elevation must mirror highContrast (\(context))"
                    )

                    if reduceTransparency {
                        XCTAssertTrue(style.usesOpaqueDisc, "RT demo disc must be opaque (\(context))")
                        XCTAssertGreaterThanOrEqual(style.discFillOpacity, 0.96, context)
                        XCTAssertLessThanOrEqual(style.discFillOpacity, 1.0, context)
                        XCTAssertEqual(
                            style.discStrokeWidth,
                            highContrast ? 1.5 : 1.0,
                            accuracy: cgAccuracy,
                            context
                        )
                        XCTAssertFalse(
                            style.allowsCenterHaloBlur,
                            "RT demo must disable Gaussian center halo blur (\(context))"
                        )
                        XCTAssertGreaterThanOrEqual(
                            style.inactiveBeatFillOpacity,
                            0.96,
                            "RT inactive beat must be opaque (\(context))"
                        )
                        XCTAssertLessThanOrEqual(style.inactiveBeatFillOpacity, 1.0, context)
                        XCTAssertEqual(
                            style.inactiveBeatBorderWidth,
                            highContrast ? 1.5 : 1.0,
                            accuracy: cgAccuracy,
                            context
                        )
                        XCTAssertGreaterThanOrEqual(style.inactiveBeatBorderOpacity, 0.26, context)
                    } else {
                        XCTAssertFalse(
                            style.usesOpaqueDisc,
                            "Standard transparency mode must keep translucent demo disc (\(context))"
                        )
                        XCTAssertTrue(
                            style.allowsCenterHaloBlur,
                            "Standard transparency mode must preserve center halo blur (\(context))"
                        )
                        if !highContrast {
                            XCTAssertEqual(style.discFillOpacity, 0.08, accuracy: accuracy, context)
                            XCTAssertEqual(style.discStrokeOpacity, 0.22, accuracy: accuracy, context)
                            XCTAssertEqual(style.discStrokeWidth, 0.8, accuracy: cgAccuracy, context)
                            XCTAssertEqual(style.inactiveBeatFillOpacity, 0.10, accuracy: accuracy, context)
                            XCTAssertEqual(style.inactiveBeatBorderWidth, 0.0, accuracy: cgAccuracy, context)
                            XCTAssertEqual(style.inactiveBeatBorderOpacity, 0.0, accuracy: accuracy, context)
                        } else {
                            XCTAssertEqual(style.discStrokeWidth, 1.25, accuracy: cgAccuracy, context)
                            XCTAssertEqual(style.inactiveBeatBorderWidth, 1.25, accuracy: cgAccuracy, context)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_onboardingDemoChromeStyle_highContrastStrictlyStrengthensBorders() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = OnboardingGeometry.onboardingDemoChromeStyle(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = OnboardingGeometry.onboardingDemoChromeStyle(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                let context = "isDark=\(isDark) rt=\(reduceTransparency)"

                XCTAssertGreaterThan(
                    highContrast.discStrokeWidth,
                    standard.discStrokeWidth,
                    "HC discStrokeWidth must exceed Standard (\(context))"
                )
                XCTAssertGreaterThan(
                    highContrast.discStrokeOpacity,
                    standard.discStrokeOpacity,
                    "HC discStrokeOpacity must exceed Standard (\(context))"
                )
                XCTAssertGreaterThan(
                    highContrast.inactiveBeatBorderWidth,
                    standard.inactiveBeatBorderWidth,
                    "HC inactiveBeatBorderWidth must exceed Standard (\(context))"
                )
                XCTAssertGreaterThan(
                    highContrast.inactiveBeatBorderOpacity,
                    standard.inactiveBeatBorderOpacity,
                    "HC inactiveBeatBorderOpacity must exceed Standard (\(context))"
                )
                if reduceTransparency {
                    XCTAssertGreaterThanOrEqual(highContrast.discFillOpacity, standard.discFillOpacity, context)
                    XCTAssertGreaterThanOrEqual(highContrast.inactiveBeatFillOpacity, standard.inactiveBeatFillOpacity, context)
                }
            }
        }
    }
}
