import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave174StudioFullscreenReduceTransparencyTests: XCTestCase {

    // MARK: - 1. Exhaustive 4-quadrant (highContrast × reduceTransparency) matrix

    func test_fullscreenButtonChromeStyle_exhaustive4ModeMatrix() {
        let standard = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: false,
            reduceTransparency: false
        )
        let highContrast = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: true,
            reduceTransparency: false
        )
        let rtStandard = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: false,
            reduceTransparency: true
        )
        let rtHighContrast = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: true,
            reduceTransparency: true
        )

        // Default-argument parity with explicit reduceTransparency: false.
        XCTAssertEqual(StudioWidgets.fullscreenButtonChromeStyle(highContrast: false), standard)
        XCTAssertEqual(StudioWidgets.fullscreenButtonChromeStyle(highContrast: true), highContrast)

        // Non-RT Standard: bit-identical existing values.
        XCTAssertTrue(standard.usesTranslucentMaterial)
        XCTAssertEqual(standard.opaqueFillWhite, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.glassFillOpacity, 0.26, accuracy: 0.0001)
        XCTAssertEqual(standard.fallbackFillOpacity, 0.56, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.32, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.9, accuracy: 0.0001)
        XCTAssertEqual(standard.shadowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertTrue(standard.isInteractiveGlass)

        // Non-RT High Contrast: bit-identical existing values.
        XCTAssertTrue(highContrast.usesTranslucentMaterial)
        XCTAssertEqual(highContrast.opaqueFillWhite, 0.0, accuracy: 0.0001)
        XCTAssertEqual(highContrast.glassFillOpacity, 0.78, accuracy: 0.0001)
        XCTAssertEqual(highContrast.fallbackFillOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(highContrast.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(highContrast.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(highContrast.shadowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertTrue(highContrast.isInteractiveGlass)

        // Reduce Transparency Standard: opaque backing, no shadow ring, no interactive glass.
        XCTAssertFalse(rtStandard.usesTranslucentMaterial)
        XCTAssertEqual(rtStandard.opaqueFillWhite, 0.12, accuracy: 0.0001)
        XCTAssertEqual(rtStandard.glassFillOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtStandard.fallbackFillOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtStandard.borderOpacity, 0.45, accuracy: 0.0001)
        XCTAssertEqual(rtStandard.borderWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtStandard.shadowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertFalse(rtStandard.isInteractiveGlass)

        // Reduce Transparency + High Contrast: darker opaque plate, stronger rim border, no shadow ring.
        XCTAssertFalse(rtHighContrast.usesTranslucentMaterial)
        XCTAssertEqual(rtHighContrast.opaqueFillWhite, 0.06, accuracy: 0.0001)
        XCTAssertEqual(rtHighContrast.glassFillOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHighContrast.fallbackFillOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHighContrast.borderOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(rtHighContrast.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(rtHighContrast.shadowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertFalse(rtHighContrast.isInteractiveGlass)

        // Monotonic border strengthening across accessibility modes.
        XCTAssertGreaterThan(rtStandard.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThan(rtStandard.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(rtHighContrast.borderOpacity, rtStandard.borderOpacity)
        XCTAssertGreaterThan(rtHighContrast.borderWidth, rtStandard.borderWidth)
        XCTAssertGreaterThan(rtHighContrast.borderOpacity, highContrast.borderOpacity)
        XCTAssertGreaterThanOrEqual(rtHighContrast.borderWidth, highContrast.borderWidth)
    }

    // MARK: - 2. White icon on Reduce Transparency opaque fill meets WCAG AAA (>= 7.0:1)

    func test_fullscreenButtonChromeStyle_reduceTransparencyIconMeetsWCAGAAA() {
        let whiteLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)

        let rtStandard = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: false,
            reduceTransparency: true
        )
        let rtHighContrast = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: true,
            reduceTransparency: true
        )

        let stdBgLum = IdentityColor.relativeLuminance(
            srgbR: rtStandard.opaqueFillWhite,
            srgbG: rtStandard.opaqueFillWhite,
            srgbB: rtStandard.opaqueFillWhite
        )
        let hcBgLum = IdentityColor.relativeLuminance(
            srgbR: rtHighContrast.opaqueFillWhite,
            srgbG: rtHighContrast.opaqueFillWhite,
            srgbB: rtHighContrast.opaqueFillWhite
        )

        let stdContrast = IdentityColor.wcagContrastRatio(whiteLum, stdBgLum)
        let hcContrast = IdentityColor.wcagContrastRatio(whiteLum, hcBgLum)

        XCTAssertGreaterThanOrEqual(
            stdContrast,
            7.0,
            "White icon on RT standard opaqueFillWhite (\(rtStandard.opaqueFillWhite)) must meet WCAG-AAA >= 7.0:1 (got \(stdContrast))"
        )
        XCTAssertGreaterThanOrEqual(
            hcContrast,
            7.0,
            "White icon on RT high-contrast opaqueFillWhite (\(rtHighContrast.opaqueFillWhite)) must meet WCAG-AAA >= 7.0:1 (got \(hcContrast))"
        )
        XCTAssertGreaterThan(
            hcContrast,
            stdContrast,
            "RT high-contrast opaqueFillWhite must yield strictly higher icon contrast than RT standard"
        )
    }
}
