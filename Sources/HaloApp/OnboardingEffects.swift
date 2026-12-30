import AppKit
import SwiftUI
import HaloCore
import HaloUI

// Decorative pieces for the onboarding overlay. Every animation is
// one-shot or driven by a step-scoped `Task`, so nothing ticks while the
// overlay sits idle, and every piece honours Reduce Motion.

/// Onboarding-only motion curves. `Animation.Halo` is internal to HaloUI,
/// so the overlay keeps its own small palette here.
enum OnboardingMotion {
    static func page(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.50, dampingFraction: 0.86)
    }

    /// Icon fly-in for the intro constellation.
    static func assemble(index: Int, reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.05)
            : .spring(response: 0.80, dampingFraction: 0.72).delay(0.10 + 0.06 * Double(index))
    }

    /// Slow drift of the aurora blobs between steps.
    static func aurora(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 1.6, dampingFraction: 0.9)
    }

    static func pop(delay: Double = 0, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.34, dampingFraction: 0.70).delay(delay)
    }
}

// MARK: - Aurora backdrop

/// Full-screen scrim with large, heavily blurred colour fields taken from
/// the user's own wheel. Blobs move to a new arrangement on each step and
/// lean toward `focus` (the last summoned / hit app) — static in between.
struct AuroraBackdrop: View {
    let colors: [Color]
    let focus: Color?
    let stepIndex: Int
    let isDark: Bool
    let reduceMotion: Bool
    var reduceTransparency: Bool = false

    /// Normalised blob centres per step (x, y in 0…1 of the screen).
    private static let layouts: [[CGPoint]] = [
        [CGPoint(x: 0.30, y: 0.35), CGPoint(x: 0.70, y: 0.30), CGPoint(x: 0.55, y: 0.72), CGPoint(x: 0.22, y: 0.75)],
        [CGPoint(x: 0.22, y: 0.28), CGPoint(x: 0.78, y: 0.40), CGPoint(x: 0.40, y: 0.80), CGPoint(x: 0.70, y: 0.78)],
        [CGPoint(x: 0.50, y: 0.30), CGPoint(x: 0.35, y: 0.62), CGPoint(x: 0.68, y: 0.64), CGPoint(x: 0.15, y: 0.40)],
        [CGPoint(x: 0.62, y: 0.26), CGPoint(x: 0.28, y: 0.48), CGPoint(x: 0.75, y: 0.75), CGPoint(x: 0.40, y: 0.85)],
        [CGPoint(x: 0.25, y: 0.40), CGPoint(x: 0.75, y: 0.32), CGPoint(x: 0.50, y: 0.78), CGPoint(x: 0.85, y: 0.70)],
        [CGPoint(x: 0.40, y: 0.25), CGPoint(x: 0.82, y: 0.55), CGPoint(x: 0.20, y: 0.65), CGPoint(x: 0.58, y: 0.82)],
        [CGPoint(x: 0.50, y: 0.45), CGPoint(x: 0.25, y: 0.30), CGPoint(x: 0.75, y: 0.30), CGPoint(x: 0.50, y: 0.85)],
    ]

    var body: some View {
        let style = OnboardingGeometry.onboardingBackdropStyle(
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
        if style.usesOpaqueScrim {
            (isDark
                ? Color(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1B / 255.0)
                : Color(red: 0xEA / 255.0, green: 0xEC / 255.0, blue: 0xEF / 255.0))
                .opacity(style.scrimOpacity)
                .allowsHitTesting(false)
        } else {
            GeometryReader { proxy in
                let size = proxy.size
                let layout = Self.layouts[stepIndex % Self.layouts.count]
                let blob = max(size.width, size.height) * 0.46
                ZStack {
                    Color.black.opacity(style.scrimOpacity)
                    if style.rendersBlurBlobs {
                        ForEach(0..<4, id: \.self) { i in
                            let color = blobColor(i)
                            Circle()
                                .fill(color)
                                .frame(width: blob * (i == 0 ? 1.15 : 0.9), height: blob * (i == 0 ? 1.15 : 0.9))
                                .position(x: layout[i].x * size.width, y: layout[i].y * size.height)
                                .opacity(isDark ? 0.42 : 0.34)
                        }
                        // Capped: on 5K displays blob * 0.28 passes 300pt, which
                        // costs far more GPU time than it adds softness.
                        .blur(radius: min(blob * 0.28, 120))
                    }
                    // Vignette keeps the card's surroundings dark enough to read.
                    RadialGradient(
                        colors: [.clear, .black.opacity(isDark ? 0.55 : 0.35)],
                        center: .center,
                        startRadius: min(size.width, size.height) * 0.25,
                        endRadius: max(size.width, size.height) * 0.75
                    )
                }
                .animation(OnboardingMotion.aurora(reduceMotion: reduceMotion), value: stepIndex)
                .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.8), value: focus)
            }
            .drawingGroup()
            .allowsHitTesting(false)
        }
    }

    private func blobColor(_ i: Int) -> Color {
        if i == 0, let focus { return focus }
        guard !colors.isEmpty else { return .accentColor }
        return colors[i % colors.count]
    }
}

