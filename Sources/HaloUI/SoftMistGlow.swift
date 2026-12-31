import SwiftUI
import HaloCore

// MARK: - Palette & Lobe Math

/// One atmospheric lobe in a multi-lobe soft-mist gradient.
public struct SoftMistLobe: Equatable, Sendable {
    public let color: IdentityColor
    public let opacity: Double

    public init(color: IdentityColor, opacity: Double) {
        self.color = color
        self.opacity = opacity
    }
}

/// Visual surface hosting the soft-mist effect; controls opacity calibration.
public enum SoftMistSurface: Equatable, Sendable {
    /// Behind the floating radial launcher wheel.
    case wheel
    /// Atmospheric top-crown wash inside a Settings card.
    case card
}

/// Three harmonious analogous soft-mist lobes derived in OKLCH space from an
/// optional `IdentityColor`, calibrated for appearance and high-contrast mode.
public struct SoftMistPalette: Equatable, Sendable {
    /// Analogous hue offset (degrees) for the secondary atmospheric lobe.
    public static let secondaryHueShift: Double = 24.0
    /// Analogous hue offset (degrees) for the tertiary atmospheric lobe.
    public static let tertiaryHueShift: Double = -22.0
    /// Base icy slate-blue hue used for the whisper-quiet neutral idle mist.
    public static let neutralMistHue: Double = 248.0
    /// Subtle chroma for the neutral idle cool-mist (never claims an app hue).
    public static let neutralMistChroma: Double = 0.045

    public let primary: SoftMistLobe
    public let secondary: SoftMistLobe
    public let tertiary: SoftMistLobe
    /// True when no identity/profile color was supplied and the neutral
    /// cool-mist fallback was used.
    public let isNeutralIdle: Bool

    public init(
        primary: SoftMistLobe,
        secondary: SoftMistLobe,
        tertiary: SoftMistLobe,
        isNeutralIdle: Bool
    ) {
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
        self.isNeutralIdle = isNeutralIdle
    }

    /// Resolve three harmonious soft-mist lobes for the given identity color,
    /// interaction state, surface, appearance, and contrast setting.
    public static func resolve(
        identityColor: IdentityColor?,
        isHovering: Bool = true,
        surface: SoftMistSurface = .wheel,
        isDark: Bool,
        highContrast: Bool = false
    ) -> SoftMistPalette {
        let isNeutralIdle = (identityColor == nil)
        let sanitizedSource = identityColor?.sanitized()
        let primaryColor: IdentityColor
        let secondaryColor: IdentityColor
        let tertiaryColor: IdentityColor

        if let source = sanitizedSource, source.chroma > 0.015 {
            // Keep lightness in a refined atmospheric band and cap chroma so
            // the mist always reads as ethereal craft, never garish neon.
            let baseL = isDark
                ? min(max(source.lightness, 0.54), 0.80)
                : min(max(source.lightness, 0.50), 0.74)
            let baseC = min(source.chroma, 0.24)
            let hue = source.hue

            primaryColor = IdentityColor(
                lightness: baseL,
                chroma: baseC,
                hue: hue
            )
            secondaryColor = IdentityColor(
                lightness: min(baseL + 0.02, 0.86),
                chroma: baseC * 0.86,
                hue: hue + secondaryHueShift
            )
            tertiaryColor = IdentityColor(
                lightness: max(baseL - 0.02, 0.44),
                chroma: baseC * 0.78,
                hue: hue + tertiaryHueShift
            )
        } else {
            // Whisper-quiet icy slate / soft lavender neutral mist when idle
            // without a profile tint (or hovering an achromatic icon).
            let baseL = isDark ? 0.72 : 0.64
            let baseC = neutralMistChroma
            let hue = neutralMistHue

            primaryColor = IdentityColor(
                lightness: baseL,
                chroma: baseC,
                hue: hue
            )
            secondaryColor = IdentityColor(
                lightness: min(baseL + 0.02, 0.86),
                chroma: baseC * 0.88,
                hue: hue + secondaryHueShift
            )
            tertiaryColor = IdentityColor(
                lightness: max(baseL - 0.02, 0.44),
                chroma: baseC * 0.80,
                hue: hue + tertiaryHueShift
            )
        }

        let (pOpacity, sOpacity, tOpacity) = calibratedOpacities(
            hasIdentity: identityColor != nil,
            isHovering: isHovering,
            surface: surface,
            isDark: isDark,
            highContrast: highContrast
        )

        return SoftMistPalette(
            primary: SoftMistLobe(color: primaryColor, opacity: pOpacity),
            secondary: SoftMistLobe(color: secondaryColor, opacity: sOpacity),
            tertiary: SoftMistLobe(color: tertiaryColor, opacity: tOpacity),
            isNeutralIdle: isNeutralIdle
        )
    }

