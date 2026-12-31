import Foundation
import XCTest
@testable import HaloCore

final class Wave178ColorPipelineTests: XCTestCase {

    // MARK: - Task 385-A: Directional push-away & deterministic lockedOrder

    func test_resolver_pushesAwayWhenLowerFreqSlotIsCounterClockwiseOfHigherFreq() {
        // N=8 → conflictThreshold = 27°, pushAmount = 18°
        // Slot 0 = 258° (high-freq), Slot 1 = 240° (low-freq, 18° counter-clockwise).
        // Must push counter-clockwise to 222° (36° gap), not clockwise onto 258° (0° gap).
        let highFreq = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 258)
        let lowFreq = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 240)
        let resolver = IdentityConflictResolver()

        let resolved = resolver.resolve(
            candidates: [highFreq, lowFreq, nil, nil, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )

        XCTAssertEqual(resolved[0].hue, 258, accuracy: 0.01)
        XCTAssertEqual(resolved[1].hue, 222, accuracy: 0.01)
        XCTAssertEqual(IdentityColor.hueDistance(resolved[0].hue, resolved[1].hue), 36, accuracy: 0.01)
    }

    func test_resolver_pushesAwayAcrossZero360WrapBoundary() {
        // N=8 → conflictThreshold = 27°, pushAmount = 18°
        let resolver = IdentityConflictResolver()

        // (5°, 355°): 355° is 10° counter-clockwise of 5° → pushes to 337° (28° gap).
        let ccwResolved = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.18, hue: 5),
                IdentityColor(lightness: 0.65, chroma: 0.18, hue: 355),
                nil, nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(ccwResolved[0].hue, 5, accuracy: 0.01)
        XCTAssertEqual(ccwResolved[1].hue, 337, accuracy: 0.01)
        XCTAssertEqual(IdentityColor.hueDistance(ccwResolved[0].hue, ccwResolved[1].hue), 28, accuracy: 0.01)

        // (355°, 5°): 5° is 10° clockwise of 355° → pushes to 23° (28° gap).
        let cwResolved = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.18, hue: 355),
                IdentityColor(lightness: 0.65, chroma: 0.18, hue: 5),
                nil, nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(cwResolved[0].hue, 355, accuracy: 0.01)
        XCTAssertEqual(cwResolved[1].hue, 23, accuracy: 0.01)
        XCTAssertEqual(IdentityColor.hueDistance(cwResolved[0].hue, cwResolved[1].hue), 28, accuracy: 0.01)
    }

    func test_resolver_multipleConflictingNeighbors_deterministicByUsageOrder() {
        // N=8 → conflictThreshold = 27°, pushAmount = 18°
        // Slot 0 = 200° and Slot 1 = 170° are 30° apart (no conflict with each other).
        // Slot 2 = 185° conflicts with BOTH (15° from 200° and 15° from 170°).
        // Because usageOrder puts Slot 0 (200°) first, Slot 2 must deterministically
        // push away from 200° to 167° every single time.
        let candidates: [IdentityColor?] = [
            IdentityColor(lightness: 0.65, chroma: 0.18, hue: 200),
            IdentityColor(lightness: 0.65, chroma: 0.18, hue: 170),
            IdentityColor(lightness: 0.65, chroma: 0.18, hue: 185),
            nil, nil, nil, nil, nil,
        ]
        let usageOrder = [0, 1, 2, 3, 4, 5, 6, 7]
        let resolver = IdentityConflictResolver()

        for iteration in 0..<100 {
            let resolved = resolver.resolve(candidates: candidates, usageOrder: usageOrder, n: 8)
            XCTAssertEqual(resolved[0].hue, 200, accuracy: 0.01, "iteration \(iteration)")
            XCTAssertEqual(resolved[1].hue, 170, accuracy: 0.01, "iteration \(iteration)")
            XCTAssertEqual(resolved[2].hue, 167, accuracy: 0.01, "iteration \(iteration)")
        }
    }

    // MARK: - Task 385-B: Circular adjacent 2-bin window in DominantColorExtractor

    func test_extractor_straddling15DegreeBoundary_beatsSmallerSingleBinAccent() throws {
        let extractor = DominantColorExtractor()
        // All three hues at L=0.62, C=0.10 sit well inside the sRGB gamut so their
        // per-pixel chroma weights match and hues survive 8-bit quantization cleanly.
        let primaryA = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 28)   // bin 1 [15°..30°)
        let primaryB = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 32)   // bin 2 [30°..45°)
        let accent = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 215)    // bin 14 [210°..225°)

        // 100 pixels (10×10): 30% at 28° + 30% at 32° (= 60% straddling 30°) vs 40% at 215°.
        let bytes = makeRGBA8Buffer(segments: [
            (primaryA, 30),
            (primaryB, 30),
            (accent, 40),
        ])

        let extracted = try XCTUnwrap(extractRGBA8(extractor, bytes: bytes, width: 10, height: 10))
        XCTAssertLessThanOrEqual(
            IdentityColor.hueDistance(extracted.hue, 30.0),
            6.0,
            "60% primary straddling 30° boundary should beat 40% single-bin accent, got hue \(extracted.hue)°"
        )
    }

    func test_extractor_straddlingZero360Seam_combinesCircularly() throws {
        let extractor = DominantColorExtractor()
        let seamLow = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 358)   // bin 23 [345°..360°)
        let seamHigh = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 2)    // bin 0 [0°..15°)
        let green = rgba8Pixel(lightness: 0.62, chroma: 0.10, hue: 145)     // bin 9 [135°..150°)

        // 1. 60% red straddling 360°/0° (30% 358° + 30% 2°) vs 40% green (145°).
        let mixedBytes = makeRGBA8Buffer(segments: [
            (seamLow, 30),
            (seamHigh, 30),
            (green, 40),
        ])
        let mixedExtracted = try XCTUnwrap(extractRGBA8(extractor, bytes: mixedBytes, width: 10, height: 10))
        XCTAssertLessThanOrEqual(
            IdentityColor.hueDistance(mixedExtracted.hue, 0.0),
            6.0,
            "60% red straddling 0°/360° seam should beat 40% green, got hue \(mixedExtracted.hue)°"
        )

        // 2. Pure 50%/50% (358° + 2°) converges cleanly near 0°.
        let pureSeamBytes = makeRGBA8Buffer(segments: [
            (seamLow, 50),
            (seamHigh, 50),
        ])
        let pureSeamExtracted = try XCTUnwrap(extractRGBA8(extractor, bytes: pureSeamBytes, width: 10, height: 10))
        XCTAssertLessThanOrEqual(
            IdentityColor.hueDistance(pureSeamExtracted.hue, 0.0),
            4.0,
            "50%/50% 358°+2° should converge near 0°, got hue \(pureSeamExtracted.hue)°"
        )

        // 3. Pure single-bin solid color matches exact single-bin RGB extraction.
        let solidPixel: (UInt8, UInt8, UInt8, UInt8) = (210, 88, 42, 255)
        let solidBytes = makeRGBA8Buffer(segments: [(solidPixel, 100)])
        let solidExtracted = try XCTUnwrap(extractRGBA8(extractor, bytes: solidBytes, width: 10, height: 10))
        let expectedSolid = IdentityColor.fromSRGB(
            r: Double(solidPixel.0) / 255.0,
            g: Double(solidPixel.1) / 255.0,
            b: Double(solidPixel.2) / 255.0
        )
        XCTAssertEqual(solidExtracted.lightness, expectedSolid.lightness, accuracy: 1e-12)
        XCTAssertEqual(solidExtracted.chroma, expectedSolid.chroma, accuracy: 1e-12)
        XCTAssertEqual(solidExtracted.hue, expectedSolid.hue, accuracy: 1e-12)
    }

    func test_extractor_allNeutralGrayOrTransparentRGBA8_returnsNil() {
        let extractor = DominantColorExtractor()

        let grayBytes = makeRGBA8Buffer(segments: [((128, 128, 128, 255), 100)])
        XCTAssertNil(extractRGBA8(extractor, bytes: grayBytes, width: 10, height: 10))

        let transparentBytes = makeRGBA8Buffer(segments: [((255, 0, 0, 0), 100)])
        XCTAssertNil(extractRGBA8(extractor, bytes: transparentBytes, width: 10, height: 10))
    }

    // MARK: - Task 405: Chroma-aware upper lightness gate in DominantColorExtractor

    func test_extractor_vividBrightYellowAndNeonLimeOnWhiteCard_extractsBrandHue() throws {
        let extractor = DominantColorExtractor()
        let whiteCard: (UInt8, UInt8, UInt8, UInt8) = (0xFA, 0xFA, 0xFA, 255) // #FAFAFA
        let vividGlyphs: [(name: String, pixel: (UInt8, UInt8, UInt8, UInt8))] = [
            ("#FFFF00", (0xFF, 0xFF, 0x00, 255)),
            ("#FFFC00", (0xFF, 0xFC, 0x00, 255)),
            ("#FFEE00", (0xFF, 0xEE, 0x00, 255)),
            ("#FFF236", (0xFF, 0xF2, 0x36, 255)),
            ("#FFF066", (0xFF, 0xF0, 0x66, 255)),
            ("#CCFF00", (0xCC, 0xFF, 0x00, 255)),
        ]

        for glyph in vividGlyphs {
            let bytes = makeRGBA8Buffer(segments: [
                (whiteCard, 75),
                (glyph.pixel, 25),
            ])
            let extracted = try XCTUnwrap(
                extractRGBA8(extractor, bytes: bytes, width: 10, height: 10),
                "Expected non-nil extraction for vivid glyph \(glyph.name) on #FAFAFA card"
            )
            let expected = IdentityColor.fromSRGB(
                r: Double(glyph.pixel.0) / 255.0,
                g: Double(glyph.pixel.1) / 255.0,
                b: Double(glyph.pixel.2) / 255.0
            )
            XCTAssertLessThanOrEqual(
                IdentityColor.hueDistance(extracted.hue, expected.hue),
                3.0,
                "Vivid glyph \(glyph.name) hue drift exceeded 3°: got \(extracted.hue)°, expected \(expected.hue)°"
            )
        }
    }

    func test_extractor_whiteCreamAndPaleTintedCardBuffers_returnNil() {
        let extractor = DominantColorExtractor()
        let paleCards: [(name: String, pixel: (UInt8, UInt8, UInt8, UInt8))] = [
            ("#FFFFFF", (0xFF, 0xFF, 0xFF, 255)),
            ("#FAFAFA", (0xFA, 0xFA, 0xFA, 255)),
            ("#F5F5F7", (0xF5, 0xF5, 0xF7, 255)),
            ("#FFFDF5", (0xFF, 0xFD, 0xF5, 255)),
            ("#FFF5CC", (0xFF, 0xF5, 0xCC, 255)),
            ("#EEF6FF", (0xEE, 0xF6, 0xFF, 255)),
            ("#FFF0A8", (0xFF, 0xF0, 0xA8, 255)),
        ]

        for card in paleCards {
            let bytes = makeRGBA8Buffer(segments: [(card.pixel, 100)])
            XCTAssertNil(
                extractRGBA8(extractor, bytes: bytes, width: 10, height: 10),
                "Solid pale/card buffer \(card.name) must still return nil"
            )
        }
    }

    func test_extractor_brightYellowGlyphOnPaleCreamCard_extractsCleanlyWithoutContamination() throws {
        let extractor = DominantColorExtractor()
        let paleCream: (UInt8, UInt8, UInt8, UInt8) = (0xFF, 0xF5, 0xCC, 255) // #FFF5CC
        let brightYellow: (UInt8, UInt8, UInt8, UInt8) = (0xFF, 0xFC, 0x00, 255) // #FFFC00

        let bytes = makeRGBA8Buffer(segments: [
            (paleCream, 80),
            (brightYellow, 20),
        ])
        let extracted = try XCTUnwrap(extractRGBA8(extractor, bytes: bytes, width: 10, height: 10))
        let expected = IdentityColor.fromSRGB(
            r: Double(brightYellow.0) / 255.0,
            g: Double(brightYellow.1) / 255.0,
            b: Double(brightYellow.2) / 255.0
        )

        XCTAssertEqual(extracted.lightness, expected.lightness, accuracy: 1e-12)
        XCTAssertEqual(extracted.chroma, expected.chroma, accuracy: 1e-12)
        XCTAssertEqual(extracted.hue, expected.hue, accuracy: 1e-12)
    }

    // MARK: - Helpers

    private func rgba8Pixel(lightness: Double, chroma: Double, hue: Double) -> (UInt8, UInt8, UInt8, UInt8) {
        let rgb = IdentityColor(lightness: lightness, chroma: chroma, hue: hue).toSRGB()
        return (
            UInt8((min(max(rgb.r, 0), 1) * 255.0).rounded()),
            UInt8((min(max(rgb.g, 0), 1) * 255.0).rounded()),
            UInt8((min(max(rgb.b, 0), 1) * 255.0).rounded()),
            255
        )
    }

    private func makeRGBA8Buffer(segments: [((UInt8, UInt8, UInt8, UInt8), Int)]) -> [UInt8] {
        var bytes: [UInt8] = []
        let totalPixels = segments.reduce(0) { $0 + $1.1 }
        bytes.reserveCapacity(totalPixels * 4)
        for (px, count) in segments {
            for _ in 0..<count {
                bytes.append(px.0)
                bytes.append(px.1)
                bytes.append(px.2)
                bytes.append(px.3)
            }
        }
        return bytes
    }

    private func extractRGBA8(
        _ extractor: DominantColorExtractor,
        bytes: [UInt8],
        width: Int,
        height: Int
    ) -> IdentityColor? {
        bytes.withUnsafeBufferPointer { buf in
            guard let ptr = buf.baseAddress else { return nil }
            return extractor.extract(
                fromRGBA8Bytes: ptr,
                byteCount: buf.count,
                width: width,
                height: height,
                bytesPerRow: width * 4,
                bytesPerPixel: 4
            )
        }
    }
}