// MARK: - Intro constellation

/// The user's real wheel icons swirl in from off-ring and lock onto a
/// glowing ring, which then draws itself in around them.
struct IconConstellation: View {
    let icons: [OnboardingModel.IconItem]
    let colors: [Color]
    let diameter: CGFloat
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var assembled = false
    @State private var ringDrawn = false

    private var iconSize: CGFloat { diameter * 0.20 }
    private var radius: CGFloat { diameter * 0.40 }

    var body: some View {
        let shown = Array(icons.prefix(8))
        let ring = OnboardingGeometry.ringOffsets(count: max(shown.count, 1), radius: radius)
        let scatter = OnboardingGeometry.scatterOffsets(count: max(shown.count, 1), radius: radius)
        let accent = colors.first ?? .accentColor
        let style = OnboardingGeometry.onboardingEmblemChromeStyle(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
        ZStack {
            if style.allowsGlowBlur {
                // Soft core glow.
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.55), .clear],
                        center: .center, startRadius: 0, endRadius: diameter * 0.42
                    ))
                    .frame(width: diameter, height: diameter)
                    .blur(radius: 18)
                    .opacity(ringDrawn ? 1 : 0.3)
                    .allowsHitTesting(false)
                if style.badgeBorderWidth > 0 {
                    Circle()
                        .strokeBorder(accent.opacity(style.badgeBorderOpacity), lineWidth: style.badgeBorderWidth)
                        .frame(width: diameter * 0.44, height: diameter * 0.44)
                        .opacity(ringDrawn ? 1 : 0)
                        .allowsHitTesting(false)
                }
            } else {
                ZStack {
                    Circle()
                        .fill(Color(.sRGB, white: style.badgePlateWhite, opacity: style.badgePlateOpacity))
                    Circle()
                        .fill(accent.opacity(style.badgeTintOverlayOpacity))
                    Circle()
                        .strokeBorder(accent.opacity(style.badgeBorderOpacity), lineWidth: style.badgeBorderWidth)
                }
                .frame(width: diameter * 0.44, height: diameter * 0.44)
                .opacity(ringDrawn ? 1 : 0.3)
                .allowsHitTesting(false)
            }

            // Glass ring that traces itself once the icons land.
            Circle()
                .trim(from: 0, to: ringDrawn ? 1 : 0)
                .stroke(
                    AngularGradient(colors: ringColors, center: .center),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: radius * 2, height: radius * 2)
                .shadow(
                    color: style.allowsGlowBlur ? accent.opacity(0.8) : .clear,
                    radius: style.allowsGlowBlur ? 8 : 0
                )
                .allowsHitTesting(false)

            Circle()
                .strokeBorder(Color.primary.opacity(style.guideRingOpacity), lineWidth: style.guideRingWidth)
                .frame(width: radius * 2 + iconSize * 1.25, height: radius * 2 + iconSize * 1.25)
                .opacity(ringDrawn ? 1 : 0)
                .allowsHitTesting(false)

            // Halo mark at the centre.
            Image(systemName: "circle.dashed.inset.filled")
                .font(.system(size: diameter * 0.16, weight: .light))
                .foregroundStyle(
                    LinearGradient(colors: [Color.primary, Color.primary.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                )
                .shadow(
                    color: style.symbolShadowRadius > 0 ? accent.opacity(style.symbolShadowOpacity) : .clear,
                    radius: style.symbolShadowRadius
                )
                .scaleEffect(ringDrawn || reduceMotion ? 1 : 0.6)
                .opacity(ringDrawn ? 1 : 0)

            if shown.isEmpty {
                placeholderDots(ring: OnboardingGeometry.ringOffsets(count: 8, radius: radius),
                                scatter: OnboardingGeometry.scatterOffsets(count: 8, radius: radius),
                                style: style)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    let inPlace = assembled || reduceMotion
                    iconTile(item, style: style)
                        .offset(x: inPlace ? ring[index].x : scatter[index].x,
                                y: inPlace ? ring[index].y : scatter[index].y)
                        .scaleEffect(inPlace ? 1 : 0.35)
                        .rotationEffect(.degrees(inPlace ? 0 : (index.isMultiple(of: 2) ? -40 : 40)))
                        .opacity(assembled ? 1 : 0)
                        .animation(OnboardingMotion.assemble(index: index, reduceMotion: reduceMotion), value: assembled)
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .onAppear {
            assembled = true
            let ringDelay = reduceMotion ? 0 : 0.55 + 0.06 * Double(shown.count)
            withAnimation(reduceMotion ? .easeOut(duration: 0.05) : .easeInOut(duration: 0.9).delay(ringDelay)) {
                ringDrawn = true
            }
        }
    }

    private var ringColors: [Color] {
        let base = colors.isEmpty ? [Color.accentColor] : colors
        return base + [base[0]]
    }

    private func iconTile(
        _ item: OnboardingModel.IconItem,
        style: OnboardingGeometry.OnboardingEmblemChromeStyle
    ) -> some View {
        ZStack {
            if style.allowsGlowBlur {
                Circle()
                    .fill(item.color.swiftUIColor(opacity: 0.35))
                    .frame(width: iconSize * 1.05, height: iconSize * 1.05)
                    .blur(radius: 10)
                    .allowsHitTesting(false)
            }
            if let icon = item.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSize, height: iconSize)
            } else {
                Circle().fill(item.color.swiftUIColor).frame(width: iconSize * 0.6, height: iconSize * 0.6)
            }
        }
        .shadow(
            color: style.allowsGlowBlur ? .black.opacity(0.35) : .clear,
            radius: style.allowsGlowBlur ? 6 : 0,
            y: style.allowsGlowBlur ? 3 : 0
        )
    }

    private func placeholderDots(
        ring: [CGPoint],
        scatter: [CGPoint],
        style: OnboardingGeometry.OnboardingEmblemChromeStyle
    ) -> some View {
        let inPlace = assembled || reduceMotion
        return ForEach(0..<ring.count, id: \.self) { i in
            Circle()
                .fill(colors.isEmpty ? Color.accentColor : colors[i % colors.count])
                .frame(width: iconSize * 0.45, height: iconSize * 0.45)
                .shadow(
                    color: style.allowsGlowBlur
                        ? (colors.isEmpty ? Color.accentColor : colors[i % colors.count]).opacity(0.8)
                        : .clear,
                    radius: style.allowsGlowBlur ? 8 : 0
                )
                .offset(x: inPlace ? ring[i].x : scatter[i].x, y: inPlace ? ring[i].y : scatter[i].y)
                .opacity(assembled ? 1 : 0)
                .animation(OnboardingMotion.assemble(index: i, reduceMotion: reduceMotion), value: assembled)
        }
    }
}

