import XCTest
@testable import HaloUI

final class AppReduceTransparencyChromeTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    // MARK: - OnboardingGeometry.onboardingBackdropStyle

    func test_onboardingBackdropStyle_exhaustive4CaseMatrix() {
        let standardDark = OnboardingGeometry.onboardingBackdropStyle(
            isDark: true,
            reduceTransparency: false
        )
        XCTAssertFalse(standardDark.usesOpaqueScrim)
        XCTAssertEqual(standardDark.scrimOpacity, 0.70, accuracy: accuracy)
        XCTAssertTrue(standardDark.rendersBlurBlobs)

        let standardLight = OnboardingGeometry.onboardingBackdropStyle(
            isDark: false,
            reduceTransparency: false
        )
        XCTAssertFalse(standardLight.usesOpaqueScrim)
        XCTAssertEqual(standardLight.scrimOpacity, 0.42, accuracy: accuracy)
        XCTAssertTrue(standardLight.rendersBlurBlobs)

        for isDark in [true, false] {
            let reduced = OnboardingGeometry.onboardingBackdropStyle(
                isDark: isDark,
                reduceTransparency: true
            )
            XCTAssertTrue(
                reduced.usesOpaqueScrim,
                "Reduce Transparency backdrop must use opaque scrim (isDark=\(isDark))"
            )
            XCTAssertEqual(reduced.scrimOpacity, 1.0, accuracy: accuracy)
            XCTAssertFalse(
                reduced.rendersBlurBlobs,
                "Reduce Transparency backdrop must skip Gaussian blur blobs (isDark=\(isDark))"
            )
        }
    }

    // MARK: - OnboardingGeometry.onboardingCardStyle

    func test_onboardingCardStyle_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = OnboardingGeometry.onboardingCardStyle(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )

                    if reduceTransparency {
                        XCTAssertFalse(
                            style.usesVisualEffect,
                            "Reduce Transparency card must skip NSVisualEffectView (isDark=\(isDark), hc=\(highContrast))"
                        )
                        XCTAssertEqual(
                            style.backingOpacity,
                            isDark ? 0.98 : 0.99,
                            accuracy: accuracy
                        )
                        XCTAssertFalse(
                            style.showsMeniscus,
                            "Reduce Transparency card must omit translucent meniscus highlight"
                        )
                        XCTAssertEqual(
                            style.borderWidth,
                            highContrast ? 1.5 : 1.25,
                            accuracy: cgAccuracy
                        )
                    } else {
                        XCTAssertTrue(
                            style.usesVisualEffect,
                            "Standard card must retain VisualEffectBackground (isDark=\(isDark), hc=\(highContrast))"
                        )
                        let expectedBacking = highContrast
                            ? (isDark ? 0.84 : 0.94)
                            : (isDark ? 0.46 : 0.76)
                        XCTAssertEqual(style.backingOpacity, expectedBacking, accuracy: accuracy)
                        XCTAssertEqual(style.showsMeniscus, !highContrast)
                        XCTAssertEqual(
                            style.borderWidth,
                            highContrast ? 1.5 : 0.9,
                            accuracy: cgAccuracy
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_onboardingCardStyle_reduceTransparencyStrictlyIncreasesBackingOpacity() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let translucent = OnboardingGeometry.onboardingCardStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = OnboardingGeometry.onboardingCardStyle(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                XCTAssertGreaterThan(opaque.backingOpacity, translucent.backingOpacity)
                XCTAssertGreaterThanOrEqual(opaque.borderWidth, translucent.borderWidth)
            }
        }
    }

    // MARK: - OnboardingGeometry.appGlassSurfaceStyle

    func test_appGlassSurfaceStyle_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = OnboardingGeometry.appGlassSurfaceStyle(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )

                    if reduceTransparency {
                        XCTAssertFalse(
                            style.usesTranslucentGlass,
                            "Reduce Transparency secondary chrome must skip translucent glass (isDark=\(isDark), hc=\(highContrast))"
                        )
                        XCTAssertEqual(
                            style.opaqueBackingOpacity,
                            isDark ? 0.96 : 0.98,
                            accuracy: accuracy
                        )
                        XCTAssertEqual(
                            style.borderWidth,
                            highContrast ? 1.5 : 1.0,
                            accuracy: cgAccuracy
                        )
                    } else {
                        XCTAssertTrue(
                            style.usesTranslucentGlass,
                            "Default secondary chrome must preserve translucent glass (isDark=\(isDark), hc=\(highContrast))"
                        )
                        XCTAssertEqual(style.opaqueBackingOpacity, 0.0, accuracy: accuracy)
                        XCTAssertEqual(
                            style.borderWidth,
                            highContrast ? 1.25 : 0.75,
                            accuracy: cgAccuracy
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_appGlassSurfaceStyle_highContrastStrengthensBorderInBothTransparencyModes() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = OnboardingGeometry.appGlassSurfaceStyle(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = OnboardingGeometry.appGlassSurfaceStyle(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                XCTAssertGreaterThan(highContrast.borderWidth, standard.borderWidth)
                XCTAssertEqual(highContrast.usesTranslucentGlass, standard.usesTranslucentGlass)
                XCTAssertEqual(
                    highContrast.opaqueBackingOpacity,
                    standard.opaqueBackingOpacity,
                    accuracy: accuracy
                )
            }
        }
    }
}
