import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Root of the onboarding overlay: aurora scrim + one translucent card whose
/// content slides between `OnboardingStep`s.
struct OnboardingRootView: View {
    @ObservedObject var model: OnboardingModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var appear = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            AuroraBackdrop(
                colors: model.paletteColors,
                focus: model.focusColor?.swiftUIColor,
                stepIndex: model.flow.index,
                isDark: isDark,
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency
            )
            .opacity(appear ? 1 : 0)
            .accessibilityHidden(true)

            let celebration = OnboardingGeometry.onboardingCelebrationStyle(
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency
            )
            if celebration.showsRipple, let burst = model.burst, model.step == .summon || model.step == .aim {
                OnboardingRipple(
                    color: (burst.color?.swiftUIColor ?? model.paletteColors[0]),
                    maxDiameter: 1100,
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency
                )
                .id(burst.id)
                .accessibilityHidden(true)
            }

            card
                .scaleEffect(appear || reduceMotion ? 1 : 0.94)
                .opacity(appear ? 1 : 0)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.55, dampingFraction: 0.84)) {
                appear = true
            }
        }
    }

    // MARK: Card

    private var card: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                stepContent
                    .id(model.step)
                    .transition(pageTransition)
            }
            .frame(height: 500)
            .clipped()
            footer
        }
        .frame(width: 600)
        .modifier(OnboardingCardBackground(isDark: isDark))
        .shadow(color: .black.opacity(0.38), radius: 42, x: 0, y: 20)
        .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 4)
        .animation(OnboardingMotion.page(reduceMotion: reduceMotion), value: model.step)
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let edgeIn: Edge = model.travel >= 0 ? .trailing : .leading
        let edgeOut: Edge = model.travel >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: edgeIn).combined(with: .opacity),
            removal: .move(edge: edgeOut).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .intro:      IntroStep(model: model)
        case .trigger:    TriggerStep(model: model)
        case .summon:     SummonStep(model: model)
        case .aim:        AimStep(model: model)
        case .tour:       TourStep(model: model)
        case .permission: PermissionStep(model: model)
        case .finish:     FinishStep(model: model)
        }
    }

    private var topBar: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let escSurface = OnboardingGeometry.onboardingSubSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            isEmphasized: false
        )
        let demoChrome = OnboardingGeometry.onboardingDemoChromeStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let escFill: Color = {
            if escSurface.usesOpaqueBase {
                return Color(.sRGB, white: escSurface.baseWhite, opacity: escSurface.baseOpacity)
            }
            if isIncreasedContrast {
                return (isDark ? Color.black : Color.white).opacity(isDark ? 0.72 : 0.90)
            }
            return SettingsLayout.controlFill
        }()
        let escStrokeColor: Color = (escSurface.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(escSurface.borderOpacity)
            : SettingsLayout.groupStroke
        let escStrokeWidth: CGFloat = (escSurface.usesOpaqueBase || isIncreasedContrast)
            ? escSurface.borderWidth
            : 0.5

        return HStack {
            StepDots(
                count: model.flow.stepCount,
                index: model.flow.index,
                tint: model.paletteColors[0],
                reduceMotion: reduceMotion
            )
            Spacer()
            if !model.flow.isLast {
                Button(action: model.skipAll) {
                    HStack(spacing: 6) {
                        Text("Skip intro")
                        Text(verbatim: "ESC")
                            .font(HaloFont.microSemibold)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(escFill))
                            .overlay(Capsule(style: .circular).strokeBorder(escStrokeColor, lineWidth: escStrokeWidth))
                    }
                    .font(HaloFont.captionMedium)
                    .foregroundStyle(demoChrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!model.canHandleUserAction)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 22)
    }

    private var footer: some View {
        let row = HStack(spacing: 12) {
            if !model.flow.isFirst {
                OnboardingGlassButton(circle: true, fill: Color.primary.opacity(isDark ? 0.10 : 0.06),
                                      stroke: Color.primary.opacity(0.12), action: model.back) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.primary.opacity(0.8))
                .accessibilityLabel(Text("Back"))
                .help(Text("Back"))
                .disabled(!model.canHandleUserAction)
            }
            Spacer()
            if model.flow.isLast {
                OnboardingGlassButton(fill: Color.primary.opacity(isDark ? 0.10 : 0.06),
                                      stroke: Color.primary.opacity(0.14), action: model.openPractice) {
                    Label("Practice Arena", systemImage: "target")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.primary.opacity(0.85))
                .disabled(!model.canHandleUserAction)
            }
            PrimaryPill(
                title: primaryTitle,
                tint: model.paletteColors[0],
                isDark: isDark,
                muted: model.flow.isCurrentStepPending,
                reduceMotion: reduceMotion,
                action: model.next
            )
            .disabled(!model.canHandleUserAction)
        }
        return Group {
            if reduceTransparency {
                row
            } else {
                row.compatGlassEffectContainer(spacing: 12)
            }
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 24)
        .padding(.top, 6)
    }

    private var primaryTitle: LocalizedStringKey {
        if model.flow.isLast { return "Start using Halo" }
        if model.flow.isCurrentStepPending { return "Skip this step" }
        if model.step == .intro { return "Let's go" }
        return "Continue"
    }
}

// MARK: - Shared chrome