// MARK: - Ripple & particles

/// Double identity-colour ring expanding from the centre, echoing the
/// live wheel's commit ripple. Restart it by changing the view's `.id`.
struct OnboardingRipple: View {
    let color: Color
    let maxDiameter: CGFloat
    let reduceMotion: Bool
    var reduceTransparency: Bool = false
    @State private var expanded = false

    @ViewBuilder
    var body: some View {
        if reduceTransparency {
            EmptyView()
        } else {
            ZStack {
                ring(delay: 0, width: 14)
                ring(delay: 0.08, width: 6)
            }
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: reduceMotion ? 0.05 : 0.7)) { expanded = true }
            }
        }
    }

    private func ring(delay: Double, width: CGFloat) -> some View {
        let size = reduceMotion
            ? maxDiameter * 0.45
            : (expanded ? maxDiameter : maxDiameter * 0.30)
        return Circle()
            .stroke(color.opacity(expanded ? 0 : 0.75), lineWidth: expanded ? 1 : width)
            .blur(radius: reduceMotion ? 3 : (expanded ? 14 : 3))
            .frame(width: size, height: size)
            .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.7).delay(reduceMotion ? 0 : delay), value: expanded)
    }
}

/// One-shot confetti-like burst of glowing dots for the finish step.
struct ParticleBurst: View {
    let colors: [Color]
    let radius: CGFloat
    let reduceMotion: Bool
    var reduceTransparency: Bool = false
    @State private var fired = false