    private static func calibratedOpacities(
        hasIdentity: Bool,
        isHovering: Bool,
        surface: SoftMistSurface,
        isDark: Bool,
        highContrast: Bool
    ) -> (Double, Double, Double) {
        let base: (Double, Double, Double)
        switch surface {
        case .wheel:
            if isHovering && hasIdentity {
                base = isDark ? (0.26, 0.18, 0.14) : (0.18, 0.12, 0.09)
            } else if hasIdentity {
                base = isDark ? (0.16, 0.11, 0.08) : (0.11, 0.075, 0.055)
            } else {
                base = isDark ? (0.10, 0.07, 0.05) : (0.065, 0.045, 0.030)
            }
        case .card:
            base = isDark ? (0.14, 0.09, 0.065) : (0.10, 0.06, 0.045)
        }

        let contrastMultiplier = highContrast ? 0.55 : 1.0
        return (
            base.0 * contrastMultiplier,
            base.1 * contrastMultiplier,
            base.2 * contrastMultiplier
        )
    }
}

// MARK: - Breathing Phase Math

/// 2D point offset for a soft-mist lobe, kept `Sendable` and `Equatable`.
public struct SoftMistLobeOffset: Equatable, Sendable {
    public let x: CGFloat
    public let y: CGFloat

    public static let zero = SoftMistLobeOffset(x: 0, y: 0)

    public init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }
}

/// Pure, deterministic sample of the organic breathing cycle at a moment in time.
public struct SoftMistBreathingSample: Equatable, Sendable {
    public static let defaultWheelPeriod: TimeInterval = 6.0
    public static let defaultCardPeriod: TimeInterval = 7.0
    public static let defaultWheelDrift: CGFloat = 10.0
    public static let defaultCardDrift: CGFloat = 12.0

    public static let scaleRange: ClosedRange<CGFloat> = 0.96...1.04
    public static let opacityRange: ClosedRange<Double> = 0.82...1.00

    /// Still pose used when Reduce Motion is enabled or the host surface is hidden.
    public static let rest = SoftMistBreathingSample(
        scale: 1.0,
        opacityFactor: 0.92,
        primaryOffset: .zero,
        secondaryOffset: .zero,
        tertiaryOffset: .zero
    )

    public let scale: CGFloat
    public let opacityFactor: Double
    public let primaryOffset: SoftMistLobeOffset
    public let secondaryOffset: SoftMistLobeOffset
    public let tertiaryOffset: SoftMistLobeOffset

    public init(
        scale: CGFloat,
        opacityFactor: Double,
        primaryOffset: SoftMistLobeOffset,
        secondaryOffset: SoftMistLobeOffset,
        tertiaryOffset: SoftMistLobeOffset
    ) {
        self.scale = scale
        self.opacityFactor = opacityFactor
        self.primaryOffset = primaryOffset
        self.secondaryOffset = secondaryOffset
        self.tertiaryOffset = tertiaryOffset
    }

