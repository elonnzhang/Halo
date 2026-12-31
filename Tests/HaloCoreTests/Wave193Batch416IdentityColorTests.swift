import XCTest
import HaloCore

final class Wave193Batch416IdentityColorTests: XCTestCase {
    // Independent CSS Color 4 reference OKLCH -> sRGB conversion for valid
    // [0, 1] x [0, 0.5] x [0, 360) inputs to verify bit-for-bit parity.
    private func referenceValidOKLCHToSRGB(
        lightness: Double,
        chroma: Double,
        hue: Double
    ) -> (r: Double, g: Double, b: Double) {
        let h = hue * .pi / 180.0
        let a = chroma * cos(h)
        let b = chroma * sin(h)

        let l = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b

        let lc = l * l * l
        let mc = m * m * m
        let sc = s * s * s

        let lr = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let lg = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let lb = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc

        func linearToSRGB(_ c: Double) -> Double {
            guard c.isFinite else { return 0 }
            let clamped = max(0.0, min(1.0, c))
            return clamped <= 0.0031308
                ? 12.92 * clamped
                : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
        }

        return (linearToSRGB(lr), linearToSRGB(lg), linearToSRGB(lb))
    }

    func test_toSRGB_validRangeColorsHaveBitExactParity() {
        let lightnesses: [Double] = [0.0, 0.2, 0.5, 0.65, 0.85, 1.0]
        let chromas: [Double] = [0.0, 0.045, 0.12, 0.24, 0.5]
        let hues: [Double] = [0.0, 24.0, 145.5, 248.0, 338.0, 359.999]

        for l in lightnesses {
            for c in chromas {
                for h in hues {
                    let color = IdentityColor(lightness: l, chroma: c, hue: h)
                    let actual = color.toSRGB()
                    let expected = referenceValidOKLCHToSRGB(lightness: l, chroma: c, hue: h)

                    XCTAssertEqual(actual.r.bitPattern, expected.r.bitPattern, "r bit mismatch for (\(l), \(c), \(h))")
                    XCTAssertEqual(actual.g.bitPattern, expected.g.bitPattern, "g bit mismatch for (\(l), \(c), \(h))")
                    XCTAssertEqual(actual.b.bitPattern, expected.b.bitPattern, "b bit mismatch for (\(l), \(c), \(h))")
                }
            }
        }
    }