    private static let count = 44

    var body: some View {
        let celebration = OnboardingGeometry.onboardingCelebrationStyle(
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency
        )
        let ends = OnboardingGeometry.burstOffsets(count: Self.count, minRadius: radius * 0.35, maxRadius: radius)
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                let color = colors.isEmpty ? Color.accentColor : colors[i % colors.count]
                let size: CGFloat = 3 + CGFloat(i % 4) * 1.6
                Circle()
                    .fill(color)
                    .frame(width: size, height: size)
                    .shadow(
                        color: celebration.particleShadowRadius > 0 ? color.opacity(0.9) : .clear,
                        radius: celebration.particleShadowRadius
                    )
                    .offset(x: fired ? ends[i].x : 0, y: fired ? ends[i].y : 0)
                    .scaleEffect(fired ? 0.4 : 1.2)
                    .opacity(fired ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            guard celebration.showsParticleBurst else { return }
            withAnimation(.easeOut(duration: 1.4)) { fired = true }
        }
        .opacity(celebration.showsParticleBurst ? 1 : 0)
    }
}

// MARK: - Keycap

/// Returns `true` when white ink achieves equal or higher WCAG 2.1 contrast
/// than black ink over `color`, resolving dynamic system colours (such as
/// `.accentColor`) under the view's exact `colorScheme` and `contrast`.
/// Falls back to `true` if sRGB conversion fails.
func onboardingPrefersLightForeground(
    for color: Color,
    colorScheme: ColorScheme,
    contrast: ColorSchemeContrast
) -> Bool {
    let appearanceName: NSAppearance.Name
    switch (colorScheme, contrast) {
    case (.dark, .increased):
        appearanceName = .accessibilityHighContrastDarkAqua
    case (.light, .increased):
        appearanceName = .accessibilityHighContrastAqua
    case (.dark, _):
        appearanceName = .darkAqua
    default:
        appearanceName = .aqua
    }
    var resolvedSRGB: NSColor?
    let resolve = {
        resolvedSRGB = NSColor(color).usingColorSpace(.sRGB)
    }
    if let appearance = NSAppearance(named: appearanceName) {
        appearance.performAsCurrentDrawingAppearance(resolve)
    } else {
        resolve()
    }
    guard let srgb = resolvedSRGB else {
        return true
    }
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
    return IdentityColor.prefersLightForeground(
        srgbR: Double(r),
        srgbG: Double(g),
        srgbB: Double(b)
    )
}

