import Foundation

/// A color expressed in OKLCH space — perceptually uniform and ideal for hue-distance arithmetic.
public struct IdentityColor: Hashable, Sendable, Codable {
    /// 0...1
    public var lightness: Double
    /// 0...~0.4 (chroma, like saturation)
    public var chroma: Double
    /// 0...360 (degrees)
    public var hue: Double

    private enum CodingKeys: String, CodingKey {
        case lightness
        case chroma
        case hue
    }

    public init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness.isFinite ? lightness : 0.5
        self.chroma = chroma.isFinite ? chroma : 0.0
        self.hue = Self.wrapHue(hue)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lightness = try container.decode(Double.self, forKey: .lightness)
        let chroma = try container.decode(Double.self, forKey: .chroma)
        let hue = try container.decode(Double.self, forKey: .hue)
        self = IdentityColor(lightness: lightness, chroma: chroma, hue: hue).sanitized()
    }

    /// Returns a finite, clamped OKLCH colour safe for sRGB conversion and
    /// JSON persistence.
    public func sanitized() -> IdentityColor {
        let safeLightness = lightness.isFinite ? min(1.0, max(0.0, lightness)) : 0.5
        let safeChroma = chroma.isFinite ? min(0.5, max(0.0, chroma)) : 0.0
        let safeHue = Self.wrapHue(hue)
        return IdentityColor(lightness: safeLightness, chroma: safeChroma, hue: safeHue)
    }

    public static func wrapHue(_ h: Double) -> Double {
        guard h.isFinite else { return 0 }
        let r = h.truncatingRemainder(dividingBy: 360)
        let wrapped = r < 0 ? r + 360 : r
        return wrapped >= 360 || wrapped == 0 ? 0 : wrapped
    }

    /// Smallest angular distance between two hues, 0...180.
    public static func hueDistance(_ a: Double, _ b: Double) -> Double {
        let raw = abs(wrapHue(a) - wrapHue(b))
        return min(raw, 360 - raw)
    }

    /// Convert sRGB (channels in 0...1, gamma-encoded) into OKLCH (CSS Color 4 reference math).
    public static func fromSRGB(r: Double, g: Double, b: Double) -> IdentityColor {
        let lr = sRGBToLinear(r)
        let lg = sRGBToLinear(g)
        let lb = sRGBToLinear(b)

        let l_ = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
        let m_ = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
        let s_ = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb

        let l = cbrt(l_)
        let m = cbrt(m_)
        let s = cbrt(s_)

        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s

        let C = sqrt(a * a + bb * bb)
        var H = atan2(bb, a) * 180.0 / .pi
        if H < 0 { H += 360 }
        return IdentityColor(lightness: L, chroma: C, hue: H).sanitized()
    }

    /// Convert this OKLCH color back to gamma-encoded sRGB (0...1, may be out of gamut).
    public func toSRGB() -> (r: Double, g: Double, b: Double) {
        let safe = sanitized()
        let h = safe.hue * .pi / 180.0
        let a = safe.chroma * cos(h)
        let b = safe.chroma * sin(h)

        let l = safe.lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = safe.lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = safe.lightness - 0.0894841775 * a - 1.2914855480 * b

        let lc = l * l * l
        let mc = m * m * m
        let sc = s * s * s

        let lr = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let lg = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let lb = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc

        return (linearToSRGB(lr), linearToSRGB(lg), linearToSRGB(lb))
    }

    // MARK: - WCAG 2.1 contrast math

    /// WCAG 2.1 relative luminance for gamma-encoded sRGB channels in `0...1`.
    /// Non-finite channel values map to `0` and finite values clamp to `0...1`.
    public static func relativeLuminance(srgbR: Double, srgbG: Double, srgbB: Double) -> Double {
        let r = sRGBToLinear(srgbR)
        let g = sRGBToLinear(srgbG)
        let b = sRGBToLinear(srgbB)
        return min(1.0, max(0.0, 0.2126 * r + 0.7152 * g + 0.0722 * b))
    }

    /// WCAG 2.1 contrast ratio between two relative luminances in `0...1`,
    /// returning a value in `1.0...21.0`. Non-finite inputs map to `0` and
    /// finite inputs clamp to `0...1`.
    public static func wcagContrastRatio(_ lum1: Double, _ lum2: Double) -> Double {
        let l1 = lum1.isFinite ? min(1.0, max(0.0, lum1)) : 0.0
        let l2 = lum2.isFinite ? min(1.0, max(0.0, lum2)) : 0.0
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Returns `true` when white foreground ink (`L = 1.0`) achieves equal or
    /// higher WCAG 2.1 contrast than black foreground ink (`L = 0.0`) over the
    /// given sRGB background colour (equivalently `lum <= sqrt(1.05 * 0.05) - 0.05`).
    public static func prefersLightForeground(srgbR: Double, srgbG: Double, srgbB: Double) -> Bool {
        let lum = relativeLuminance(srgbR: srgbR, srgbG: srgbG, srgbB: srgbB)
        return wcagContrastRatio(1.0, lum) >= wcagContrastRatio(0.0, lum)
    }

    /// Convenience WCAG 2.1 foreground polarity check for this OKLCH colour
    /// converted to sRGB.
    public var prefersLightForeground: Bool {
        let rgb = toSRGB()
        return Self.prefersLightForeground(srgbR: rgb.r, srgbG: rgb.g, srgbB: rgb.b)
    }
}

