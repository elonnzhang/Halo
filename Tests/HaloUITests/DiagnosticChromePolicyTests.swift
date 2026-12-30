import XCTest
@testable import HaloUI

final class DiagnosticChromePolicyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_standardModePreservesExistingVisualTokensInLightAndDark() {
        for isDark in [false, true] {
            let style = DiagnosticChromePolicy.style(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )

            XCTAssertEqual(style.opaqueBaseWhite, isDark ? 0.16 : 1.0, accuracy: accuracy)
            XCTAssertEqual(style.logCanvasOpacity, 0.55, accuracy: accuracy)

            XCTAssertFalse(style.searchFieldUsesOpaqueControlBackground)
            XCTAssertEqual(style.searchFieldBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(style.searchFieldBorderOpacity, 0.09, accuracy: accuracy)

            XCTAssertFalse(style.neutralCapsuleUsesOpaqueBase)
            XCTAssertEqual(style.neutralCapsuleFillOpacity, 0.08, accuracy: accuracy)
            XCTAssertEqual(style.neutralCapsuleBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.neutralCapsuleBorderOpacity, 0.0, accuracy: accuracy)

            XCTAssertFalse(style.tintedBadgeUsesOpaqueBase)
            XCTAssertEqual(style.tintedBadgeBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.tintedBadgeBorderOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(style.tintedBadgeOverlayOpacity, 0.14, accuracy: accuracy)

            XCTAssertFalse(style.errorRowUsesOpaqueBase)
            XCTAssertEqual(style.errorRowTintOpacity, 0.08, accuracy: accuracy)
            XCTAssertEqual(style.errorRowBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.errorRowBorderOpacity, 0.0, accuracy: accuracy)

            XCTAssertEqual(style.activationTrackOpacity, 0.08, accuracy: accuracy)
            XCTAssertEqual(style.activationTrackBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.activationTrackBorderOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(style.activationBarOpacity, 0.75, accuracy: accuracy)
        }
    }

    func test_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = DiagnosticChromePolicy.style(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )

                    let expectedBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
                    XCTAssertEqual(style.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy)

                    // Reduce Transparency invariants across all dark/HC states.
                    XCTAssertEqual(style.logCanvasOpacity, reduceTransparency ? 1.0 : 0.55, accuracy: accuracy)
                    XCTAssertEqual(style.searchFieldUsesOpaqueControlBackground, reduceTransparency)
                    XCTAssertEqual(style.neutralCapsuleUsesOpaqueBase, reduceTransparency)
                    XCTAssertEqual(style.tintedBadgeUsesOpaqueBase, reduceTransparency)
                    XCTAssertEqual(style.errorRowUsesOpaqueBase, reduceTransparency)

                    if reduceTransparency {
                        XCTAssertGreaterThanOrEqual(style.searchFieldBorderWidth, 1.0)
                        XCTAssertGreaterThan(style.searchFieldBorderOpacity, 0.2)
                        XCTAssertGreaterThanOrEqual(style.neutralCapsuleBorderWidth, 1.0)
                        XCTAssertGreaterThan(style.neutralCapsuleBorderOpacity, 0.0)
                        XCTAssertGreaterThanOrEqual(style.tintedBadgeBorderWidth, 1.0)
                        XCTAssertGreaterThan(style.tintedBadgeBorderOpacity, 0.0)
                        XCTAssertGreaterThan(style.errorRowBorderWidth, 0.0)
                        XCTAssertGreaterThan(style.errorRowBorderOpacity, 0.0)
                        XCTAssertGreaterThan(style.activationTrackBorderWidth, 0.0)
                        XCTAssertGreaterThan(style.activationTrackBorderOpacity, 0.0)
                        XCTAssertGreaterThanOrEqual(style.activationBarOpacity, 0.95)
                    }

                    if highContrast {
                        XCTAssertGreaterThanOrEqual(style.searchFieldBorderWidth, 1.25)
                        XCTAssertGreaterThanOrEqual(style.neutralCapsuleBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.tintedBadgeBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.errorRowBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.activationTrackBorderWidth, 0.75)
                        XCTAssertEqual(style.activationBarOpacity, 1.0, accuracy: accuracy)
                    }

                    // All opacities stay within valid [0, 1] bounds.
                    XCTAssertTrue((0.0...1.0).contains(style.opaqueBaseWhite))
                    XCTAssertTrue((0.0...1.0).contains(style.logCanvasOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.searchFieldBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.neutralCapsuleFillOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.neutralCapsuleBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.tintedBadgeBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.tintedBadgeOverlayOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.errorRowTintOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.errorRowBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.activationTrackOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.activationTrackBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.activationBarOpacity))
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_reduceTransparencyOnlyExactCalibration() {
        let darkRT = DiagnosticChromePolicy.style(isDark: true, highContrast: false, reduceTransparency: true)
        XCTAssertEqual(darkRT.logCanvasOpacity, 1.0, accuracy: accuracy)
        XCTAssertEqual(darkRT.searchFieldBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(darkRT.searchFieldBorderOpacity, 0.30, accuracy: accuracy)
        XCTAssertEqual(darkRT.neutralCapsuleBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(darkRT.tintedBadgeBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(darkRT.errorRowBorderWidth, 0.75, accuracy: cgAccuracy)
        XCTAssertEqual(darkRT.activationTrackOpacity, 0.20, accuracy: accuracy)
        XCTAssertEqual(darkRT.activationTrackBorderWidth, 0.5, accuracy: cgAccuracy)
        XCTAssertEqual(darkRT.activationBarOpacity, 0.95, accuracy: accuracy)

        let lightRT = DiagnosticChromePolicy.style(isDark: false, highContrast: false, reduceTransparency: true)
        XCTAssertEqual(lightRT.logCanvasOpacity, 1.0, accuracy: accuracy)
        XCTAssertEqual(lightRT.searchFieldBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(lightRT.searchFieldBorderOpacity, 0.26, accuracy: accuracy)
        XCTAssertEqual(lightRT.neutralCapsuleBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(lightRT.tintedBadgeBorderWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(lightRT.errorRowBorderWidth, 0.75, accuracy: cgAccuracy)
        XCTAssertEqual(lightRT.activationTrackOpacity, 0.20, accuracy: accuracy)
        XCTAssertEqual(lightRT.activationTrackBorderWidth, 0.5, accuracy: cgAccuracy)
        XCTAssertEqual(lightRT.activationBarOpacity, 0.95, accuracy: accuracy)
    }

    func test_highContrastStrictlyStrengthensBorderWidthAndOpacityOverStandard() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = DiagnosticChromePolicy.style(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = DiagnosticChromePolicy.style(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )

                XCTAssertGreaterThan(highContrast.searchFieldBorderWidth, standard.searchFieldBorderWidth)
                XCTAssertGreaterThan(highContrast.searchFieldBorderOpacity, standard.searchFieldBorderOpacity)

                XCTAssertGreaterThan(highContrast.neutralCapsuleBorderWidth, standard.neutralCapsuleBorderWidth)
                XCTAssertGreaterThan(highContrast.neutralCapsuleBorderOpacity, standard.neutralCapsuleBorderOpacity)

                XCTAssertGreaterThan(highContrast.tintedBadgeBorderWidth, standard.tintedBadgeBorderWidth)
                XCTAssertGreaterThan(highContrast.tintedBadgeBorderOpacity, standard.tintedBadgeBorderOpacity)

                XCTAssertGreaterThan(highContrast.errorRowBorderWidth, standard.errorRowBorderWidth)
                XCTAssertGreaterThan(highContrast.errorRowBorderOpacity, standard.errorRowBorderOpacity)

                XCTAssertGreaterThan(highContrast.activationTrackOpacity, standard.activationTrackOpacity)
                XCTAssertGreaterThan(highContrast.activationTrackBorderWidth, standard.activationTrackBorderWidth)
                XCTAssertGreaterThan(highContrast.activationTrackBorderOpacity, standard.activationTrackBorderOpacity)
                XCTAssertGreaterThan(highContrast.activationBarOpacity, standard.activationBarOpacity)
            }
        }
    }

    func test_reduceTransparencyStrengthensSurfacesAndBordersOverTranslucent() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let translucent = DiagnosticChromePolicy.style(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = DiagnosticChromePolicy.style(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )

                XCTAssertGreaterThan(opaque.logCanvasOpacity, translucent.logCanvasOpacity)
                XCTAssertGreaterThan(opaque.searchFieldBorderWidth, translucent.searchFieldBorderWidth)
                XCTAssertGreaterThan(opaque.searchFieldBorderOpacity, translucent.searchFieldBorderOpacity)
                XCTAssertGreaterThan(opaque.neutralCapsuleBorderWidth, translucent.neutralCapsuleBorderWidth)
                XCTAssertGreaterThan(opaque.neutralCapsuleBorderOpacity, translucent.neutralCapsuleBorderOpacity)
                XCTAssertGreaterThan(opaque.tintedBadgeBorderWidth, translucent.tintedBadgeBorderWidth)
                XCTAssertGreaterThan(opaque.tintedBadgeBorderOpacity, translucent.tintedBadgeBorderOpacity)
                XCTAssertGreaterThan(opaque.errorRowBorderWidth, translucent.errorRowBorderWidth)
                XCTAssertGreaterThan(opaque.errorRowBorderOpacity, translucent.errorRowBorderOpacity)
                XCTAssertGreaterThan(opaque.activationTrackOpacity, translucent.activationTrackOpacity)
                XCTAssertGreaterThan(opaque.activationTrackBorderWidth, translucent.activationTrackBorderWidth)
                XCTAssertGreaterThanOrEqual(opaque.activationBarOpacity, translucent.activationBarOpacity)
            }
        }
    }
}