/// A glassy key that physically depresses when `pressed`.
struct Keycap: View {
    let label: String
    var systemImage: String? = nil
    var width: CGFloat = 54
    var height: CGFloat = 50
    var pressed = false
    var lit = false
    var tint: Color = .accentColor
    var reduceMotion: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let pressOffset: CGFloat = (pressed && !reduceMotion) ? 2.5 : 0
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let chrome = OnboardingGeometry.onboardingKeycapChromeStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            lit: lit
        )
        let litForeground: Color = onboardingPrefersLightForeground(
            for: tint,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let fillColors: [Color] = {
            if chrome.usesOpaqueSurface {
                if lit {
                    return [tint]
                }
                return [
                    Color(.sRGB, white: chrome.topWhite, opacity: chrome.surfaceOpacity),
                    Color(.sRGB, white: chrome.bottomWhite, opacity: chrome.surfaceOpacity),
                ]
            }
            if lit {
                return [tint, tint.opacity(0.92)]
            }
            if isIncreasedContrast {
                return isDark
                    ? [Color(white: 0.16), Color(white: 0.10)]
                    : [Color.white.opacity(0.96), Color.white.opacity(0.88)]
            }
            return [Color.primary.opacity(0.22), Color.primary.opacity(0.10)]
        }()
        let borderStyle: AnyShapeStyle = {
            if chrome.usesOpaqueSurface {
                let borderColor: Color = isDark
                    ? Color.white.opacity(chrome.borderOpacity)
                    : Color.black.opacity(chrome.borderOpacity)
                return AnyShapeStyle(borderColor)
            }
            if isIncreasedContrast {
                let borderColor: Color = isDark
                    ? Color.white.opacity(chrome.borderOpacity)
                    : Color.black.opacity(chrome.borderOpacity)
                return AnyShapeStyle(borderColor)
            }
            return AnyShapeStyle(LinearGradient(
                colors: [Color.primary.opacity(chrome.borderOpacity), Color.primary.opacity(0.05)],
                startPoint: .top, endPoint: .bottom
            ))
        }()

        ZStack {
            // Key skirt (visible "depth" under the cap).
            shape
                .fill(Color.black.opacity(chrome.skirtOpacity))
                .offset(y: 3)
                .allowsHitTesting(false)
            ZStack {
                if lit {
                    // Opaque tint plate prevents the dark skirt from bleeding
                    // through and dropping contrast on near-threshold colours.
                    shape.fill(tint)
                }
                if chrome.usesOpaqueSurface && lit {
                    shape.fill(tint.opacity(chrome.surfaceOpacity))
                } else {
                    shape.fill(LinearGradient(
                        colors: fillColors,
                        startPoint: .top, endPoint: .bottom
                    ))
                }
            }
            .overlay(
                shape
                    .strokeBorder(borderStyle, lineWidth: chrome.borderWidth)
                    .allowsHitTesting(false)
            )
            .offset(y: pressOffset)
            .shadow(
                color: (lit && chrome.shadowRadius > 0) ? tint.opacity(0.7) : .clear,
                radius: chrome.shadowRadius
            )
            .allowsHitTesting(false)
            Group {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: height * 0.34, weight: .semibold))
                } else {
                    Text(verbatim: label).font(.system(size: height * 0.32, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(lit ? litForeground : Color.primary.opacity(chrome.foregroundOpacity))
            .offset(y: pressOffset)
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.18, dampingFraction: 0.6), value: pressed)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: lit)
    }
}

/// Short glyph for a trigger's keycap.
extension DoubleTapTrigger {
    var keycapGlyph: String {
        switch self {
        case .leftOption, .rightOption: return "⌥"
        case .command:                  return "⌘"
        case .control:                  return "⌃"
        case .middleMouse:              return ""
        }
    }

    var keycapSide: String? {
        switch self {
        case .leftOption:  return NSLocalizedString("Left", comment: "Onboarding trigger keycap side")
        case .rightOption: return NSLocalizedString("Right", comment: "Onboarding trigger keycap side")
        default:           return nil
        }
    }
}

// MARK: - Looping demo driver

/// Runs `tick` every `interval` seconds while the view is on screen. The
/// task is cancelled on disappear (or when `enabled` becomes `false`), so a
/// demo only animates on its step and structured sleeps inside `tick` cancel
/// immediately.
struct DemoLoop: ViewModifier {
    let interval: Double
    let enabled: Bool
    let tick: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.task(id: enabled) {
            guard enabled else { return }
            let intervalNanos = UInt64(interval * 1_000_000_000)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: intervalNanos)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await tick()
            }
        }
    }
}

extension View {
    func demoLoop(
        every interval: Double,
        enabled: Bool,
        _ tick: @escaping @MainActor () async -> Void
    ) -> some View {
        modifier(DemoLoop(interval: interval, enabled: enabled, tick: tick))
    }
}

// MARK: - ALL demo

/// Mini wheel that, on a Tab "press", folds into a honeycomb of the
/// user's apps — a sketch of Halo's ALL view.
struct AllGridDemo: View {
    let icons: [OnboardingModel.IconItem]
    let colors: [Color]
    let reduceMotion: Bool
    var demosActive: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var expanded = false
    @State private var tabDown = false

    private let cellCount = 19
    private let spacing: CGFloat = 34

