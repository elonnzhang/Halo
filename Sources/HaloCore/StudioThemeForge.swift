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

    /// Converts an OKLCH colour to an uppercase `#RRGGBB` sRGB hex string.
    /// Out-of-gamut channels are clamped to `0...255` and non-finite values
    /// fall back to zero so the result is always a valid `StudioTheme` colour.
    public static func srgbHex(from color: IdentityColor) -> String {
        let rgb = color.toSRGB()
        let channels = [rgb.r, rgb.g, rgb.b].map { channel -> Int in
            guard channel.isFinite else { return 0 }
            let byte = Int((min(1, max(0, channel)) * 255).rounded())
            return min(255, max(0, byte))
        }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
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
    /// texture, and custom background image settings.
    public static func forge(
        hueDegrees: Double,
        mood: StudioForgeMood = .vibrant,
        preserving existing: StudioTheme
    ) -> StudioTheme {
        let hue = normalizedHue(hueDegrees)
        let tone = Tone(mood: mood)
        var theme = existing
        theme.color = hex(lightness: tone.colorLightness, chroma: tone.colorChroma, hue: hue)
        theme.backgroundColor = hex(
            lightness: tone.backgroundLightness,
            chroma: tone.backgroundChroma,
            hue: hue + tone.backgroundHueShift
        )
        if existing.backdrop != .image || existing.picture == nil {
            theme.backdrop = tone.backdrop
        }
        theme.dim = tone.dim
        theme.opacity = tone.opacity
        return theme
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
