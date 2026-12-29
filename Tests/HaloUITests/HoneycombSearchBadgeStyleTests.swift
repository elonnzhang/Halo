import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class HoneycombSearchBadgeStyleTests: XCTestCase {
    private func composite(
        fg: (r: Double, g: Double, b: Double),
        alpha: Double,
        over bg: (r: Double, g: Double, b: Double)
    ) -> (r: Double, g: Double, b: Double) {
        (
            r: fg.r * alpha + bg.r * (1.0 - alpha),
            g: fg.g * alpha + bg.g * (1.0 - alpha),
            b: fg.b * alpha + bg.b * (1.0 - alpha)
        )
    }

    func test_searchMatchBadgeStyle_exhaustiveEightCaseTruthTable() {
        struct Expected {
            let noMatch: Bool
            let highContrast: Bool
            let reduceTransparency: Bool
            let fg: (Double, Double, Double, Double)
            let fill: (Double, Double, Double, Double)
            let border: (Double, Double, Double, Double)
            let borderWidth: CGFloat
            let usesOpaqueFill: Bool
        }

        let table: [Expected] = [
            // noMatch == false
            Expected(
                noMatch: false, highContrast: false, reduceTransparency: false,
                fg: (1.0, 1.0, 1.0, 0.82),
                fill: (1.0, 1.0, 1.0, 0.14),
                border: (1.0, 1.0, 1.0, 0.0),
                borderWidth: 0.0, usesOpaqueFill: false
            ),
            Expected(
                noMatch: false, highContrast: false, reduceTransparency: true,
                fg: (1.0, 1.0, 1.0, 0.92),
                fill: (0.20, 0.22, 0.26, 1.0),
                border: (1.0, 1.0, 1.0, 0.30),
                borderWidth: 0.8, usesOpaqueFill: true
            ),
            Expected(
                noMatch: false, highContrast: true, reduceTransparency: false,
                fg: (1.0, 1.0, 1.0, 1.0),
                fill: (1.0, 1.0, 1.0, 0.20),
                border: (1.0, 1.0, 1.0, 0.55),
                borderWidth: 1.0, usesOpaqueFill: false
            ),
            Expected(
                noMatch: false, highContrast: true, reduceTransparency: true,
                fg: (1.0, 1.0, 1.0, 1.0),
                fill: (0.20, 0.22, 0.26, 1.0),
                border: (1.0, 1.0, 1.0, 0.55),
                borderWidth: 1.0, usesOpaqueFill: true
            ),
            // noMatch == true (dark-calibrated sRGB amber)
            Expected(
                noMatch: true, highContrast: false, reduceTransparency: false,
                fg: (1.00, 0.72, 0.25, 0.96),
                fill: (1.00, 0.72, 0.25, 0.18),
                border: (1.00, 0.72, 0.25, 0.0),
                borderWidth: 0.0, usesOpaqueFill: false
            ),
            Expected(
                noMatch: true, highContrast: false, reduceTransparency: true,
                fg: (1.00, 0.72, 0.25, 0.96),
                fill: (0.24, 0.16, 0.06, 1.0),
                border: (1.00, 0.72, 0.25, 0.60),
                borderWidth: 1.0, usesOpaqueFill: true
            ),
            Expected(
                noMatch: true, highContrast: true, reduceTransparency: false,
                fg: (1.00, 0.84, 0.42, 1.0),
                fill: (1.00, 0.72, 0.25, 0.22),
                border: (1.00, 0.84, 0.42, 0.85),
                borderWidth: 1.0, usesOpaqueFill: false
            ),
            Expected(
                noMatch: true, highContrast: true, reduceTransparency: true,
                fg: (1.00, 0.84, 0.42, 1.0),
                fill: (0.24, 0.16, 0.06, 1.0),
                border: (1.00, 0.84, 0.42, 0.90),
                borderWidth: 1.25, usesOpaqueFill: true
            ),
        ]

        XCTAssertEqual(table.count, 8)

        for entry in table {
            let actual = HoneycombGridView.searchMatchBadgeStyle(
                noMatch: entry.noMatch,
                highContrast: entry.highContrast,
                reduceTransparency: entry.reduceTransparency
            )
            let label = "(noMatch=\(entry.noMatch), hc=\(entry.highContrast), rt=\(entry.reduceTransparency))"
            XCTAssertEqual(actual.foregroundRed, entry.fg.0, accuracy: 0.0001, label)
            XCTAssertEqual(actual.foregroundGreen, entry.fg.1, accuracy: 0.0001, label)
            XCTAssertEqual(actual.foregroundBlue, entry.fg.2, accuracy: 0.0001, label)
            XCTAssertEqual(actual.foregroundOpacity, entry.fg.3, accuracy: 0.0001, label)
            XCTAssertEqual(actual.fillRed, entry.fill.0, accuracy: 0.0001, label)
            XCTAssertEqual(actual.fillGreen, entry.fill.1, accuracy: 0.0001, label)
            XCTAssertEqual(actual.fillBlue, entry.fill.2, accuracy: 0.0001, label)
            XCTAssertEqual(actual.fillOpacity, entry.fill.3, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderRed, entry.border.0, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderGreen, entry.border.1, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderBlue, entry.border.2, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderOpacity, entry.border.3, accuracy: 0.0001, label)
            XCTAssertEqual(actual.borderWidth, entry.borderWidth, accuracy: 0.0001, label)
            XCTAssertEqual(actual.usesOpaqueFill, entry.usesOpaqueFill, label)
        }
    }

    func test_searchMatchBadgeStyle_meetsWCAGContrastAndAccessibilityInvariantsAcrossAllEightCases() {
        // Dark pill base #1A1C23 in sRGB
        let pillBase = (
            r: Double(0x1A) / 255.0,
            g: Double(0x1C) / 255.0,
            b: Double(0x23) / 255.0
        )

        for noMatch in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    let style = HoneycombGridView.searchMatchBadgeStyle(
                        noMatch: noMatch,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let label = "(noMatch=\(noMatch), hc=\(highContrast), rt=\(reduceTransparency))"

                    // Reduce Transparency must always use an opaque fill.
                    if reduceTransparency {
                        XCTAssertTrue(style.usesOpaqueFill, label)
                        XCTAssertEqual(style.fillOpacity, 1.0, accuracy: 0.0001, label)
                    } else {
                        XCTAssertFalse(style.usesOpaqueFill, label)
                        XCTAssertLessThan(style.fillOpacity, 1.0, label)
                    }

                    // High Contrast or Reduce Transparency must always draw a visible border.
                    if highContrast || reduceTransparency {
                        XCTAssertGreaterThan(style.borderOpacity, 0.0, label)
                        XCTAssertGreaterThan(style.borderWidth, 0.0, label)
                    } else {
                        XCTAssertEqual(style.borderOpacity, 0.0, accuracy: 0.0001, label)
                        XCTAssertEqual(style.borderWidth, 0.0, accuracy: 0.0001, label)
                    }

                    // Effective badge background: opaque fill directly, or translucent fill over #1A1C23.
                    let fillRGB = (r: style.fillRed, g: style.fillGreen, b: style.fillBlue)
                    let effectiveBG = style.usesOpaqueFill
                        ? fillRGB
                        : composite(fg: fillRGB, alpha: style.fillOpacity, over: pillBase)

                    // Effective foreground text composited over the badge fill.
                    let fgRGB = (r: style.foregroundRed, g: style.foregroundGreen, b: style.foregroundBlue)
                    let effectiveFG = composite(fg: fgRGB, alpha: style.foregroundOpacity, over: effectiveBG)

                    let bgLum = IdentityColor.relativeLuminance(
                        srgbR: effectiveBG.r,
                        srgbG: effectiveBG.g,
                        srgbB: effectiveBG.b
                    )
                    let fgLum = IdentityColor.relativeLuminance(
                        srgbR: effectiveFG.r,
                        srgbG: effectiveFG.g,
                        srgbB: effectiveFG.b
                    )
                    let ratio = IdentityColor.wcagContrastRatio(fgLum, bgLum)
                    let required: Double = highContrast ? 7.0 : 4.5

                    XCTAssertGreaterThanOrEqual(
                        ratio,
                        required,
                        "SearchMatchBadgeStyle \(label) contrast ratio must meet >= \(required):1 (got \(ratio))"
                    )
                }
            }
        }
    }
}
