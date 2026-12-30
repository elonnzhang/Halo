import XCTest
import HaloCore

final class StudioThemeForgeTests: XCTestCase {
    private static let uppercaseHexDigits = Set("0123456789ABCDEF")

    private func assertStrictHex(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value.count, 7, "expected #RRGGBB, got \(value)", file: file, line: line)
        XCTAssertTrue(value.hasPrefix("#"), "expected leading #, got \(value)", file: file, line: line)
        XCTAssertTrue(
            value.dropFirst().allSatisfy { Self.uppercaseHexDigits.contains($0) },
            "expected uppercase hex digits, got \(value)",
            file: file, line: line
        )
    }

    // MARK: - Presets

    func testAllPresetsValidateAndArePairwiseDistinct() throws {
        let presets = StudioForgePreset.allCases
        XCTAssertEqual(presets.count, 5)
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)

        let themes = try presets.map { preset -> StudioTheme in
            let theme = try StudioThemeForge.theme(for: preset).validated()
            XCTAssertEqual(theme, StudioThemeForge.theme(for: preset), "presets must be deterministic")
            assertStrictHex(theme.color)
            assertStrictHex(theme.backgroundColor)
            return theme
        }

        for i in themes.indices {
            for j in themes.indices where j > i {
                XCTAssertNotEqual(themes[i], themes[j], "\(presets[i]) and \(presets[j]) must differ")
                XCTAssertNotEqual(
                    themes[i].color, themes[j].color,
                    "\(presets[i]) and \(presets[j]) should not share a wheel colour"
                )
            }
        }
    }

    func testPresetShapeAndBackdropMatchCatalog() throws {
        let expected: [(StudioForgePreset, StudioTheme.Shape, StudioTheme.Backdrop)] = [
            (.vaporwave, .glass, .gradient),
            (.solarizedDusk, .glass, .gradient),
            (.terminalGreen, .glass, .blur),
            (.glassCandy, .bubble, .gradient),
            (.warmAmber, .petal, .dawn),
        ]
        for (preset, shape, backdrop) in expected {
            let theme = try StudioThemeForge.theme(for: preset).validated()
            XCTAssertEqual(theme.shape, shape, "\(preset)")
            XCTAssertEqual(theme.backdrop, backdrop, "\(preset)")
            XCTAssertNotEqual(theme.shape, .classic, "\(preset) must visibly apply its OKLCH wheel colour")
        }
    }

    // MARK: - Hue forge sweep

    func testForgeSweepAcrossHuesMoodsAndShapesValidates() throws {
        for step in 0...24 {
            let hue = Double(step) * 15
            for mood in StudioForgeMood.allCases {
                for shape in StudioTheme.Shape.allCases {
                    let theme = StudioThemeForge.forge(hueDegrees: hue, shape: shape, mood: mood)
                    XCTAssertNoThrow(try theme.validated(), "hue \(hue) mood \(mood) shape \(shape)")
                    XCTAssertEqual(theme.shape, shape)
                    assertStrictHex(theme.color)
                    assertStrictHex(theme.backgroundColor)
                    XCTAssertEqual(
                        theme,
                        StudioThemeForge.forge(hueDegrees: hue, shape: shape, mood: mood),
                        "forge must be deterministic"
                    )
                }
            }
        }
    }

    func testMoodChangesTheGeneratedPalette() {
        let hues = [0.0, 45, 120, 200, 300, 359.5]
        for hue in hues {
            let generated = StudioForgeMood.allCases.map {
                StudioThemeForge.forge(hueDegrees: hue, shape: .glass, mood: $0)
            }
            for i in generated.indices {
                for j in generated.indices where j > i {
                    XCTAssertNotEqual(generated[i].color, generated[j].color, "hue \(hue)")
                    XCTAssertNotEqual(generated[i].backgroundColor, generated[j].backgroundColor, "hue \(hue)")
                }
            }
        }
    }

    // MARK: - Hue normalization

    func testNegativeAndOversizedHuesWrapPeriodically() {
        let moods = StudioForgeMood.allCases
        for mood in moods {
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: -30, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 330, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: -360, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 0, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: -765, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 315, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: 360, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 0, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: 405, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 45, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: 3600 + 90, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 90, mood: mood))
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: 360.0 * 1_000_000_000 + 45, mood: mood),
                           StudioThemeForge.forge(hueDegrees: 45, mood: mood))
        }
    }

    func testNonFiniteHuesFallBackSafely() throws {
        for mood in StudioForgeMood.allCases {
            let zero = StudioThemeForge.forge(hueDegrees: 0, mood: mood)
            for hue in [Double.nan, .infinity, -.infinity, -.greatestFiniteMagnitude] {
                let theme = StudioThemeForge.forge(hueDegrees: hue, shape: .petal, mood: mood)
                XCTAssertNoThrow(try theme.validated(), "hue \(hue) mood \(mood)")
                assertStrictHex(theme.color)
                assertStrictHex(theme.backgroundColor)
                XCTAssertEqual(theme.shape, .petal)
            }
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: .nan, mood: mood), zero)
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: .infinity, mood: mood), zero)
            XCTAssertEqual(StudioThemeForge.forge(hueDegrees: -.infinity, mood: mood), zero)
        }
    }

    func testNormalizedHueStaysInHalfOpenRange() {
        XCTAssertEqual(StudioThemeForge.normalizedHue(0), 0)
        XCTAssertEqual(StudioThemeForge.normalizedHue(359.5), 359.5)
        XCTAssertEqual(StudioThemeForge.normalizedHue(360), 0)
        XCTAssertEqual(StudioThemeForge.normalizedHue(-1), 359)
        XCTAssertEqual(StudioThemeForge.normalizedHue(-0.0001), 359.9999, accuracy: 1e-9)
        XCTAssertEqual(StudioThemeForge.normalizedHue(.nan), 0)
        XCTAssertEqual(StudioThemeForge.normalizedHue(.infinity), 0)
        XCTAssertEqual(StudioThemeForge.normalizedHue(-.infinity), 0)

        // Tiny negative inputs can round up to exactly 360°; the result must
        // still stay inside [0, 360).
        let tinyNegative = StudioThemeForge.normalizedHue(-1e-20)
        XCTAssertGreaterThanOrEqual(tinyNegative, 0)
        XCTAssertLessThan(tinyNegative, 360)

        for value in [-1e9, -765, -1e-20, -0.0, 0, 0.5, 137.5, 359.999999999, 360, 405, 1e12] {
            let normalized = StudioThemeForge.normalizedHue(value)
            XCTAssertGreaterThanOrEqual(normalized, 0, "\(value)")
            XCTAssertLessThan(normalized, 360, "\(value)")
        }
    }

    // MARK: - sRGB hex conversion

    func testSRGBHexRoundTripsKnownColors() {
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor.fromSRGB(r: 1, g: 1, b: 1)), "#FFFFFF")
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor.fromSRGB(r: 0, g: 0, b: 0)), "#000000")
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor.fromSRGB(r: 1, g: 0, b: 0)), "#FF0000")
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor.fromSRGB(r: 0, g: 1, b: 0)), "#00FF00")
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor.fromSRGB(r: 0, g: 0, b: 1)), "#0000FF")

        for hex in ["#50964D", "#F392B4", "#78A7E4", "#EDBB4E", "#123456"] {
            let rgb = Self.rgb(from: hex)
            let color = IdentityColor.fromSRGB(r: rgb.r, g: rgb.g, b: rgb.b)
            XCTAssertEqual(StudioThemeForge.srgbHex(from: color), hex)
        }
    }

    func testSRGBHexClampsOutOfGamutAndNonFiniteColors() {
        let extreme = [
            IdentityColor(lightness: 1.4, chroma: 0.6, hue: 30),
            IdentityColor(lightness: -0.3, chroma: 0.5, hue: 210),
            IdentityColor(lightness: 0.9, chroma: 0.4, hue: 300),
            IdentityColor(lightness: .nan, chroma: .nan, hue: .nan),
            IdentityColor(lightness: .infinity, chroma: 1, hue: 0),
            IdentityColor(lightness: 0.5, chroma: .infinity, hue: 120),
        ]
        for color in extreme {
            let hex = StudioThemeForge.srgbHex(from: color)
            assertStrictHex(hex)
            let rgb = Self.rgb(from: hex)
            for channel in [rgb.r, rgb.g, rgb.b] {
                XCTAssertGreaterThanOrEqual(channel, 0)
                XCTAssertLessThanOrEqual(channel, 255)
            }
            var theme = StudioTheme()
            theme.color = hex
            XCTAssertNoThrow(try theme.validated())
        }
    }

    func testSRGBHexGamutMappingPreservesHueAndLightnessForOutOfGamutOKLCH() {
        let cases: [(lightness: Double, chroma: Double)] = [
            (0.74, 0.28),
            (0.66, 0.25),
        ]

        for (lightness, chroma) in cases {
            for step in 0..<24 {
                let hue = Double(step) * 15
                let source = IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
                let hex = StudioThemeForge.srgbHex(from: source)
                assertStrictHex(hex)

                let rgb = Self.rgb(from: hex)
                let reparsed = IdentityColor.fromSRGB(r: rgb.r, g: rgb.g, b: rgb.b)
                let hueError = IdentityColor.hueDistance(reparsed.hue, hue)
                let lightnessError = abs(reparsed.lightness - lightness)

                XCTAssertLessThanOrEqual(
                    hueError, 2.0,
                    "L=\(lightness) C=\(chroma) H=\(hue) mapped to \(hex) (reparsed H=\(reparsed.hue), error=\(hueError)°)"
                )
                XCTAssertLessThanOrEqual(
                    lightnessError, 0.02,
                    "L=\(lightness) C=\(chroma) H=\(hue) mapped to \(hex) (reparsed L=\(reparsed.lightness), error=\(lightnessError))"
                )
            }
        }

        // Achromatic boundary cases: L <= 0, L >= 1, and C == 0 neutral grey.
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor(lightness: 0.0, chroma: 0.2, hue: 120)), "#000000")
        XCTAssertEqual(StudioThemeForge.srgbHex(from: IdentityColor(lightness: 1.0, chroma: 0.2, hue: 120)), "#FFFFFF")
        let midGrayHex = StudioThemeForge.srgbHex(from: IdentityColor(lightness: 0.5, chroma: 0.0, hue: 210))
        assertStrictHex(midGrayHex)
        let midGrayRGB = Self.rgb(from: midGrayHex)
        XCTAssertEqual(midGrayRGB.r, midGrayRGB.g, accuracy: 1e-12)
        XCTAssertEqual(midGrayRGB.g, midGrayRGB.b, accuracy: 1e-12)
        let midGrayOKLCH = IdentityColor.fromSRGB(r: midGrayRGB.r, g: midGrayRGB.g, b: midGrayRGB.b)
        XCTAssertEqual(midGrayOKLCH.lightness, 0.5, accuracy: 0.01)
    }

    // MARK: - Hue extraction from hex

    func testHueDegreesRoundTripsForgedHuesAcrossAllMoods() throws {
        // Perceptual OKLCH chroma-bisection gamut mapping keeps forged wheel
        // colours within ±2° (8-bit sRGB quantization tolerance) across all
        // 360° and all three moods, including high-chroma vibrant and midnight.
        for step in 0..<24 {
            let hue = Double(step) * 15
            for mood in StudioForgeMood.allCases {
                let forged = StudioThemeForge.forge(hueDegrees: hue, shape: .glass, mood: mood)
                let extracted = try XCTUnwrap(
                    StudioThemeForge.hueDegrees(fromHex: forged.color),
                    "expected finite chromatic hue for forged \(forged.color) (hue \(hue), mood \(mood))"
                )
                XCTAssertGreaterThanOrEqual(extracted, 0)
                XCTAssertLessThan(extracted, 360)
                let delta = IdentityColor.hueDistance(extracted, hue)
                XCTAssertLessThanOrEqual(
                    delta, 2.0,
                    "hue \(hue) mood \(mood) hex \(forged.color) round-tripped to \(extracted) (delta \(delta)°)"
                )
            }
        }
    }

    func testHueDegreesHandlesCaseInsensitivityAndWhitespace() throws {
        let samples = [
            ("#50964D", "#50964d", "  #50964D \n"),
            ("#F392B4", "#f392b4", "\t#F392b4  "),
            ("#78A7E4", "#78a7e4", " #78a7E4\r\n"),
            ("#FF0000", "#ff0000", "  #Ff0000  "),
        ]
        for (upper, lower, padded) in samples {
            let hUpper = try XCTUnwrap(StudioThemeForge.hueDegrees(fromHex: upper))
            let hLower = try XCTUnwrap(StudioThemeForge.hueDegrees(fromHex: lower))
            let hPadded = try XCTUnwrap(StudioThemeForge.hueDegrees(fromHex: padded))
            XCTAssertEqual(hUpper, hLower, accuracy: 1e-12)
            XCTAssertEqual(hUpper, hPadded, accuracy: 1e-12)
            XCTAssertGreaterThanOrEqual(hUpper, 0)
            XCTAssertLessThan(hUpper, 360)
        }
    }

    func testHueDegreesReturnsNilForInvalidHexAndAchromaticGreys() {
        let invalid = [
            "",
            "   ",
            "#",
            "#123",
            "#12345",
            "#1234567",
            "#FF0000FF",
            "50964D",
            "#GGGGGG",
            "#+12345",
            "#-12345",
            "#12 456",
            "blue",
        ]
        for input in invalid {
            XCTAssertNil(StudioThemeForge.hueDegrees(fromHex: input), "expected nil for invalid input \(input.debugDescription)")
        }

        let greys = ["#000000", "#404040", "#808080", "#C0C0C0", "#FFFFFF", " #808080 "]
        for grey in greys {
            XCTAssertNil(StudioThemeForge.hueDegrees(fromHex: grey), "expected nil for achromatic grey \(grey)")
        }
    }

    // MARK: - Preserving forge

    func testForgePreservingKeepsCustomStructureAndAppliesPalette() throws {
        var existing = StudioTheme()
        existing.shape = .petal
        existing.scale = 1.12
        existing.curve = 0.78
        existing.shoulder = 0.32
        existing.texture = UUID()
        var safariPetal = StudioTheme.Petal()
        safariPetal.color = "#AA33CC"
        safariPetal.length = 0.92
        safariPetal.iconScale = 1.04
        safariPetal.mount = .drop
        var finderPetal = StudioTheme.Petal()
        finderPetal.mount = .tile
        existing.petals = [
            "com.apple.Safari": safariPetal,
            "com.apple.Finder": finderPetal,
        ]
        existing.backdrop = .pond
        existing.picture = UUID()
        existing.cropX = 0.25
        existing.cropY = 0.75
        existing.clock = StudioTheme.Widget(x: 0.12, y: 0.88)
        existing.clock.visible = true
        existing.clock.scale = 1.25
        existing.agents = StudioTheme.Widget(x: 0.82, y: 0.18)
        existing.agents.visible = true
        existing.agents.scale = 0.85
        existing.waitingOnly = true
        existing.ripple = false

        for mood in StudioForgeMood.allCases {
            let expectedPalette = StudioThemeForge.forge(hueDegrees: 210, shape: .petal, mood: mood)
            let forged = try StudioThemeForge.forge(hueDegrees: 210, mood: mood, preserving: existing).validated()

            XCTAssertEqual(forged.shape, existing.shape)
            XCTAssertEqual(forged.scale, existing.scale)
            XCTAssertEqual(forged.curve, existing.curve)
            XCTAssertEqual(forged.shoulder, existing.shoulder)
            XCTAssertEqual(forged.texture, existing.texture)
            XCTAssertEqual(forged.petals, existing.petals)
            XCTAssertEqual(forged.picture, existing.picture)
            XCTAssertEqual(forged.cropX, existing.cropX)
            XCTAssertEqual(forged.cropY, existing.cropY)
            XCTAssertEqual(forged.clock, existing.clock)
            XCTAssertEqual(forged.agents, existing.agents)
            XCTAssertEqual(forged.waitingOnly, existing.waitingOnly)
            XCTAssertEqual(forged.ripple, existing.ripple)

            XCTAssertEqual(forged.color, expectedPalette.color)
            XCTAssertEqual(forged.backgroundColor, expectedPalette.backgroundColor)
            XCTAssertEqual(forged.backdrop, expectedPalette.backdrop)
            XCTAssertEqual(forged.dim, expectedPalette.dim)
            XCTAssertEqual(forged.opacity, expectedPalette.opacity)
            assertStrictHex(forged.color)
            assertStrictHex(forged.backgroundColor)
        }
    }

    func testForgePreservingKeepsImageBackdropWhenPicturePresent() throws {
        var withImage = StudioTheme()
        withImage.shape = .leaf
        withImage.backdrop = .image
        withImage.picture = UUID()
        withImage.cropX = 0.3
        withImage.cropY = 0.7

        for mood in StudioForgeMood.allCases {
            let expected = StudioThemeForge.forge(hueDegrees: 140, shape: .leaf, mood: mood)
            let forged = try StudioThemeForge.forge(hueDegrees: 140, mood: mood, preserving: withImage).validated()
            XCTAssertEqual(forged.backdrop, .image)
            XCTAssertEqual(forged.picture, withImage.picture)
            XCTAssertEqual(forged.cropX, withImage.cropX)
            XCTAssertEqual(forged.cropY, withImage.cropY)
            XCTAssertEqual(forged.color, expected.color)
            XCTAssertEqual(forged.backgroundColor, expected.backgroundColor)
            XCTAssertEqual(forged.dim, expected.dim)
            XCTAssertEqual(forged.opacity, expected.opacity)
        }

        // An `.image` backdrop with no picture reference falls back to the mood
        // backdrop so the forged theme always validates.
        var brokenImage = StudioTheme()
        brokenImage.shape = .glass
        brokenImage.backdrop = .image
        brokenImage.picture = nil

        for mood in StudioForgeMood.allCases {
            let expected = StudioThemeForge.forge(hueDegrees: 45, shape: .glass, mood: mood)
            let forged = try StudioThemeForge.forge(hueDegrees: 45, mood: mood, preserving: brokenImage).validated()
            XCTAssertEqual(forged.backdrop, expected.backdrop)
        }
    }

    func testForgePreservingRespectsEveryShape() throws {
        for shape in StudioTheme.Shape.allCases {
            var existing = StudioTheme()
            existing.shape = shape
            existing.curve = 0.22
            existing.shoulder = 0.88
            for mood in StudioForgeMood.allCases {
                let forged = try StudioThemeForge.forge(hueDegrees: 300, mood: mood, preserving: existing).validated()
                XCTAssertEqual(forged.shape, shape)
                XCTAssertEqual(forged.curve, 0.22)
                XCTAssertEqual(forged.shoulder, 0.88)
            }
        }
    }

    private static func rgb(from hex: String) -> (r: Double, g: Double, b: Double) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }
}
