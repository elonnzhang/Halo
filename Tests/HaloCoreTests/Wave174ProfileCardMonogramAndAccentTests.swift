import XCTest
@testable import HaloCore

final class Wave174ProfileCardMonogramAndAccentTests: XCTestCase {

    // MARK: - 1. Monogram tile WCAG AA sweep across full OKLCH gamut & nil tint

    func test_monogramTokens_guaranteeWCAGAAAcrossFullOKLCHGamutAndNilTint() {
        let darkWheelSurfaces: [(String, ProfileCardRGBA)] = [
            ("darkWheelTopLeft", ProfileCardRGBA(r: 0.134, g: 0.153, b: 0.221, a: 1.0)),
            ("darkWheelBase", ProfileCardRGBA(r: 0.043, g: 0.051, b: 0.094, a: 1.0)),
        ]
        let lightWheelSurfaces: [(String, ProfileCardRGBA)] = [
            ("lightWheelSurface", ProfileCardRGBA(r: 0.96, g: 0.97, b: 0.99, a: 1.0)),
            ("lightWheelWhite", ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 1.0)),
        ]

        var samples: [(String, IdentityColor?)] = [
            ("nil", nil),
            ("pureBlack", IdentityColor(lightness: 0.0, chroma: 0.0, hue: 0)),
            ("pureWhite", IdentityColor(lightness: 1.0, chroma: 0.0, hue: 0)),
            ("neutralGray", IdentityColor(lightness: 0.55, chroma: 0.0, hue: 0)),
            ("notesYellow", IdentityColor(lightness: 0.89, chroma: 0.19, hue: 98)),
            ("neonCyan", IdentityColor(lightness: 0.86, chroma: 0.22, hue: 195)),
            ("deepIndigo", IdentityColor(lightness: 0.25, chroma: 0.20, hue: 265)),
            ("vibrantPurple", IdentityColor(lightness: 0.42, chroma: 0.28, hue: 305)),
        ]

        let lightnessStops: [Double] = [0.05, 0.20, 0.40, 0.55, 0.70, 0.85, 0.98]
        let chromaStops: [Double] = [0.0, 0.06, 0.16, 0.26, 0.32]
        for hue in stride(from: 0.0, through: 330.0, by: 30.0) {
            for l in lightnessStops {
                for c in chromaStops {
                    samples.append((
                        "L\(l)_C\(c)_H\(Int(hue))",
                        IdentityColor(lightness: l, chroma: c, hue: hue)
                    ))
                }
            }
        }

        var worstCaseContrast = Double.greatestFiniteMagnitude

        for theme in ProfileCardTheme.allCases {
            let wheelSurfaces = theme == .dark ? darkWheelSurfaces : lightWheelSurfaces
            for (label, tint) in samples {
                let tokens = ProfileCardMonogramTokens.resolve(tint: tint, theme: theme)
                for (surfaceName, wheelSurface) in wheelSurfaces {
                    let topEffective = tokens.topFill.composited(over: wheelSurface)
                    let bottomEffective = tokens.bottomFill.composited(over: wheelSurface)

                    let topContrast = tokens.glyphText.wcagContrast(against: topEffective)
                    let bottomContrast = tokens.glyphText.wcagContrast(against: bottomEffective)
                    worstCaseContrast = min(worstCaseContrast, min(topContrast, bottomContrast))

                    XCTAssertGreaterThanOrEqual(
                        topContrast,
                        4.5,
                        "\(theme) monogram topFill contrast for \(label) on \(surfaceName) fell below WCAG AA 4.5:1 (got \(topContrast))"
                    )
                    XCTAssertGreaterThanOrEqual(
                        bottomContrast,
                        4.5,
                        "\(theme) monogram bottomFill contrast for \(label) on \(surfaceName) fell below WCAG AA 4.5:1 (got \(bottomContrast))"
                    )
                }

                // Verify chromatic tints preserve their OKLCH hue cleanly.
                if let tint, tint.chroma >= 0.08 {
                    let resolvedTop = IdentityColor.fromSRGB(
                        r: tokens.topFill.r,
                        g: tokens.topFill.g,
                        b: tokens.topFill.b
                    )
                    XCTAssertGreaterThan(
                        resolvedTop.chroma,
                        0.02,
                        "\(theme) monogram topFill for \(label) should remain visibly tinted"
                    )
                    let hueDelta = IdentityColor.hueDistance(resolvedTop.hue, tint.hue)
                    XCTAssertLessThanOrEqual(
                        hueDelta,
                        12.0,
                        "\(theme) monogram topFill for \(label) drifted too far from tint hue (delta=\(hueDelta)°)"
                    )
                }
            }
        }

