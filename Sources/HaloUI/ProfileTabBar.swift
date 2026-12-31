import AppKit
import SwiftUI
import HaloCore

/// Top-strip profile switcher shown above the Halo wheel. Pill-shaped
/// segmented control inside a glass capsule — matches the handoff
/// design's "顶部 Profile 标签" variant. Hides itself when there's
/// only one profile (no point showing a degenerate single-pill
/// switcher).
///
/// Layout: rendered at the top of the panel inside the breathing-room
/// margin (`HaloUI.Geometry.totalDiameter - haloDiameter` / 2). The
/// strip is centred horizontally and sits just above the wheel's
/// outer glow.
struct ProfileTabBar: View {
    /// Appearance, High Contrast, and Reduce Transparency chrome tokens for `ProfileTabBar`.
    internal struct ChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let opaqueBackingOpacity: Double
        let glassBackingOpacity: Double
        let fallbackBackingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let borderUsesLightInk: Bool
        let inactiveLabelOpacity: Double
        let defaultActiveTintOpacity: Double
        let activePillBorderWidth: CGFloat
        let activePillBorderOpacity: Double
    }

    let pills: [ProfilePill]
    let activeID: UUID?
    let onSwitch: (UUID) -> Void
    /// Right-click / two-finger tap / ⌃-click on a named (non-ALL) pill,
    /// called with `(profileID, screenPoint)` in Cocoa screen coordinates.
    var onSecondaryClick: ((UUID, CGPoint) -> Void)? = nil
    /// Optional live check returning `true` while `⌃ Control` is held as an
    /// active summon modifier, so ⌃+left-click stays a normal pill tap.
    var isControlSummonModifierHeld: (() -> Bool)? = nil
    /// Optional total strip width cap (e.g. `canvasDiameter - 16`) so many
    /// profiles with long names truncate evenly instead of overflowing the
    /// wheel panel.
    var maxWidth: CGFloat? = nil
    /// Optional deterministic High Contrast override for tests and previews.
    var highContrastOverride: Bool? = nil
    /// Optional deterministic Reduce Transparency override for tests and previews.
    var reduceTransparencyOverride: Bool? = nil

    @ObservedObject private var prefs = AppPreferences.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Namespace private var pillNamespace

    init(
        pills: [ProfilePill],
        activeID: UUID?,
        onSwitch: @escaping (UUID) -> Void,
        onSecondaryClick: ((UUID, CGPoint) -> Void)? = nil,
        isControlSummonModifierHeld: (() -> Bool)? = nil,
        maxWidth: CGFloat? = nil,
        highContrastOverride: Bool? = nil,
        reduceTransparencyOverride: Bool? = nil
    ) {
        self.pills = pills
        self.activeID = activeID
        self.onSwitch = onSwitch
        self.onSecondaryClick = onSecondaryClick
        self.isControlSummonModifierHeld = isControlSummonModifierHeld
        self.maxWidth = maxWidth
        self.highContrastOverride = highContrastOverride
        self.reduceTransparencyOverride = reduceTransparencyOverride
    }

    private var effectiveHighContrast: Bool {
        highContrastOverride ?? (prefs.highContrastWheel || colorSchemeContrast == .increased)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    /// Resolves container backing, rim stroke, inactive label ink, and active
    /// pill contrast tokens. Preserves the default refined glass look when
    /// `highContrast == false && reduceTransparency == false`, switches to an
    /// opaque adaptive surface when `reduceTransparency == true`, and matches
    /// Wheel / Action Arc / ALL High Contrast legibility when `highContrast == true`.
    internal static func chromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool
    ) -> ChromeStyle {
        if reduceTransparency {
            let opaqueOpacity: Double = isDark ? 0.96 : 0.98
            return ChromeStyle(
                usesTranslucentMaterial: false,
                opaqueBackingOpacity: opaqueOpacity,
                glassBackingOpacity: opaqueOpacity,
                fallbackBackingOpacity: opaqueOpacity,
                borderOpacity: highContrast ? (isDark ? 0.65 : 0.52) : (isDark ? 0.32 : 0.28),
                borderWidth: highContrast ? 1.5 : 1.0,
                borderUsesLightInk: isDark,
                inactiveLabelOpacity: highContrast ? (isDark ? 0.94 : 0.90) : (isDark ? 0.90 : 0.88),
                defaultActiveTintOpacity: highContrast ? (isDark ? 0.96 : 0.92) : (isDark ? 0.92 : 0.88),
                activePillBorderWidth: highContrast ? 1.0 : 0.75,
                activePillBorderOpacity: highContrast ? (isDark ? 0.55 : 0.45) : (isDark ? 0.30 : 0.24)
            )
        }
        if !highContrast {
            return ChromeStyle(
                usesTranslucentMaterial: true,
                opaqueBackingOpacity: 0.0,
                glassBackingOpacity: 0.0,
                fallbackBackingOpacity: isDark ? 0.38 : 0.46,
                borderOpacity: isDark ? 0.10 : 0.32,
                borderWidth: 0.6,
                borderUsesLightInk: true,
                inactiveLabelOpacity: isDark ? 0.72 : 0.62,
                defaultActiveTintOpacity: isDark ? 0.85 : 0.78,
                activePillBorderWidth: 0.0,
                activePillBorderOpacity: 0.0
            )
        }
        return ChromeStyle(
            usesTranslucentMaterial: true,
            opaqueBackingOpacity: 0.0,
            glassBackingOpacity: isDark ? 0.72 : 0.86,
            fallbackBackingOpacity: isDark ? 0.78 : 0.90,
            borderOpacity: isDark ? 0.65 : 0.52,
            borderWidth: 1.5,
            borderUsesLightInk: isDark,
            inactiveLabelOpacity: isDark ? 0.94 : 0.90,
            defaultActiveTintOpacity: isDark ? 0.96 : 0.92,
            activePillBorderWidth: 1.0,
            activePillBorderOpacity: isDark ? 0.55 : 0.45
        )
    }

    var body: some View {
        // Single profile: no switcher to show. The Tab shortcut is
        // also a no-op in this state.
        if pills.count <= 1 {
            EmptyView()
        } else {
            let isDark = colorScheme == .dark
            let style = Self.chromeStyle(
                highContrast: effectiveHighContrast,
                reduceTransparency: effectiveReduceTransparency,
                isDark: isDark
            )
            let activePill = pills.first { $0.id == activeID }
            let hasAll = pills.contains { $0.id == GridProfile.id }
            let namedProfileCount = pills.count - (hasAll ? 1 : 0)
            let maxLabelWidth = Self.maxPillLabelWidth(
                profileCount: namedProfileCount,
                hasAll: hasAll,
                maxBarWidth: maxWidth
            )

            HStack(spacing: 4) {
                ForEach(pills) { pill in
                    pillView(pill, maxLabelWidth: maxLabelWidth, style: style, isDark: isDark)
                }
            }
            .background {
                // Single shared sliding indicator behind all pill labels so
                // the active capsule glides smoothly across pills without
                // ever sliding over neighboring text or dipping in opacity.
                // Under Reduce Motion, per-pill opacity fade handles the
                // highlight instead (no horizontal translation).
                if !reduceMotion, let activePill {
                    activePillCapsule(
                        fill: activePill.tint?.swiftUIColor ?? defaultTint(style: style, isDark: isDark),
                        style: style,
                        isDark: isDark
                    )
                    .matchedGeometryEffect(
                        id: "activeProfilePill",
                        in: pillNamespace,
                        isSource: false
                    )
                }
            }
            .padding(4)
            .modifier(ProfileStripGlassBackground(style: style, isDark: isDark))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(strokeColor(style: style), lineWidth: style.borderWidth)
                    .allowsHitTesting(false)
            )
            .animation(
                Animation.Halo.pillSlide(reduceMotion: reduceMotion),
                value: activeID
            )
        }
    }

    @ViewBuilder
    private func activePillCapsule(fill: Color, style: ChromeStyle, isDark: Bool) -> some View {
        Capsule(style: .continuous)
            .fill(fill)
            .overlay {
                if style.activePillBorderWidth > 0 {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            (isDark ? Color.white : Color.black).opacity(style.activePillBorderOpacity),
                            lineWidth: style.activePillBorderWidth
                        )
                }
            }
    }

    /// Localized VoiceOver label for a profile pill in the launcher strip.
    internal static func pillAccessibilityLabel(for pill: ProfilePill) -> String {
        String(
            format: NSLocalizedString(
                "Switch to %@ profile",
                bundle: .main,
                comment: "VoiceOver label for switching to a named profile in the launcher strip"
            ),
            pill.name
        )
    }

    @ViewBuilder
    private func pillView(
        _ pill: ProfilePill,
        maxLabelWidth: CGFloat,
        style: ChromeStyle,
        isDark: Bool
    ) -> some View {
        let isActive = pill.id == activeID
        let isAll = pill.id == GridProfile.id
        let tintColor = pill.tint?.swiftUIColor ?? defaultTint(style: style, isDark: isDark)
        let foreground: Color = isActive
            ? (Self.activeForegroundIsLight(for: pill.tint, isDark: isDark)
                ? Color.white
                : Color(white: 0.06))
            : (isDark
                ? Color.white.opacity(style.inactiveLabelOpacity)
                : Color.black.opacity(style.inactiveLabelOpacity))

        Button {
            onSwitch(pill.id)
        } label: {
            Group {
                if isAll {
                    // Built-in ALL profile renders as a honeycomb SF
                    // Symbol, matching the lens honeycomb it opens and
                    // distinct from named profile pills.
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(.system(size: 12, weight: .medium))
                } else {
                    // Reserve width with a hidden `.semibold` ghost so
                    // toggling active weight (`.medium` ↔ `.semibold`)
                    // never shifts neighboring pills sideways, while
                    // clamping each label with `CappedWidthLayout` so short
                    // names hug tightly instead of expanding to `maxLabelWidth`
                    // inside a full-canvas container and long names still
                    // truncate cleanly.
                    CappedWidthLayout(maxWidth: maxLabelWidth) {
                        Text(pill.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .hidden()
                    .accessibilityHidden(true)
                    .overlay {
                        CappedWidthLayout(maxWidth: maxLabelWidth) {
                            Text(pill.name)
                                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(foreground)
            .background {
                if reduceMotion {
                    if isActive {
                        activePillCapsule(fill: tintColor, style: style, isDark: isDark)
                    } else {
                        Color.clear
                    }
                } else if isActive {
                    Color.clear
                        .matchedGeometryEffect(
                            id: "activeProfilePill",
                            in: pillNamespace,
                            isSource: true
                        )
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay {
            // Named pills only: ALL has no per-profile actions. The
            // catcher claims secondary clicks alone, so left clicks still
            // reach the Button and switch profiles.
            if !isAll, let onSecondaryClick {
                ProfilePillSecondaryClickCatcher(
                    isControlSummonModifierHeld: isControlSummonModifierHeld
                ) { screenPoint in
                    onSecondaryClick(pill.id, screenPoint)
                }
                .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Text(verbatim: Self.pillAccessibilityLabel(for: pill)))
        .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : [.isButton])
    }

    private struct ProfileStripGlassBackground: ViewModifier {
        let style: ProfileTabBar.ChromeStyle
        let isDark: Bool

        func body(content: Content) -> some View {
            let shape = Capsule(style: .continuous)
            let backingColor = isDark ? Color.black : Color.white
            if !style.usesTranslucentMaterial {
                let opaqueFill = isDark
                    ? Color(.sRGB, red: 0.12, green: 0.13, blue: 0.16, opacity: style.opaqueBackingOpacity)
                    : Color(.sRGB, red: 0.95, green: 0.96, blue: 0.98, opacity: style.opaqueBackingOpacity)
                content
                    .background {
                        shape
                            .fill(opaqueFill)
                            .allowsHitTesting(false)
                    }
            } else if #available(macOS 26.0, *) {
                // Apply `.glassEffect(.regular, in: shape)` directly to the
                // padded strip (tint-free so AppKit off-screen `cacheDisplay`
                // stays clean) and layer any High Contrast backing plate
                // between the strip content and the glass surface.
                content
                    .background {
                        if style.glassBackingOpacity > 0 {
                            shape
                                .fill(backingColor.opacity(style.glassBackingOpacity))
                                .allowsHitTesting(false)
                        }
                    }
                    .glassEffect(.regular, in: shape)
            } else {
                content
                    .background {
                        ZStack {
                            VisualEffectBackground(
                                material: .hudWindow,
                                blendingMode: .behindWindow,
                                state: .active
                            )
                            .clipShape(shape)
                            .allowsHitTesting(false)
                            shape
                                .fill(backingColor.opacity(style.fallbackBackingOpacity))
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }

    private func strokeColor(style: ChromeStyle) -> Color {
        (style.borderUsesLightInk ? Color.white : Color.black).opacity(style.borderOpacity)
    }

    /// Fallback pill tint when the profile has no user-chosen colour.
    /// Neutral light grey reads on the glass capsule without claiming
    /// an identity colour for the profile.
    private func defaultTint(style: ChromeStyle, isDark: Bool) -> Color {
        isDark
            ? Color.white.opacity(style.defaultActiveTintOpacity)
            : Color.black.opacity(style.defaultActiveTintOpacity)
    }

    /// Fair per-pill text width cap so multi-profile strips with long names
    /// stay inside `maxBarWidth`. Falls back to `140pt` when unconstrained.
    internal static func maxPillLabelWidth(
        profileCount: Int,
        hasAll: Bool,
        maxBarWidth: CGFloat?
    ) -> CGFloat {
        let defaultCap: CGFloat = 140
        guard let maxBarWidth, maxBarWidth.isFinite, maxBarWidth > 0, profileCount > 0 else {
            return defaultCap
        }
        let outerPadding: CGFloat = 8               // .padding(4) horizontally
        let allPillWidth: CGFloat = hasAll ? 42 : 0 // SF symbol + 24pt padding
        let profileCountF = CGFloat(profileCount)
        let totalPills = profileCountF + (hasAll ? 1 : 0)
        let interPillSpacing = max(0, totalPills - 1) * 4
        let namedPillChrome = profileCountF * 24 // .padding(.horizontal, 12)
        let availableForLabels = maxBarWidth - outerPadding - allPillWidth - interPillSpacing - namedPillChrome
        let perLabel = floor(availableForLabels / profileCountF)
        guard perLabel.isFinite else { return defaultCap }
        return max(20, min(defaultCap, perLabel))
    }

    /// Selects white (`true`) or dark (`false`, `Color(white: 0.06)`) active-pill
    /// ink based on WCAG 2.1 sRGB contrast ratio against the pill background.
    /// When `tint` is `nil`, preserves the default neutral-pill foreground
    /// (`!isDark`: dark ink on `white 0.85` in Dark Mode, white ink on
    /// `black 0.78` in Light Mode).
    internal static func activeForegroundIsLight(for tint: IdentityColor?, isDark: Bool) -> Bool {
        guard let tint else { return !isDark }
        let rgb = tint.toSRGB()
        let luminance = 0.2126 * sRGBToLinear(rgb.r)
            + 0.7152 * sRGBToLinear(rgb.g)
            + 0.0722 * sRGBToLinear(rgb.b)
        let darkInkLuminance = sRGBToLinear(0.06)
        let contrastWithWhite = wcagContrastRatio(1.0, luminance)
        let contrastWithDark = wcagContrastRatio(luminance, darkInkLuminance)
        return contrastWithWhite >= contrastWithDark
    }

    private static func sRGBToLinear(_ channel: Double) -> Double {
        let clamped = max(0.0, min(1.0, channel))
        return clamped <= 0.04045
            ? clamped / 12.92
            : pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func wcagContrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// Transparent AppKit overlay on a named profile pill that claims only
/// secondary clicks (right click, two-finger tap, ⌃-click). Every other
/// event falls through to the SwiftUI `Button` underneath, matching
/// `SecondaryClickCatcher` in `HoneycombLensView.swift`.
struct ProfilePillSecondaryClickCatcher: NSViewRepresentable {
    var isControlSummonModifierHeld: (() -> Bool)? = nil
    /// Screen point (Cocoa, y-up) of the secondary click.
    let onSecondaryClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onSecondaryClick = onSecondaryClick
        view.isControlSummonModifierHeld = isControlSummonModifierHeld
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onSecondaryClick = onSecondaryClick
        nsView.isControlSummonModifierHeld = isControlSummonModifierHeld
    }

    final class CatcherView: NSView {
        var onSecondaryClick: ((CGPoint) -> Void)?
        var isControlSummonModifierHeld: (() -> Bool)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            let ignoreControl = isControlSummonModifierHeld?() ?? false
            guard let event = NSApp.currentEvent,
                  Self.isSecondaryClick(event, ignoreControlClick: ignoreControl)
            else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            deliver(event)
        }

        override func mouseDown(with event: NSEvent) {
            // Only ⌃-click reaches here (see `hitTest`); re-check defensively.
            let ignoreControl = isControlSummonModifierHeld?() ?? false
            guard Self.isSecondaryClick(event, ignoreControlClick: ignoreControl) else {
                super.mouseDown(with: event)
                return
            }
            deliver(event)
        }

        private func deliver(_ event: NSEvent) {
            let screenPoint = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            onSecondaryClick?(screenPoint)
        }

        internal static func isSecondaryClick(
            type: NSEvent.EventType,
            modifierFlags: NSEvent.ModifierFlags,
            ignoreControlClick: Bool = false
        ) -> Bool {
            switch type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
                return true
            case .leftMouseDown:
                guard !ignoreControlClick else { return false }
                let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
                return modifiers.contains(.control) && modifiers.isDisjoint(with: [.command, .option, .shift])
            default:
                return false
            }
        }

        internal static func isSecondaryClick(
            _ event: NSEvent,
            ignoreControlClick: Bool = false
        ) -> Bool {
            isSecondaryClick(
                type: event.type,
                modifierFlags: event.modifierFlags,
                ignoreControlClick: ignoreControlClick
            )
        }
    }
}
