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
        // Target (205°) is clockwise of 200°, so its first push lands at 223°,
        // right inside the conflict zone of locked neighbours 233° and 212°;
        // without the single-push `break`, it would keep cascading.
        let target = IdentityColor(lightness: 0.7, chroma: 0.2, hue: 205)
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

        // Capped: target (205°) pushes away from 200° by exactly one pushAmount
        // (18° at N=8) to 223°, stopping instead of cascading against 233°/212°.
        XCTAssertEqual(resolved[7].hue, 223, accuracy: 0.5,
                       "low-frequency slot should be pushed away by exactly one pushAmount, not cascade")
    }

    func test_resolver_threeIdenticalChromaticCandidates_fanOutSymmetrically() {
        // N=8 → conflictThreshold = 27°, pushAmount = 18°
        // 3 tied candidates at 220°: slot 0 stays 220°, slot 1 pushes +18° (238°),
        // slot 2 fans -18° (202°) so all three have >= pushAmount pairwise separation.
        let tied = IdentityColor(lightness: 0.65, chroma: 0.20, hue: 220)
        let resolver = IdentityConflictResolver()

        let resolved = resolver.resolve(
            candidates: [tied, tied, tied, nil, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )

        XCTAssertEqual(resolved[0].hue, 220, accuracy: 0.01)
        XCTAssertEqual(resolved[1].hue, 238, accuracy: 0.01)
        XCTAssertEqual(resolved[2].hue, 202, accuracy: 0.01)

        let pushAmount = 360.0 / 8.0 * 0.4
        XCTAssertGreaterThanOrEqual(IdentityColor.hueDistance(resolved[0].hue, resolved[1].hue), pushAmount - 1e-9)
        XCTAssertGreaterThanOrEqual(IdentityColor.hueDistance(resolved[0].hue, resolved[2].hue), pushAmount - 1e-9)
        XCTAssertGreaterThanOrEqual(IdentityColor.hueDistance(resolved[1].hue, resolved[2].hue), pushAmount - 1e-9)
    }

    func test_resolver_tiedHueWithPositiveSideObstacle_pushesCounterClockwise() {
        // N=8 → conflictThreshold = 27°, pushAmount = 18°
        // Slot 0 = 220°, Slot 1 = 248° (28° away, outside conflictThreshold → stays 248°).
        // Slot 2 tied at 220° sees +18° (238°, 10° from 248°) vs -18° (202°, 18° from 220°),
        // so it pushes -18° to 202°.
        let resolver = IdentityConflictResolver()
        let resolved = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 220),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 248),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 220),
                nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )

        XCTAssertEqual(resolved[0].hue, 220, accuracy: 0.01)
        XCTAssertEqual(resolved[1].hue, 248, accuracy: 0.01)
        XCTAssertEqual(resolved[2].hue, 202, accuracy: 0.01)
    }

    func test_resolver_wrapAroundTieAtZero360_fansCircularly() {
        // N=8 → pushAmount = 18°
        // Exact and near-zero wrap-around ties at 0° / 359.999999999° fan
        // circularly across {0°, +pushAmount, 360° - pushAmount}.
        let resolver = IdentityConflictResolver()
        let pushAmount = 360.0 / 8.0 * 0.4

        // 1. Exact 0° tie: Slot 0 stays 0°, Slot 1 pushes +18°, Slot 2 fans to 342°.
        let exactZero = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(IdentityColor.hueDistance(exactZero[0].hue, 0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(exactZero[1].hue, pushAmount), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(exactZero[2].hue, 360.0 - pushAmount), 0.0, accuracy: 1e-6)

        // 2. Near-zero seam tie (0°, 359.999999999°, 0°): Slot 1 sits 1e-9 CCW of 0°
        // so -pushAmount clears 0° by 2e-9 more than +pushAmount → Slot 1 lands at 342°,
        // and Slot 2 fans to the open +18° side.
        let seamTie = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 359.999999999),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(IdentityColor.hueDistance(seamTie[0].hue, 0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(seamTie[1].hue, 360.0 - pushAmount), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(seamTie[2].hue, pushAmount), 0.0, accuracy: 1e-6)

        // 3. Reversed seam order (359.999999999°, 0°, 0°) also fans circularly to {0°, 18°, 342°}.
        let reversedOrder = resolver.resolve(
            candidates: [
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 359.999999999),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                IdentityColor(lightness: 0.65, chroma: 0.20, hue: 0.0),
                nil, nil, nil, nil, nil,
            ],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(IdentityColor.hueDistance(reversedOrder[0].hue, 0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(reversedOrder[1].hue, pushAmount), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IdentityColor.hueDistance(reversedOrder[2].hue, 360.0 - pushAmount), 0.0, accuracy: 1e-6)
    }

    func test_resolver_twoSlotTiePushesClockwise_andFourSlotTieRespectsSinglePushCap() {
        // N=8 → pushAmount = 18°
        let tied = IdentityColor(lightness: 0.65, chroma: 0.20, hue: 220)
        let resolver = IdentityConflictResolver()

        // Regression guard: 2-slot identical tie still deterministically pushes +pushAmount.
        let twoSlot = resolver.resolve(
            candidates: [tied, tied, nil, nil, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(twoSlot[0].hue, 220, accuracy: 0.01)
        XCTAssertEqual(twoSlot[1].hue, 238, accuracy: 0.01)

        // Regression guard: 4+ tied slots stay capped at one pushAmount per pass (no cascade).
        let fourSlot = resolver.resolve(
            candidates: [tied, tied, tied, tied, nil, nil, nil, nil],
            usageOrder: [0, 1, 2, 3, 4, 5, 6, 7],
            n: 8
        )
        XCTAssertEqual(fourSlot[0].hue, 220, accuracy: 0.01)
        XCTAssertEqual(fourSlot[1].hue, 238, accuracy: 0.01)
        XCTAssertEqual(fourSlot[2].hue, 202, accuracy: 0.01)
        XCTAssertEqual(fourSlot[3].hue, 238, accuracy: 0.01)
        for idx in 1..<4 {
            XCTAssertEqual(
                IdentityColor.hueDistance(fourSlot[idx].hue, 220),
                18,
                accuracy: 0.01,
                "slot \(idx) must move by at most one pushAmount"
            )
        }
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

    func test_dominantColorExtractor_rejectsNonRGBA8PremultipliedLast32BitLayouts() throws {
        let extractor = DominantColorExtractor()
        let srgbSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let side = 16

        // 1. 32-bit BGRA (premultipliedFirst | byteOrder32Little) must return nil instead of swapping R/B.
        let bgraContext = try XCTUnwrap(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        bgraContext.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
        bgraContext.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let bgraImage = try XCTUnwrap(bgraContext.makeImage())
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: bgraImage))

        // 2. 32-bit ARGB (premultipliedFirst | byteOrder32Big) must return nil.
        let argbContext = try XCTUnwrap(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        argbContext.setFillColor(red: 0.1, green: 0.1, blue: 0.9, alpha: 1.0)
        argbContext.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let argbImage = try XCTUnwrap(argbContext.makeImage())
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: argbImage))

        // 3. 32-bit RGBX (noneSkipLast) must return nil.
        let rgbxContext = try XCTUnwrap(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        rgbxContext.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
        rgbxContext.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let rgbxImage = try XCTUnwrap(rgbxContext.makeImage())
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: rgbxImage))

        // 4. 32-bit RGBA8 with little-endian byte order (ABGR in memory) must return nil.
        var littleEndianPixels = Data()
        littleEndianPixels.reserveCapacity(side * side * 4)
        for _ in 0..<(side * side) {
            littleEndianPixels.append(contentsOf: [230, 26, 26, 255])
        }
        let littleEndianProvider = try XCTUnwrap(CGDataProvider(data: littleEndianPixels as CFData))
        let littleEndianImage = try XCTUnwrap(CGImage(
            width: side,
            height: side,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: side * 4,
            space: srgbSpace,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ),
            provider: littleEndianProvider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        XCTAssertNil(extractor.extract(fromPreRasterizedBitmap: littleEndianImage))

        // 5. Standard RGBA8 premultipliedLast (both default and explicit order32Big) extracts accurate hue.
        let expectedRed = IdentityColor.fromSRGB(r: 0.9, g: 0.1, b: 0.1)
        let order32BigContext = try XCTUnwrap(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        order32BigContext.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
        order32BigContext.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let order32BigImage = try XCTUnwrap(order32BigContext.makeImage())
        let extracted = try XCTUnwrap(extractor.extract(fromPreRasterizedBitmap: order32BigImage))
        let hueDelta = min(
            abs(extracted.hue - expectedRed.hue).truncatingRemainder(dividingBy: 360.0),
            360.0 - abs(extracted.hue - expectedRed.hue).truncatingRemainder(dividingBy: 360.0)
        )
        XCTAssertLessThan(hueDelta, 10.0)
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

    func test_dominantColorExtractor_ciImage_normalizesLargeNonZeroOriginChannelsAndHalfFloat() throws {
        let extractor = DominantColorExtractor()

        // 1. Large 512x512 CIImage extracts accurately after 96x96 normalization.
        let largeGreen = CIImage(color: CIColor(red: 0.12, green: 0.80, blue: 0.22, alpha: 1.0))
            .cropped(to: CGRect(x: 0, y: 0, width: 512, height: 512))
        let extractedGreen = try XCTUnwrap(extractor.extract(from: largeGreen))
        let expectedGreen = IdentityColor.fromSRGB(r: 0.12, g: 0.80, b: 0.22)
        XCTAssertLessThan(angularHueDiff(extractedGreen.hue, expectedGreen.hue), 10.0)

        // 2. Non-zero origin extent extracts accurately.
        let offsetOrange = CIImage(color: CIColor(red: 0.92, green: 0.45, blue: 0.10, alpha: 1.0))
            .cropped(to: CGRect(x: -50, y: 120, width: 200, height: 200))
        let extractedOrange = try XCTUnwrap(extractor.extract(from: offsetOrange))
        let expectedOrange = IdentityColor.fromSRGB(r: 0.92, g: 0.45, b: 0.10)
        XCTAssertLessThan(angularHueDiff(extractedOrange.hue, expectedOrange.hue), 10.0)

        // 3. Pure red vs pure blue CIImage preserve exact R/B channel hue (no BGRA swap).
        let redCI = CIImage(color: CIColor(red: 0.90, green: 0.10, blue: 0.10, alpha: 1.0))
            .cropped(to: CGRect(x: 0, y: 0, width: 128, height: 128))
        let blueCI = CIImage(color: CIColor(red: 0.10, green: 0.10, blue: 0.90, alpha: 1.0))
            .cropped(to: CGRect(x: 0, y: 0, width: 128, height: 128))
        let extractedRed = try XCTUnwrap(extractor.extract(from: redCI))
        let extractedBlue = try XCTUnwrap(extractor.extract(from: blueCI))
        let expectedRed = IdentityColor.fromSRGB(r: 0.90, g: 0.10, b: 0.10)
        let expectedBlue = IdentityColor.fromSRGB(r: 0.10, g: 0.10, b: 0.90)
        XCTAssertLessThan(angularHueDiff(extractedRed.hue, expectedRed.hue), 10.0)
        XCTAssertLessThan(angularHueDiff(extractedBlue.hue, expectedBlue.hue), 10.0)
        XCTAssertGreaterThan(angularHueDiff(extractedRed.hue, extractedBlue.hue), 100.0)

        // 4. 16-bit half-float (RGBAh) CIImage extracts accurately instead of returning nil.
        // IEEE 754 binary16: 0.875 = 0x3B00, 0.125 = 0x3000, 1.0 = 0x3C00.
        let side = 32
        var halfPixels = [UInt16]()
        halfPixels.reserveCapacity(side * side * 4)
        for _ in 0..<(side * side) {
            halfPixels.append(0x3B00) // R = 0.875
            halfPixels.append(0x3000) // G = 0.125
            halfPixels.append(0x3000) // B = 0.125
            halfPixels.append(0x3C00) // A = 1.0
        }
        let halfData = halfPixels.withUnsafeBytes { Data($0) }
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let halfFloatCI = CIImage(
            bitmapData: halfData,
            bytesPerRow: side * 8,
            size: CGSize(width: side, height: side),
            format: .RGBAh,
            colorSpace: srgb
        )
        let extractedHalf = try XCTUnwrap(extractor.extract(from: halfFloatCI))
        XCTAssertLessThan(angularHueDiff(extractedHalf.hue, expectedRed.hue), 15.0)
    }

    private func angularHueDiff(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360.0)
        return min(d, 360.0 - d)
    }
    #endif

    // MARK: - WCAG 2.1 contrast math

    func test_wcag_relativeLuminance_pureColorsAndClamping() {
        XCTAssertEqual(IdentityColor.relativeLuminance(srgbR: 0, srgbG: 0, srgbB: 0), 0.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.relativeLuminance(srgbR: 1, srgbG: 1, srgbB: 1), 1.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.relativeLuminance(srgbR: 1, srgbG: 0, srgbB: 0), 0.2126, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.relativeLuminance(srgbR: 0, srgbG: 1, srgbB: 0), 0.7152, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.relativeLuminance(srgbR: 0, srgbG: 0, srgbB: 1), 0.0722, accuracy: 1e-12)

        // Non-finite channels map to 0; out-of-range finite channels clamp to 0...1.
        XCTAssertEqual(
            IdentityColor.relativeLuminance(srgbR: .nan, srgbG: .infinity, srgbB: -.infinity),
            0.0,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            IdentityColor.relativeLuminance(srgbR: -2.0, srgbG: 3.0, srgbB: 0.5),
            IdentityColor.relativeLuminance(srgbR: 0.0, srgbG: 1.0, srgbB: 0.5),
            accuracy: 1e-12
        )
    }

    func test_wcag_contrastRatio_symmetryBoundsAndClamping() {
        XCTAssertEqual(IdentityColor.wcagContrastRatio(1.0, 0.0), 21.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.wcagContrastRatio(0.0, 1.0), 21.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.wcagContrastRatio(0.35, 0.35), 1.0, accuracy: 1e-12)

        // Symmetry across arbitrary pairs.
        for (a, b) in [(0.05, 0.72), (0.18, 0.91), (0.42, 0.12)] {
            XCTAssertEqual(
                IdentityColor.wcagContrastRatio(a, b),
                IdentityColor.wcagContrastRatio(b, a),
                accuracy: 1e-12
            )
        }

        // Non-finite luminances map to 0; out-of-range finite luminances clamp to 0...1.
        XCTAssertEqual(IdentityColor.wcagContrastRatio(.nan, 1.0), 21.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.wcagContrastRatio(.infinity, -.infinity), 1.0, accuracy: 1e-12)
        XCTAssertEqual(IdentityColor.wcagContrastRatio(5.0, -3.0), 21.0, accuracy: 1e-12)
    }

    func test_wcag_prefersLightForeground_choosesStrictlyHigherContrastInk() {
        // Pure black → white ink (21:1); pure white → black ink (21:1).
        XCTAssertTrue(IdentityColor.prefersLightForeground(srgbR: 0, srgbG: 0, srgbB: 0))
        XCTAssertFalse(IdentityColor.prefersLightForeground(srgbR: 1, srgbG: 1, srgbB: 1))

        // Deep saturated indigo & pure blue → white beats black by a wide WCAG-AA+ margin.
        let deepIndigoLum = IdentityColor.relativeLuminance(srgbR: 0.24, srgbG: 0.28, srgbB: 0.85)
        XCTAssertTrue(IdentityColor.prefersLightForeground(srgbR: 0.24, srgbG: 0.28, srgbB: 0.85))
        XCTAssertGreaterThan(
            IdentityColor.wcagContrastRatio(1.0, deepIndigoLum),
            IdentityColor.wcagContrastRatio(0.0, deepIndigoLum)
        )
        XCTAssertGreaterThanOrEqual(IdentityColor.wcagContrastRatio(1.0, deepIndigoLum), 4.5)
        XCTAssertTrue(IdentityColor.prefersLightForeground(srgbR: 0.0, srgbG: 0.0, srgbB: 1.0))

        // Default onboarding indigo (0.36, 0.42, 1.00) sits just above the 0.17913
        // WCAG crossover (L ≈ 0.2002): black ink achieves ~5.00:1 (WCAG-AA) vs
        // white ~4.20:1, so prefersLightForeground selects dark ink for higher contrast.
        let defaultIndigoLum = IdentityColor.relativeLuminance(srgbR: 0.36, srgbG: 0.42, srgbB: 1.00)
        XCTAssertEqual(defaultIndigoLum, 0.20021, accuracy: 0.001)
        let indigoWhiteCR = IdentityColor.wcagContrastRatio(1.0, defaultIndigoLum)
        let indigoBlackCR = IdentityColor.wcagContrastRatio(0.0, defaultIndigoLum)
        XCTAssertGreaterThan(indigoBlackCR, indigoWhiteCR)
        XCTAssertGreaterThanOrEqual(indigoBlackCR, 4.5)
        XCTAssertEqual(
            IdentityColor.prefersLightForeground(srgbR: 0.36, srgbG: 0.42, srgbB: 1.00),
            indigoWhiteCR >= indigoBlackCR
        )

        // Bright yellow & bright mint → dark foreground wins decisively (>15:1).
        let yellowLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 0.90, srgbB: 0.20)
        XCTAssertFalse(IdentityColor.prefersLightForeground(srgbR: 1.0, srgbG: 0.90, srgbB: 0.20))
        XCTAssertGreaterThan(IdentityColor.wcagContrastRatio(0.0, yellowLum), 15.0)

        let mintLum = IdentityColor.relativeLuminance(srgbR: 0.40, srgbG: 0.95, srgbB: 0.75)
        XCTAssertFalse(IdentityColor.prefersLightForeground(srgbR: 0.40, srgbG: 0.95, srgbB: 0.75))
        XCTAssertGreaterThan(IdentityColor.wcagContrastRatio(0.0, mintLum), 14.0)

        // Non-finite channels clamp to black (L = 0) → white foreground.
        XCTAssertTrue(IdentityColor.prefersLightForeground(srgbR: .nan, srgbG: .infinity, srgbB: -.infinity))

        // Mathematical invariant: for every background, the chosen ink achieves >= sqrt(21) ≈ 4.58:1 (> WCAG-AA 4.5:1).
        for step in 0...20 {
            let v = Double(step) / 20.0
            let lum = IdentityColor.relativeLuminance(srgbR: v, srgbG: v, srgbB: v)
            let prefersLight = IdentityColor.prefersLightForeground(srgbR: v, srgbG: v, srgbB: v)
            let chosenCR = IdentityColor.wcagContrastRatio(prefersLight ? 1.0 : 0.0, lum)
            XCTAssertGreaterThanOrEqual(chosenCR, 4.58)
        }
    }

    func test_wcag_instancePrefersLightForeground_viaOKLCH() {
        let darkViolet = IdentityColor(lightness: 0.40, chroma: 0.20, hue: 265)
        XCTAssertTrue(darkViolet.prefersLightForeground)

        let brightLemon = IdentityColor(lightness: 0.90, chroma: 0.16, hue: 100)
        XCTAssertFalse(brightLemon.prefersLightForeground)

        // Pure sRGB black/white round-tripped through OKLCH.
        XCTAssertTrue(IdentityColor.fromSRGB(r: 0, g: 0, b: 0).prefersLightForeground)
        XCTAssertFalse(IdentityColor.fromSRGB(r: 1, g: 1, b: 1).prefersLightForeground)
    }
}
