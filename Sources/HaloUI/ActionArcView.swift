import SwiftUI
import HaloCore

/// Action Arc — 4–6 chips (3 built-ins + up to 3 custom) fanning outside a
/// single app slot. Drawn on top of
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
    private let onSelectWindowOverride: ((Int, String) -> Void)?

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
    private var chipDiameter: CGFloat { ActionArcGeometry.chipDiameter }
    /// Long custom labels truncate instead of colliding with neighbours.
    private let chipLabelMaxWidth: CGFloat = 104
    /// Digit keys 1–6 pick chips directly (`InputMonitorCoordinator`).
    private let digitBadgeLimit = 6

    private var effectiveHighContrast: Bool {
        isHighContrastOverride
            ?? (AppPreferences.shared.highContrastWheel || colorSchemeContrast == .increased)
    }

    public init(
        arc: ActiveArc,
        hoverChip: Int?,
        sectorCount: Int? = nil,
        ringLayout: RadialRingLayout? = nil,
        isHighContrast: Bool? = nil,
        onSelectWindow: ((Int, String) -> Void)? = nil
    ) {
        self.arc = arc
        self.hoverChip = hoverChip
        self.sectorCountOverride = sectorCount
        self.ringLayoutOverride = ringLayout
        self.isHighContrastOverride = isHighContrast
        self.onSelectWindowOverride = onSelectWindow
    }

    public var body: some View {
        ZStack {
            ZStack {
                // Layer 1: Liquid Glass circular bases inside one container so
                // adjacent chips sample cleanly as they fan out.
                arcChipBasesContainer
                // Layer 2: Crisp icons, AX indicator dots, and pill-backed labels
                // OUTSIDE `GlassEffectContainer` so Liquid Glass never pulls them
                // into glass sampling or frosts them.
                arcChipForegrounds
            }
            // Chips are hit-tested by the cursor poll (`ActionArcGeometry`),
            // not SwiftUI.
            .allowsHitTesting(false)
            // Layer 3: same-app window capsules (AX-trusted, ≥ 2 windows).
            // Clickable, and kept outside any `GlassEffectContainer` so
            // titles stay crisp.
            windowShelfLayer
        }
        // Remount the whole arc when re-anchoring to a different slot so
        // the chip pop-in animation replays — gives the user a visible
        // "now we're on a different app's arc" cue rather than a
        // silent swap that looks like nothing happened.
        .id("arc-\(arc.slotIndex)-\(arc.bundleID)")
        .frame(width: ringLayout.totalDiameter,
               height: ringLayout.totalDiameter)
    }

    // MARK: - Window capsules

    @ViewBuilder
    private var windowShelfLayer: some View {
        ZStack {
            if arc.windows.count >= 2 {
                windowShelf
                    .transition(.opacity)
            }
        }
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: arc.windows)
    }

    private var windowShelf: some View {
        let windows = Array(arc.windows.prefix(WindowSwitcher.maxDisplayedWindows))
        let shelf = ArcWindowShelfLayout.resolve(
            slotAngle: slotAngleRadians,
            windowCount: windows.count,
            canvasDiameter: ringLayout.totalDiameter
        )
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast
        )
        let alignment: HorizontalAlignment = shelf.cornerX > 0 ? .leading : .trailing
        let bundleID = arc.bundleID
        let select = onSelectWindowOverride ?? arc.onSelectWindow
        return VStack(alignment: alignment, spacing: ArcWindowShelfLayout.capsuleSpacing) {
            ForEach(windows) { window in
                ArcWindowCapsule(window: window, chrome: chrome) {
                    select?(window.id, bundleID)
                }
            }
        }
        .frame(
            width: shelf.size.width,
            height: shelf.size.height,
            alignment: Alignment(horizontal: alignment, vertical: .center)
        )
        .offset(x: shelf.center.x, y: -shelf.center.y)
    }

    /// On macOS 26+, wrap only the glass discs in a shared
    /// `GlassEffectContainer` so their Liquid Glass surfaces sample and
    /// separate cleanly as they fan out from `slotOrigin` without frosting
    /// the icons or labels above them.
    @ViewBuilder
    private var arcChipBasesContainer: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                chipBasesStack
            }
        } else {
            chipBasesStack
        }
    }

    private var chipBasesStack: some View {
        ZStack {
            ForEach(0..<arc.chips.count, id: \.self) { idx in
                chipBaseItem(at: idx)
            }
        }
    }

    private var arcChipForegrounds: some View {
        ZStack {
            ForEach(0..<arc.chips.count, id: \.self) { idx in
                chipForegroundItem(at: idx)
            }
        }
    }

    // MARK: - Chip

    private func chipBaseItem(at idx: Int) -> some View {
        let chip = arc.chips[idx]
        let isHovered = hoverChip == idx
        let accent = chipAccent(for: chip, isDark: colorScheme == .dark)
        let position = chipPosition(at: idx)
        let gated = isGated(chip)
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast
        )

        return chipBase(
            gated: gated,
            isHovered: isHovered,
            accent: accent,
            chrome: chrome
        )
        .scaleEffect(isHovered && !gated ? 1.06 : 1.0)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isHovered)
        .modifier(ChipEntryAnimation(
            origin: slotOrigin,
            target: position,
            delay: Double(idx) * Animation.Halo.arcChipStagger,
            reduceMotion: reduceMotion
        ))
    }

    private func chipForegroundItem(at idx: Int) -> some View {
        let chip = arc.chips[idx]
        let isHovered = hoverChip == idx
        let accent = chipAccent(for: chip, isDark: colorScheme == .dark)
        let position = chipPosition(at: idx)
        let gated = isGated(chip)
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast
        )

        let glyph = glyphFor(chip)
        let label = labelFor(chip)

        return ZStack {
            // Crisp glyph rendered outside GlassEffectContainer so Liquid Glass
            // never frosts or washes it out.
            Image(systemName: glyph)
                .font(.system(size: 17, weight: isHovered ? .bold : .semibold))
                .foregroundStyle(glyphColor(
                    chip: chip,
                    isHovered: isHovered,
                    gated: gated,
                    accent: accent,
                    chrome: chrome
                ))
                .scaleEffect(isHovered && !gated ? 1.10 : 1.0)

            // Quiet digit badge (top-left) for 1–6 direct selection. Lives
            // in the foreground layer so Liquid Glass never frosts it.
            if idx < digitBadgeLimit {
                digitBadge(idx + 1, chrome: chrome)
                    .offset(x: -chipDiameter * 0.36, y: -chipDiameter * 0.36)
            }

            // AX needed indicator (top-right amber dot)
            if chip.needsAX, !arc.axGranted {
                Circle()
                    .fill(Color(red: 0.97, green: 0.71, blue: 0))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 8, height: 8)
                    .offset(x: chipDiameter * 0.30, y: -chipDiameter * 0.30)
            }

            // Always-legible pill-backed label so text stays sharp over bright
            // desktops, dark Docks, and colorful app icons alike.
            chipLabel(label, isHovered: isHovered, accent: accent, chrome: chrome)
                .offset(y: chipDiameter / 2 + 13)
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
        accent: Color,
        chrome: ArcChipChrome
    ) -> some View {
        let strokeColor = isHovered ? accent.opacity(0.75) : chrome.labelPlateStroke
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isHovered ? chrome.labelActive : chrome.labelIdle)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: chipLabelMaxWidth)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .circular)
                    .fill(chrome.labelPlateFill)
                    .overlay(
                        Capsule(style: .circular)
                            .strokeBorder(strokeColor, lineWidth: isHovered ? 1.0 : 0.75)
                    )
            )
            .shadow(color: Color.black.opacity(chrome.isDark ? 0.42 : 0.16), radius: 4, x: 0, y: 1.5)
    }

    private func digitBadge(_ number: Int, chrome: ArcChipChrome) -> some View {
        Text(verbatim: "\(number)")
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(chrome.labelIdle.opacity(chrome.highContrast ? 0.9 : 0.62))
            .frame(width: 13, height: 13)
            .background(
                Circle()
                    .fill(chrome.labelPlateFill)
                    .overlay(Circle().strokeBorder(chrome.labelPlateStroke, lineWidth: 0.5))
            )
            .accessibilityHidden(true)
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
        let a = ActionArcGeometry.chipAngle(
            chipIndex: idx,
            chipCount: arc.chips.count,
            slotAngle: slotAngleRadians,
            radius: arcRadius
        )
        return CGPoint(
            x: cos(a) * arcRadius,
            y: -sin(a) * arcRadius
        )
    }

    // MARK: - Style helpers

    private func chipAccent(for chip: ArcChip, isDark: Bool) -> Color {
        switch chip {
        case .builtin(.quit):
            return isDark
                ? Color(red: 1.0, green: 0.34, blue: 0.30)
                : Color(red: 0.86, green: 0.16, blue: 0.14)
        case .builtin(.fullscreenToggle):
            return isDark
                ? Color(red: 0.98, green: 0.74, blue: 0.10)
                : Color(red: 0.82, green: 0.50, blue: 0.00)
        case .builtin(.hide):
            return isDark
                ? Color(red: 0.32, green: 0.62, blue: 1.0)
                : Color(red: 0.10, green: 0.42, blue: 0.90)
        case .custom:
            return isDark
                ? Color(red: 0.18, green: 0.82, blue: 0.42)
                : Color(red: 0.09, green: 0.60, blue: 0.27)
        case .emptyCustom:
            return isDark
                ? Color.white.opacity(0.88)
                : Color.black.opacity(0.76)
        }
    }

    private func isGated(_ chip: ArcChip) -> Bool {
        chip.needsAX && !arc.axGranted
    }

    private func glyphColor(
        chip: ArcChip,
        isHovered: Bool,
        gated: Bool,
        accent: Color,
        chrome: ArcChipChrome
    ) -> Color {
        if gated { return chrome.glyphGated }
        if isHovered { return accent }
        switch chip {
        case .emptyCustom:
            return chrome.idleGlyph(accent: accent)
        case .builtin, .custom:
            return accent.opacity(chrome.highContrast ? 1.0 : 0.92)
        }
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
        switch self {
        case .builtin(let kind): return kind.requiresAX
        case .custom(let action): return action.kind.requiresAX
        case .emptyCustom: return false
        }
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
            return isDark ? 0.86 : 0.95
        }
        return isDark ? 0.66 : 0.84
    }

    var glassOverlayFillGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.72 : 0.84
        }
        return isDark ? 0.52 : 0.72
    }

    var legacyFillAlpha: Double {
        if highContrast {
            return isDark ? 0.88 : 0.95
        }
        return isDark ? 0.72 : 0.86
    }

    var legacyFillGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.74 : 0.84
        }
        return isDark ? 0.56 : 0.72
    }

    var strokeIdleAlpha: Double {
        if highContrast {
            return isDark ? 0.68 : 0.52
        }
        return isDark ? 0.26 : 0.22
    }

    var dropShadowAlpha: Double {
        if highContrast {
            return isDark ? 0.72 : 0.36
        }
        return isDark ? 0.52 : 0.26
    }

    var glyphGatedAlpha: Double {
        if highContrast {
            return isDark ? 0.66 : 0.68
        }
        return isDark ? 0.48 : 0.50
    }

    var idleGlyphLightAlpha: Double {
        highContrast ? 0.96 : 0.86
    }

    // Translucent elevated backing plate over native macOS 26+ Liquid Glass so
    // chips stay unmistakably readable over busy Docks and bright/dark desktops.
    var glassOverlayFill: Color {
        (isDark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color.white).opacity(glassOverlayFillAlpha)
    }

    var glassOverlayFillGated: Color {
        (isDark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color.white).opacity(glassOverlayFillGatedAlpha)
    }

    // Tint layered over `VisualEffectBackground(.hudWindow)` on macOS 13–25,
    // matching `ProfileTabBar` and `RadialChrome`.
    var legacyFill: Color {
        (isDark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color.white).opacity(legacyFillAlpha)
    }

    var legacyFillGated: Color {
        (isDark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color.white).opacity(legacyFillGatedAlpha)
    }

    // Idle rim. Hovered rim uses the chip's accent in both modes
    // (handled at the call site); High Contrast thickens both states.
    var strokeIdle: Color {
        (isDark ? Color.white : Color.black).opacity(strokeIdleAlpha)
    }

    var strokeIdleWidth: CGFloat  { highContrast ? 1.5 : 0.9 }
    var strokeHoverWidth: CGFloat { highContrast ? 2.2 : 1.7 }

    // Drop shadow under the chip.
    var dropShadow: Color {
        Color.black.opacity(dropShadowAlpha)
    }

    // Label text inside the chip's pill backing ("Quit" / "Fullscreen" / "Hide" / "Add").
    var labelIdle: Color {
        if highContrast {
            return isDark ? .white : .black
        }
        return isDark ? .white.opacity(0.94) : .black.opacity(0.88)
    }

    var labelActive: Color { isDark ? .white : .black }

    // Tight legibility shadow on the label text itself.
    var labelShadow: Color {
        if highContrast {
            return isDark ? .black.opacity(0.92) : .white.opacity(0.95)
        }
        return isDark ? .black.opacity(0.70) : .white.opacity(0.85)
    }

    // Compact pill backing behind every chip label so labels stay legible over
    // dark Docks, light windows, and colorful wallpapers alike.
    var labelPlateFill: Color {
        if highContrast {
            return isDark ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.94) : Color.white.opacity(0.96)
        }
        return isDark ? Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.82) : Color.white.opacity(0.90)
    }

    var labelPlateStroke: Color {
        if highContrast {
            return isDark ? .white.opacity(0.45) : .black.opacity(0.32)
        }
        return isDark ? .white.opacity(0.18) : .black.opacity(0.14)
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

// MARK: - Window capsule shelf

/// Placement of the window-capsule stack beside the Action Arc.
/// Center-origin, y-up (math convention), like `ActionArcGeometry`.
///
/// The stack sits in the panel corner angularly farthest from the arc's
/// slot, hugging the panel edge. That corner is at least 135° from the
/// slot bearing, so it clears every chip and label (≤ ±41° around the
/// slot) and stays outside the visible disc and centre hub.
struct ArcWindowShelfLayout: Equatable, Sendable {
    static let capsuleHeight: CGFloat = 24
    static let capsuleSpacing: CGFloat = 4
    static let maxCapsuleWidth: CGFloat = 200
    static let edgeMargin: CGFloat = 10

    /// Corner direction signs: `+1` right / top, `-1` left / bottom.
    let cornerX: CGFloat
    let cornerY: CGFloat
    /// Stack centre relative to the wheel centre.
    let center: CGPoint
    let size: CGSize

    /// Stack corner nearest the wheel centre.
    var innerCorner: CGPoint {
        CGPoint(
            x: center.x - cornerX * size.width / 2,
            y: center.y - cornerY * size.height / 2
        )
    }

    static func stackHeight(windowCount: Int) -> CGFloat {
        let count = CGFloat(max(windowCount, 1))
        return count * capsuleHeight + (count - 1) * capsuleSpacing
    }

    /// - Parameters:
    ///   - slotAngle: arc slot bearing in radians (math convention).
    ///   - canvasDiameter: side of the square panel canvas.
    static func resolve(
        slotAngle: Double,
        windowCount: Int,
        canvasDiameter: CGFloat
    ) -> ArcWindowShelfLayout {
        // Ties go to bottom corners, then right ones.
        let corners: [(x: CGFloat, y: CGFloat)] = [(1, -1), (-1, -1), (1, 1), (-1, 1)]
        var best = corners[0]
        var bestDistance = -1.0
        for corner in corners {
            let cornerAngle = atan2(Double(corner.y), Double(corner.x))
            let delta = abs(atan2(sin(cornerAngle - slotAngle), cos(cornerAngle - slotAngle)))
            if delta > bestDistance + 1e-6 {
                best = corner
                bestDistance = delta
            }
        }
        let size = CGSize(width: maxCapsuleWidth, height: stackHeight(windowCount: windowCount))
        let half = canvasDiameter / 2
        return ArcWindowShelfLayout(
            cornerX: best.x,
            cornerY: best.y,
            center: CGPoint(
                x: best.x * (half - edgeMargin - size.width / 2),
                y: best.y * (half - edgeMargin - size.height / 2)
            ),
            size: size
        )
    }
}

/// One clickable window capsule. The title is transient display text and
/// rendered verbatim (never used as a localization key).
private struct ArcWindowCapsule: View {
    let window: AppWindowSummary
    let chrome: ArcChipChrome
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: window.isMinimized ? "minus.rectangle" : "macwindow")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 13)
                Text(verbatim: window.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(isHovered ? chrome.labelActive : chrome.labelIdle)
            .opacity(window.isMinimized && !isHovered ? 0.72 : 1)
            .padding(.horizontal, 9)
            .frame(height: ArcWindowShelfLayout.capsuleHeight)
            .background(capsuleBackground)
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(Text(verbatim: window.title))
        .accessibilityLabel(Text(verbatim: String(
            format: window.isMinimized
                ? NSLocalizedString("Minimized window: %@", comment: "Action Arc window capsule, minimized")
                : NSLocalizedString("Window: %@", comment: "Action Arc window capsule"),
            window.title
        )))
    }

    private var capsuleBackground: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                Capsule(style: .circular)
                    .fill(.clear)
                    .glassEffect(.regular, in: Capsule(style: .circular))
            } else {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(Capsule(style: .circular))
            }
            Capsule(style: .circular)
                .fill(chrome.labelPlateFill)
            Capsule(style: .circular)
                .strokeBorder(
                    isHovered ? Color.accentColor.opacity(0.85) : chrome.labelPlateStroke,
                    lineWidth: isHovered ? 1.2 : 0.75
                )
        }
        .shadow(color: Color.black.opacity(chrome.isDark ? 0.42 : 0.16), radius: 4, x: 0, y: 1.5)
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
