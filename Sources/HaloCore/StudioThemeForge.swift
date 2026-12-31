import Foundation

/// Emotional tone applied by `StudioThemeForge.forge(hueDegrees:shape:mood:)`.
/// Each mood tunes the OKLCH lightness/chroma of the wheel colour and its
/// low-lightness background companion.
public enum StudioForgeMood: String, CaseIterable, Sendable {
    case vibrant, calm, midnight
}

/// Five curated OKLCH themes that can be applied as a complete `StudioTheme`.
public enum StudioForgePreset: String, CaseIterable, Identifiable, Sendable {
    case vaporwave, solarizedDusk, terminalGreen, glassCandy, warmAmber

    public var id: String { rawValue }
}

/// Offline OKLCH theme generator for Halo Studio.
///
/// Pure Foundation (no UI imports) so palette math stays deterministic and
/// unit-testable in `HaloCore`. Every generated theme is valid as produced by
/// `StudioTheme.validated()`.
public enum StudioThemeForge {
    /// Golden angle in degrees; stepping a hue by this value distributes
    /// consecutive forge results evenly around the colour wheel.
    public static let goldenAngle: Double = 137.5

    /// Mirrors `StudioTheme.validated()`'s per-theme petal cap.
    private static let maxPetals = 512

    /// Converts an OKLCH colour to an uppercase `#RRGGBB` sRGB hex string using
    /// perceptual OKLCH chroma-bisection gamut mapping so out-of-gamut colours
    /// preserve their lightness and hue instead of clipping raw RGB channels.
    /// Non-finite inputs are sanitized so the result is always a valid
    /// `StudioTheme` colour.
    public static func srgbHex(from color: IdentityColor) -> String {
        let safe = color.sanitized()
        if safe.lightness <= 0 {
            return "#000000"
        }
        if safe.lightness >= 1 {
            return "#FFFFFF"
        }
        if safe.chroma <= 0 {
            let grayLinear = safe.lightness * safe.lightness * safe.lightness
            let byte = srgbByte(fromLinear: grayLinear)
            return String(format: "#%02X%02X%02X", byte, byte, byte)
        }

        let hueRadians = safe.hue * .pi / 180.0
        let cosH = cos(hueRadians)
        let sinH = sin(hueRadians)
        let mapped = gamutMappedLinearSRGB(
            lightness: safe.lightness,
            chroma: safe.chroma,
            cosH: cosH,
            sinH: sinH
        )
        return String(
            format: "#%02X%02X%02X",
            srgbByte(fromLinear: mapped.r),
            srgbByte(fromLinear: mapped.g),
            srgbByte(fromLinear: mapped.b)
        )
    }

    /// Extracts the OKLCH hue in `[0, 360)` from a `#RRGGBB` sRGB hex string.
    ///
    /// Leading/trailing whitespace is trimmed and hex digits are parsed
    /// case-insensitively. Returns `nil` for invalid hex strings or effectively
    /// achromatic greys (`chroma < 0.005`), so callers can fall back to their
    /// previous hue instead of jumping neutral colours to `0°`.
    public static func hueDegrees(fromHex hex: String) -> Double? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#" else { return nil }
        let digits = trimmed.dropFirst()
        guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(digits, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let color = IdentityColor.fromSRGB(r: r, g: g, b: b)
        guard color.chroma.isFinite, color.chroma >= 0.005, color.hue.isFinite else {
            return nil
        }
        return normalizedHue(color.hue)
    }

    /// Wraps any hue (negative, oversized, infinite, or NaN) into `[0, 360)`.
    public static func normalizedHue(_ hueDegrees: Double) -> Double {
        guard hueDegrees.isFinite else { return 0 }
        let wrapped = hueDegrees.truncatingRemainder(dividingBy: 360)
        let positive = wrapped < 0 ? wrapped + 360 : wrapped
        // Tiny negative inputs can round up to exactly 360; keep the range half-open.
        return positive >= 360 ? 0 : positive
    }