private struct OnboardingCardBackground: ViewModifier {
    let isDark: Bool
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let style = OnboardingGeometry.onboardingCardStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let stroke = shape.strokeBorder(
            reduceTransparency
                ? AnyShapeStyle(
                    isIncreasedContrast
                        ? (isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.55))
                        : (isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.18))
                )
                : (isIncreasedContrast
                    ? AnyShapeStyle(isDark ? Color.white.opacity(0.58) : Color.black.opacity(0.48))
                    : AnyShapeStyle(LinearGradient(
                        colors: isDark
                            ? [.white.opacity(0.22), .white.opacity(0.06)]
                            : [.black.opacity(0.12), .black.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom
                    ))),
            lineWidth: style.borderWidth
        )
        let opaqueCardBase: Color = isDark
            ? (isIncreasedContrast ? Color(red: 0x10 / 255.0, green: 0x11 / 255.0, blue: 0x14 / 255.0)
                : Color(red: 0x1E / 255.0, green: 0x20 / 255.0, blue: 0x27 / 255.0))
            : Color.white
        let backingFill: Color = style.usesVisualEffect
            ? (isDark ? Color.black.opacity(style.backingOpacity) : Color.white.opacity(style.backingOpacity))
            : opaqueCardBase.opacity(style.backingOpacity)
        let meniscus = LinearGradient(
            colors: [Color.white.opacity(isDark ? 0.08 : 0.28), .clear],
            startPoint: .top, endPoint: .center
        )
        // Dedicated non-glass translucent material plate across all macOS
        // versions: `card` hosts glass buttons (`PrimaryPill`,
        // `OnboardingGlassButton`) and an embedded `RadialView` (which uses
        // its own `.glassEffect`), so applying `.glassEffect` here would
        // create glass-on-glass nesting on macOS 26+. `.withinWindow`
        // blends against the aurora scrim behind the card while the tint
        // keeps text contrast sharp in both dark and light modes.
        content
            .background {
                ZStack {
                    if style.usesVisualEffect {
                        VisualEffectBackground(
                            material: .hudWindow,
                            blendingMode: .withinWindow,
                            state: .active
                        )
                    }
                    backingFill
                    if style.showsMeniscus {
                        meniscus
                    }
                }
                .allowsHitTesting(false)
            }
            .overlay(stroke.allowsHitTesting(false))
            .clipShape(shape)
    }
}

private struct StepDots: View {
    let count: Int
    let index: Int
    let tint: Color
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let style = OnboardingGeometry.onboardingEmblemChromeStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let dotBorderColor = (isDark ? Color.white : Color.black)
            .opacity(style.stepDotBorderOpacity)
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                let isActive = i == index
                Capsule(style: .circular)
                    .fill(isActive
                          ? tint
                          : Color.primary.opacity(
                              i < index
                                  ? style.stepDotCompletedOpacity
                                  : style.stepDotPendingOpacity
                          ))
                    .overlay {
                        if style.stepDotBorderWidth > 0 {
                            Capsule(style: .circular)
                                .strokeBorder(dotBorderColor, lineWidth: style.stepDotBorderWidth)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: isActive ? 22 : 6, height: 6)
                    .shadow(
                        color: (isActive && style.stepDotActiveShadowRadius > 0) ? tint.opacity(0.7) : .clear,
                        radius: isActive ? style.stepDotActiveShadowRadius : 0
                    )
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.35, dampingFraction: 0.8), value: index)
        .accessibilityElement()
        .accessibilityLabel(Text(String(
            format: NSLocalizedString("Step %d of %d", comment: "Onboarding progress"),
            index + 1, count
        )))
    }
}

private struct PrimaryPill: View {
    let title: LocalizedStringKey
    let tint: Color
    let isDark: Bool
    let muted: Bool
    let reduceMotion: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var label: some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        if !surfaceStyle.usesTranslucentGlass {
            opaqueBody(
                isIncreasedContrast: isIncreasedContrast,
                surfaceStyle: surfaceStyle
            )
        } else if #available(macOS 26.0, *) {
            if isIncreasedContrast {
                highContrastGlassBody
            } else {
                // Pending steps drop to plain glass so the call to action only
                // carries the palette tint once it can actually advance.
                Group {
                    if muted {
                        Button(action: action) { label.padding(.horizontal, 8).padding(.vertical, 3) }
                            .buttonStyle(.glass)
                    } else {
                        Button(action: action) { label.padding(.horizontal, 8).padding(.vertical, 3) }
                            .buttonStyle(.glassProminent)
                            .tint(tint)
                    }
                }
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: muted)
            }
        } else {
            legacyBody(isIncreasedContrast: isIncreasedContrast)
        }
    }

    @available(macOS 26.0, *)
    private var highContrastGlassBody: some View {
        let shape = Capsule(style: .circular)
        let activeFillColor: Color = isDark ? Color.white : Color.accentColor
        let activeForeground: Color = onboardingPrefersLightForeground(
            for: activeFillColor,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let backingFill: Color = muted
            ? (isDark ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
            : (isDark ? Color.white.opacity(0.95) : Color.accentColor)
        let borderColor: Color = muted
            ? (isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.52))
            : (isDark ? Color.white : Color.black.opacity(0.50))
        return Button(action: action) {
            label
                .foregroundStyle(muted ? Color.primary : activeForeground)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background {
                    shape
                        .fill(backingFill)
                        .allowsHitTesting(false)
                }
                .glassEffect(.regular.interactive(), in: shape)
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: 1.5)
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: muted)
    }

    private func legacyBody(isIncreasedContrast: Bool) -> some View {
        let shape = Capsule(style: .circular)
        let activeFillColor: Color = isDark
            ? Color.white
            : (isIncreasedContrast ? Color.accentColor : tint)
        let activeForeground: Color = onboardingPrefersLightForeground(
            for: activeFillColor,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let fillStyle: AnyShapeStyle = {
            if isIncreasedContrast {
                if muted {
                    return AnyShapeStyle(isDark ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                }
                return AnyShapeStyle(isDark ? Color.white : Color.accentColor)
            }
            return muted
                ? AnyShapeStyle(Color.primary.opacity(isDark ? 0.12 : 0.07))
                : AnyShapeStyle(LinearGradient(
                    colors: isDark ? [.white, .white.opacity(0.9)] : [tint, tint.opacity(0.85)],
                    startPoint: .top, endPoint: .bottom))
        }()
        let borderColor: Color = isIncreasedContrast
            ? (muted
                ? (isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.52))
                : (isDark ? Color.white : Color.black.opacity(0.50)))
            : Color.primary.opacity(muted ? 0.14 : 0.06)
        return Button(action: action) {
            label
                .foregroundStyle(muted
                    ? (isIncreasedContrast ? Color.primary : Color.primary.opacity(0.75))
                    : activeForeground)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(shape.fill(fillStyle).allowsHitTesting(false))
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: isIncreasedContrast ? 1.5 : 0.6)
                        .allowsHitTesting(false)
                )
                .shadow(color: muted ? .clear : tint.opacity(0.45), radius: 12, y: 3)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: muted)
    }

    private func opaqueBody(
        isIncreasedContrast: Bool,
        surfaceStyle: OnboardingGeometry.AppGlassSurfaceStyle
    ) -> some View {
        let shape = Capsule(style: .circular)
        let activeFillColor: Color = isDark
            ? Color.white
            : (isIncreasedContrast ? Color.accentColor : tint)
        let activeForeground: Color = onboardingPrefersLightForeground(
            for: activeFillColor,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let mutedFillColor: Color = isDark
            ? (isIncreasedContrast ? Color(white: 0.14) : Color(white: 0.22))
            : (isIncreasedContrast ? Color.white : Color(white: 0.90))
        let fillColor: Color = muted
            ? mutedFillColor.opacity(surfaceStyle.opaqueBackingOpacity)
            : activeFillColor
        let borderColor: Color = {
            if isIncreasedContrast {
                return muted
                    ? (isDark ? Color.white.opacity(0.68) : Color.black.opacity(0.55))
                    : (isDark ? Color.white : Color.black.opacity(0.55))
            }
            return muted
                ? (isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22))
                : (isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.20))
        }()
        return Button(action: action) {
            label
                .foregroundStyle(muted ? Color.primary : activeForeground)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(shape.fill(fillColor).allowsHitTesting(false))
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: surfaceStyle.borderWidth)
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: muted)
    }
}

