import XCTest
@testable import HaloCore

final class Wave178ProfileCardDotAndAccentTests: XCTestCase {

    // Mirrors `CardPalette.hubGradient` in `Sources/HaloApp/ProfileCardSheet.swift`.
    private static let darkHubEndpoints: [(String, ProfileCardRGBA)] = [
        ("darkHubInner", ProfileCardRGBA(r: 0.110, g: 0.125, b: 0.185, a: 1.0)),
        ("darkHubOuter", ProfileCardRGBA(r: 0.062, g: 0.072, b: 0.112, a: 1.0)),
    ]

    private static let lightHubEndpoints: [(String, ProfileCardRGBA)] = [
        ("lightHubInner", ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 1.0)),
        ("lightHubOuter", ProfileCardRGBA(r: 0.925, g: 0.938, b: 0.968, a: 1.0)),
    ]

    private func makeFullOKLCHSamples() -> [(String, IdentityColor?)] {
        var samples: [(String, IdentityColor?)] = [
            ("nil", nil),
            ("pureBlack", IdentityColor(lightness: 0.0, chroma: 0.0, hue: 0)),
            ("nearBlack", IdentityColor(lightness: 0.02, chroma: 0.12, hue: 240)),
            ("neutralMidGray", IdentityColor(lightness: 0.55, chroma: 0.0, hue: 0)),
            ("lowChromaNeutral", IdentityColor(lightness: 0.70, chroma: 0.008, hue: 120)),
            ("nearWhite", IdentityColor(lightness: 0.98, chroma: 0.16, hue: 95)),
            ("pureWhite", IdentityColor(lightness: 1.0, chroma: 0.0, hue: 0)),
        ]

        let lightnessStops: [Double] = [0.02, 0.15, 0.35, 0.55, 0.75, 0.90, 0.98]
        let chromaStops: [Double] = [0.0, 0.06, 0.14, 0.24, 0.37]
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
        return samples
    }

    private func makeNonFiniteIdentityColors() -> [(String, IdentityColor)] {
        var nanLightness = IdentityColor(lightness: 0.5, chroma: 0.18, hue: 210)
        nanLightness.lightness = .nan

        var infChroma = IdentityColor(lightness: 0.5, chroma: 0.18, hue: 210)
        infChroma.chroma = .infinity

        var negInfHue = IdentityColor(lightness: 0.5, chroma: 0.18, hue: 210)
        negInfHue.hue = -.infinity

        var allNonFinite = IdentityColor(lightness: 0.5, chroma: 0.18, hue: 210)
        allNonFinite.lightness = .nan
        allNonFinite.chroma = -.infinity
        allNonFinite.hue = .infinity

        return [
            ("nanLightness", nanLightness),
            ("infChroma", infChroma),
            ("negInfHue", negInfHue),
            ("allNonFinite", allNonFinite),
        ]
    }

    private func assertFiniteRGBA(_ rgba: ProfileCardRGBA, context: String) {
        XCTAssertTrue(rgba.r.isFinite && rgba.r >= 0.0 && rgba.r <= 1.0, "\(context) invalid r=\(rgba.r)")
        XCTAssertTrue(rgba.g.isFinite && rgba.g >= 0.0 && rgba.g <= 1.0, "\(context) invalid g=\(rgba.g)")
        XCTAssertTrue(rgba.b.isFinite && rgba.b >= 0.0 && rgba.b <= 1.0, "\(context) invalid b=\(rgba.b)")
        XCTAssertTrue(rgba.a.isFinite && rgba.a >= 0.0 && rgba.a <= 1.0, "\(context) invalid a=\(rgba.a)")
    }

    // MARK: - 1. slotDotColor full OKLCH gamut & neutral fallback

    func test_slotDotColor_meetsWCAGNonTextAAAcrossFullOKLCHGamutAndNeutral() {
        let samples = makeFullOKLCHSamples()
        var worstContrast = Double.greatestFiniteMagnitude

        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let legendSurfaces: [(String, ProfileCardRGBA)] = [
                ("legendRow+bgTop", tokens.legendRowFill.composited(over: tokens.bgTop)),
                ("legendRow+bgMid", tokens.legendRowFill.composited(over: tokens.bgMid)),
                ("legendRow+bgBottom", tokens.legendRowFill.composited(over: tokens.bgBottom)),
            ]

            for (label, identity) in samples {
                let dot = ProfileCardPaletteTokens.slotDotColor(for: identity, theme: theme)
                assertFiniteRGBA(dot, context: "\(theme).slotDotColor(\(label))")

                let isNeutral = (identity?.sanitized().chroma ?? 0.0) <= 0.01
                if isNeutral {
                    XCTAssertEqual(
                        dot,
                        tokens.neutralDot,
                        "\(theme).slotDotColor(\(label)) must fall back to neutralDot"
                    )
                }

                for (surfaceName, surface) in legendSurfaces {
                    let contrast = dot.wcagContrast(against: surface)
                    worstContrast = min(worstContrast, contrast)
                    XCTAssertGreaterThanOrEqual(
                        contrast,
                        3.0,
                        "\(theme).slotDotColor(\(label)) on \(surfaceName) fell below WCAG non-text AA 3.0:1 (got \(contrast))"
                    )
                }

                if let identity, identity.chroma >= 0.08 {
                    let resolved = IdentityColor.fromSRGB(r: dot.r, g: dot.g, b: dot.b)
                    XCTAssertGreaterThan(
                        resolved.chroma,
                        0.03,
                        "\(theme).slotDotColor(\(label)) should preserve visible chroma"
                    )
                    let hueDelta = IdentityColor.hueDistance(resolved.hue, identity.hue)
                    XCTAssertLessThanOrEqual(
                        hueDelta,
                        12.0,
                        "\(theme).slotDotColor(\(label)) drifted too far from hue (delta=\(hueDelta)°)"
                    )
                }
            }
        }

        XCTAssertGreaterThanOrEqual(worstContrast, 3.0)
    }

    // MARK: - 2. neutralDot WCAG non-text AA in both themes

    func test_neutralDot_meetsWCAGNonTextAAInBothThemes() {
        let dark = ProfileCardPaletteTokens.resolve(for: .dark)
        XCTAssertEqual(dark.neutralDot, ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.45))

        let light = ProfileCardPaletteTokens.resolve(for: .light)
        XCTAssertEqual(light.neutralDot, ProfileCardRGBA(r: 0.0, g: 0.0, b: 0.0, a: 0.45))

        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let namedStops: [(String, ProfileCardRGBA)] = [
                ("bgTop", tokens.bgTop),
                ("bgMid", tokens.bgMid),
                ("bgBottom", tokens.bgBottom),
            ]
            for (stopName, stop) in namedStops {
                let rowSurface = tokens.legendRowFill.composited(over: stop)
                let contrast = tokens.neutralDot.wcagContrast(against: rowSurface)
                XCTAssertGreaterThanOrEqual(
                    contrast,
                    3.0,
                    "\(theme).neutralDot over legendRowFill+\(stopName) must meet WCAG non-text AA >= 3.0:1 (got \(contrast))"
                )
                if theme == .dark {
                    XCTAssertGreaterThanOrEqual(contrast, 4.4)
                } else {
                    XCTAssertGreaterThanOrEqual(contrast, 3.32)
                }
            }
        }
    }

    // MARK: - 3. readableAccent on bgBottom, legendRowFill + bgStops, hubGradient endpoints, and non-finite inputs

    func test_readableAccent_meetsWCAGNonTextAAOnHubAndFooterSurfaces() {
        var allSamples = makeFullOKLCHSamples()
        for (label, color) in makeNonFiniteIdentityColors() {
            allSamples.append((label, color))
        }

        var worstContrast = Double.greatestFiniteMagnitude
        var worstFooterCenterDotContrast = Double.greatestFiniteMagnitude

        for theme in ProfileCardTheme.allCases {
            let tokens = ProfileCardPaletteTokens.resolve(for: theme)
            let hubEndpoints = theme == .dark ? Self.darkHubEndpoints : Self.lightHubEndpoints
            let surfaces: [(String, ProfileCardRGBA)] = [
                ("bgBottom", tokens.bgBottom),
                ("legendRow+bgTop", tokens.legendRowFill.composited(over: tokens.bgTop)),
                ("legendRow+bgMid", tokens.legendRowFill.composited(over: tokens.bgMid)),
                ("legendRow+bgBottom", tokens.legendRowFill.composited(over: tokens.bgBottom)),
            ] + hubEndpoints

            for (label, tint) in allSamples {
                let accent = ProfileCardPaletteTokens.readableAccent(from: tint, for: theme)
                assertFiniteRGBA(accent, context: "\(theme).readableAccent(\(label))")

                for (surfaceName, surface) in surfaces {
                    let contrast = accent.wcagContrast(against: surface)
                    worstContrast = min(worstContrast, contrast)
                    XCTAssertGreaterThanOrEqual(
                        contrast,
                        3.0,
                        "\(theme).readableAccent(\(label)) on \(surfaceName) fell below WCAG non-text AA 3.0:1 (got \(contrast))"
                    )
                }

                // Footer mark center dot uses `badgeIconAccent.opacity(0.85)` over `bgBottom`.
                let footerDot = ProfileCardRGBA(r: accent.r, g: accent.g, b: accent.b, a: 0.85)
                let footerDotContrast = footerDot.wcagContrast(against: tokens.bgBottom)
                worstFooterCenterDotContrast = min(worstFooterCenterDotContrast, footerDotContrast)
                XCTAssertGreaterThanOrEqual(
                    footerDotContrast,
                    3.0,
                    "\(theme) footerMark center dot (\(label)) at 0.85 opacity over bgBottom fell below 3.0:1 (got \(footerDotContrast))"
                )
            }
        }

        XCTAssertGreaterThanOrEqual(worstContrast, 3.0)
        XCTAssertGreaterThanOrEqual(worstFooterCenterDotContrast, 3.0)
    }
}