    /// Forges a harmonious theme from a hue in degrees. The wheel colour keeps
    /// the requested hue; the background is a dark analogous or complementary
    /// OKLCH colour chosen by `mood`.
    public static func forge(
        hueDegrees: Double,
        shape: StudioTheme.Shape = .glass,
        mood: StudioForgeMood = .vibrant
    ) -> StudioTheme {
        var base = StudioTheme()
        base.shape = shape
        return forge(hueDegrees: hueDegrees, mood: mood, preserving: base)
    }

    /// Forges a harmonious OKLCH palette onto `existing`, updating wheel and
    /// background colours, dimming, opacity, and non-image backdrop while
    /// preserving the user's shape, contour, scale, petals, widgets, ripple,
    /// texture, and custom background image settings. Any out-of-range,
    /// non-finite, or malformed preserved values are sanitized so the result
    /// always satisfies `StudioTheme.validated()`.
    public static func forge(
        hueDegrees: Double,
        mood: StudioForgeMood = .vibrant,
        preserving existing: StudioTheme
    ) -> StudioTheme {
        let hue = normalizedHue(hueDegrees)
        let tone = Tone(mood: mood)
        var theme = sanitizedPreservedTheme(existing)
        theme.color = hex(lightness: tone.colorLightness, chroma: tone.colorChroma, hue: hue)
        theme.backgroundColor = hex(
            lightness: tone.backgroundLightness,
            chroma: tone.backgroundChroma,
            hue: hue + tone.backgroundHueShift
        )
        if theme.backdrop != .image || theme.picture == nil {
            theme.backdrop = tone.backdrop
        }
        theme.dim = tone.dim
        theme.opacity = tone.opacity
        return theme
    }

    // MARK: - Preserved-theme sanitization

    private static func sanitizedPreservedTheme(_ existing: StudioTheme) -> StudioTheme {
        let defaults = StudioTheme()
        var theme = existing
        if !StudioTheme.validColor(theme.color) {
            theme.color = defaults.color
        }
        if !StudioTheme.validColor(theme.backgroundColor) {
            theme.backgroundColor = defaults.backgroundColor
        }
        theme.scale = clampedFinite(existing.scale, to: 0.75...1.25, default: defaults.scale)
        theme.opacity = clampedFinite(existing.opacity, to: 0.15...1.0, default: defaults.opacity)
        theme.curve = clampedFinite(existing.curve, to: 0.0...1.0, default: defaults.curve)
        theme.shoulder = clampedFinite(existing.shoulder, to: 0.0...1.0, default: defaults.shoulder)
        theme.dim = clampedFinite(existing.dim, to: 0.0...0.85, default: defaults.dim)
        theme.cropX = clampedFinite(existing.cropX, to: 0.0...1.0, default: defaults.cropX)
        theme.cropY = clampedFinite(existing.cropY, to: 0.0...1.0, default: defaults.cropY)
        if theme.backdrop == .image, theme.picture == nil {
            theme.backdrop = defaults.backdrop
        }
        theme.clock = sanitizedWidget(existing.clock, defaults: defaults.clock)
        theme.agents = sanitizedWidget(existing.agents, defaults: defaults.agents)
        theme.petals = sanitizedPetals(existing.petals)
        return theme
    }

    private static func sanitizedWidget(
        _ widget: StudioTheme.Widget,
        defaults: StudioTheme.Widget
    ) -> StudioTheme.Widget {
        var sanitized = widget
        sanitized.x = clampedFinite(widget.x, to: 0.0...1.0, default: defaults.x)
        sanitized.y = clampedFinite(widget.y, to: 0.0...1.0, default: defaults.y)
        sanitized.scale = clampedFinite(widget.scale, to: 0.6...1.6, default: defaults.scale)
        return sanitized
    }

