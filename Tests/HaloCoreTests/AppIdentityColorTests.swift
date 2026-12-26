import XCTest
import CoreGraphics
#if canImport(CoreImage)
import CoreImage
#endif
@testable import HaloCore

final class AppIdentityColorTests: XCTestCase {

    // MARK: - OKLCH round-trip

    func test_oklch_roundTripsPureRedThroughOKLab() {
        let red = IdentityColor.fromSRGB(r: 1.0, g: 0.0, b: 0.0)
        // Pure sRGB red lands near oklch(62.8% 0.258 29.2°)
        XCTAssertEqual(red.lightness, 0.628, accuracy: 0.01)
        XCTAssertEqual(red.chroma, 0.258, accuracy: 0.01)
        XCTAssertEqual(red.hue, 29.2, accuracy: 1.0)
    }

    func test_oklch_handlesPureBlue() {
        let blue = IdentityColor.fromSRGB(r: 0.0, g: 0.0, b: 1.0)
        XCTAssertEqual(blue.lightness, 0.452, accuracy: 0.01)
        XCTAssertEqual(blue.hue, 264.0, accuracy: 1.5)
    }

    // MARK: - Resolver: candidate handling

    func test_resolver_nilCandidateBecomesNeutralChroma() {
        // v1.1: nil candidates (extractor failed / empty slot) collapse to a
        // chroma-0 neutral instead of borrowing from a palette. The wheel
        // never shows a colour the app didn't earn from its own icon.
        let resolver = IdentityConflictResolver()
        let resolved = resolver.resolve(
            candidates: [nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3],
            n: 4
        )
        for color in resolved {
            XCTAssertEqual(color.chroma, 0.0, accuracy: 0.001,
                           "nil candidate should produce chroma-0 neutral, got \(color)")
        }
    }

    func test_resolver_lowChromaCandidateIsPreserved() {
        // v1.1: extractor results pass through untouched, even when their
        // chroma is below the old 0.12 floor — pastel-gradient apps (Dia,
        // Notion light theme, …) now show their actual faint tint instead
        // of being hijacked by a Hue-8 fallback slot colour.
        let pastel = IdentityColor(lightness: 0.7, chroma: 0.05, hue: 50)
        let resolver = IdentityConflictResolver()
        let resolved = resolver.resolve(
            candidates: [pastel, nil, nil, nil],
            usageOrder: [0, 1, 2, 3],
            n: 4
        )
        XCTAssertEqual(resolved[0].chroma, 0.05, accuracy: 0.001,
                       "low-chroma candidate must be kept, not replaced")
        XCTAssertEqual(resolved[0].hue, 50, accuracy: 0.5)
    }

    // MARK: - Resolver: conflict push