    /// Evaluate the breathing cycle at `time` (seconds). Always returns finite
    /// values bounded within `scaleRange`, `opacityRange`, and `±driftAmplitude`.
    public static func evaluate(
        at time: TimeInterval,
        period: TimeInterval = defaultWheelPeriod,
        driftAmplitude: CGFloat = defaultWheelDrift,
        animated: Bool = true
    ) -> SoftMistBreathingSample {
        guard animated,
              time.isFinite,
              period.isFinite,
              period > 0 else {
            return .rest
        }

        let safeDrift: CGFloat = driftAmplitude.isFinite ? max(0, driftAmplitude) : 0
        // Fold huge timestamps (e.g. `timeIntervalSinceReferenceDate`) into a
        // clean multi-cycle window so trig precision never degrades over uptime.
        let window = period * 400.0
        let wrapped = window.isFinite
            ? time.truncatingRemainder(dividingBy: window)
            : time.truncatingRemainder(dividingBy: period)
        let omega = (2.0 * .pi) / period
        guard wrapped.isFinite, omega.isFinite, omega > 0 else {
            return .rest
        }
        let a = wrapped * omega
        let b = a * 0.75 + 1.1
        guard a.isFinite, b.isFinite else {
            return .rest
        }

        // Smooth ease-in-out breath in [0, 1] with zero velocity at peaks/troughs.
        let breath = 0.5 - 0.5 * cos(a)
        let scale = scaleRange.lowerBound
            + (scaleRange.upperBound - scaleRange.lowerBound) * CGFloat(breath)
        let opacityFactor = opacityRange.lowerBound
            + (opacityRange.upperBound - opacityRange.lowerBound) * breath

        // Gentle counter-drifting offsets so the 3 lobes breathe organically
        // rather than pulsing like a rigid concentric ring.
        let primary = SoftMistLobeOffset(
            x: safeDrift * CGFloat(cos(a)),
            y: safeDrift * 0.72 * CGFloat(sin(a))
        )
        let secondary = SoftMistLobeOffset(
            x: -safeDrift * 0.92 * CGFloat(sin(b)),
            y: safeDrift * 0.85 * CGFloat(cos(a + 0.8))
        )
        let tertiary = SoftMistLobeOffset(
            x: safeDrift * 0.85 * CGFloat(sin(a + 2.1)),
            y: -safeDrift * 0.90 * CGFloat(cos(b + 0.5))
        )

        let sample = SoftMistBreathingSample(
            scale: scale,
            opacityFactor: opacityFactor,
            primaryOffset: primary,
            secondaryOffset: secondary,
            tertiaryOffset: tertiary
        )
        guard sample.scale.isFinite,
              sample.opacityFactor.isFinite,
              sample.primaryOffset.x.isFinite,
              sample.primaryOffset.y.isFinite,
              sample.secondaryOffset.x.isFinite,
              sample.secondaryOffset.y.isFinite,
              sample.tertiaryOffset.x.isFinite,
              sample.tertiaryOffset.y.isFinite else {
            return .rest
        }
        return sample
    }
}

// MARK: - Halo Wheel Mist Geometry

/// Pure layout metrics for `SoftMistHaloView`, ensuring the feathered mist lobes
/// stay comfortably inside the panel's `totalDiameter` without hard edge clipping.
public struct SoftMistHaloMetrics: Equatable, Sendable {
    public let primaryDiameter: CGFloat
    public let secondaryDiameter: CGFloat
    public let tertiaryDiameter: CGFloat
    public let primaryBaseOffset: SoftMistLobeOffset
    public let secondaryBaseOffset: SoftMistLobeOffset
    public let tertiaryBaseOffset: SoftMistLobeOffset
    /// Per-lobe radial feather expansion radius (replaces an offscreen Gaussian
    /// blur pass while preserving the same soft atmospheric envelope).
    public let blurRadius: CGFloat
    public let driftAmplitude: CGFloat
    public let totalDiameter: CGFloat

    public static func resolve(
        haloDiameter: CGFloat,
        totalDiameter: CGFloat
    ) -> SoftMistHaloMetrics {
        let safeHalo: CGFloat = haloDiameter.isFinite ? max(1, haloDiameter) : 380
        let safeTotal: CGFloat = totalDiameter.isFinite ? max(safeHalo, totalDiameter) : safeHalo
        let rawMargin = (safeTotal - safeHalo) / 2
        let availableMargin: CGFloat = rawMargin.isFinite ? max(0, rawMargin) : 0

        // Cap extensions proportionally if a compact preview container passes
        // a tighter `totalDiameter`, while keeping generous headroom at the
        // live panel's 140pt margin.
        let rawScaleCap = availableMargin / 100.0
        let scaleCap: CGFloat = rawScaleCap.isFinite ? min(1.0, max(0, rawScaleCap)) : 0
        let primaryExtra = 44.0 * scaleCap
        let secondaryExtra = 34.0 * scaleCap
        let tertiaryExtra = 28.0 * scaleCap
        let offsetScale = scaleCap

        let primaryDiameter = (safeHalo + primaryExtra).isFinite ? safeHalo + primaryExtra : safeHalo
        let secondaryDiameter = (safeHalo + secondaryExtra).isFinite ? safeHalo + secondaryExtra : safeHalo
        let tertiaryDiameter = (safeHalo + tertiaryExtra).isFinite ? safeHalo + tertiaryExtra : safeHalo

        return SoftMistHaloMetrics(
            primaryDiameter: primaryDiameter,
            secondaryDiameter: secondaryDiameter,
            tertiaryDiameter: tertiaryDiameter,
            primaryBaseOffset: SoftMistLobeOffset(x: -16 * offsetScale, y: -20 * offsetScale),
            secondaryBaseOffset: SoftMistLobeOffset(x: 20 * offsetScale, y: 14 * offsetScale),
            tertiaryBaseOffset: SoftMistLobeOffset(x: -18 * offsetScale, y: 16 * offsetScale),
            blurRadius: 22.0 * max(0.35, scaleCap),
            driftAmplitude: SoftMistBreathingSample.defaultWheelDrift * scaleCap,
            totalDiameter: safeTotal
        )
    }