    private static func sanitizedPetal(_ petal: StudioTheme.Petal) -> StudioTheme.Petal {
        let defaults = StudioTheme.Petal()
        var sanitized = petal
        if let color = petal.color, !StudioTheme.validColor(color) {
            sanitized.color = nil
        }
        sanitized.length = clampedFinite(petal.length, to: 0.84...1.02, default: defaults.length)
        sanitized.iconScale = clampedFinite(petal.iconScale, to: 0.74...1.10, default: defaults.iconScale)
        return sanitized
    }

    private static func sanitizedPetals(
        _ rawPetals: [String: StudioTheme.Petal]
    ) -> [String: StudioTheme.Petal] {
        guard !rawPetals.isEmpty else { return [:] }
        var deduplicated: [String: StudioTheme.Petal] = [:]
        var seenCaseInsensitive: Set<String> = []
        for rawKey in ProfileTransfer.canonicalFirstKeys(in: rawPetals) {
            guard let rawPetal = rawPetals[rawKey],
                  let normalizedKey = StudioTheme.normalizedPetalKey(rawKey)
            else { continue }
            let petal = sanitizedPetal(rawPetal)
            guard !petal.isDefault else { continue }
            let foldedKey = normalizedKey.lowercased()
            guard seenCaseInsensitive.insert(foldedKey).inserted else { continue }
            deduplicated[normalizedKey] = petal
        }
        guard deduplicated.count > maxPetals else { return deduplicated }
        var capped: [String: StudioTheme.Petal] = [:]
        capped.reserveCapacity(maxPetals)
        for key in deduplicated.keys.sorted().prefix(maxPetals) {
            capped[key] = deduplicated[key]
        }
        return capped
    }