    func test_resolver_conflictPushesLowerFrequencyHue() {
        // N=8 → threshold 360/8 * 0.6 = 27°
        // slot 0 = 45° (high-freq), slot 1 = 55° (low-freq, conflict)
        let highFreq = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 45)
        let lowFreq  = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 55)
        let resolver = IdentityConflictResolver()

        let resolved = resolver.resolve(
            candidates: [highFreq, lowFreq, nil, nil, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7], // slot 0 has higher frequency
            n: 8
        )

        XCTAssertEqual(resolved[0].hue, 45, accuracy: 0.01,
                       "high-frequency slot should keep its original hue")
        // push by 360/N * 0.4 = 18°  → 55 + 18 = 73
        XCTAssertEqual(resolved[1].hue, 73, accuracy: 0.5,
                       "low-frequency conflicting slot should be pushed by 360°/N × 0.4 = 18°")
    }

    func test_resolver_nonConflictingHuesArePreserved() {
        // 70° apart at N=8 (threshold 27°) → safe
        let a = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 100)
        let b = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 170)
        let resolver = IdentityConflictResolver()

        let resolved = resolver.resolve(
            candidates: [a, b, nil, nil, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )

        XCTAssertEqual(resolved[0].hue, 100, accuracy: 0.01)
        XCTAssertEqual(resolved[1].hue, 170, accuracy: 0.01)
    }

    func test_resolver_pushIsCappedAtOnePerPass_evenAgainstChainOfNeighbours() {
        // Regression: previously a single slot could chain N-1 +pushAmount
        // shifts in one resolve pass, taking a green icon (~145°) all the way
        // to pink (~321°). Cap is one push per pass.
        let target = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 195)
        let neighbours = stride(from: 200.0, through: 290.0, by: 15.0).map {
            IdentityColor(lightness: 0.7, chroma: 0.2, hue: $0)
        }
        let candidates: [IdentityColor?] = neighbours.map { $0 } + [target]
        let resolver = IdentityConflictResolver()

        let resolved = resolver.resolve(
            candidates: candidates,
            usageOrder: Array(0..<8),
            n: 8
        )

        // Capped: target shifts by at most one pushAmount (18° at N=8).
        XCTAssertEqual(resolved[7].hue, 213, accuracy: 0.5,
                       "low-frequency slot should be pushed by exactly one pushAmount, not cascade")
    }

    func test_resolver_neutralSlotsDoNotParticipateInConflict() {
        // A chroma-0 neutral has no hue identity; it must not trigger pushes
        // for or against itself.
        let coloured = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 10)
        let resolver = IdentityConflictResolver()
        let resolved = resolver.resolve(
            candidates: [nil, coloured, nil, nil],
            usageOrder: [0, 1, 2, 3],
            n: 4
        )
        XCTAssertEqual(resolved[1].hue, 10, accuracy: 0.01,
                       "coloured slot must not be pushed by neutral neighbours")
        XCTAssertEqual(resolved[0].chroma, 0, accuracy: 0.001)
        XCTAssertEqual(resolved[2].chroma, 0, accuracy: 0.001)
        XCTAssertEqual(resolved[3].chroma, 0, accuracy: 0.001)
    }

    func test_resolver_zeroSlots_returnsEmptySafely() {
        let resolver = IdentityConflictResolver()
        XCTAssertEqual(resolver.resolve(candidates: [], usageOrder: [], n: 0), [])
    }

    func test_resolver_outOfBoundsAndDuplicateUsageOrder_neverTrapsOrSelfConflicts() {
        let highFreq = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 45)
        let lowFreq = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 55)
        let distinct = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 220)
        let resolver = IdentityConflictResolver()

        // N = 4 -> threshold 54°, pushAmount 36°
        // Duplicate slot 0 must not push itself; OOB indices (-5, 4, 99) must be ignored.
        let resolved = resolver.resolve(
            candidates: [highFreq, lowFreq, distinct, nil],
            usageOrder: [-5, 0, 99, 0, 1, 1, 4, 2, 3],
            n: 4
        )

        XCTAssertEqual(resolved.count, 4)
        XCTAssertEqual(resolved[0].hue, 45, accuracy: 0.01)
        XCTAssertEqual(resolved[1].hue, 91, accuracy: 0.5)
        XCTAssertEqual(resolved[2].hue, 220, accuracy: 0.01)
        XCTAssertEqual(resolved[3].chroma, 0, accuracy: 0.001)
    }

    func test_fromSRGB_andInit_guardNonFiniteAndOutOfRangeValues() {
        let nanRGB = IdentityColor.fromSRGB(r: .nan, g: .infinity, b: -.infinity)
        XCTAssertTrue(nanRGB.lightness.isFinite && (0.0...1.0).contains(nanRGB.lightness))
        XCTAssertTrue(nanRGB.chroma.isFinite && (0.0...0.5).contains(nanRGB.chroma))
        XCTAssertTrue(nanRGB.hue.isFinite && nanRGB.hue >= 0 && nanRGB.hue < 360)

        let outOfRange = IdentityColor.fromSRGB(r: -1.0, g: 2.0, b: 0.5)
        let clampedEquiv = IdentityColor.fromSRGB(r: 0.0, g: 1.0, b: 0.5)
        XCTAssertEqual(outOfRange.lightness, clampedEquiv.lightness, accuracy: 1e-12)
        XCTAssertEqual(outOfRange.chroma, clampedEquiv.chroma, accuracy: 1e-12)
        XCTAssertEqual(outOfRange.hue, clampedEquiv.hue, accuracy: 1e-12)

        let nonFiniteInit = IdentityColor(lightness: .nan, chroma: .infinity, hue: -.infinity)
        XCTAssertEqual(nonFiniteInit, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0))
    }

    // MARK: - Sanitization, non-finite guards & persistence safety (Wave-12 P1 #2)

    func test_wrapHue_guardsNonFiniteAndHalfOpenRange() {
        XCTAssertEqual(IdentityColor.wrapHue(.nan), 0)
        XCTAssertEqual(IdentityColor.wrapHue(.infinity), 0)
        XCTAssertEqual(IdentityColor.wrapHue(-.infinity), 0)
        XCTAssertEqual(IdentityColor.wrapHue(-0.0), 0)
        XCTAssertEqual(IdentityColor.wrapHue(360), 0)
        XCTAssertEqual(IdentityColor.wrapHue(-30), 330, accuracy: 1e-12)
        let tinyNeg = IdentityColor.wrapHue(-1e-20)
        XCTAssertGreaterThanOrEqual(tinyNeg, 0)
        XCTAssertLessThan(tinyNeg, 360)
    }

    func test_sanitized_clampsAndReplacesNonFiniteValues() {
        // Mutate `var` properties after init so `.sanitized()` is tested directly
        // even though `init` also normalizes non-finite arguments.
        var rawNan = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        rawNan.lightness = .nan
        rawNan.chroma = .nan
        rawNan.hue = .nan
        let nanColor = rawNan.sanitized()
        XCTAssertEqual(nanColor, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0))

        var rawInf = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        rawInf.lightness = .infinity
        rawInf.chroma = -.infinity
        rawInf.hue = .infinity
        let infColor = rawInf.sanitized()
        XCTAssertEqual(infColor, IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0))

        let extreme = IdentityColor(lightness: 1e200, chroma: 99.0, hue: -45.0).sanitized()
        XCTAssertEqual(extreme.lightness, 1.0)
        XCTAssertEqual(extreme.chroma, 0.5)
        XCTAssertEqual(extreme.hue, 315.0, accuracy: 1e-12)

        let negative = IdentityColor(lightness: -2.0, chroma: -0.3, hue: 750.0).sanitized()
        XCTAssertEqual(negative.lightness, 0.0)
        XCTAssertEqual(negative.chroma, 0.0)
        XCTAssertEqual(negative.hue, 30.0, accuracy: 1e-12)

        // Chroma 0.5 must be preserved (used by existing profile override tests).
        let boundary = IdentityColor(lightness: 0.6, chroma: 0.5, hue: 30).sanitized()
        XCTAssertEqual(boundary, IdentityColor(lightness: 0.6, chroma: 0.5, hue: 30))
    }

    func test_toSRGB_handlesNonFiniteAndExtremeValuesSafely() {
        var mutatedNan = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        mutatedNan.lightness = .nan
        mutatedNan.chroma = .nan
        mutatedNan.hue = .nan

        var mutatedPosInf = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        mutatedPosInf.lightness = .infinity
        mutatedPosInf.chroma = .infinity
        mutatedPosInf.hue = .infinity

        var mutatedNegInf = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        mutatedNegInf.lightness = -.infinity
        mutatedNegInf.chroma = -.infinity
        mutatedNegInf.hue = -.infinity

        let pathological = [
            IdentityColor(lightness: 1e200, chroma: 1e200, hue: 45),
            mutatedNan,
            mutatedPosInf,
            mutatedNegInf,
        ]
        for color in pathological {
            let rgb = color.toSRGB()
            XCTAssertTrue(rgb.r.isFinite && (0.0...1.0).contains(rgb.r))
            XCTAssertTrue(rgb.g.isFinite && (0.0...1.0).contains(rgb.g))
            XCTAssertTrue(rgb.b.isFinite && (0.0...1.0).contains(rgb.b))
        }
    }

    func test_codableDecode_sanitizesExtremeJSONValuesAndProducesFiniteSRGB() throws {
        let json = """
        {"lightness": 1e200, "chroma": 1e200, "hue": 750.0}
        """
        let decoded = try JSONDecoder().decode(IdentityColor.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.lightness, 1.0)
        XCTAssertEqual(decoded.chroma, 0.5)
        XCTAssertEqual(decoded.hue, 30.0, accuracy: 1e-12)

        let rgb = decoded.toSRGB()
        XCTAssertTrue(rgb.r.isFinite && (0.0...1.0).contains(rgb.r))
        XCTAssertTrue(rgb.g.isFinite && (0.0...1.0).contains(rgb.g))
        XCTAssertTrue(rgb.b.isFinite && (0.0...1.0).contains(rgb.b))

        // Re-encoding must succeed cleanly.
        let reencoded = try JSONEncoder().encode(decoded)
        let roundTripped = try JSONDecoder().decode(IdentityColor.self, from: reencoded)
        XCTAssertEqual(roundTripped, decoded)

        let negativeJSON = """
        {"lightness": -5.0, "chroma": -10.0, "hue": -90.0}
        """
        let decodedNeg = try JSONDecoder().decode(IdentityColor.self, from: Data(negativeJSON.utf8))
        XCTAssertEqual(decodedNeg, IdentityColor(lightness: 0.0, chroma: 0.0, hue: 270.0))
    }

    @MainActor
    func test_setTintAndIdentityOverride_withNonFiniteValues_neverBreaksProfilePersistence() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let profileID = prefs.activeProfileID

        var badTint = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        badTint.lightness = .nan
        badTint.chroma = .infinity
        badTint.hue = -.infinity

        var badOverride = IdentityColor(lightness: 0.6, chroma: 0.2, hue: 120)
        badOverride.lightness = -.infinity
        badOverride.chroma = .nan
        badOverride.hue = .nan

        prefs.setTint(badTint, for: profileID)
        prefs.setIdentityOverride(badOverride, for: "com.apple.Safari")
        prefs.renameProfile(profileID, to: "Survives")

        let expected = IdentityColor(lightness: 0.5, chroma: 0.0, hue: 0.0)
        XCTAssertEqual(prefs.activeProfile.tint, expected)
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari"), expected)

        // Fresh AppPreferences must see persisted profile name + sanitized colors.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.activeProfile.name, "Survives")
        XCTAssertEqual(reloaded.activeProfile.tint, expected)
        XCTAssertEqual(reloaded.identityOverride(for: "com.apple.Safari"), expected)
    }

    // MARK: - DominantColorExtractor buffer & extent safety guards

    func test_dominantColorExtractor_rejectsNonRGBA8PreRasterizedBitmapsSafely() throws {
        let extractor = DominantColorExtractor()

        // 8-bit grayscale bitmap (bitsPerPixel == 8, bytesPerRow == 16): must return nil without OOB read.
        let graySpace = CGColorSpaceCreateDeviceGray()
        let grayContext = try XCTUnwrap(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        grayContext.setFillColor(gray: 0.5, alpha: 1.0)
        grayContext.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let grayImage = try XCTUnwrap(grayContext.makeImage())
        XCTAssertEqual(grayImage.bitsPerPixel, 8)
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: grayImage))

        // 24-bit RGB bitmap (bitsPerPixel == 24): must also return nil safely.
        let rgbBytes = Data(repeating: 200, count: 16 * 16 * 3)
        let rgbProvider = try XCTUnwrap(CGDataProvider(data: rgbBytes as CFData))
        let srgbSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let rgbImage = try XCTUnwrap(CGImage(
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: 16 * 3,
            space: srgbSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: rgbProvider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: rgbImage))

        // 64-bit RGBA bitmap (bitsPerComponent == 16, bitsPerPixel == 64): must return nil safely.
        let rgba64Bytes = Data(repeating: 255, count: 16 * 16 * 8)
        let rgba64Provider = try XCTUnwrap(CGDataProvider(data: rgba64Bytes as CFData))
        let rgba64Image = try XCTUnwrap(CGImage(
            width: 16,
            height: 16,
            bitsPerComponent: 16,
            bitsPerPixel: 64,
            bytesPerRow: 16 * 8,
            space: srgbSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: rgba64Provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: rgba64Image))

        // If CoreGraphics permits constructing a truncated backing buffer, extractor must reject it safely.
        let shortBytes = Data(repeating: 255, count: 16)
        if let shortProvider = CGDataProvider(data: shortBytes as CFData),
           let truncatedImage = CGImage(
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: 16 * 4,
            space: srgbSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: shortProvider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
           ) {
            XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: truncatedImage))
        }

        // Valid 32-bit RGBA8 pre-rasterized bitmap still extracts its dominant colour.
        let rgbaContext = try XCTUnwrap(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        rgbaContext.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
        rgbaContext.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let rgbaImage = try XCTUnwrap(rgbaContext.makeImage())
        XCTAssertNotNil(extractor.extract(fromPreRasterizedBitmap: rgbaImage))
    }

    #if canImport(CoreImage)
    func test_dominantColorExtractor_handlesEmptyAndInfiniteCIImageSafely() {
        let extractor = DominantColorExtractor()

        XCTAssertNil(extractor.extract(from: CIImage.empty()))
        XCTAssertNil(extractor.extract(from: CIImage(color: .red)))

        // Valid finite chromatic CIImage still extracts properly.
        let finiteRed = CIImage(color: CIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let extracted = extractor.extract(from: finiteRed)
        XCTAssertNotNil(extracted)
    }
    #endif
}
