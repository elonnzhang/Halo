import XCTest
@testable import HaloUI

final class ActionsChromePolicyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_standardModePreservesExistingVisualTokensInLightAndDark() {
        for isDark in [false, true] {
            let style = ActionsChromePolicy.style(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )

            XCTAssertEqual(style.opaqueBaseWhite, isDark ? 0.16 : 1.0, accuracy: accuracy)

            XCTAssertFalse(style.cardUsesOpaqueSurface)
            XCTAssertEqual(style.cardBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(style.cardBorderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)

            XCTAssertFalse(style.scriptEditorUsesOpaqueBackground)
            XCTAssertEqual(style.scriptEditorBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.scriptEditorBorderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)

            XCTAssertFalse(style.symbolTileUsesOpaqueBase)
            XCTAssertEqual(style.symbolTileBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(style.symbolTileSelectedBorderWidth, 1.25, accuracy: cgAccuracy)
            XCTAssertEqual(style.symbolTileSelectedOverlayOpacity, 0.14, accuracy: accuracy)
            XCTAssertEqual(style.symbolTileBorderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)
            XCTAssertEqual(style.symbolTileSelectedBorderOpacity, 0.55, accuracy: accuracy)

            XCTAssertFalse(style.testStatusPillUsesOpaqueBase)
            XCTAssertEqual(style.testStatusPillOverlayOpacity, 0.12, accuracy: accuracy)
            XCTAssertEqual(style.testStatusPillBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.testStatusPillBorderOpacity, 0.0, accuracy: accuracy)

            XCTAssertEqual(style.chipPreviewRingWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(style.chipPreviewRingOpacity, 0.35, accuracy: accuracy)
        }
    }

    func test_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = ActionsChromePolicy.style(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )

                    let expectedBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
                    XCTAssertEqual(style.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy)

                    // Opaque backing flags track Reduce Transparency across every state.
                    XCTAssertEqual(style.cardUsesOpaqueSurface, reduceTransparency)
                    XCTAssertEqual(style.scriptEditorUsesOpaqueBackground, reduceTransparency)
                    XCTAssertEqual(style.symbolTileUsesOpaqueBase, reduceTransparency)
                    XCTAssertEqual(style.testStatusPillUsesOpaqueBase, reduceTransparency)

                    // Selected symbol tile always has a thicker border than unselected.
                    XCTAssertGreaterThan(style.symbolTileSelectedBorderWidth, style.symbolTileBorderWidth)

                    if reduceTransparency {
                        XCTAssertGreaterThanOrEqual(style.cardBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.scriptEditorBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.symbolTileBorderWidth, 1.0)
                        XCTAssertGreaterThanOrEqual(style.symbolTileSelectedBorderWidth, 1.5)
                        XCTAssertGreaterThanOrEqual(style.testStatusPillBorderWidth, 1.0)
                        XCTAssertGreaterThan(style.testStatusPillBorderOpacity, 0.0)
                        XCTAssertGreaterThanOrEqual(style.chipPreviewRingWidth, 1.25)
                        XCTAssertGreaterThanOrEqual(style.chipPreviewRingOpacity, 0.60)
                    }

                    if highContrast {
                        XCTAssertGreaterThanOrEqual(style.cardBorderWidth, 1.25)
                        XCTAssertGreaterThanOrEqual(style.scriptEditorBorderWidth, 1.5)
                        XCTAssertGreaterThanOrEqual(style.symbolTileBorderWidth, 1.25)
                        XCTAssertGreaterThanOrEqual(style.symbolTileSelectedBorderWidth, 1.75)
                        XCTAssertGreaterThanOrEqual(style.testStatusPillBorderWidth, 1.25)
                        XCTAssertGreaterThanOrEqual(style.chipPreviewRingWidth, 1.5)
                    }

                    // All opacities stay within valid [0, 1] bounds.
                    XCTAssertTrue((0.0...1.0).contains(style.opaqueBaseWhite))
                    XCTAssertTrue((0.0...1.0).contains(style.cardBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.scriptEditorBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.symbolTileSelectedOverlayOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.symbolTileBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.symbolTileSelectedBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.testStatusPillOverlayOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.testStatusPillBorderOpacity))
                    XCTAssertTrue((0.0...1.0).contains(style.chipPreviewRingOpacity))
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_highContrastStrictlyStrengthensContrastAndBordersOverStandard() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = ActionsChromePolicy.style(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = ActionsChromePolicy.style(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )

                XCTAssertGreaterThan(highContrast.cardBorderWidth, standard.cardBorderWidth)
                XCTAssertGreaterThan(highContrast.cardBorderOpacity, standard.cardBorderOpacity)

                XCTAssertGreaterThan(highContrast.scriptEditorBorderWidth, standard.scriptEditorBorderWidth)
                XCTAssertGreaterThan(highContrast.scriptEditorBorderOpacity, standard.scriptEditorBorderOpacity)

                XCTAssertGreaterThan(highContrast.symbolTileBorderWidth, standard.symbolTileBorderWidth)
                XCTAssertGreaterThan(highContrast.symbolTileSelectedBorderWidth, standard.symbolTileSelectedBorderWidth)
                XCTAssertGreaterThan(highContrast.symbolTileBorderOpacity, standard.symbolTileBorderOpacity)
                XCTAssertGreaterThan(highContrast.symbolTileSelectedBorderOpacity, standard.symbolTileSelectedBorderOpacity)
                XCTAssertGreaterThan(highContrast.symbolTileSelectedOverlayOpacity, standard.symbolTileSelectedOverlayOpacity)

                XCTAssertGreaterThan(highContrast.testStatusPillBorderWidth, standard.testStatusPillBorderWidth)
                XCTAssertGreaterThan(highContrast.testStatusPillBorderOpacity, standard.testStatusPillBorderOpacity)
                XCTAssertGreaterThan(highContrast.testStatusPillOverlayOpacity, standard.testStatusPillOverlayOpacity)

                XCTAssertGreaterThan(highContrast.chipPreviewRingWidth, standard.chipPreviewRingWidth)
                XCTAssertGreaterThan(highContrast.chipPreviewRingOpacity, standard.chipPreviewRingOpacity)
            }
        }
    }