    private static func clampedFinite(
        _ value: Double,
        to range: ClosedRange<Double>,
        default defaultValue: Double
    ) -> Double {
        guard value.isFinite else { return defaultValue }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    /// Returns the curated `StudioTheme` for a preset.
    public static func theme(for preset: StudioForgePreset) -> StudioTheme {
        var theme = StudioTheme()
        switch preset {
        case .vaporwave:
            // Neon magenta-pink glass over a deep violet gradient.
            theme.shape = .glass
            theme.backdrop = .gradient
            theme.color = hex(lightness: 0.72, chroma: 0.21, hue: 322)
            theme.backgroundColor = hex(lightness: 0.22, chroma: 0.10, hue: 282)
            theme.opacity = 0.96
            theme.dim = 0.18
        case .solarizedDusk:
            // Solarized cyan glass over its deep slate gradient.
            theme.shape = .glass
            theme.backdrop = .gradient
            theme.color = hex(lightness: 0.68, chroma: 0.10, hue: 196)
            theme.backgroundColor = hex(lightness: 0.22, chroma: 0.04, hue: 220)
            theme.opacity = 0.95
            theme.dim = 0.34
        case .terminalGreen:
            // Phosphor terminal green in frosted glass.
            theme.shape = .glass
            theme.backdrop = .blur
            theme.color = hex(lightness: 0.84, chroma: 0.21, hue: 146)
            theme.backgroundColor = hex(lightness: 0.16, chroma: 0.05, hue: 152)
            theme.opacity = 0.97
            theme.dim = 0.30
        case .glassCandy:
            // Translucent coral candy bubbles over a blush gradient.
            theme.shape = .bubble
            theme.backdrop = .gradient
            theme.color = hex(lightness: 0.76, chroma: 0.14, hue: 22)
            theme.backgroundColor = hex(lightness: 0.80, chroma: 0.07, hue: 348)
            theme.opacity = 0.82
            theme.dim = 0.08
        case .warmAmber:
            // Warm amber-gold petals against a dawn glow.
            theme.shape = .petal
            theme.backdrop = .dawn
            theme.color = hex(lightness: 0.78, chroma: 0.14, hue: 74)
            theme.backgroundColor = hex(lightness: 0.30, chroma: 0.06, hue: 42)
            theme.opacity = 0.95
            theme.dim = 0.22
        }
        return theme
    }

    // MARK: - OKLCH helpers

    private static func hex(lightness: Double, chroma: Double, hue: Double) -> String {
        srgbHex(from: IdentityColor(lightness: lightness, chroma: chroma, hue: hue))
    }

    private static func linearSRGB(
        lightness: Double,
        chroma: Double,
        cosH: Double,
        sinH: Double
    ) -> (r: Double, g: Double, b: Double) {
        let a = chroma * cosH
        let b = chroma * sinH

        let l = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b

        let lc = l * l * l
        let mc = m * m * m
        let sc = s * s * s

        let lr = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let lg = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let lb = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
        return (lr, lg, lb)
    }

    private static func gamutMappedLinearSRGB(
        lightness: Double,
        chroma: Double,
        cosH: Double,
        sinH: Double
    ) -> (r: Double, g: Double, b: Double) {
        let epsilon = 1e-6
        let initial = linearSRGB(lightness: lightness, chroma: chroma, cosH: cosH, sinH: sinH)
        if initial.r >= -epsilon, initial.r <= 1.0 + epsilon,
           initial.g >= -epsilon, initial.g <= 1.0 + epsilon,
           initial.b >= -epsilon, initial.b <= 1.0 + epsilon {
            return (
                min(1.0, max(0.0, initial.r)),
                min(1.0, max(0.0, initial.g)),
                min(1.0, max(0.0, initial.b))
            )
        }

        let gray = lightness * lightness * lightness
        var best = (r: gray, g: gray, b: gray)
        var lo = 0.0
        var hi = chroma
        for _ in 0..<24 {
            let mid = (lo + hi) * 0.5
            let candidate = linearSRGB(lightness: lightness, chroma: mid, cosH: cosH, sinH: sinH)
            if candidate.r >= 0.0, candidate.r <= 1.0,
               candidate.g >= 0.0, candidate.g <= 1.0,
               candidate.b >= 0.0, candidate.b <= 1.0 {
                lo = mid
                best = candidate
            } else {
                hi = mid
            }
        }
        return best
    }

    private static func linearToSRGB(_ c: Double) -> Double {
        guard c.isFinite else { return 0 }
        let clamped = max(0.0, min(1.0, c))
        return clamped <= 0.0031308
            ? 12.92 * clamped
            : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    private static func srgbByte(fromLinear channel: Double) -> Int {
        let srgb = linearToSRGB(channel)
        guard srgb.isFinite else { return 0 }
        let byte = Int((min(1.0, max(0.0, srgb)) * 255.0).rounded())
        return min(255, max(0, byte))
    }

    /// OKLCH recipe for one mood. Background hues are an offset from the
    /// wheel hue: positive offsets are analogous neighbours, offsets near 180°
    /// are complementary.
    private struct Tone {
        let colorLightness: Double
        let colorChroma: Double
        let backgroundLightness: Double
        let backgroundChroma: Double
        let backgroundHueShift: Double
        let backdrop: StudioTheme.Backdrop
        let dim: Double
        let opacity: Double

        init(mood: StudioForgeMood) {
            switch mood {
            case .vibrant:
                colorLightness = 0.74
                colorChroma = 0.19
                backgroundLightness = 0.26
                backgroundChroma = 0.10
                backgroundHueShift = 28
                backdrop = .gradient
                dim = 0.16
                opacity = 0.97
            case .calm:
                colorLightness = 0.78
                colorChroma = 0.11
                backgroundLightness = 0.28
                backgroundChroma = 0.05
                backgroundHueShift = 168
                backdrop = .blur
                dim = 0.20
                opacity = 0.94
            case .midnight:
                colorLightness = 0.66
                colorChroma = 0.15
                backgroundLightness = 0.13
                backgroundChroma = 0.07
                backgroundHueShift = 196
                backdrop = .night
                dim = 0.32
                opacity = 0.92
            }
        }
    }
}
