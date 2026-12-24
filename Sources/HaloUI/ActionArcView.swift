import SwiftUI
import HaloCore

/// Action Arc — 4 chips fanning outside a single app slot. Drawn on top of
/// the existing `RadialView` (which keeps its 8 slot icons visible
/// underneath, so the user retains spatial reference).
///
/// Geometry mirrors `mockups/halo-action-arc.html` so the lived experience
/// matches the design we agreed on.
public struct ActionArcView: View {
    public let arc: ActiveArc
    public let hoverChip: Int?
    private let sectorCountOverride: Int?
    private let ringLayoutOverride: RadialRingLayout?
    private let isHighContrastOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var resolvedSectorCount: Int {
        sectorCountOverride ?? AppPreferences.shared.slotCount
    }

    private var ringLayout: RadialRingLayout {
        ringLayoutOverride ?? RadialGeometry.liveRingLayout(slotCount: resolvedSectorCount)
    }

    /// Geometry mirrors `ActionArcGeometry` so render and hit-test stay
    /// in lockstep — touching one constant in `ActionArcGeometry`
    /// updates both.
    private var arcRadius: CGFloat { ActionArcGeometry.arcRadius(for: ringLayout) }
    private var arcSpanDegrees: Double { ActionArcGeometry.arcSpanDegrees }
    private var chipDiameter: CGFloat { ActionArcGeometry.chipDiameter }

    private var effectiveHighContrast: Bool {
        isHighContrastOverride
            ?? (AppPreferences.shared.highContrastWheel || colorSchemeContrast == .increased)
    }

    public init(
        arc: ActiveArc,
        hoverChip: Int?,
        sectorCount: Int? = nil,
        ringLayout: RadialRingLayout? = nil,
        isHighContrast: Bool? = nil
    ) {
        self.arc = arc
        self.hoverChip = hoverChip
        self.sectorCountOverride = sectorCount
        self.ringLayoutOverride = ringLayout
        self.isHighContrastOverride = isHighContrast
    }

    public var body: some View {
        arcChipsContainer
            // Remount the whole arc when re-anchoring to a different slot so
            // the chip pop-in animation replays — gives the user a visible
            // "now we're on a different app's arc" cue rather than a
            // silent swap that looks like nothing happened.
            .id("arc-\(arc.slotIndex)-\(arc.bundleID)")
            .frame(width: ringLayout.totalDiameter,
                   height: ringLayout.totalDiameter)
            .allowsHitTesting(false)
    }