    private var demoChrome: OnboardingGeometry.OnboardingDemoChromeStyle {
        OnboardingGeometry.onboardingDemoChromeStyle(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let chrome = demoChrome
        VStack(spacing: 18) {
            ZStack {
                miniWheel
                    .scaleEffect(expanded ? 0.4 : 1)
                    .opacity(expanded ? 0 : 1)
                honeycomb
            }
            .frame(height: 170)
            HStack(spacing: 10) {
                Keycap(label: "Tab", width: 70, height: 38, pressed: tabDown, lit: expanded, tint: colors.first ?? .accentColor, reduceMotion: reduceMotion)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(chrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.primary.opacity(0.5))
                Text(verbatim: NSLocalizedString("ALL", comment: "Onboarding tour: name of the built-in ALL profile"))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(chrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.primary.opacity(0.9))
            }
        }
        .onAppear { if reduceMotion { expanded = true } }
        .compatOnChange(of: reduceMotion) { reduced in
            if reduced {
                tabDown = false
                expanded = true
            }
        }
        .compatOnChange(of: demosActive) { active in
            if !active { tabDown = false }
        }
        .demoLoop(every: 2.4, enabled: demosActive) { await toggle() }
    }

    @MainActor
    private func toggle() async {
        tabDown = true
        defer { tabDown = false }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { expanded.toggle() }
        try? await Task.sleep(nanoseconds: 160_000_000)
    }

    private var miniWheel: some View {
        let chrome = demoChrome
        let isDark = colorScheme == .dark
        let discStrokeColor = (isDark ? Color.white : Color.black).opacity(chrome.discStrokeOpacity)
        return ZStack {
            if chrome.usesOpaqueDisc {
                Circle().fill(Color(.sRGB, white: chrome.discFillWhite, opacity: chrome.discFillOpacity))
            } else {
                Circle().fill(Color.primary.opacity(chrome.discFillOpacity))
            }
            Circle().strokeBorder(discStrokeColor, lineWidth: chrome.discStrokeWidth)
            ForEach(Array(OnboardingGeometry.ringOffsets(count: 8, radius: 52).enumerated()), id: \.offset) { i, p in
                cell(i).frame(width: 24, height: 24).offset(x: p.x, y: p.y)
            }
            if chrome.usesOpaqueDisc {
                Circle()
                    .fill(Color(.sRGB, white: isDark ? 0.10 : 0.86, opacity: 1.0))
                    .overlay(Circle().strokeBorder(discStrokeColor.opacity(0.85), lineWidth: chrome.discStrokeWidth))
                    .frame(width: 46, height: 46)
            } else {
                Circle().fill(Color.black.opacity(0.25)).frame(width: 46, height: 46)
            }
        }
        .frame(width: 140, height: 140)
    }

    private var honeycomb: some View {
        let cells = OnboardingGeometry.honeycombOffsets(count: cellCount, spacing: spacing)
        return ZStack {
            ForEach(0..<cells.count, id: \.self) { i in
                let ring = OnboardingGeometry.honeycombRing(of: i)
                cell(i)
                    .frame(width: 28, height: 28)
                    .offset(x: expanded ? cells[i].x : 0, y: expanded ? cells[i].y : 0)
                    .scaleEffect(expanded ? 1 : 0.2)
                    .opacity(expanded ? 1 : 0)
                    .animation(
                        reduceMotion ? .easeOut(duration: 0.05)
                            : .spring(response: 0.42, dampingFraction: 0.78).delay(expanded ? 0.03 * Double(ring) : 0),
                        value: expanded
                    )
            }
        }
    }

    @ViewBuilder
    private func cell(_ i: Int) -> some View {
        if !icons.isEmpty, let icon = icons[i % icons.count].icon {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else {
            Circle().fill((colors.isEmpty ? Color.accentColor : colors[i % colors.count]).opacity(0.85))
                .padding(4)
        }
    }
}

// MARK: - Action Arc demo

/// Mini wheel with four action chips fanning out above it on a ⇧ "press".
struct ActionArcDemo: View {
    let tint: Color
    let reduceMotion: Bool
    var demosActive: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var open = false
    @State private var shiftDown = false

    /// Same order and symbols as `ActionArcController.buildArc` /
    /// `BuiltInActionKind`: quit, fullscreen, hide, custom.
    private let chips: [(String, LocalizedStringKey)] = [
        ("power", "Quit"),
        ("arrow.up.left.and.arrow.down.right", "Fullscreen"),
        ("moon", "Hide"),
        ("plus", "Custom"),
    ]

    var body: some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let chrome = OnboardingGeometry.onboardingDemoChromeStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let discStrokeColor = (isDark ? Color.white : Color.black).opacity(chrome.discStrokeOpacity)

        VStack(spacing: 18) {
            ZStack {
                ZStack {
                    if chrome.usesOpaqueDisc {
                        Circle().fill(Color(.sRGB, white: chrome.discFillWhite, opacity: chrome.discFillOpacity))
                    } else {
                        Circle().fill(Color.primary.opacity(chrome.discFillOpacity))
                    }
                    Circle().strokeBorder(discStrokeColor, lineWidth: chrome.discStrokeWidth)
                    if chrome.allowsCenterHaloBlur {
                        Circle().fill(tint.opacity(0.35)).frame(width: 46, height: 46).blur(radius: open ? 6 : 0)
                    } else {
                        ZStack {
                            Circle()
                                .fill(Color(.sRGB, white: chrome.discFillWhite, opacity: 1.0))
                            Circle()
                                .fill(tint.opacity(open ? 0.36 : 0.24))
                            Circle()
                                .strokeBorder(
                                    open
                                        ? tint.opacity(isIncreasedContrast ? 0.95 : 0.85)
                                        : discStrokeColor,
                                    lineWidth: chrome.discStrokeWidth
                                )
                        }
                        .frame(width: 46, height: 46)
                    }
                    Image(systemName: "app.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(chrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.primary.opacity(0.85))
                }
                .frame(width: 104, height: 104)
                .offset(y: 30)

                ForEach(Array(chips.enumerated()), id: \.offset) { i, chip in
                    let angle = Angle.degrees(-150 + Double(i) * 40)
                    let r: CGFloat = 96
                    chipView(icon: chip.0, title: chip.1, chrome: chrome)
                        .offset(x: open ? r * CGFloat(cos(angle.radians)) : 0,
                                y: open ? 30 + r * CGFloat(sin(angle.radians)) : 30)
                        .scaleEffect(open ? 1 : 0.3)
                        .opacity(open ? 1 : 0)
                        .animation(OnboardingMotion.pop(delay: open ? 0.03 * Double(i) : 0, reduceMotion: reduceMotion), value: open)
                }
            }
            .frame(height: 170)
            HStack(spacing: 10) {
                Keycap(label: "⇧", width: 70, height: 38, pressed: shiftDown, lit: open, tint: tint, reduceMotion: reduceMotion)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(chrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.primary.opacity(0.5))
                Text("Action Arc")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(chrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.primary.opacity(0.9))
            }
        }
        .onAppear { if reduceMotion { open = true } }
        .compatOnChange(of: reduceMotion) { reduced in
            if reduced {
                shiftDown = false
                open = true
            }
        }
        .compatOnChange(of: demosActive) { active in
            if !active { shiftDown = false }
        }
        .demoLoop(every: 2.4, enabled: demosActive) { await toggle() }
    }

    @MainActor
    private func toggle() async {
        shiftDown = true
        defer { shiftDown = false }
        open.toggle()
        try? await Task.sleep(nanoseconds: 160_000_000)
    }

    private func chipView(
        icon: String,
        title: LocalizedStringKey,
        chrome: OnboardingGeometry.OnboardingDemoChromeStyle
    ) -> some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let shape = Capsule(style: .circular)
        let foreground: Color = onboardingPrefersLightForeground(
            for: tint,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let borderColor: Color = isIncreasedContrast
            ? (isDark ? Color.white.opacity(0.76) : Color.black.opacity(0.62))
            : (chrome.usesOpaqueDisc
                ? (isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.32))
                : Color.primary.opacity(0.35))

        return VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            Text(title).font(.system(size: 9, weight: .semibold, design: .rounded)).lineLimit(1)
        }
        .foregroundStyle(foreground)
        .frame(width: 58, height: 40)
        .background(
            ZStack {
                // Opaque tint plate prevents bright Light backdrops from bleeding
                // through and dropping contrast on light or near-threshold tints.
                shape.fill(tint)
                if !chrome.usesOpaqueDisc {
                    shape.fill(
                        LinearGradient(
                            colors: [tint.opacity(0.75), tint.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .overlay(
                shape.strokeBorder(
                    borderColor,
                    lineWidth: isIncreasedContrast ? 1.5 : (chrome.usesOpaqueDisc ? 1.0 : 0.7)
                )
            )
        )
        .shadow(color: chrome.allowsCenterHaloBlur ? tint.opacity(0.6) : .clear, radius: chrome.allowsCenterHaloBlur ? 8 : 0)
    }
}