private func sRGBToLinear(_ c: Double) -> Double {
    guard c.isFinite else { return 0 }
    let clamped = max(0.0, min(1.0, c))
    return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
}

private func linearToSRGB(_ c: Double) -> Double {
    guard c.isFinite else { return 0 }
    let clamped = max(0.0, min(1.0, c))
    return clamped <= 0.0031308
        ? 12.92 * clamped
        : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
}

public struct IdentityConflictResolver {
    /// Neutral identity returned for slots where the extractor produced no
    /// result (icon couldn't be loaded, fully greyscale icon with no
    /// chromatic pixels). Chroma 0 means the sector won't tint with any
    /// borrowed hue — the v1.1 rule is that every visible colour must come
    /// from the app itself, never from a synthetic palette.
    public static let neutral: IdentityColor = IdentityColor(
        lightness: 0.65, chroma: 0.0, hue: 0
    )

    public init() {}

    /// Resolve a slate of candidate icon colours into the final per-slot identity
    /// palette. Each app keeps its own extracted colour (no chroma-floor
    /// substitution, no Hue-8 palette borrowing); nil candidates collapse to a
    /// neutral chroma-0 entry.
    ///
    /// - Parameters:
    ///   - candidates: per-slot extracted colour (nil = extraction failed / empty slot)
    ///   - usageOrder: slot indices sorted from highest-frequency to lowest. Slots earlier
    ///     in this list win hue collisions.
    ///   - n: slot count, 4...12
    public func resolve(
        candidates: [IdentityColor?],
        usageOrder: [Int],
        n: Int
    ) -> [IdentityColor] {
        precondition(candidates.count == n)
        guard n > 0 else { return [] }

        // Trust whatever the extractor returned — every app wears its own
        // icon-derived colour, however muted. nil → neutral chroma-0.
        var resolved: [IdentityColor] = candidates.map { ($0 ?? Self.neutral).sanitized() }

        let conflictThreshold = 360.0 / Double(n) * 0.6
        let pushAmount = 360.0 / Double(n) * 0.4

        // Hue-collision push: when two extracted colours land within
        // `conflictThreshold` of each other, the lower-frequency slot's hue is
        // nudged away from the conflicting higher-frequency neighbour by one
        // `pushAmount` along the shortest circular direction. When the two
        // hues are tied (`d <= 1e-9`), both ±`pushAmount` candidates are scored
        // by their minimum hue distance to all already-locked chromatic slots
        // so 3+ tied slots fan out symmetrically while 2-slot ties keep the
        // deterministic `+pushAmount` direction. `lockedOrder` preserves
        // `usageOrder` iteration so multi-neighbour ties are deterministic.
        // Capped at one push per pass to prevent the cascading "green icon →
        // pink" regression covered by `test_resolver_pushIsCappedAtOnePerPass…`.
        //
        // Neutral (chroma 0) slots have no hue identity, so they don't push
        // and aren't pushed against.
        var locked: Set<Int> = []
        var lockedOrder: [Int] = []
        for slot in usageOrder {
            guard resolved.indices.contains(slot), !locked.contains(slot) else { continue }
            defer {
                if locked.insert(slot).inserted {
                    lockedOrder.append(slot)
                }
            }
            guard resolved[slot].chroma > 0 else { continue }
            for previous in lockedOrder where resolved[previous].chroma > 0 {
                let d = IdentityColor.hueDistance(resolved[slot].hue, resolved[previous].hue)
                if d < conflictThreshold {
                    let signedPush: Double
                    if d <= 1e-9 {
                        let plus = IdentityColor.wrapHue(resolved[slot].hue + pushAmount)
                        let minus = IdentityColor.wrapHue(resolved[slot].hue - pushAmount)
                        var plusMinDist = Double.infinity
                        var minusMinDist = Double.infinity
                        for lockedSlot in lockedOrder where resolved[lockedSlot].chroma > 0 {
                            let lockedHue = resolved[lockedSlot].hue
                            plusMinDist = min(plusMinDist, IdentityColor.hueDistance(plus, lockedHue))
                            minusMinDist = min(minusMinDist, IdentityColor.hueDistance(minus, lockedHue))
                        }
                        signedPush = (minusMinDist > plusMinDist + 1e-9) ? -pushAmount : pushAmount
                    } else {
                        let delta = IdentityColor.wrapHue(resolved[slot].hue - resolved[previous].hue)
                        signedPush = (delta <= 180.0) ? pushAmount : -pushAmount
                    }
                    let pushedHue = IdentityColor.wrapHue(resolved[slot].hue + signedPush)
                    resolved[slot] = IdentityColor(
                        lightness: resolved[slot].lightness,
                        chroma: resolved[slot].chroma,
                        hue: pushedHue
                    )
                    break
                }
            }
        }
        return resolved
    }
}