        XCTAssertGreaterThanOrEqual(
            worstCaseContrast,
            4.5,
            "Overall worst-case monogram contrast must meet WCAG AA >= 4.5:1 (got \(worstCaseContrast))"
        )
    }

    // MARK: - 2. Badge text WCAG AA & readableAccent non-text AA across extreme tints

    func test_paletteTokens_badgeTextMeetsWCAGAA_andReadableAccentMeetsNonTextAAAcrossExtremeTints() {
        var extremeTints: [(String, IdentityColor?)] = [
            ("nil", nil),
            ("pureBlack", IdentityColor(lightness: 0.0, chroma: 0.0, hue: 0)),
            ("nearBlack_0.02", IdentityColor(lightness: 0.02, chroma: 0.12, hue: 240)),
            ("nearBlack_0.05", IdentityColor(lightness: 0.05, chroma: 0.20, hue: 30)),
            ("nearWhite_0.95", IdentityColor(lightness: 0.95, chroma: 0.16, hue: 95)),
            ("nearWhite_0.98", IdentityColor(lightness: 0.98, chroma: 0.08, hue: 190)),
            ("pureWhite", IdentityColor(lightness: 1.0, chroma: 0.0, hue: 0)),
        ]

        let extremeLightnesses: [Double] = [0.02, 0.05, 0.25, 0.55, 0.85, 0.95, 0.98]
        let chromaValues: [Double] = [0.0, 0.10, 0.24, 0.37]
        for hue in stride(from: 0.0, through: 330.0, by: 30.0) {
            for l in extremeLightnesses {
                for c in chromaValues {
                    extremeTints.append((
                        "L\(l)_C\(c)_H\(Int(hue))",
                        IdentityColor(lightness: l, chroma: c, hue: hue)
                    ))
                }
            }
        }

        var worstBadgeTextContrast = Double.greatestFiniteMagnitude
        var worstReadableAccentContrast = Double.greatestFiniteMagnitude

        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let namedStops: [(String, ProfileCardRGBA)] = [
                ("bgTop", tokens.bgTop),
                ("bgMid", tokens.bgMid),
                ("bgBottom", tokens.bgBottom),
            ]

            // 1. Verify badgeText over badgeFill + bgStops meets WCAG AA (>= 4.5:1)
            for (stopName, stopColor) in namedStops {
                let badgeSurface = tokens.badgeFill.composited(over: stopColor)
                let textContrast = tokens.badgeText.wcagContrast(against: badgeSurface)
                worstBadgeTextContrast = min(worstBadgeTextContrast, textContrast)
                XCTAssertGreaterThanOrEqual(
                    textContrast,
                    4.5,
                    "\(theme).badgeText over badgeFill+\(stopName) must meet WCAG AA >= 4.5:1 (got \(textContrast))"
                )
            }

            // 2. Verify readableAccent over direct bgStops, badgeFill+bgStops, and legendRowFill+bgStops >= 3.0:1
            for (label, tint) in extremeTints {
                let accent = ProfileCardPaletteTokens.readableAccent(from: tint, for: theme)
                for (stopName, stopColor) in namedStops {
                    let surfaces: [(String, ProfileCardRGBA)] = [
                        (stopName, stopColor),
                        ("badgeFill+\(stopName)", tokens.badgeFill.composited(over: stopColor)),
                        ("legendRowFill+\(stopName)", tokens.legendRowFill.composited(over: stopColor)),
                    ]
                    for (surfaceName, surface) in surfaces {
                        let contrast = accent.wcagContrast(against: surface)
                        worstReadableAccentContrast = min(worstReadableAccentContrast, contrast)
                        XCTAssertGreaterThanOrEqual(
                            contrast,
                            3.0,
                            "\(theme).readableAccent(\(label)) over \(surfaceName) must meet WCAG non-text AA >= 3.0:1 (got \(contrast))"
                        )
                    }
                }

                // Verify chromatic tints retain their hue identity.
                if let tint, tint.chroma >= 0.08 {
                    let resolved = IdentityColor.fromSRGB(r: accent.r, g: accent.g, b: accent.b)
                    XCTAssertGreaterThan(
                        resolved.chroma,
                        0.03,
                        "\(theme).readableAccent(\(label)) should remain chromatic"
                    )
                    let hueDelta = IdentityColor.hueDistance(resolved.hue, tint.hue)
                    XCTAssertLessThanOrEqual(
                        hueDelta,
                        12.0,
                        "\(theme).readableAccent(\(label)) drifted too far from input hue (delta=\(hueDelta)°)"
                    )
                }
            }
        }

        XCTAssertGreaterThanOrEqual(worstBadgeTextContrast, 4.5)
        XCTAssertGreaterThanOrEqual(worstReadableAccentContrast, 3.0)
    }
}