    /// On macOS 26+, wrap the four chips in a shared `GlassEffectContainer`
    /// so their Liquid Glass discs sample and separate cleanly as they fan
    /// out from `slotOrigin`. Keep `spacing: 8` so resting chips stay
    /// visually distinct even at the minimum 280pt wheel diameter.
    @ViewBuilder
    private var arcChipsContainer: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                chipsStack
            }
        } else {
            chipsStack
        }
    }

    private var chipsStack: some View {
        ZStack {
            ForEach(0..<arc.chips.count, id: \.self) { idx in
                chipView(at: idx)
            }
        }
    }

    // MARK: - Chip

    private func chipView(at idx: Int) -> some View {
        let chip = arc.chips[idx]
        let isHovered = hoverChip == idx
        let accent = chipAccent(for: chip)
        let position = chipPosition(at: idx)
        let gated = isGated(chip)
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast
        )

        let glyph = glyphFor(chip)
        let label = labelFor(chip)

        return ZStack {
            // Dual-branch glass base: native Liquid Glass on macOS 26+,
            // AppKit NSVisualEffectView (.hudWindow / .behindWindow) on
            // macOS 13–25 so the chip never flattens in Halo's non-activating
            // panel. Glyphs and labels live outside `.glassEffect` so they
            // stay crisp.
            chipBase(
                gated: gated,
                isHovered: isHovered,
                accent: accent,
                chrome: chrome
            )

            // Glyph
            Image(systemName: glyph)
                .font(.system(size: 17, weight: isHovered ? .semibold : .regular))
                .foregroundStyle(glyphColor(
                    isHovered: isHovered,
                    gated: gated,
                    accent: accent,
                    chrome: chrome
                ))
                .scaleEffect(isHovered && !gated ? 1.10 : 1.0)

            // AX needed indicator (top-right yellow dot)
            if chip.needsAX, !arc.axGranted {
                Circle()
                    .fill(Color(red: 0.97, green: 0.71, blue: 0))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 7, height: 7)
                    .offset(x: chipDiameter * 0.30, y: -chipDiameter * 0.30)
            }

            // Label, always on (per design — no hover-reveal)
            chipLabel(label, isHovered: isHovered, chrome: chrome)
                .offset(y: chipDiameter / 2 + 11)
        }
        .scaleEffect(isHovered && !gated ? 1.06 : 1.0)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isHovered)
        .modifier(ChipEntryAnimation(
            origin: slotOrigin,
            target: position,
            delay: Double(idx) * Animation.Halo.arcChipStagger,
            reduceMotion: reduceMotion
        ))
    }

    @ViewBuilder
    private func chipBase(
        gated: Bool,
        isHovered: Bool,
        accent: Color,
        chrome: ArcChipChrome
    ) -> some View {
        let rimColor = isHovered ? accent : chrome.strokeIdle
        let rimWidth = isHovered ? chrome.strokeHoverWidth : chrome.strokeIdleWidth

        ZStack {
            if #available(macOS 26.0, *) {
                Circle()
                    .fill(.clear)
                    .glassEffect(.regular, in: Circle())
                    .opacity(gated ? 0.82 : 1.0)
                Circle()
                    .fill(gated ? chrome.glassOverlayFillGated : chrome.glassOverlayFill)
            } else {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(Circle())
                .opacity(gated ? 0.78 : 1.0)
                Circle()
                    .fill(gated ? chrome.legacyFillGated : chrome.legacyFill)
            }

            Circle()
                .fill(accent.opacity(chrome.highContrast ? 0.20 : 0.14))
                .opacity(isHovered && !gated ? 1 : 0)

            Circle()
                .strokeBorder(rimColor, lineWidth: rimWidth)
        }
        .frame(width: chipDiameter, height: chipDiameter)
        .shadow(color: chrome.dropShadow, radius: 9, x: 0, y: 4)
        .shadow(
            color: isHovered && !gated ? accent.opacity(0.55) : .clear,
            radius: 18
        )
    }

    @ViewBuilder
    private func chipLabel(
        _ text: String,
        isHovered: Bool,
        chrome: ArcChipChrome
    ) -> some View {
        let label = Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(isHovered ? chrome.labelActive : chrome.labelIdle)
            .shadow(color: chrome.labelShadow, radius: 1.6, x: 0, y: 0.5)
            .fixedSize()

        if chrome.highContrast {
            label
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(chrome.labelPlateFill)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(chrome.labelPlateStroke, lineWidth: 0.8)
                        )
                )
        } else {
            label
        }
    }

    // MARK: - Geometry

    /// Slot bearing in math convention (12 o'clock = π/2, advancing clockwise).
    /// Mirrors `RadialRingLayout.bearingRadians(forSlot:)` so chip placement
    /// is geometrically identical to the slot's concentric ring bearing.
    private var slotAngleRadians: Double {
        ringLayout.bearingRadians(forSlot: arc.slotIndex)
    }

    private var slotOrigin: CGPoint {
        let p = ringLayout.iconCenter(forSlot: arc.slotIndex)
        return CGPoint(x: p.x, y: -p.y)
    }

    private func chipPosition(at idx: Int) -> CGPoint {
        let spanRad = arcSpanDegrees * .pi / 180
        let count = arc.chips.count
        let step = spanRad / Double(max(count - 1, 1))
        let start = slotAngleRadians + spanRad / 2  // arc fans clockwise-of-slot first
        let a = start - step * Double(idx)
        return CGPoint(
            x: cos(a) * arcRadius,
            y: -sin(a) * arcRadius
        )
    }

    // MARK: - Style helpers

    private func chipAccent(for chip: ArcChip) -> Color {
        switch chip {
        case .builtin(.quit):              return Color(red: 1.0, green: 0.27, blue: 0.23)   // red
        case .builtin(.fullscreenToggle):  return Color(red: 0.97, green: 0.71, blue: 0)     // yellow
        case .builtin(.hide):              return Color(red: 0.23, green: 0.51, blue: 0.96)  // blue
        case .custom:                      return Color(red: 0.11, green: 0.73, blue: 0.33)  // green
        case .emptyCustom:                 return Color.white.opacity(0.40)
        }
    }

    private func isGated(_ chip: ArcChip) -> Bool {
        chip.needsAX && !arc.axGranted
    }

    private func glyphColor(
        isHovered: Bool,
        gated: Bool,
        accent: Color,
        chrome: ArcChipChrome
    ) -> Color {
        if gated { return chrome.glyphGated }
        if isHovered { return accent }
        return chrome.idleGlyph(accent: accent)
    }

    private func glyphFor(_ chip: ArcChip) -> String {
        switch chip {
        case .builtin(let kind):
            if kind == .fullscreenToggle, arc.appIsFullscreen {
                return kind.sfSymbolAlt
            }
            return kind.sfSymbol
        case .custom(let action):
            return action.effectiveSFSymbol
        case .emptyCustom:
            return "plus"
        }
    }

    private func labelFor(_ chip: ArcChip) -> String {
        switch chip {
        case .builtin(let kind):
            return arc.appIsFullscreen && kind == .fullscreenToggle
                ? kind.displayLabelAlt
                : kind.displayLabel
        case .custom(let action):
            return action.label
        case .emptyCustom:
            return NSLocalizedString("Add", comment: "Empty arc custom chip label")
        }
    }
}