    /// Expanded diameter for a lobe's zero-blur feathered `RadialGradient`.
    /// Adds `2 * blurRadius` to `baseDiameter` so the smooth 6-stop falloff
    /// reaches the same atmospheric envelope without an offscreen blur FBO.
    public func featheredDiameter(for baseDiameter: CGFloat) -> CGFloat {
        let safeBase: CGFloat = baseDiameter.isFinite ? max(1, baseDiameter) : 1
        let safeFeather: CGFloat = blurRadius.isFinite ? max(0, blurRadius) : 0
        let expanded = safeBase + safeFeather * 2
        return expanded.isFinite ? expanded : safeBase
    }
}

private enum SoftMistGradient {
    /// Smooth 6-stop Gaussian-like falloff approximating a disk-convolved
    /// Gaussian blur directly inside each lobe's `RadialGradient`.
    static func stops(for lobe: SoftMistLobe) -> [Gradient.Stop] {
        let base = lobe.color.swiftUIColor
        return [
            .init(color: base.opacity(lobe.opacity), location: 0.0),
            .init(color: base.opacity(lobe.opacity * 0.78), location: 0.24),
            .init(color: base.opacity(lobe.opacity * 0.44), location: 0.48),
            .init(color: base.opacity(lobe.opacity * 0.16), location: 0.70),
            .init(color: base.opacity(lobe.opacity * 0.03), location: 0.86),
            .init(color: base.opacity(0.0), location: 1.0),
        ]
    }
}

// MARK: - Deterministic Phase Override Environment

internal struct SoftMistPhaseTimeOverrideKey: EnvironmentKey {
    static let defaultValue: TimeInterval? = nil
}

extension EnvironmentValues {
    /// Optional fixed timestamp (seconds) that bypasses `TimelineView`'s live
    /// wall-clock `Date()` inside `SoftMistHaloView` so visual regression tests
    /// can sample a deterministic breathing pose without wall-clock trough flakes.
    internal var softMistPhaseTimeOverride: TimeInterval? {
        get { self[SoftMistPhaseTimeOverrideKey.self] }
        set { self[SoftMistPhaseTimeOverrideKey.self] = newValue }
    }
}

// MARK: - Wheel Aura View

/// Multi-lobe breathing soft-mist aura rendered behind the radial wheel.
///
/// Uses a 30fps `TimelineView` that pauses cleanly to 0% CPU whenever the wheel
/// is hidden (`isPresented == false`), Reduce Motion is enabled, or Reduce
/// Transparency suppresses translucent mist rendering altogether.
public struct SoftMistHaloView: View {
    public let identityColor: IdentityColor?
    public let isHovering: Bool
    public let isPresented: Bool
    public let isDark: Bool
    public let highContrast: Bool
    public let reduceMotion: Bool
    public let reduceTransparency: Bool
    public let haloDiameter: CGFloat
    public let totalDiameter: CGFloat

    @Environment(\.softMistPhaseTimeOverride) private var phaseTimeOverride

    public init(
        identityColor: IdentityColor?,
        isHovering: Bool,
        isPresented: Bool,
        isDark: Bool,
        highContrast: Bool,
        reduceMotion: Bool,
        reduceTransparency: Bool = false,
        haloDiameter: CGFloat = 380,
        totalDiameter: CGFloat = 660
    ) {
        self.identityColor = identityColor
        self.isHovering = isHovering
        self.isPresented = isPresented
        self.isDark = isDark
        self.highContrast = highContrast
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        self.haloDiameter = haloDiameter
        self.totalDiameter = totalDiameter
    }

