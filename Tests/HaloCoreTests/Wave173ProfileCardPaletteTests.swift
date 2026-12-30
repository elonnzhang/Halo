import XCTest
@testable import HaloCore

final class Wave173ProfileCardPaletteTests: XCTestCase {

    // MARK: - 1. Pure sRGB compositing & WCAG contrast helper sanity

    func test_profileCardRGBA_compositingAndContrastBasics() {
        let black = ProfileCardRGBA(r: 0, g: 0, b: 0, a: 1)
        let white = ProfileCardRGBA(r: 1, g: 1, b: 1, a: 1)
        let halfWhite = ProfileCardRGBA(r: 1, g: 1, b: 1, a: 0.5)
        let clear = ProfileCardRGBA(r: 1, g: 0, b: 0, a: 0)

        XCTAssertEqual(white.wcagContrast(against: black), 21.0, accuracy: 0.01)
        XCTAssertEqual(black.wcagContrast(against: black), 1.0, accuracy: 0.001)

        let blended = halfWhite.composited(over: black)
        XCTAssertEqual(blended.r, 0.5, accuracy: 1e-6)
        XCTAssertEqual(blended.g, 0.5, accuracy: 1e-6)
        XCTAssertEqual(blended.b, 0.5, accuracy: 1e-6)
        XCTAssertEqual(blended.a, 1.0, accuracy: 1e-6)

        let unchanged = clear.composited(over: black)
        XCTAssertEqual(unchanged, black)
    }

    // MARK: - 2. WCAG AA compliance across all stops & legendRowFill

    func test_profileCardPaletteTokens_allTextTokensMeetWCAGAAAcrossAllStopsAndLegendRow() {
        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let namedStops: [(String, ProfileCardRGBA)] = [
                ("bgTop", tokens.bgTop),
                ("bgMid", tokens.bgMid),
                ("bgBottom", tokens.bgBottom),
            ]
            let namedTexts: [(String, ProfileCardRGBA)] = [
                ("primaryText", tokens.primaryText),
                ("secondaryText", tokens.secondaryText),
                ("eyebrowText", tokens.eyebrowText),
                ("footerText", tokens.footerText),
                ("slotNumberText", tokens.slotNumberText),
            ]

            for (stopName, stopColor) in namedStops {
                let rowSurface = tokens.legendRowFill.composited(over: stopColor)

                for (textName, textColor) in namedTexts {
                    let directContrast = textColor.wcagContrast(against: stopColor)
                    XCTAssertGreaterThanOrEqual(
                        directContrast,
                        4.5,
                        "\(theme).\(textName) over \(stopName) must meet WCAG AA >= 4.5:1 (got \(directContrast))"
                    )

                    let rowContrast = textColor.wcagContrast(against: rowSurface)
                    XCTAssertGreaterThanOrEqual(
                        rowContrast,
                        4.5,
                        "\(theme).\(textName) over legendRowFill+\(stopName) must meet WCAG AA >= 4.5:1 (got \(rowContrast))"
                    )
                }
            }
        }
    }

    // MARK: - 3. Visual hierarchy monotonicity (primary > secondary > slotNumber >= 4.5)

    func test_profileCardPaletteTokens_hierarchyMonotonicityAcrossAllStops() {
        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let namedStops: [(String, ProfileCardRGBA)] = [
                ("bgTop", tokens.bgTop),
                ("bgMid", tokens.bgMid),
                ("bgBottom", tokens.bgBottom),
            ]

            for (stopName, stopColor) in namedStops {
                let surfaces: [(String, ProfileCardRGBA)] = [
                    (stopName, stopColor),
                    ("legendRowFill+\(stopName)", tokens.legendRowFill.composited(over: stopColor)),
                ]
                for (surfaceName, surface) in surfaces {
                    let primary = tokens.primaryText.wcagContrast(against: surface)
                    let secondary = tokens.secondaryText.wcagContrast(against: surface)
                    let slotNumber = tokens.slotNumberText.wcagContrast(against: surface)

                    XCTAssertGreaterThan(
                        primary,
                        secondary,
                        "\(theme) primaryText must exceed secondaryText contrast on \(surfaceName)"
                    )
                    XCTAssertGreaterThan(
                        secondary,
                        slotNumber,
                        "\(theme) secondaryText must exceed slotNumberText contrast on \(surfaceName)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        slotNumber,
                        4.5,
                        "\(theme) slotNumberText must meet WCAG AA >= 4.5:1 on \(surfaceName)"
                    )
                }
            }
        }
    }

    // MARK: - 4. Pinned dark & light slotNumberText targets

    func test_profileCardPaletteTokens_slotNumberTextExpectedValuesAndMargins() {
        let dark = ProfileCardPaletteTokens.resolve(for: .dark)
        XCTAssertEqual(dark.slotNumberText, ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.56))
        let darkMidRow = dark.legendRowFill.composited(over: dark.bgMid)
        XCTAssertGreaterThanOrEqual(dark.slotNumberText.wcagContrast(against: darkMidRow), 6.0)

        let light = ProfileCardPaletteTokens.resolve(for: .light)
        XCTAssertEqual(light.slotNumberText, ProfileCardRGBA(r: 0.35, g: 0.39, b: 0.49, a: 1.0))
        let lightMidRow = light.legendRowFill.composited(over: light.bgMid)
        XCTAssertGreaterThanOrEqual(light.slotNumberText.wcagContrast(against: lightMidRow), 5.7)
    }
}