private extension ArcChip {
    var needsAX: Bool {
        if case .builtin(let kind) = self { return kind.requiresAX }
        return false
    }
}

// MARK: - Theme-aware chip palette

/// Per-mode tokens for an Action Arc chip. Mirrors `WheelChrome`'s split:
/// dark mode keeps the established "dark glass + tinted glyph" reading;
/// light mode flips to "translucent light glass + neutral glyph" so a
/// chip on a near-white wheel doesn't read as a foreign black puck.
///
/// When `highContrast` is enabled (via `colorSchemeContrast == .increased`
/// or `AppPreferences.shared.highContrastWheel`), chips receive a stronger
/// backing plate, crisper idle/hover rim borders, high-contrast idle glyphs,
/// and a legible label backing pill in both light and dark appearances.
struct ArcChipChrome {
    let isDark: Bool
    let highContrast: Bool

    init(isDark: Bool, highContrast: Bool = false) {
        self.isDark = isDark
        self.highContrast = highContrast
    }

    // MARK: - Scalar opacity tokens (single source of truth for colors & tests)

    var glassOverlayFillAlpha: Double {
        if highContrast {
            return isDark ? 0.72 : 0.86
        }
        return isDark ? 0.18 : 0.34
    }

    var glassOverlayFillGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.56 : 0.70
        }
        return isDark ? 0.10 : 0.24
    }

    var legacyFillAlpha: Double {
        if highContrast {
            return isDark ? 0.78 : 0.90
        }
        return isDark ? 0.45 : 0.68
    }

    var legacyFillGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.60 : 0.72
        }
        return isDark ? 0.28 : 0.56
    }

    var strokeIdleAlpha: Double {
        if highContrast {
            return isDark ? 0.68 : 0.52
        }
        return isDark ? 0.16 : 0.20
    }

    var dropShadowAlpha: Double {
        if highContrast {
            return isDark ? 0.70 : 0.30
        }
        return isDark ? 0.48 : 0.22
    }

    var glyphGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.58 : 0.58
        }
        return isDark ? 0.30 : 0.46
    }

    var idleGlyphLightAlpha: Double {
        highContrast ? 0.90 : 0.70
    }

    // Translucent tint over native macOS 26+ Liquid Glass. Subtle in
    // standard mode so refraction shows through; strengthened in Light mode
    // so chips separate cleanly over bright desktops, and reinforced further
    // in High Contrast mode.
    var glassOverlayFill: Color {
        (isDark ? Color.black : Color.white).opacity(glassOverlayFillAlpha)
    }

    var glassOverlayFillGated: Color {
        (isDark ? Color.black : Color.white).opacity(glassOverlayFillGatedAlpha)
    }

    // Tint layered over `VisualEffectBackground(.hudWindow)` on macOS 13–25,
    // matching `ProfileTabBar` and `RadialChrome`.
    var legacyFill: Color {
        (isDark ? Color.black : Color.white).opacity(legacyFillAlpha)
    }

    var legacyFillGated: Color {
        (isDark ? Color.black : Color.white).opacity(legacyFillGatedAlpha)
    }

    // Idle rim. Hovered rim uses the chip's accent in both modes
    // (handled at the call site); High Contrast thickens both states.
    var strokeIdle: Color {
        (isDark ? Color.white : Color.black).opacity(strokeIdleAlpha)
    }

    var strokeIdleWidth: CGFloat  { highContrast ? 1.4 : 0.8 }
    var strokeHoverWidth: CGFloat { highContrast ? 2.0 : 1.6 }

    // Drop shadow under the chip. Light mode is weaker so chips don't look
    // heavy on bright desktops, while still grounding gated chips.
    var dropShadow: Color {
        Color.black.opacity(dropShadowAlpha)
    }

    // Label text under the chip ("Quit" / "Fullscreen" / "Hide" / "Add").
    var labelIdle: Color {
        if highContrast {
            return isDark ? .white.opacity(0.95) : .black.opacity(0.92)
        }
        return isDark ? .white.opacity(0.78) : .black.opacity(0.72)
    }

    var labelActive: Color { isDark ? .white : .black }

    // Tight legibility shadow on the label text itself.
    var labelShadow: Color {
        if highContrast {
            return isDark ? .black.opacity(0.92) : .white.opacity(0.95)
        }
        return isDark ? .black.opacity(0.70) : .white.opacity(0.85)
    }

    // Backing pill behind the chip label in High Contrast mode.
    var labelPlateFill: Color {
        isDark ? .black.opacity(0.78) : .white.opacity(0.90)
    }

    var labelPlateStroke: Color {
        isDark ? .white.opacity(0.45) : .black.opacity(0.32)
    }

    // Idle & gated glyphs. High Contrast promotes idle glyphs to crisp
    // near-white/near-black on the strengthened backing plate. Light-mode
    // gated glyphs stay clearly dimmer than idle/active glyphs while
    // remaining legible over bright desktops.
    var glyphGated: Color {
        (isDark ? Color.white : Color.black).opacity(glyphGatedAlpha)
    }

    func idleGlyph(accent: Color) -> Color {
        if highContrast {
            return isDark ? .white.opacity(0.95) : .black.opacity(idleGlyphLightAlpha)
        }
        return isDark ? accent.opacity(0.88) : .black.opacity(idleGlyphLightAlpha)
    }
}