    public static func shouldRender(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    public static func shouldAnimate(
        isPresented: Bool,
        reduceMotion: Bool,
        reduceTransparency: Bool
    ) -> Bool {
        isPresented && !reduceMotion && !reduceTransparency
    }

    private var shouldAnimate: Bool {
        Self.shouldAnimate(
            isPresented: isPresented,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency
        )
    }

    private var palette: SoftMistPalette {
        SoftMistPalette.resolve(
            identityColor: identityColor,
            isHovering: isHovering,
            surface: .wheel,
            isDark: isDark,
            highContrast: highContrast
        )
    }

    private var metrics: SoftMistHaloMetrics {
        SoftMistHaloMetrics.resolve(
            haloDiameter: haloDiameter,
            totalDiameter: totalDiameter
        )
    }

    private var colorTransition: Animation {
        isHovering
            ? Animation.Halo.snap(reduceMotion: reduceMotion)
            : Animation.Halo.surface(reduceMotion: reduceMotion)
    }

    public var body: some View {
        if !Self.shouldRender(reduceTransparency: reduceTransparency) {
            Color.clear
                .frame(width: totalDiameter, height: totalDiameter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            let resolvedPalette = palette
            let resolvedMetrics = metrics
            let animate = shouldAnimate
            Group {
                if let fixedTime = phaseTimeOverride {
                    mistCanvas(
                        at: fixedTime,
                        animated: animate,
                        palette: resolvedPalette,
                        metrics: resolvedMetrics
                    )
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate)) { context in
                        mistCanvas(
                            at: context.date.timeIntervalSinceReferenceDate,
                            animated: animate,
                            palette: resolvedPalette,
                            metrics: resolvedMetrics
                        )
                    }
                }
            }
            .frame(width: totalDiameter, height: totalDiameter)
            // Outer radial safety feather guarantees alpha reaches 0 before the
            // square panel boundary even under extreme wheel scale/diameter configs.
            .mask(
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black, location: 0.84),
                                .init(color: .clear, location: 0.98),
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: max(1, totalDiameter / 2)
                        )
                    )
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func mistCanvas(
        at time: TimeInterval,
        animated: Bool,
        palette: SoftMistPalette,
        metrics: SoftMistHaloMetrics
    ) -> some View {
        let sample = SoftMistBreathingSample.evaluate(
            at: time,
            period: SoftMistBreathingSample.defaultWheelPeriod,
            driftAmplitude: metrics.driftAmplitude,
            animated: animated
        )
        return haloLobes(palette: palette, metrics: metrics, sample: sample)
    }

    private func haloLobes(
        palette: SoftMistPalette,
        metrics: SoftMistHaloMetrics,
        sample: SoftMistBreathingSample
    ) -> some View {
        ZStack {
            mistLobeCircle(
                lobe: palette.tertiary,
                diameter: metrics.featheredDiameter(for: metrics.tertiaryDiameter)
            )
            .offset(
                x: metrics.tertiaryBaseOffset.x + sample.tertiaryOffset.x,
                y: metrics.tertiaryBaseOffset.y + sample.tertiaryOffset.y
            )

            mistLobeCircle(
                lobe: palette.secondary,
                diameter: metrics.featheredDiameter(for: metrics.secondaryDiameter)
            )
            .offset(
                x: metrics.secondaryBaseOffset.x + sample.secondaryOffset.x,
                y: metrics.secondaryBaseOffset.y + sample.secondaryOffset.y
            )

            mistLobeCircle(
                lobe: palette.primary,
                diameter: metrics.featheredDiameter(for: metrics.primaryDiameter)
            )
            .offset(
                x: metrics.primaryBaseOffset.x + sample.primaryOffset.x,
                y: metrics.primaryBaseOffset.y + sample.primaryOffset.y
            )
        }
        .animation(colorTransition, value: palette)
        .scaleEffect(sample.scale)
        .opacity(sample.opacityFactor)
    }

    private func mistLobeCircle(lobe: SoftMistLobe, diameter: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    stops: SoftMistGradient.stops(for: lobe),
                    center: .center,
                    startRadius: 0,
                    endRadius: max(1, diameter / 2)
                )
            )
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - Settings Card Atmospheric Wash

