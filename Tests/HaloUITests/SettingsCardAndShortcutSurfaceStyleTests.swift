import XCTest
@testable import HaloUI

final class SettingsCardAndShortcutSurfaceStyleTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    // MARK: - SettingsCardSurfaceStyle (16-combination matrix)

    func test_settingsCardSurfaceStyle_exhaustive16CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    for hasTint in [false, true] {
                        casesChecked += 1
                        let style = SettingsCardSurfaceStyle.resolve(
                            isDark: isDark,
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency,
                            hasTint: hasTint
                        )
                        let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency), tint=\(hasTint))"

                        let expectedWhite = isDark ? (highContrast ? 0.13 : 0.16) : 1.0
                        XCTAssertEqual(style.opaqueFillWhite, expectedWhite, accuracy: accuracy, ctx)

                        if !reduceTransparency {
                            XCTAssertFalse(style.usesOpaqueBase, "Standard/HC translucent card must stay translucent \(ctx)")
                            XCTAssertEqual(style.opaqueFillOpacity, 0.0, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.tintOverlayOpacity, hasTint ? 0.09 : 0.0, accuracy: accuracy, ctx)
                            XCTAssertEqual(
                                style.borderWidth,
                                highContrast ? 1.25 : (hasTint ? 1.0 : 0.75),
                                accuracy: cgAccuracy,
                                ctx
                            )
                            XCTAssertEqual(
                                style.borderOpacity,
                                isDark ? (highContrast ? 0.48 : 0.12) : (highContrast ? 0.42 : 0.085),
                                accuracy: accuracy,
                                ctx
                            )
                            XCTAssertEqual(
                                style.tintBorderOpacity,
                                highContrast ? 0.55 : 0.22,
                                accuracy: accuracy,
                                ctx
                            )
                        } else {
                            XCTAssertTrue(style.usesOpaqueBase, "Reduce Transparency card must use opaque base \(ctx)")
                            XCTAssertEqual(style.opaqueFillOpacity, 1.0, accuracy: accuracy, ctx)
                            let expectedTintOverlay: Double = hasTint
                                ? (isDark ? (highContrast ? 0.20 : 0.14) : (highContrast ? 0.14 : 0.10))
                                : 0.0
                            XCTAssertEqual(style.tintOverlayOpacity, expectedTintOverlay, accuracy: accuracy, ctx)
                            XCTAssertEqual(style.borderWidth, highContrast ? 1.5 : 1.0, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(
                                style.borderOpacity,
                                isDark ? (highContrast ? 0.56 : 0.24) : (highContrast ? 0.48 : 0.18),
                                accuracy: accuracy,
                                ctx
                            )
                            XCTAssertEqual(
                                style.tintBorderOpacity,
                                highContrast ? 0.75 : 0.42,
                                accuracy: accuracy,
                                ctx
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }

    func test_settingsCardSurfaceStyle_highContrastMonotonicity() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                for hasTint in [false, true] {
                    let std = SettingsCardSurfaceStyle.resolve(
                        isDark: isDark,
                        highContrast: false,
                        reduceTransparency: reduceTransparency,
                        hasTint: hasTint
                    )
                    let hc = SettingsCardSurfaceStyle.resolve(
                        isDark: isDark,
                        highContrast: true,
                        reduceTransparency: reduceTransparency,
                        hasTint: hasTint
                    )
                    XCTAssertEqual(hc.usesOpaqueBase, std.usesOpaqueBase)
                    XCTAssertGreaterThan(hc.borderWidth, std.borderWidth)
                    XCTAssertGreaterThan(hc.borderOpacity, std.borderOpacity)
                    XCTAssertGreaterThan(hc.tintBorderOpacity, std.tintBorderOpacity)
                    if reduceTransparency && hasTint {
                        XCTAssertGreaterThan(hc.tintOverlayOpacity, std.tintOverlayOpacity)
                    }
                }
            }
        }
    }

    func test_settingsCardSurfaceStyle_reduceTransparencyMatchesAppGlassBorderParity() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let glassStyle = OnboardingGeometry.appGlassSurfaceStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                for hasTint in [false, true] {
                    let cardStyle = SettingsCardSurfaceStyle.resolve(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: true,
                        hasTint: hasTint
                    )
                    XCTAssertEqual(cardStyle.usesOpaqueBase, !glassStyle.usesTranslucentGlass)
                    XCTAssertEqual(cardStyle.borderWidth, glassStyle.borderWidth, accuracy: cgAccuracy)
                    XCTAssertGreaterThanOrEqual(cardStyle.opaqueFillOpacity, glassStyle.opaqueBackingOpacity)
                }
            }
        }
    }

    func test_settingsCardSurfaceStyle_standardModeZeroRegression() {
        for isDark in [false, true] {
            let untinted = SettingsCardSurfaceStyle.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false,
                hasTint: false
            )
            XCTAssertFalse(untinted.usesOpaqueBase)
            XCTAssertEqual(untinted.opaqueFillOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(untinted.tintOverlayOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(untinted.borderWidth, 0.75, accuracy: cgAccuracy)

            let tinted = SettingsCardSurfaceStyle.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false,
                hasTint: true
            )
            XCTAssertFalse(tinted.usesOpaqueBase)
            XCTAssertEqual(tinted.opaqueFillOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(tinted.tintOverlayOpacity, 0.09, accuracy: accuracy)
            XCTAssertEqual(tinted.borderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(tinted.tintBorderOpacity, 0.22, accuracy: accuracy)
        }
    }

    // MARK: - SettingsStaticKeycapStyle (8-combination matrix)

    func test_settingsStaticKeycapStyle_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = SettingsStaticKeycapStyle.resolve(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    let expectedWhite = isDark ? (highContrast ? 0.12 : 0.18) : 1.0
                    XCTAssertEqual(style.opaqueFillWhite, expectedWhite, accuracy: accuracy, ctx)

                    if !reduceTransparency {
                        XCTAssertFalse(style.usesOpaqueBase, ctx)
                        XCTAssertEqual(style.opaqueFillOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderWidth, highContrast ? 1.25 : 0.75, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(
                            style.borderOpacity,
                            isDark ? (highContrast ? 0.60 : 0.12) : (highContrast ? 0.48 : 0.085),
                            accuracy: accuracy,
                            ctx
                        )
                    } else {
                        XCTAssertTrue(style.usesOpaqueBase, ctx)
                        let expectedOpacity = highContrast ? 1.0 : (isDark ? 0.96 : 0.98)
                        XCTAssertEqual(style.opaqueFillOpacity, expectedOpacity, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderWidth, highContrast ? 1.5 : 1.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(
                            style.borderOpacity,
                            isDark ? (highContrast ? 0.68 : 0.30) : (highContrast ? 0.55 : 0.22),
                            accuracy: accuracy,
                            ctx
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_settingsStaticKeycapStyle_highContrastMonotonicityAndAppGlassParity() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let std = SettingsStaticKeycapStyle.resolve(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let hc = SettingsStaticKeycapStyle.resolve(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                XCTAssertGreaterThan(hc.borderWidth, std.borderWidth)
                XCTAssertGreaterThan(hc.borderOpacity, std.borderOpacity)
                XCTAssertEqual(hc.usesOpaqueBase, std.usesOpaqueBase)
                if reduceTransparency {
                    XCTAssertGreaterThan(hc.opaqueFillOpacity, std.opaqueFillOpacity)
                }
            }

            // Parity with OnboardingGeometry.appGlassSurfaceStyle (used by live KeyCapChip)
            for highContrast in [false, true] {
                let glassStyle = OnboardingGeometry.appGlassSurfaceStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                let keycapStyle = SettingsStaticKeycapStyle.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                XCTAssertEqual(keycapStyle.usesOpaqueBase, !glassStyle.usesTranslucentGlass)
                XCTAssertEqual(keycapStyle.borderWidth, glassStyle.borderWidth, accuracy: cgAccuracy)
                if highContrast {
                    XCTAssertEqual(keycapStyle.opaqueFillOpacity, 1.0, accuracy: accuracy)
                } else {
                    XCTAssertEqual(
                        keycapStyle.opaqueFillOpacity,
                        glassStyle.opaqueBackingOpacity,
                        accuracy: accuracy
                    )
                }
            }
        }
    }

    func test_settingsStaticKeycapStyle_standardModeZeroRegression() {
        for isDark in [false, true] {
            let std = SettingsStaticKeycapStyle.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )
            XCTAssertFalse(std.usesOpaqueBase)
            XCTAssertEqual(std.opaqueFillOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(std.borderWidth, 0.75, accuracy: cgAccuracy)
        }
    }
}