/// Secondary onboarding button. macOS 26+ uses the system glass button
/// (`tint` only for the permission call to action); macOS 13–25 keeps the
/// hand-drawn capsule / circle chrome.
private struct OnboardingGlassButton<Content: View>: View {
    var circle = false
    let fill: Color
    let stroke: Color
    var tint: Color? = nil
    let action: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let hcBacking: Color = (isDark ? Color.black : Color.white).opacity(isDark ? 0.78 : 0.92)
        let hcBorder: Color = isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.50)

        if !surfaceStyle.usesTranslucentGlass {
            let opaqueBase: Color = isDark
                ? (isIncreasedContrast ? Color(white: 0.14) : Color(white: 0.22))
                : (isIncreasedContrast ? Color.white : Color(white: 0.92))
            let rtBorder: Color = isIncreasedContrast
                ? (isDark ? Color.white.opacity(0.68) : Color.black.opacity(0.55))
                : (tint?.opacity(0.65) ?? (isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22)))
            if circle {
                Button(action: action) {
                    content
                        .frame(width: 40, height: 40)
                        .background {
                            ZStack {
                                Circle()
                                    .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                                    .allowsHitTesting(false)
                                if let tint {
                                    Circle()
                                        .fill(tint.opacity(isDark ? 0.28 : 0.18))
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                        .overlay(
                            Circle()
                                .strokeBorder(rtBorder, lineWidth: surfaceStyle.borderWidth)
                                .allowsHitTesting(false)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            } else {
                let shape = Capsule(style: .circular)
                Button(action: action) {
                    content
                        .padding(.horizontal, tint == nil ? 16 : 18).padding(.vertical, tint == nil ? 11 : 10)
                        .background {
                            ZStack {
                                shape
                                    .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                                    .allowsHitTesting(false)
                                if let tint {
                                    shape
                                        .fill(tint.opacity(isDark ? 0.28 : 0.18))
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                        .overlay(
                            shape
                                .strokeBorder(rtBorder, lineWidth: surfaceStyle.borderWidth)
                                .allowsHitTesting(false)
                        )
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
            }
        } else if #available(macOS 26.0, *) {
            if isIncreasedContrast {
                if circle {
                    Button(action: action) {
                        content
                            .frame(width: 40, height: 40)
                            .background {
                                ZStack {
                                    Circle()
                                        .fill(hcBacking)
                                        .allowsHitTesting(false)
                                    if let tint {
                                        Circle()
                                            .fill(tint.opacity(isDark ? 0.28 : 0.16))
                                            .allowsHitTesting(false)
                                    }
                                }
                            }
                            .glassEffect(.regular.interactive(), in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(hcBorder, lineWidth: 1.5)
                                    .allowsHitTesting(false)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    let shape = Capsule(style: .circular)
                    Button(action: action) {
                        content
                            .padding(.horizontal, tint == nil ? 16 : 18).padding(.vertical, tint == nil ? 11 : 10)
                            .background {
                                ZStack {
                                    shape
                                        .fill(hcBacking)
                                        .allowsHitTesting(false)
                                    if let tint {
                                        shape
                                            .fill(tint.opacity(isDark ? 0.28 : 0.16))
                                            .allowsHitTesting(false)
                                    }
                                }
                            }
                            .glassEffect(.regular.interactive(), in: shape)
                            .overlay(
                                shape
                                    .strokeBorder(hcBorder, lineWidth: 1.5)
                                    .allowsHitTesting(false)
                            )
                            .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button(action: action) {
                    content
                        .frame(width: circle ? 22 : nil, height: circle ? 22 : nil)
                        .padding(.horizontal, circle ? 0 : 6).padding(.vertical, 2)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(circle ? .circle : .capsule)
                .controlSize(.large)
                .tint(tint)
            }
        } else if circle {
            Button(action: action) {
                content
                    .frame(width: 40, height: 40)
                    .background {
                        ZStack {
                            Circle()
                                .fill(isIncreasedContrast ? hcBacking : fill)
                                .allowsHitTesting(false)
                            if isIncreasedContrast, let tint {
                                Circle()
                                    .fill(tint.opacity(isDark ? 0.28 : 0.16))
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isIncreasedContrast ? hcBorder : stroke,
                                lineWidth: isIncreasedContrast ? 1.5 : 0.6
                            )
                            .allowsHitTesting(false)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        } else {
            let shape = Capsule(style: .circular)
            Button(action: action) {
                content
                    .padding(.horizontal, tint == nil ? 16 : 18).padding(.vertical, tint == nil ? 11 : 10)
                    .background {
                        ZStack {
                            shape
                                .fill(isIncreasedContrast ? hcBacking : fill)
                                .allowsHitTesting(false)
                            if isIncreasedContrast, let tint {
                                shape
                                    .fill(tint.opacity(isDark ? 0.28 : 0.16))
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay(
                        shape
                            .strokeBorder(
                                isIncreasedContrast ? hcBorder : stroke,
                                lineWidth: isIncreasedContrast ? 1.5 : (tint == nil ? 0.6 : 0.8)
                            )
                            .allowsHitTesting(false)
                    )
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Crisp Golden Gate step title + secondary subtitle used by every step.
private struct StepHeader: View {
    let eyebrow: LocalizedStringKey?
    let title: LocalizedStringKey
    let subtitle: Text

    var body: some View {
        VStack(spacing: 8) {
            if let eyebrow {
                Text(eyebrow)
                    .font(HaloFont.microSemibold)
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
            subtitle
                .font(HaloFont.pageSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - ① Intro

private struct IntroStep: View {
    @ObservedObject var model: OnboardingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textIn = false

    var body: some View {
        VStack(spacing: 22) {
            IconConstellation(icons: model.icons, colors: model.paletteColors, diameter: 270, reduceMotion: reduceMotion)
                .padding(.top, 8)
                .accessibilityHidden(true)
            StepHeader(
                eyebrow: nil,
                title: "Welcome to Halo",
                subtitle: Text("Your apps, one flick away. Summon a ring at the cursor, point, release — you're there.")
            )
            .opacity(textIn ? 1 : 0)
            .offset(y: textIn || reduceMotion ? 0 : 12)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.6).delay(0.9)) {
                textIn = true
            }
        }
    }
}

// MARK: - ② Trigger

private struct TriggerStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: OnboardingModel) {
        self.model = model
        self.prefs = model.prefs
    }

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(
                eyebrow: "Step 1 · Your trigger",
                title: "Pick a key you can double-tap",
                subtitle: Text("Double-tap it and keep the second press held to bring up Halo. Every option works without extra permissions.")
            )
            .padding(.top, 22)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(DoubleTapTrigger.allCases, id: \.self) { trigger in
                    TriggerCard(
                        trigger: trigger,
                        selected: prefs.doubleTapTrigger == trigger,
                        tint: model.paletteColors[0],
                        reduceMotion: reduceMotion
                    ) {
                        withAnimation(OnboardingMotion.pop(reduceMotion: reduceMotion)) {
                            model.setTrigger(trigger)
                        }
                    }
                }
            }
            .disabled(!model.canHandleUserAction)
            .padding(.horizontal, 36)

            Label {
                Text(String(
                    format: NSLocalizedString("Prefer a chord? %@ always works too. Change both later in Settings.", comment: "Onboarding trigger hotkey note"),
                    model.hotkeyDisplay
                ))
            } icon: {
                Image(systemName: "keyboard")
            }
            .font(HaloFont.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TriggerCard: View {
    let trigger: DoubleTapTrigger
    let selected: Bool
    let tint: Color
    let reduceMotion: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let subSurface = OnboardingGeometry.onboardingSubSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            isEmphasized: selected
        )
        let borderColor: Color = {
            if subSurface.usesOpaqueBase {
                if isIncreasedContrast {
                    if selected {
                        return isDark ? Color.white.opacity(0.82) : Color.black.opacity(0.68)
                    }
                    return (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
                }
                return selected
                    ? tint.opacity(0.78)
                    : (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
            }
            if isIncreasedContrast {
                if selected {
                    return isDark ? Color.white.opacity(0.82) : Color.black.opacity(0.68)
                }
                return isDark ? Color.white.opacity(0.56) : Color.black.opacity(0.46)
            }
            return selected ? tint.opacity(0.78) : SettingsLayout.groupStroke
        }()
        let borderWidth: CGFloat = subSurface.usesOpaqueBase
            ? subSurface.borderWidth
            : (isIncreasedContrast
                ? (selected ? 1.5 : 1.25)
                : (selected ? 1.5 : 0.75))

        Button(action: action) {
            VStack(spacing: 10) {
                Group {
                    if trigger == .middleMouse {
                        Keycap(label: "", systemImage: "computermouse.fill", width: 56, height: 46, lit: selected, tint: tint, reduceMotion: reduceMotion)
                    } else {
                        Keycap(label: trigger.keycapGlyph, width: 56, height: 46, lit: selected, tint: tint, reduceMotion: reduceMotion)
                    }
                }
                .accessibilityHidden(true)
                VStack(spacing: 2) {
                    Text(verbatim: trigger.shortKeyName)
                        .font(HaloFont.bodyMedium)
                    if let side = trigger.keycapSide {
                        Text(verbatim: side)
                            .font(HaloFont.micro)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    } else {
                        Text(verbatim: " ").font(HaloFont.micro).accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background {
                if subSurface.usesOpaqueBase {
                    ZStack {
                        shape
                            .fill(Color(.sRGB, white: subSurface.baseWhite, opacity: subSurface.baseOpacity))
                            .allowsHitTesting(false)
                        if subSurface.tintOverlayOpacity > 0 {
                            shape
                                .fill(tint.opacity(subSurface.tintOverlayOpacity))
                                .allowsHitTesting(false)
                        } else if hovering {
                            shape
                                .fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.08 : 0.05))
                                .allowsHitTesting(false)
                        }
                    }
                } else if isIncreasedContrast {
                    ZStack {
                        shape
                            .fill((isDark ? Color.black : Color.white).opacity(isDark ? 0.72 : 0.90))
                            .allowsHitTesting(false)
                        if selected {
                            shape
                                .fill(tint.opacity(isDark ? 0.28 : 0.18))
                                .allowsHitTesting(false)
                        } else if hovering {
                            shape
                                .fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.12 : 0.07))
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    shape
                        .fill(selected ? tint.opacity(0.14) : (hovering ? SettingsLayout.controlHoverFill : SettingsLayout.controlFill))
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                shape
                    .strokeBorder(borderColor, lineWidth: borderWidth)
                    .allowsHitTesting(false)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(isIncreasedContrast ? Color.primary : tint)
                        .padding(8)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(hovering && !selected && !reduceMotion ? 1.015 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.15), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - ③ Summon

private struct SummonStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var demoPress = 0

    init(model: OnboardingModel) {
        self.model = model
        self.prefs = model.prefs
    }

    private var trigger: DoubleTapTrigger { prefs.doubleTapTrigger }
    private var tint: Color { model.paletteColors[0] }
    private var animateDemos: Bool {
        OnboardingFlow.shouldAnimateStepDemos(
            reduceMotion: reduceMotion,
            isSystemSuspended: model.isSystemSuspended,
            isWindowActive: controlActiveState != .inactive
        )
    }

    /// Room between the header and the status pill in the 500pt-tall step area.
    private static let wheelArea = CGSize(width: 420, height: 284)
    private static let wheelDiameter = OnboardingGeometry.fittedWheelDiameter(containerSize: wheelArea)

    var body: some View {
        VStack(spacing: 18) {
            StepHeader(
                eyebrow: "Step 2 · Summon",
                title: headline,
                subtitle: Text(verbatim: subtitle)
            )
            .padding(.top, 22)
            .animation(reduceMotion ? .easeOut(duration: 0.05) : .easeOut(duration: 0.2), value: model.summonPhase)

            ZStack {
                if model.summonPhase == .waiting {
                    keyDemo.transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                } else {
                    RadialView(state: model.wheelState, practice: model.wheelOverlay(fitDiameter: Self.wheelDiameter, interactive: false))
                        .frame(width: Self.wheelDiameter, height: Self.wheelDiameter)
                        .allowsHitTesting(false)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(width: Self.wheelArea.width, height: Self.wheelArea.height)
            .accessibilityHidden(true)

            statusPill
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .compatOnChange(of: animateDemos) { active in
            if !active { demoPress = 0 }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.45, dampingFraction: 0.75), value: model.summonPhase)
    }

    private var headline: LocalizedStringKey {
        switch model.summonPhase {
        case .waiting: return "Try it now"
        case .holding: return "That's Halo. Now let go."
        case .done:    return "Nice — you summoned Halo"
        }
    }

    private var subtitle: String {
        switch model.summonPhase {
        case .waiting:
            return trigger.gestureFlowHint
        case .holding:
            return NSLocalizedString("For real use you'd point at an app before releasing.", comment: "Onboarding summon holding hint")
        case .done:
            return NSLocalizedString("Release over an app to switch to it. Release in the centre to cancel.", comment: "Onboarding summon done hint")
        }
    }

    /// Animated keycap tapping twice and holding, looping while waiting.
    private var keyDemo: some View {
        VStack(spacing: 16) {
            ZStack {
                ForEach(0..<2, id: \.self) { i in
                    Circle()
                        .stroke(tint.opacity(0.35), lineWidth: 1.2)
                        .frame(width: 120 + CGFloat(i) * 46, height: 120 + CGFloat(i) * 46)
                        .scaleEffect(demoPress >= 3 ? 1.08 : 0.92)
                        .opacity(demoPress >= 3 ? 0.9 : 0.2)
                }
                if trigger == .middleMouse {
                    Keycap(label: "", systemImage: "computermouse.fill", width: 96, height: 86,
                           pressed: demoPress == 1 || demoPress >= 3, lit: demoPress >= 3, tint: tint, reduceMotion: reduceMotion)
                } else {
                    Keycap(label: trigger.keycapGlyph, width: 96, height: 86,
                           pressed: demoPress == 1 || demoPress >= 3, lit: demoPress >= 3, tint: tint, reduceMotion: reduceMotion)
                }
            }
            HStack(spacing: 8) {
                beat("1", active: demoPress == 1)
                beat("2", active: demoPress >= 3)
                Text("hold")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(
                        demoPress >= 3
                            ? (colorSchemeContrast == .increased && colorScheme != .dark ? Color.primary : tint)
                            : (colorSchemeContrast == .increased ? Color.primary : Color.secondary)
                    )
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: demoPress)
        // 0 idle → 1 first press → 2 released → 3,4 held → loop.
        .demoLoop(every: 0.32, enabled: animateDemos && model.summonPhase == .waiting) {
            demoPress = demoPress >= 5 ? 0 : demoPress + 1
        }
    }

    private func beat(_ label: String, active: Bool) -> some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let demoChrome = OnboardingGeometry.onboardingDemoChromeStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let activeForeground: Color = onboardingPrefersLightForeground(
            for: tint,
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        ) ? .white : .black
        let inactiveFill: Color = demoChrome.usesOpaqueDisc
            ? Color(.sRGB, white: demoChrome.inactiveBeatFillWhite, opacity: demoChrome.inactiveBeatFillOpacity)
            : (isIncreasedContrast
                ? (isDark ? Color.white.opacity(demoChrome.inactiveBeatFillOpacity) : Color.black.opacity(demoChrome.inactiveBeatFillOpacity))
                : Color.primary.opacity(demoChrome.inactiveBeatFillOpacity))
        let strokeColor: Color = {
            if active {
                return isDark
                    ? Color.white.opacity(isIncreasedContrast ? 0.76 : 0.45)
                    : Color.black.opacity(isIncreasedContrast ? 0.58 : 0.30)
            }
            return (isDark ? Color.white : Color.black).opacity(demoChrome.inactiveBeatBorderOpacity)
        }()
        return Text(verbatim: label)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(width: 22, height: 22)
            .background(
                Circle()
                    .fill(active ? tint : inactiveFill)
                    .allowsHitTesting(false)
            )
            .overlay {
                if demoChrome.inactiveBeatBorderWidth > 0 {
                    Circle()
                        .strokeBorder(strokeColor, lineWidth: demoChrome.inactiveBeatBorderWidth)
                        .allowsHitTesting(false)
                }
            }
            .foregroundStyle(
                active
                    ? activeForeground
                    : (demoChrome.elevatesSecondaryInkToPrimary ? Color.primary : Color.secondary)
            )
    }

    private var statusPill: some View {
        let done = model.summonPhase != .waiting
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let accent = done ? SettingsLayout.successInk : tint
        let shape = Capsule(style: .circular)
        let subSurface = OnboardingGeometry.onboardingSubSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            isEmphasized: done
        )
        let borderColor: Color = {
            if subSurface.usesOpaqueBase {
                if isIncreasedContrast {
                    return (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
                }
                return done
                    ? accent.opacity(0.65)
                    : accent.opacity(max(subSurface.borderOpacity, 0.48))
            }
            return isIncreasedContrast
                ? (isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.50))
                : accent.opacity(0.4)
        }()
        let borderWidth: CGFloat = subSurface.usesOpaqueBase
            ? subSurface.borderWidth
            : (isIncreasedContrast ? 1.5 : 0.7)

        return HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                .foregroundStyle(isIncreasedContrast && !isDark ? Color.primary : accent)
                .symbolEffectPulseIfAvailable(active: animateDemos && model.summonPhase == .waiting)
                .accessibilityHidden(true)
            Text(verbatim: done
                 ? NSLocalizedString("Gesture detected", comment: "Onboarding summon status")
                 : String(format: NSLocalizedString("Listening… or press %@", comment: "Onboarding summon status"), model.hotkeyDisplay))
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background {
            if subSurface.usesOpaqueBase {
                ZStack {
                    shape
                        .fill(Color(.sRGB, white: subSurface.baseWhite, opacity: subSurface.baseOpacity))
                        .allowsHitTesting(false)
                    if subSurface.tintOverlayOpacity > 0 {
                        shape
                            .fill(accent.opacity(subSurface.tintOverlayOpacity))
                            .allowsHitTesting(false)
                    }
                }
            } else if isIncreasedContrast {
                ZStack {
                    shape
                        .fill((isDark ? Color.black : Color.white).opacity(isDark ? 0.78 : 0.92))
                        .allowsHitTesting(false)
                    shape
                        .fill(accent.opacity(isDark ? 0.22 : 0.14))
                        .allowsHitTesting(false)
                }
            } else {
                shape
                    .fill(Color.primary.opacity(0.07))
                    .allowsHitTesting(false)
            }
        }
        .overlay(
            shape.strokeBorder(
                borderColor,
                lineWidth: borderWidth
            )
            .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Gentle pulse on the "listening" glyph where SF Symbol effects exist
    /// (macOS 14+); static on macOS 13.
    @ViewBuilder
    func symbolEffectPulseIfAvailable(active: Bool) -> some View {
        if #available(macOS 14.0, *), active {
            self.symbolEffect(.pulse)
        } else {
            self
        }
    }
}

// MARK: - ④ Aim

private struct AimStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var wheel: HaloState
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(model: OnboardingModel) {
        self.model = model
        self.wheel = model.wheelState
        self.prefs = model.prefs
    }

    /// Room between the target chip and the stars row in the 500pt-tall step area.
    private static let wheelArea = CGSize(width: 430, height: 276)
    private static let wheelDiameter = OnboardingGeometry.fittedWheelDiameter(containerSize: wheelArea)

    private var showsNumberKeyInstruction: Bool {
        prefs.numberKeyCommit && (model.aimTarget == nil || model.aimTargetKeyLabel != nil)
    }

    /// WCAG-AA adaptive amber/gold ink for hit progress stars across Light,
    /// Dark, and Increased Contrast appearances (matching `PracticePalette.record`).
    private var hitStarColor: Color {
        let isIncreased = colorSchemeContrast == .increased
        if colorScheme == .dark {
            return isIncreased
                ? Color(nsColor: NSColor(srgbRed: 1.00, green: 0.86, blue: 0.38, alpha: 1.0))
                : Color(nsColor: NSColor(srgbRed: 0.98, green: 0.78, blue: 0.26, alpha: 1.0))
        }
        return isIncreased
            ? Color(nsColor: NSColor(srgbRed: 0.45, green: 0.25, blue: 0.00, alpha: 1.0))
            : Color(nsColor: NSColor(srgbRed: 0.56, green: 0.34, blue: 0.00, alpha: 1.0))
    }

    private var unlitStarColor: Color {
        Color.primary.opacity(colorSchemeContrast == .increased ? 0.48 : 0.22)
    }

    var body: some View {
        VStack(spacing: 12) {
            StepHeader(
                eyebrow: "Step 3 · Aim",
                title: "Direction is the shortcut",
                subtitle: Text("Each app keeps its spot, so your hand learns where it lives. Hit the glowing one.")
            )
            .padding(.top, 22)

            targetChip

            ZStack {
                RadialView(state: model.wheelState, practice: model.wheelOverlay(fitDiameter: Self.wheelDiameter, interactive: true))
                    .frame(width: Self.wheelDiameter, height: Self.wheelDiameter)
                    .modifier(OnboardingShake(shakes: reduceMotion ? 0 : CGFloat(model.missCount)))
            }
            .frame(width: Self.wheelArea.width, height: Self.wheelArea.height)

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(0..<OnboardingFlow.aimHitsRequired, id: \.self) { i in
                        Image(systemName: i < model.flow.aimHits ? "star.fill" : "star")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(i < model.flow.aimHits ? hitStarColor : unlitStarColor)
                            .scaleEffect(i < model.flow.aimHits && !reduceMotion ? 1.15 : 1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(
                    format: NSLocalizedString("%d of %d hits", comment: "Onboarding aim hit progress"),
                    model.flow.aimHits, OnboardingFlow.aimHitsRequired
                )))
                if let missHint = model.aimMissHint {
                    Label {
                        Text(verbatim: missHint)
                    } icon: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .accessibilityHidden(true)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsLayout.warningInk)
                    .lineLimit(2)
                } else {
                    Text(showsNumberKeyInstruction
                         ? LocalizedStringKey("Click, drag from the centre, press its number, or hold your trigger and release on it.")
                         : LocalizedStringKey("Click, drag from the centre, or hold your trigger and release on it."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 40)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var targetChip: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let shape = Capsule(style: .circular)
        let hcBorder: Color = isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.50)
        let subSurface = OnboardingGeometry.onboardingSubSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            isEmphasized: true
        )

        if model.flow.isCompleted(.aim) {
            Label("Muscle memory unlocked", systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(isIncreasedContrast && !isDark ? Color.primary : SettingsLayout.successInk)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background {
                    if subSurface.usesOpaqueBase {
                        ZStack {
                            shape
                                .fill(Color(.sRGB, white: subSurface.baseWhite, opacity: subSurface.baseOpacity))
                                .allowsHitTesting(false)
                            if subSurface.tintOverlayOpacity > 0 {
                                shape
                                    .fill(SettingsLayout.successInk.opacity(subSurface.tintOverlayOpacity))
                                    .allowsHitTesting(false)
                            }
                        }
                    } else if isIncreasedContrast {
                        ZStack {
                            shape
                                .fill((isDark ? Color.black : Color.white).opacity(isDark ? 0.78 : 0.92))
                                .allowsHitTesting(false)
                            shape
                                .fill(SettingsLayout.successInk.opacity(isDark ? 0.26 : 0.16))
                                .allowsHitTesting(false)
                        }
                    } else {
                        shape
                            .fill(SettingsLayout.successInk.opacity(0.14))
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if subSurface.usesOpaqueBase {
                        shape
                            .strokeBorder(
                                isIncreasedContrast
                                    ? (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
                                    : SettingsLayout.successInk.opacity(0.65),
                                lineWidth: subSurface.borderWidth
                            )
                            .allowsHitTesting(false)
                    } else if isIncreasedContrast {
                        shape
                            .strokeBorder(hcBorder, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
        } else if let target = model.aimTarget {
            let chipTint = target.color?.swiftUIColor ?? .accentColor
            HStack(spacing: 8) {
                if let icon = model.icon(forSlot: target.slotIndex) {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                }
                Text(verbatim: target.appName).font(HaloFont.sectionTitle)
                if let key = model.aimTargetKeyLabel {
                    Text(verbatim: key)
                        .font(HaloFont.microSemibold)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: SettingsRadius.micro, style: .continuous)
                                .fill(
                                    subSurface.usesOpaqueBase
                                        ? Color(.sRGB, white: subSurface.baseWhite, opacity: subSurface.baseOpacity)
                                        : SettingsLayout.controlFill
                                )
                                .allowsHitTesting(false)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: SettingsRadius.micro, style: .continuous)
                                .strokeBorder(
                                    subSurface.usesOpaqueBase
                                        ? (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
                                        : SettingsLayout.groupStroke,
                                    lineWidth: subSurface.usesOpaqueBase
                                        ? max(1.0, subSurface.borderWidth - 0.25)
                                        : (isIncreasedContrast ? 1.25 : 0.5)
                                )
                                .allowsHitTesting(false)
                        )
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background {
                if subSurface.usesOpaqueBase {
                    ZStack {
                        shape
                            .fill(Color(.sRGB, white: subSurface.baseWhite, opacity: subSurface.baseOpacity))
                            .allowsHitTesting(false)
                        if subSurface.tintOverlayOpacity > 0 {
                            shape
                                .fill(chipTint.opacity(subSurface.tintOverlayOpacity))
                                .allowsHitTesting(false)
                        }
                    }
                } else if isIncreasedContrast {
                    ZStack {
                        shape
                            .fill((isDark ? Color.black : Color.white).opacity(isDark ? 0.78 : 0.92))
                            .allowsHitTesting(false)
                        shape
                            .fill(chipTint.opacity(isDark ? 0.26 : 0.16))
                            .allowsHitTesting(false)
                    }
                } else {
                    shape
                        .fill(chipTint.opacity(0.18))
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                shape.strokeBorder(
                    subSurface.usesOpaqueBase
                        ? (isIncreasedContrast
                            ? (isDark ? Color.white : Color.black).opacity(subSurface.borderOpacity)
                            : chipTint.opacity(0.65))
                        : (isIncreasedContrast ? hcBorder : chipTint.opacity(0.5)),
                    lineWidth: subSurface.usesOpaqueBase
                        ? subSurface.borderWidth
                        : (isIncreasedContrast ? 1.5 : 0.8)
                )
                .allowsHitTesting(false)
            )
            .id(target.slotIndex)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            .accessibilityElement(children: .combine)
        } else {
            Text("Your wheel fills up as you switch apps.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

/// Horizontal shake on a miss (same feel as Practice Arena).
private struct OnboardingShake: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(shakes * .pi * 4), y: 0))
    }
}

// MARK: - ⑤ Tour

private struct TourStep: View {
    @ObservedObject var model: OnboardingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    private var demosActive: Bool {
        OnboardingFlow.shouldAnimateStepDemos(
            reduceMotion: reduceMotion,
            isSystemSuspended: model.isSystemSuspended,
            isWindowActive: controlActiveState != .inactive
        )
    }

    var body: some View {
        VStack(spacing: 20) {
            StepHeader(
                eyebrow: "Step 4 · Beyond the wheel",
                title: "Two more moves",
                subtitle: Text("While Halo is open:")
            )
            .padding(.top, 22)

            HStack(spacing: 16) {
                tourPanel(
                    title: "Every app",
                    body: "Tab cycles profiles, including ALL: every app as a honeycomb. Type to search.",
                    content: AllGridDemo(
                        icons: model.icons,
                        colors: model.paletteColors,
                        reduceMotion: reduceMotion,
                        demosActive: demosActive
                    )
                )
                tourPanel(
                    title: "Act on an app",
                    body: "Point at an app and press ⇧ (or right-click): quit, fullscreen, hide, or your own action.",
                    content: ActionArcDemo(
                        tint: model.paletteColors.count > 1 ? model.paletteColors[1] : .accentColor,
                        reduceMotion: reduceMotion,
                        demosActive: demosActive
                    )
                )
            }
            .padding(.horizontal, 28)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tourPanel<Content: View>(title: LocalizedStringKey, body: LocalizedStringKey, content: Content) -> some View {
        VStack(spacing: 12) {
            content
                .frame(height: 236)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(title).font(HaloFont.sectionTitle)
                Text(body)
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
    }
}

// MARK: - ⑥ Permission

private struct PermissionStep: View {
    @ObservedObject var model: OnboardingModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let granted = model.accessibilityGranted
        let accent = granted ? SettingsLayout.successInk : model.paletteColors[0]
        let style = OnboardingGeometry.onboardingEmblemChromeStyle(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
        VStack(spacing: 22) {
            StepHeader(
                eyebrow: "Step 5 · Optional",
                title: granted ? "Accessibility is on" : "Unlock the power chips",
                subtitle: Text("Fullscreen and keyboard-shortcut chips in the Action Arc need Accessibility. Switching apps never does — skip this freely.")
            )
            .padding(.top, 22)

            ZStack {
                if style.allowsGlowBlur {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .frame(width: 150, height: 150)
                        .blur(radius: 24)
                        .allowsHitTesting(false)
                    if style.badgeBorderWidth > 0 {
                        Circle()
                            .strokeBorder(accent.opacity(style.badgeBorderOpacity), lineWidth: style.badgeBorderWidth)
                            .frame(width: 132, height: 132)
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
                    .frame(width: 132, height: 132)
                    .allowsHitTesting(false)
                }
                Image(systemName: granted ? "checkmark.shield.fill" : "hand.raised.fill")
                    .font(.system(size: 64, weight: .medium))
                    .foregroundStyle(accent)
                    .shadow(
                        color: style.symbolShadowRadius > 0 ? accent.opacity(0.6) : .clear,
                        radius: style.symbolShadowRadius > 0 ? 12 : 0
                    )
                    .contentTransition(.opacity)
            }
            .frame(height: 170)
            .accessibilityHidden(true)

            SettingsGroupedCard {
                row(icon: "checkmark.circle.fill", color: SettingsLayout.successInk, text: "Wheel, ALL, Tab, digits, menu bar: no permission")
                SettingsRowDivider(inset: 38)
                row(icon: "arrow.up.left.and.arrow.down.right", color: model.paletteColors[0], text: "Fullscreen chip: Accessibility")
                SettingsRowDivider(inset: 38)
                row(icon: "command", color: model.paletteColors[0], text: "Shortcut chips: Accessibility")
            }
            .frame(maxWidth: 400)

            if !granted {
                OnboardingGlassButton(fill: model.paletteColors[0].opacity(0.20),
                                      stroke: model.paletteColors[0].opacity(0.6),
                                      tint: model.paletteColors[0], action: model.requestAccessibility) {
                    Label("Grant Accessibility…", systemImage: "lock.open.fill")
                        .font(HaloFont.sectionTitle)
                }
                .disabled(!model.canHandleUserAction)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.42, dampingFraction: 0.72), value: granted)
    }

    private func row(icon: String, color: Color, text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text).font(HaloFont.caption)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - ⑦ Finish

private struct FinishStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    init(model: OnboardingModel) {
        self.model = model
        self.prefs = model.prefs
    }

    var body: some View {
        let accent = model.paletteColors[0]
        let style = OnboardingGeometry.onboardingEmblemChromeStyle(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
        VStack(spacing: 22) {
            ZStack {
                ParticleBurst(
                    colors: model.paletteColors,
                    radius: 190,
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency
                )
                .id(model.burst?.id ?? 0)
                if style.allowsGlowBlur {
                    Circle()
                        .fill(RadialGradient(colors: [accent.opacity(0.6), .clear], center: .center, startRadius: 0, endRadius: 80))
                        .frame(width: 160, height: 160)
                        .blur(radius: 10)
                        .allowsHitTesting(false)
                    if style.badgeBorderWidth > 0 {
                        Circle()
                            .strokeBorder(accent.opacity(style.badgeBorderOpacity), lineWidth: style.badgeBorderWidth)
                            .frame(width: 140, height: 140)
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
                    .frame(width: 140, height: 140)
                    .allowsHitTesting(false)
                }
                Image(systemName: "circle.dashed.inset.filled")
                    .font(.system(size: 72, weight: .light))
                    .foregroundStyle(Color.primary)
                    .shadow(
                        color: style.symbolShadowRadius > 0 ? accent.opacity(0.9) : .clear,
                        radius: style.symbolShadowRadius > 0 ? 16 : 0
                    )
                    .scaleEffect(shown || reduceMotion ? 1 : 0.5)
                    .rotationEffect(.degrees(shown || reduceMotion ? 0 : -90))
            }
            .frame(height: 190)
            .padding(.top, 26)
            .accessibilityHidden(true)

            StepHeader(eyebrow: nil, title: "You're all set", subtitle: Text("Halo lives in the menu bar. Click its icon any time for Settings."))

            VStack(spacing: 8) {
                recap(icon: "hand.tap.fill", text: prefs.doubleTapTrigger.gestureFlowHint)
                recap(icon: "keyboard", text: String(format: NSLocalizedString("Or press %@", comment: "Onboarding recap hotkey"), model.hotkeyDisplay))
                recap(icon: "square.grid.3x3.fill", text: NSLocalizedString("Tab for ALL · ⇧ for actions · Esc to cancel", comment: "Onboarding recap moves"))
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.05) : .spring(response: 0.6, dampingFraction: 0.7).delay(0.1)) {
                shown = true
            }
        }
    }

    private func recap(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(model.paletteColors[0])
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(verbatim: text).font(HaloFont.captionMedium)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(width: 390, alignment: .leading)
        .settingsCardSurface(cornerRadius: SettingsRadius.control)
        .accessibilityElement(children: .combine)
    }
}