/// Restrained multi-lobe breathing soft-mist wash anchored along the upper
/// crown of a card (such as Settings → Apps hero card). Clipped cleanly to the
/// card's continuous corner radius, completely still under Reduce Motion, and
/// omitted cleanly under Reduce Transparency.
public struct SoftMistWashView: View {
    public let identityColor: IdentityColor?
    public let fallbackColor: Color
    public let cornerRadius: CGFloat
    public let isActive: Bool
    public let reduceTransparencyOverride: Bool?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    public init(
        identityColor: IdentityColor?,
        fallbackColor: Color = .accentColor,
        cornerRadius: CGFloat = 16,
        isActive: Bool = true,
        reduceTransparencyOverride: Bool? = nil
    ) {
        self.identityColor = identityColor
        self.fallbackColor = fallbackColor
        self.cornerRadius = cornerRadius
        self.isActive = isActive
        self.reduceTransparencyOverride = reduceTransparencyOverride
    }

    public static func shouldRender(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    public static func shouldAnimate(
        isActive: Bool,
        reduceMotion: Bool,
        reduceTransparency: Bool
    ) -> Bool {
        isActive && !reduceMotion && !reduceTransparency
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var shouldAnimate: Bool {
        Self.shouldAnimate(
            isActive: isActive,
            reduceMotion: reduceMotion,
            reduceTransparency: effectiveReduceTransparency
        )
    }

    private var resolvedSourceColor: IdentityColor? {
        identityColor ?? IdentityColor.fromSwiftUI(fallbackColor)
    }

    private var palette: SoftMistPalette {
        SoftMistPalette.resolve(
            identityColor: resolvedSourceColor,
            isHovering: true,
            surface: .card,
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased
        )
    }

    public var body: some View {
        if !Self.shouldRender(reduceTransparency: effectiveReduceTransparency) {
            Color.clear
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            let resolvedPalette = palette
            let animate = shouldAnimate
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            GeometryReader { proxy in
                let w = proxy.size.width.isFinite ? max(proxy.size.width, 1) : 1
                let h = proxy.size.height.isFinite ? max(proxy.size.height, 1) : 1
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate)) { context in
                    let sample = SoftMistBreathingSample.evaluate(
                        at: context.date.timeIntervalSinceReferenceDate,
                        period: SoftMistBreathingSample.defaultCardPeriod,
                        driftAmplitude: SoftMistBreathingSample.defaultCardDrift,
                        animated: animate
                    )
                    washLobes(
                        palette: resolvedPalette,
                        size: CGSize(width: w, height: h),
                        sample: sample
                    )
                }
                .frame(width: w, height: h)
            }
            .clipShape(shape)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Per-lobe feather expansion radius replacing the former offscreen `.blur(radius: 34)` FBO pass.
    private static let washFeatherRadius: CGFloat = 34

    private func washLobes(
        palette: SoftMistPalette,
        size: CGSize,
        sample: SoftMistBreathingSample
    ) -> some View {
        let w = size.width
        let h = size.height
        let featherExpansion = Self.washFeatherRadius * 2
        let primarySize = max(w * 0.62, 220) + featherExpansion
        let secondarySize = max(w * 0.56, 200) + featherExpansion
        let tertiarySize = max(w * 0.50, 180) + featherExpansion

        return ZStack {
            // Tertiary bridge lobe softly linking leading and trailing crowns.
            washLobe(lobe: palette.tertiary, diameter: tertiarySize)
                .position(
                    x: w * 0.50 + sample.tertiaryOffset.x,
                    y: h * 0.24 + sample.tertiaryOffset.y * 0.65
                )

            // Secondary analogous lobe bathing the trailing crown behind the wheel.
            washLobe(lobe: palette.secondary, diameter: secondarySize)
                .position(
                    x: w * 0.78 + sample.secondaryOffset.x,
                    y: h * 0.14 + sample.secondaryOffset.y * 0.65
                )

            // Primary crown lobe illuminating the profile header on the leading side.
            washLobe(lobe: palette.primary, diameter: primarySize)
                .position(
                    x: w * 0.24 + sample.primaryOffset.x,
                    y: h * 0.08 + sample.primaryOffset.y * 0.65
                )
        }
        .animation(Animation.Halo.surface(reduceMotion: reduceMotion), value: palette)
        .scaleEffect(sample.scale, anchor: .top)
        .opacity(sample.opacityFactor)
    }

    private func washLobe(lobe: SoftMistLobe, diameter: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    stops: SoftMistGradient.stops(for: lobe),
                    center: .center,
                    startRadius: 0,
                    endRadius: max(1, diameter / 2)
                )
            )
            .frame(width: diameter, height: diameter)
    }
}