/// Pure entry-pose calculation for `ChipEntryAnimation`, separated so unit
/// tests can verify origin-anchored fan-out, final `ActionArcGeometry`
/// alignment, and Reduce Motion's opacity-only contract directly.
struct ActionArcEntryPose: Equatable, Sendable {
    let offset: CGPoint
    let scale: CGFloat
    let opacity: Double

    static let initialScale: CGFloat = 0.84

    static func resolve(
        origin: CGPoint,
        target: CGPoint,
        shown: Bool,
        reduceMotion: Bool
    ) -> ActionArcEntryPose {
        if reduceMotion {
            return ActionArcEntryPose(
                offset: target,
                scale: 1.0,
                opacity: shown ? 1.0 : 0.0
            )
        }
        return ActionArcEntryPose(
            offset: shown ? target : origin,
            scale: shown ? 1.0 : initialScale,
            opacity: shown ? 1.0 : 0.0
        )
    }
}

/// Origin-anchored fan-out entry animation: each chip translates from the
/// triggered slot's icon centre (`origin`) out to its resting arc position
/// (`target`) while subtly scaling (`0.84 → 1.0`) and fading in (`0 → 1`).
/// `.scaleEffect` is applied before `.offset` so chips scale around their
/// own centres rather than pulling toward the wheel origin.
///
/// Under Reduce Motion, translation, scaling, and stagger are disabled;
/// chips appear at their exact `target` position with a 50ms opacity fade.
private struct ChipEntryAnimation: ViewModifier {
    let origin: CGPoint
    let target: CGPoint
    let delay: Double
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        let pose = ActionArcEntryPose.resolve(
            origin: origin,
            target: target,
            shown: shown,
            reduceMotion: reduceMotion
        )
        content
            .opacity(pose.opacity)
            .scaleEffect(pose.scale)
            .offset(x: pose.offset.x, y: pose.offset.y)
            .onAppear {
                withAnimation(Animation.Halo.chipPop(
                    delay: reduceMotion ? 0 : delay,
                    reduceMotion: reduceMotion
                )) {
                    shown = true
                }
            }
    }
}