    func test_reduceTransparencyStrengthensSurfacesAndBordersOverTranslucent() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let translucent = ActionsChromePolicy.style(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = ActionsChromePolicy.style(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )

                XCTAssertGreaterThan(opaque.cardBorderWidth, translucent.cardBorderWidth)
                XCTAssertGreaterThan(opaque.cardBorderOpacity, translucent.cardBorderOpacity)

                XCTAssertGreaterThanOrEqual(opaque.scriptEditorBorderWidth, translucent.scriptEditorBorderWidth)
                XCTAssertGreaterThan(opaque.scriptEditorBorderOpacity, translucent.scriptEditorBorderOpacity)

                XCTAssertGreaterThan(opaque.symbolTileBorderWidth, translucent.symbolTileBorderWidth)
                XCTAssertGreaterThan(opaque.symbolTileSelectedBorderWidth, translucent.symbolTileSelectedBorderWidth)
                XCTAssertGreaterThan(opaque.symbolTileBorderOpacity, translucent.symbolTileBorderOpacity)
                XCTAssertGreaterThan(opaque.symbolTileSelectedBorderOpacity, translucent.symbolTileSelectedBorderOpacity)

                XCTAssertGreaterThan(opaque.testStatusPillBorderWidth, translucent.testStatusPillBorderWidth)
                XCTAssertGreaterThan(opaque.testStatusPillBorderOpacity, translucent.testStatusPillBorderOpacity)

                XCTAssertGreaterThan(opaque.chipPreviewRingWidth, translucent.chipPreviewRingWidth)
                XCTAssertGreaterThan(opaque.chipPreviewRingOpacity, translucent.chipPreviewRingOpacity)
            }
        }
    }
}