    func test_toSRGB_negativeChromaYieldsAchromaticGreyWithoutHueFlip() {
        let expectedGrey = IdentityColor(lightness: 0.65, chroma: 0.0, hue: 0.0).toSRGB()

        // Constructed directly with negative chroma
        let constructed = IdentityColor(lightness: 0.65, chroma: -0.2, hue: 30.0)
        let constructedRGB = constructed.toSRGB()
        XCTAssertEqual(constructedRGB.r, constructedRGB.g, accuracy: 1e-12)
        XCTAssertEqual(constructedRGB.g, constructedRGB.b, accuracy: 1e-12)
        XCTAssertEqual(constructedRGB.r.bitPattern, expectedGrey.r.bitPattern)
        XCTAssertEqual(constructedRGB.g.bitPattern, expectedGrey.g.bitPattern)
        XCTAssertEqual(constructedRGB.b.bitPattern, expectedGrey.b.bitPattern)

        // Mutated after construction to negative chroma
        var mutated = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 210.0)
        mutated.chroma = -0.35
        let mutatedRGB = mutated.toSRGB()
        XCTAssertEqual(mutatedRGB.r, mutatedRGB.g, accuracy: 1e-12)
        XCTAssertEqual(mutatedRGB.g, mutatedRGB.b, accuracy: 1e-12)
        XCTAssertEqual(mutatedRGB.r.bitPattern, expectedGrey.r.bitPattern)
    }

    func test_toSRGB_hugeFiniteLightnessClampsToWhiteInsteadOfNaNBlack() {
        for huge in [1e150, 1e200] {
            let constructed = IdentityColor(lightness: huge, chroma: 0.0, hue: 0.0)
            let rgb = constructed.toSRGB()
            XCTAssertEqual(rgb.r, 1.0, accuracy: 1e-12, "huge lightness \(huge) should yield white, not NaN-black")
            XCTAssertEqual(rgb.g, 1.0, accuracy: 1e-12)
            XCTAssertEqual(rgb.b, 1.0, accuracy: 1e-12)
            XCTAssertFalse(constructed.prefersLightForeground)

            var mutated = IdentityColor(lightness: 0.5, chroma: 0.0, hue: 120.0)
            mutated.lightness = huge
            let mutatedRGB = mutated.toSRGB()
            XCTAssertEqual(mutatedRGB.r, 1.0, accuracy: 1e-12)
            XCTAssertEqual(mutatedRGB.g, 1.0, accuracy: 1e-12)
            XCTAssertEqual(mutatedRGB.b, 1.0, accuracy: 1e-12)

            // Chromatic color with huge lightness should match clamped L=1.0 rather than collapsing to black.
            let chromaticHuge = IdentityColor(lightness: huge, chroma: 0.15, hue: 140.0)
            let expectedClamped = IdentityColor(lightness: 1.0, chroma: 0.15, hue: 140.0).toSRGB()
            let chromaticRGB = chromaticHuge.toSRGB()
            XCTAssertEqual(chromaticRGB.r.bitPattern, expectedClamped.r.bitPattern)
            XCTAssertEqual(chromaticRGB.g.bitPattern, expectedClamped.g.bitPattern)
            XCTAssertEqual(chromaticRGB.b.bitPattern, expectedClamped.b.bitPattern)
        }
    }

    func test_toSRGB_negativeLightnessClampsToBlack() {
        for negative in [-0.5, -10.0, -1e150] {
            let constructed = IdentityColor(lightness: negative, chroma: 0.0, hue: 0.0)
            let rgb = constructed.toSRGB()
            XCTAssertEqual(rgb.r, 0.0, accuracy: 1e-12)
            XCTAssertEqual(rgb.g, 0.0, accuracy: 1e-12)
            XCTAssertEqual(rgb.b, 0.0, accuracy: 1e-12)
            XCTAssertTrue(constructed.prefersLightForeground)

            var mutated = IdentityColor(lightness: 0.8, chroma: 0.0, hue: 45.0)
            mutated.lightness = negative
            let mutatedRGB = mutated.toSRGB()
            XCTAssertEqual(mutatedRGB.r, 0.0, accuracy: 1e-12)
            XCTAssertEqual(mutatedRGB.g, 0.0, accuracy: 1e-12)
            XCTAssertEqual(mutatedRGB.b, 0.0, accuracy: 1e-12)
        }
    }

    func test_toSRGB_zeroChromaWithNaNHuePreservesNeutralGreyAndForegroundPolarity() {
        for (lightness, expectedPrefersLight) in [(0.85, false), (0.25, true)] {
            let reference = IdentityColor(lightness: lightness, chroma: 0.0, hue: 0.0)
            let refRGB = reference.toSRGB()

            for nonFiniteHue in [Double.nan, .infinity, -.infinity] {
                var color = IdentityColor(lightness: lightness, chroma: 0.0, hue: 0.0)
                color.hue = nonFiniteHue

                let rgb = color.toSRGB()
                XCTAssertEqual(rgb.r, rgb.g, accuracy: 1e-12)
                XCTAssertEqual(rgb.g, rgb.b, accuracy: 1e-12)
                XCTAssertEqual(rgb.r.bitPattern, refRGB.r.bitPattern)
                XCTAssertEqual(rgb.g.bitPattern, refRGB.g.bitPattern)
                XCTAssertEqual(rgb.b.bitPattern, refRGB.b.bitPattern)
                XCTAssertEqual(color.prefersLightForeground, expectedPrefersLight)
                XCTAssertEqual(color.prefersLightForeground, reference.prefersLightForeground)
            }
        }
    }

    func test_toSRGB_mutatedNonFiniteLightnessAndChromaMatchSanitized() {
        for nonFinite in [Double.nan, .infinity, -.infinity] {
            var dirty = IdentityColor(lightness: 0.6, chroma: 0.15, hue: 120.0)
            dirty.lightness = nonFinite
            dirty.chroma = nonFinite
            dirty.hue = nonFinite

            let actual = dirty.toSRGB()
            let expected = dirty.sanitized().toSRGB()
            XCTAssertEqual(actual.r.bitPattern, expected.r.bitPattern)
            XCTAssertEqual(actual.g.bitPattern, expected.g.bitPattern)
            XCTAssertEqual(actual.b.bitPattern, expected.b.bitPattern)
        }
    }
}
