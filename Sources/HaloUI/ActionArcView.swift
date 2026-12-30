import AppKit
import os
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
    public let selectedWindowIndex: Int?
    private let sectorCountOverride: Int?
    private let ringLayoutOverride: RadialRingLayout?
    private let canvasDiameterOverride: CGFloat?
    private let isHighContrastOverride: Bool?
    private let reduceTransparencyOverride: Bool?
    private let visibleBounds: CGRect?
    private let onSelectWindowOverride: ((Int, String) -> Void)?
    private let onSelectChip: ((Int) -> Void)?

    @ObservedObject private var prefs: AppPreferences = .shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var resolvedSectorCount: Int {
        Self.resolvedSectorCount(
            override: sectorCountOverride,
            prefsSlotCount: prefs.slotCount
        )
    }

    private var ringLayout: RadialRingLayout {
        ringLayoutOverride ?? RadialGeometry.liveRingLayout(slotCount: resolvedSectorCount)
    }

    /// Geometry mirrors `ActionArcGeometry` so render and hit-test stay
    /// in lockstep — touching one constant in `ActionArcGeometry`
    /// updates both.
    private var chipDiameter: CGFloat { ActionArcGeometry.chipDiameter }
    /// Long custom labels truncate instead of colliding with neighbours.
    private let chipLabelMaxWidth: CGFloat = 104
    /// Digit keys 1–6 pick chips directly (`InputMonitorCoordinator`).
    private let digitBadgeLimit = 6

    private var effectiveHighContrast: Bool {
        Self.resolvedHighContrast(
            override: isHighContrastOverride,
            prefsHighContrast: prefs.highContrastWheel,
            systemContrast: colorSchemeContrast
        )
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    internal static func arcViewIdentity(for arc: ActiveArc) -> UUID {
        arc.sessionID
    }

    internal static func resolvedSectorCount(
        override: Int?,
        prefsSlotCount: Int
    ) -> Int {
        override ?? prefsSlotCount
    }

    internal static func resolvedHighContrast(
        override: Bool?,
        prefsHighContrast: Bool,
        systemContrast: ColorSchemeContrast
    ) -> Bool {
        override ?? (prefsHighContrast || systemContrast == .increased)
    }

    internal static func chipAccessibilityTraits(
        isAvailable: Bool,
        isHovered: Bool
    ) -> AccessibilityTraits {
        guard isAvailable else { return [] }
        return isHovered ? [.isButton, .isSelected] : .isButton
    }

    internal static func resolvedCanvasDiameter(
        override: CGFloat?,
        layoutTotalDiameter: CGFloat
    ) -> CGFloat {
        guard let override, override.isFinite, override > 0 else {
            return layoutTotalDiameter
        }
        return max(override, layoutTotalDiameter)
    }

    public init(
        arc: ActiveArc,
        hoverChip: Int?,
        sectorCount: Int? = nil,
        ringLayout: RadialRingLayout? = nil,
        canvasDiameter: CGFloat? = nil,
        isHighContrast: Bool? = nil,
        reduceTransparencyOverride: Bool? = nil,
        visibleBounds: CGRect? = nil,
        selectedWindowIndex: Int? = nil,
        onSelectWindow: ((Int, String) -> Void)? = nil,
        onSelectChip: ((Int) -> Void)? = nil
    ) {
        self.arc = arc
        self.hoverChip = hoverChip
        self.selectedWindowIndex = selectedWindowIndex
        self.sectorCountOverride = sectorCount
        self.ringLayoutOverride = ringLayout
        self.canvasDiameterOverride = canvasDiameter
        self.isHighContrastOverride = isHighContrast
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.visibleBounds = visibleBounds
        self.onSelectWindowOverride = onSelectWindow
        self.onSelectChip = onSelectChip
    }

    public var body: some View {
        let canvasDiameter = Self.resolvedCanvasDiameter(
            override: canvasDiameterOverride,
            layoutTotalDiameter: ringLayout.totalDiameter
        )
        ZStack {
            ZStack {
                // Layer 1: Liquid Glass circular bases inside one container so
                // adjacent chips sample cleanly as they fan out.
                arcChipBasesContainer(canvasDiameter: canvasDiameter)
                    .accessibilityHidden(true)
                // Layer 2: Crisp icons, AX indicator dots, and pill-backed labels
                // OUTSIDE `GlassEffectContainer` so Liquid Glass never pulls them
                // into glass sampling or frosts them.
                arcChipForegrounds(canvasDiameter: canvasDiameter)
            }
            // Chips are hit-tested by the cursor poll (`ActionArcGeometry`),
            // not SwiftUI.
            .allowsHitTesting(false)
            // Layer 3: same-app window capsules (AX-trusted, ≥ 2 windows).
            // Clickable; stacked capsules share a `GlassEffectContainer` on
            // macOS 26+ while keeping crisp text in High Contrast and legacy.
            windowShelfLayer(canvasDiameter: canvasDiameter)
        }
        // Key view identity on `sessionID` so actively opening or re-anchoring
        // to a different app remounts and replays the chip pop-in animation,
        // while live background slot shifts (e.g. `.runningDockApps`) keep the
        // arc mounted and follow smoothly without tearing down `ActionArcView`.
        .id(Self.arcViewIdentity(for: arc))
        .frame(width: canvasDiameter,
               height: canvasDiameter)
    }

    // MARK: - Window capsules

    @ViewBuilder
    private func windowShelfLayer(canvasDiameter: CGFloat) -> some View {
        ZStack {
            if arc.windows.count >= 2 {
                windowShelf(canvasDiameter: canvasDiameter)
                    .transition(.opacity)
            }
        }
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: arc.windows)
    }

    private func windowShelf(canvasDiameter: CGFloat) -> some View {
        let windows = Array(arc.windows.prefix(WindowSwitcher.maxDisplayedWindows))
        let layout = ringLayout
        let chipCount = arc.chips.count
        let shelf = ArcWindowShelfLayout.resolve(
            slotAngle: slotAngleRadians,
            windowCount: windows.count,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds,
            discRadius: layout.visibleOuterRadius,
            chipCenters: (0..<chipCount).map {
                ActionArcGeometry.chipCenter(
                    chipIndex: $0,
                    slotIndex: arc.slotIndex,
                    layout: layout,
                    chipCount: chipCount,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: visibleBounds
                )
            }
        )
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )
        let alignment: HorizontalAlignment = shelf.cornerX > 0 ? .leading : .trailing
        let bundleID = arc.bundleID
        let select = onSelectWindowOverride ?? arc.onSelectWindow
        let shelfStack = VStack(alignment: alignment, spacing: ArcWindowShelfLayout.capsuleSpacing) {
            ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                ArcWindowCapsule(
                    window: window,
                    chrome: chrome,
                    isSelected: selectedWindowIndex == index,
                    width: shelf.size.width
                ) {
                    select?(window.id, bundleID)
                }
            }
        }
        return Group {
            if chrome.usesTranslucentMaterial {
                shelfStack
                    .compatGlassEffectContainer(spacing: ArcWindowShelfLayout.capsuleSpacing)
            } else {
                shelfStack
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
    /// the icons or labels above them. Skipped when Reduce Transparency is on.
    @ViewBuilder
    private func arcChipBasesContainer(canvasDiameter: CGFloat) -> some View {
        if !effectiveReduceTransparency, #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                chipBasesStack(canvasDiameter: canvasDiameter)
            }
        } else {
            chipBasesStack(canvasDiameter: canvasDiameter)
        }
    }

    private func chipBasesStack(canvasDiameter: CGFloat) -> some View {
        ZStack {
            ForEach(0..<arc.chips.count, id: \.self) { idx in
                chipBaseItem(at: idx, canvasDiameter: canvasDiameter)
            }
        }
    }

    private func arcChipForegrounds(canvasDiameter: CGFloat) -> some View {
        ZStack {
            ForEach(0..<arc.chips.count, id: \.self) { idx in
                chipForegroundItem(at: idx, canvasDiameter: canvasDiameter)
            }
        }
    }

    // MARK: - Chip

    private func chipBaseItem(at idx: Int, canvasDiameter: CGFloat) -> some View {
        let chip = arc.chips[idx]
        let unavailable = !arc.isChipAvailable(chip)
        let isHovered = !unavailable && hoverChip == idx
        let accent = chipAccent(for: chip, isDark: colorScheme == .dark)
        let position = chipPosition(at: idx, canvasDiameter: canvasDiameter)
        let axGated = !unavailable && isGated(chip)
        let dimmed = unavailable || axGated
        let hoverLift = isHovered && !dimmed && !reduceMotion
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )

        return chipBase(
            gated: dimmed,
            isHovered: isHovered,
            accent: accent,
            chrome: chrome
        )
        .scaleEffect(hoverLift ? 1.06 : 1.0)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isHovered)
        .modifier(ChipEntryAnimation(
            origin: slotOrigin,
            target: position,
            delay: Double(idx) * Animation.Halo.arcChipStagger,
            reduceMotion: reduceMotion
        ))
    }

    private func chipForegroundItem(at idx: Int, canvasDiameter: CGFloat) -> some View {
        let chip = arc.chips[idx]
        let unavailable = !arc.isChipAvailable(chip)
        let isHovered = !unavailable && hoverChip == idx
        let accent = chipAccent(for: chip, isDark: colorScheme == .dark)
        let position = chipPosition(at: idx, canvasDiameter: canvasDiameter)
        let axGated = !unavailable && isGated(chip)
        let dimmed = unavailable || axGated
        let hoverLift = isHovered && !dimmed && !reduceMotion
        let chrome = ArcChipChrome(
            isDark: colorScheme == .dark,
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )

        let glyph = glyphFor(chip)
        let label = labelFor(chip)

        return ZStack {
            // Circular disc foreground group (glyph, digit badge, AX amber
            // indicator) scales 1.06× on hover to stay locked to `chipBaseItem`
            // without shifting the pill label down into the next chip's badge.
            ZStack {
                // Crisp glyph rendered outside GlassEffectContainer so Liquid Glass
                // never frosts or washes it out.
                Image(systemName: glyph)
                    .font(.system(size: 17, weight: isHovered ? .bold : .semibold))
                    .foregroundStyle(glyphColor(
                        chip: chip,
                        isHovered: isHovered,
                        gated: dimmed,
                        accent: accent,
                        chrome: chrome
                    ))
                    .scaleEffect(hoverLift ? 1.10 : 1.0)

                // Quiet digit badge (top-left) for 1–6 direct selection. Lives
                // in the foreground layer so Liquid Glass never frosts it.
                if idx < digitBadgeLimit {
                    digitBadge(idx + 1, dimmed: unavailable, chrome: chrome)
                        .offset(x: -chipDiameter * 0.36, y: -chipDiameter * 0.36)
                }

                // AX needed indicator (top-right amber dot)
                if chip.needsAX, !arc.axGranted, !unavailable {
                    Circle()
                        .fill(Color(red: 0.97, green: 0.71, blue: 0))
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                        .frame(width: 8, height: 8)
                        .offset(x: chipDiameter * 0.30, y: -chipDiameter * 0.30)
                }
            }
            .frame(width: chipDiameter, height: chipDiameter)
            .scaleEffect(hoverLift ? 1.06 : 1.0)

            // Always-legible pill-backed label so text stays sharp over bright
            // desktops, dark Docks, and colorful app icons alike. Kept outside
            // the disc's hover scaleEffect so its vertical offset stays fixed
            // at +32pt and clears the next chip's top-left digit badge.
            // Clamped horizontally to the visible display/canvas bounds so wide
            // labels near screen edges shift inward without crowding the disc.
            ClampedChipLabelLayout(
                chipCenterX: position.x,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            ) {
                chipLabel(label, isHovered: isHovered, dimmed: unavailable, accent: accent, chrome: chrome)
            }
            .offset(y: chipDiameter / 2 + 11)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(
            unavailable
                ? Text(verbatim: NSLocalizedString("Not running", comment: "Slot status subtitle"))
                : Text(verbatim: "")
        )
        .accessibilityAddTraits(Self.chipAccessibilityTraits(isAvailable: !unavailable, isHovered: isHovered))
        .modifier(OptionalAccessibilityActivate(action: unavailable ? nil : onSelectChip.map { cb in { cb(idx) } }))
        .accessibilityHint(
            axGated
                ? Text(verbatim: NSLocalizedString(
                    "Needs Accessibility permission",
                    comment: "Action Arc chip VoiceOver hint when Accessibility permission is required"
                ))
                : Text(verbatim: "")
        )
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
            if !chrome.usesTranslucentMaterial {
                Circle()
                    .fill(gated ? chrome.glassOverlayFillGated : chrome.glassOverlayFill)
            } else if #available(macOS 26.0, *) {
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
            color: (isHovered && !gated && chrome.hoverGlowOpacity > 0)
                ? accent.opacity(chrome.hoverGlowOpacity)
                : .clear,
            radius: 18
        )
    }

    @ViewBuilder
    internal func chipLabel(
        _ text: String,
        isHovered: Bool,
        dimmed: Bool = false,
        accent: Color,
        chrome: ArcChipChrome
    ) -> some View {
        let activeHover = isHovered && !dimmed
        let strokeColor = activeHover ? accent.opacity(0.75) : chrome.labelPlateStroke
        let textColor: Color = dimmed
            ? chrome.labelDimmed
            : (activeHover ? chrome.labelActive : chrome.labelIdle)
        CappedWidthLayout(maxWidth: chipLabelMaxWidth) {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .circular)
                .fill(chrome.labelPlateFill)
                .overlay(
                    Capsule(style: .circular)
                        .strokeBorder(strokeColor, lineWidth: activeHover ? 1.0 : 0.75)
                )
        )
        .opacity(dimmed ? chrome.labelDimmedContainerOpacity : 1.0)
        .shadow(color: Color.black.opacity(chrome.isDark ? 0.42 : 0.16), radius: 4, x: 0, y: 1.5)
    }

    internal func digitBadge(_ number: Int, dimmed: Bool = false, chrome: ArcChipChrome) -> some View {
        Text(verbatim: "\(number)")
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(
                chrome.labelActive.opacity(
                    dimmed ? chrome.digitBadgeDimmedForegroundOpacity : chrome.digitBadgeForegroundOpacity
                )
            )
            .frame(width: 13, height: 13)
            .background(
                Circle()
                    .fill(chrome.labelPlateFill)
                    .overlay(
                        Circle()
                            .strokeBorder(chrome.labelPlateStroke, lineWidth: chrome.digitBadgeBorderWidth)
                            .allowsHitTesting(false)
                    )
            )
            .opacity(dimmed ? chrome.digitBadgeDimmedContainerOpacity : 1.0)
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

    private func chipPosition(at idx: Int, canvasDiameter: CGFloat) -> CGPoint {
        let center = ActionArcGeometry.chipCenter(
            chipIndex: idx,
            slotIndex: arc.slotIndex,
            layout: ringLayout,
            chipCount: arc.chips.count,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        return CGPoint(x: center.x, y: -center.y)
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

    nonisolated internal static let symbolAvailabilityCacheLimit = 256

    private struct SymbolAvailabilityCacheState: Sendable {
        struct Entry: Sendable {
            var available: Bool
            var lastAccess: UInt64
        }

        var entries: [String: Entry] = [:]
        var clock: UInt64 = 0
    }

    nonisolated private static let symbolAvailabilityCache = OSAllocatedUnfairLock(
        initialState: SymbolAvailabilityCacheState()
    )

    nonisolated internal static func resetSymbolAvailabilityCache() {
        symbolAvailabilityCache.withLock { state in
            state.entries.removeAll(keepingCapacity: false)
            state.clock = 0
        }
    }

    nonisolated internal static var symbolAvailabilityCacheCount: Int {
        symbolAvailabilityCache.withLock { $0.entries.count }
    }

    /// Thread-safe, bounded LRU lookup of SF Symbol availability on the
    /// running macOS version. Avoids repeated AppKit `NSImage(systemSymbolName:)`
    /// probes during Action Arc hover/re-render frames.
    @usableFromInline
    nonisolated internal static func cachedSymbolAvailability(_ name: String) -> Bool {
        cachedSymbolAvailability(name) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
    }

    nonisolated internal static func cachedSymbolAvailability(
        _ name: String,
        probe: (String) -> Bool
    ) -> Bool {
        if let cached = symbolAvailabilityCache.withLock({ state -> Bool? in
            guard let index = state.entries.index(forKey: name) else { return nil }
            state.clock &+= 1
            state.entries.values[index].lastAccess = state.clock
            return state.entries.values[index].available
        }) {
            return cached
        }

        let available = probe(name)
        symbolAvailabilityCache.withLock { state in
            state.clock &+= 1
            if state.entries[name] == nil && state.entries.count >= symbolAvailabilityCacheLimit {
                if let oldestKey = state.entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
                    state.entries.removeValue(forKey: oldestKey)
                }
            }
            state.entries[name] = SymbolAvailabilityCacheState.Entry(
                available: available,
                lastAccess: state.clock
            )
        }
        return available
    }

    /// Resolves a custom action's SF Symbol name, falling back to its kind's
    /// guaranteed macOS 13+ default symbol when an imported `.haloprofile`
    /// references a symbol unavailable on the running macOS version.
    public static func resolvedCustomSymbolName(
        for action: HaloAction,
        isAvailable: (String) -> Bool = { cachedSymbolAvailability($0) }
    ) -> String {
        let trimmed = action.effectiveSFSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return action.kind.defaultSFSymbol
        }
        if trimmed == action.kind.defaultSFSymbol {
            return trimmed
        }
        return isAvailable(trimmed) ? trimmed : action.kind.defaultSFSymbol
    }

    private func glyphFor(_ chip: ArcChip) -> String {
        switch chip {
        case .builtin(let kind):
            if kind == .fullscreenToggle, arc.appIsFullscreen {
                return kind.sfSymbolAlt
            }
            return kind.sfSymbol
        case .custom(let action):
            return Self.resolvedCustomSymbolName(for: action)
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
    let reduceTransparency: Bool

    init(isDark: Bool, highContrast: Bool = false, reduceTransparency: Bool = false) {
        self.isDark = isDark
        self.highContrast = highContrast
        self.reduceTransparency = reduceTransparency
    }

    var usesTranslucentMaterial: Bool { !reduceTransparency }

    // MARK: - Scalar opacity tokens (single source of truth for colors & tests)

    var glassOverlayFillAlpha: Double {
        if reduceTransparency {
            return 0.97
        }
        if highContrast {
            return isDark ? 0.86 : 0.95
        }
        return isDark ? 0.66 : 0.84
    }

    var glassOverlayFillGatedAlpha: Double {
        if reduceTransparency {
            return 0.90
        }
        if highContrast {
            return isDark ? 0.72 : 0.84
        }
        return isDark ? 0.52 : 0.72
    }

    var legacyFillAlpha: Double {
        if reduceTransparency {
            return 0.97
        }
        if highContrast {
            return isDark ? 0.88 : 0.95
        }
        return isDark ? 0.72 : 0.86
    }

    var legacyFillGatedAlpha: Double {
        if reduceTransparency {
            return 0.90
        }
        if highContrast {
            return isDark ? 0.74 : 0.84
        }
        return isDark ? 0.56 : 0.72
    }

    var strokeIdleAlpha: Double {
        if reduceTransparency {
            if highContrast {
                return isDark ? 0.74 : 0.60
            }
            return isDark ? 0.42 : 0.34
        }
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
        if reduceTransparency {
            if highContrast {
                return isDark ? 0.72 : 0.74
            }
            return isDark ? 0.60 : 0.62
        }
        if highContrast {
            return isDark ? 0.66 : 0.68
        }
        return isDark ? 0.48 : 0.50
    }

    var idleGlyphLightAlpha: Double {
        highContrast ? 0.96 : 0.86
    }

    var hoverGlowOpacity: Double {
        reduceTransparency ? 0.0 : 0.55
    }

    var digitBadgeForegroundOpacity: Double {
        (highContrast || reduceTransparency) ? 0.90 : 0.62
    }

    var digitBadgeBorderWidth: CGFloat {
        highContrast ? 1.0 : (reduceTransparency ? 0.9 : 0.5)
    }

    var labelDimmedForegroundOpacity: Double {
        if highContrast && reduceTransparency {
            return 0.84
        }
        if highContrast || reduceTransparency {
            return isDark ? 0.78 : 0.76
        }
        return isDark ? 0.62 : 0.60
    }

    var labelDimmedContainerOpacity: Double {
        reduceTransparency ? 1.0 : (highContrast ? 0.94 : 0.88)
    }

    var digitBadgeDimmedForegroundOpacity: Double {
        if reduceTransparency {
            return highContrast ? 0.78 : 0.68
        }
        if highContrast {
            return 0.72
        }
        return isDark ? 0.59 : 0.58
    }

    var digitBadgeDimmedContainerOpacity: Double {
        reduceTransparency ? 1.0 : (highContrast ? 0.92 : 0.78)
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

    var strokeIdleWidth: CGFloat  { highContrast ? 1.5 : (reduceTransparency ? 1.0 : 0.9) }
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

    // Unavailable chip label text inside the pill backing. Preserves clear
    // hierarchy below `labelIdle` while meeting WCAG AA (standard) and AAA
    // (High Contrast / Reduce Transparency) against `labelPlateFill`.
    var labelDimmed: Color {
        (isDark ? Color.white : Color.black).opacity(labelDimmedForegroundOpacity)
    }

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
        if reduceTransparency {
            return isDark ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.98) : Color.white.opacity(0.98)
        }
        if highContrast {
            return isDark ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.94) : Color.white.opacity(0.96)
        }
        return isDark ? Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.82) : Color.white.opacity(0.90)
    }

    var labelPlateStroke: Color {
        if reduceTransparency {
            if highContrast {
                return isDark ? .white.opacity(0.50) : .black.opacity(0.38)
            }
            return isDark ? .white.opacity(0.32) : .black.opacity(0.24)
        }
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
/// slot bearing, so it clears every chip and label (≤ ±51° around the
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

    /// Width steps tried, widest first, when a panel clipped by a screen edge
    /// leaves no room for full-width capsules beside the disc.
    static let capsuleWidthSteps: [CGFloat] = [200, 180, 160, 140]
    /// Gap kept between the stack and the visible disc rim.
    static let discClearance: CGFloat = 8
    /// Slide step when searching along the visible edges.
    static let slideStep: CGFloat = 4

    /// Chip disc plus its pill label below it and top-left digit badge
    /// (y-up), matching `ActionArcView`'s chip and `chipLabel` footprint.
    static func chipFootprint(center c: CGPoint) -> CGRect {
        CGRect(x: c.x - 59, y: c.y - 41, width: 118, height: 63)
    }

    /// Exact rendered chip exclusion rects (y-up):
    /// 1. Chip disc + top-left digit badge
    /// 2. Horizontally clamped 118pt caption pill matching `ClampedChipLabelLayout`
    static func chipExclusionRects(
        center c: CGPoint,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?
    ) -> [CGRect] {
        let chipRadius = ActionArcGeometry.chipDiameter / 2
        let badgeReach = max(chipRadius, ceil(ActionArcGeometry.chipDiameter * 0.36 + 6.5))
        let labelWidth: CGFloat = 118
        let labelShiftX = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: c.x,
            labelWidth: labelWidth,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        let discAndBadgeRect = CGRect(
            x: c.x - badgeReach,
            y: c.y - chipRadius,
            width: badgeReach + chipRadius,
            height: badgeReach + chipRadius
        )
        let labelRect = CGRect(
            x: c.x + labelShiftX - labelWidth / 2,
            y: c.y - 41,
            width: labelWidth,
            height: 18
        )
        return [discAndBadgeRect, labelRect]
    }

    /// Viewport-aware bounding footprint of a chip disc, top-left digit badge,
    /// and horizontally clamped 118pt caption pill (y-up).
    static func chipFootprint(
        center c: CGPoint,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?
    ) -> CGRect {
        let rects = chipExclusionRects(
            center: c,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        return rects.dropFirst().reduce(rects[0]) { $0.union($1) }
    }

    var frame: CGRect {
        CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// - Parameters:
    ///   - slotAngle: arc slot bearing in radians (math convention).
    ///   - canvasDiameter: side of the square panel canvas.
    ///   - visibleBounds: on-screen part of the canvas (centre origin,
    ///     SwiftUI y-down, as in `HaloState.visibleCanvasBounds`). `nil`
    ///     means the whole canvas is visible.
    ///   - discRadius: visible disc rim radius the stack must clear.
    ///   - chipCenters: arc chip centres (y-up) the stack must clear.
    static func resolve(
        slotAngle: Double,
        windowCount: Int,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect? = nil,
        discRadius: CGFloat = 0,
        chipCenters: [CGPoint] = []
    ) -> ArcWindowShelfLayout {
        let rawHeight = stackHeight(windowCount: max(1, windowCount))
        let height = (rawHeight.isFinite && rawHeight > 0) ? rawHeight : capsuleHeight
        guard canvasDiameter.isFinite, canvasDiameter > 0 else {
            return ArcWindowShelfLayout(
                cornerX: 1,
                cornerY: -1,
                center: .zero,
                size: CGSize(width: maxCapsuleWidth, height: height)
            )
        }

        let safeSlotAngle = slotAngle.isFinite ? slotAngle : 0
        let safeDiscRadius: CGFloat = (discRadius.isFinite && discRadius > 0) ? discRadius : 0

        let half = canvasDiameter / 2
        var clipped = CGRect(x: -half, y: -half, width: canvasDiameter, height: canvasDiameter)
        if let visibleBounds,
           !visibleBounds.isNull, !visibleBounds.isInfinite,
           visibleBounds.origin.x.isFinite, visibleBounds.origin.y.isFinite,
           visibleBounds.size.width.isFinite, visibleBounds.size.height.isFinite,
           visibleBounds.size.width > 0, visibleBounds.size.height > 0,
           visibleBounds.maxX.isFinite, visibleBounds.maxY.isFinite {
            // y-down → y-up.
            let visibleUp = CGRect(
                x: visibleBounds.minX,
                y: -visibleBounds.maxY,
                width: visibleBounds.width,
                height: visibleBounds.height
            )
            clipped = clipped.intersection(visibleUp)
        }
        var safe: CGRect
        if clipped.isNull || clipped.isInfinite
            || !clipped.origin.x.isFinite || !clipped.origin.y.isFinite
            || !clipped.size.width.isFinite || !clipped.size.height.isFinite {
            safe = .zero
        } else {
            let safeMinX: CGFloat
            let safeWidth: CGFloat
            if clipped.width > 2 * edgeMargin {
                safeMinX = clipped.minX + edgeMargin
                safeWidth = clipped.width - 2 * edgeMargin
            } else {
                safeMinX = clipped.midX
                safeWidth = 0
            }
            let safeMinY: CGFloat
            let safeHeight: CGFloat
            if clipped.height > 2 * edgeMargin {
                safeMinY = clipped.minY + edgeMargin
                safeHeight = clipped.height - 2 * edgeMargin
            } else {
                safeMinY = clipped.midY
                safeHeight = 0
            }
            safe = CGRect(x: safeMinX, y: safeMinY, width: safeWidth, height: safeHeight)
            if safe.isNull
                || !safe.minX.isFinite || !safe.maxX.isFinite
                || !safe.minY.isFinite || !safe.maxY.isFinite
                || !safe.width.isFinite || !safe.height.isFinite {
                safe = .zero
            }
        }

        let footprints = chipCenters
            .filter { $0.x.isFinite && $0.y.isFinite }
            .flatMap {
                chipExclusionRects(
                    center: $0,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: visibleBounds
                )
            }
        func isClear(_ rect: CGRect) -> Bool {
            guard safe.insetBy(dx: -0.01, dy: -0.01).contains(rect) else { return false }
            if safeDiscRadius > 0 {
                let nx = min(max(0, rect.minX), rect.maxX)
                let ny = min(max(0, rect.minY), rect.maxY)
                guard hypot(nx, ny) > safeDiscRadius + discClearance else { return false }
            }
            return !footprints.contains { $0.intersects(rect) && !$0.intersection(rect).isEmpty }
        }
        func angularDistance(of point: CGPoint) -> Double {
            let angle = atan2(Double(point.y), Double(point.x))
            return abs(atan2(sin(angle - safeSlotAngle), cos(angle - safeSlotAngle)))
        }
        func layout(_ rect: CGRect) -> ArcWindowShelfLayout {
            ArcWindowShelfLayout(
                cornerX: rect.midX >= 0 ? 1 : -1,
                cornerY: rect.midY >= 0 ? 1 : -1,
                center: CGPoint(x: rect.midX, y: rect.midY),
                size: rect.size
            )
        }
        func cornerRect(_ corner: (x: CGFloat, y: CGFloat), width: CGFloat) -> CGRect {
            let x = corner.x > 0 ? safe.maxX - width : safe.minX
            let y = corner.y > 0 ? safe.maxY - height : safe.minY
            return CGRect(x: x, y: y, width: width, height: height)
        }

        // 1. The panel corner angularly farthest from the slot. Ties go to
        //    bottom corners, then right ones. With the whole canvas visible
        //    this is the classic placement and always clears chips and disc.
        let corners: [(x: CGFloat, y: CGFloat)] = [(1, -1), (-1, -1), (1, 1), (-1, 1)]
        let rankedCorners = corners.enumerated().sorted { lhs, rhs in
            let l = angularDistance(of: CGPoint(x: lhs.element.x, y: lhs.element.y))
            let r = angularDistance(of: CGPoint(x: rhs.element.x, y: rhs.element.y))
            return abs(l - r) > 1e-6 ? l > r : lhs.offset < rhs.offset
        }.map(\.element)
        for corner in rankedCorners {
            let rect = cornerRect(corner, width: maxCapsuleWidth)
            if isClear(rect) { return layout(rect) }
        }

        // 2. A screen edge clipped the corners: slide along the visible
        //    edges, narrowing the capsules only when full width can't fit.
        let maxSlideIterations = 4_096
        if safe.minY.isFinite && safe.maxY.isFinite && safe.minX.isFinite && safe.maxX.isFinite && slideStep > 0 {
            for width in capsuleWidthSteps where width <= safe.width + 0.01 {
                var best: (rect: CGRect, score: Double)?
                func consider(_ rect: CGRect) {
                    guard isClear(rect) else { return }
                    let score = angularDistance(of: CGPoint(x: rect.midX, y: rect.midY))
                    if best == nil || score > best!.score + 1e-6 { best = (rect, score) }
                }
                var y = safe.minY
                var yIterations = 0
                while yIterations < maxSlideIterations && y + height <= safe.maxY + 0.01 {
                    consider(CGRect(x: safe.maxX - width, y: y, width: width, height: height))
                    consider(CGRect(x: safe.minX, y: y, width: width, height: height))
                    yIterations += 1
                    let nextY = y + slideStep
                    guard nextY.isFinite, nextY > y else { break }
                    y = nextY
                }
                if safe.maxY - height >= safe.minY - 0.01 {
                    let terminalY = max(safe.minY, safe.maxY - height)
                    consider(CGRect(x: safe.maxX - width, y: terminalY, width: width, height: height))
                    consider(CGRect(x: safe.minX, y: terminalY, width: width, height: height))
                }
                var x = safe.minX
                var xIterations = 0
                while xIterations < maxSlideIterations && x + width <= safe.maxX + 0.01 {
                    consider(CGRect(x: x, y: safe.minY, width: width, height: height))
                    consider(CGRect(x: x, y: safe.maxY - height, width: width, height: height))
                    xIterations += 1
                    let nextX = x + slideStep
                    guard nextX.isFinite, nextX > x else { break }
                    x = nextX
                }
                if safe.maxX - width >= safe.minX - 0.01 {
                    let terminalX = max(safe.minX, safe.maxX - width)
                    consider(CGRect(x: terminalX, y: safe.minY, width: width, height: height))
                    consider(CGRect(x: terminalX, y: safe.maxY - height, width: width, height: height))
                }
                if let best { return layout(best.rect) }
            }
        }

        // 3. Nothing clears everything: stay on screen in the best corner.
        let minStep = capsuleWidthSteps.last ?? maxCapsuleWidth
        let width: CGFloat = safe.width > 0
            ? min(maxCapsuleWidth, safe.width)
            : minStep
        let fallback = cornerRect(rankedCorners[0], width: width)
        let clamped = CGRect(
            x: safe.width >= width ? min(max(fallback.minX, safe.minX), safe.maxX - width) : safe.midX - width / 2,
            y: safe.height >= height ? min(max(fallback.minY, safe.minY), safe.maxY - height) : safe.midY - height / 2,
            width: width,
            height: height
        )
        let centerX = clamped.midX.isFinite ? clamped.midX : 0
        let centerY = clamped.midY.isFinite ? clamped.midY : 0
        let outWidth = (clamped.size.width.isFinite && clamped.size.width > 0) ? clamped.size.width : maxCapsuleWidth
        let outHeight = (clamped.size.height.isFinite && clamped.size.height > 0) ? clamped.size.height : height
        return ArcWindowShelfLayout(
            cornerX: rankedCorners[0].x,
            cornerY: rankedCorners[0].y,
            center: CGPoint(x: centerX, y: centerY),
            size: CGSize(width: outWidth, height: outHeight)
        )
    }

    /// Returns each displayed window capsule rect (up to
    /// `WindowSwitcher.maxDisplayedWindows`) in centered `y`-up coordinates
    /// matching `ActionArcView.windowShelf(canvasDiameter:)`.
    /// Index `0` is the topmost capsule in the vertical stack.
    internal static func capsuleRects(
        for shelf: ArcWindowShelfLayout,
        windowCount: Int
    ) -> [CGRect] {
        let displayed = min(max(0, windowCount), WindowSwitcher.maxDisplayedWindows)
        guard displayed > 0,
              shelf.center.x.isFinite, shelf.center.y.isFinite,
              shelf.size.width.isFinite, shelf.size.height.isFinite,
              shelf.size.width > 0, shelf.size.height > 0
        else { return [] }
        let totalStackHeight = stackHeight(windowCount: displayed)
        let stackTopY = shelf.center.y + totalStackHeight / 2
        let minX = shelf.center.x - shelf.size.width / 2
        let stride = capsuleHeight + capsuleSpacing
        return (0..<displayed).map { index in
            let topY = stackTopY - CGFloat(index) * stride
            return CGRect(
                x: minX,
                y: topY - capsuleHeight,
                width: shelf.size.width,
                height: capsuleHeight
            )
        }
    }

    /// Hit-tests a centered `y`-up point against the rendered window capsules
    /// for an Action Arc, returning `0..<min(windowCount, WindowSwitcher.maxDisplayedWindows)`
    /// or `nil` when fewer than 2 windows are displayed or the point is outside.
    internal static func windowIndex(
        forCenteredPoint point: CGPoint,
        slotAngle: Double,
        windowCount: Int,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect? = nil,
        discRadius: CGFloat = 0,
        chipCenters: [CGPoint] = []
    ) -> Int? {
        guard windowCount >= 2,
              point.x.isFinite, point.y.isFinite
        else { return nil }
        let displayed = min(windowCount, WindowSwitcher.maxDisplayedWindows)
        let shelf = resolve(
            slotAngle: slotAngle,
            windowCount: displayed,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds,
            discRadius: discRadius,
            chipCenters: chipCenters
        )
        let rects = capsuleRects(for: shelf, windowCount: displayed)
        return rects.firstIndex { RadialPanelFrame.containsInclusive($0, point: point) }
    }
}

/// One clickable window capsule. The title is transient display text and
/// rendered verbatim (never used as a localization key). Pointer hover and
/// keyboard focus share `isSelected` as the single source of highlight truth.
struct ArcWindowCapsule: View {
    struct ChromeStyle: Equatable, Sendable {
        let borderWidth: CGFloat
        let foregroundOpacity: Double
    }

    struct SelectionChromeStyle: Equatable, Sendable {
        let selectedFillOpacity: Double
        let selectedBorderOpacity: Double
        let layersSelectedWashOverBackingPlate: Bool
    }

    static func selectionChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool,
        isDark: Bool,
        isSelected: Bool
    ) -> SelectionChromeStyle {
        guard isSelected else {
            return SelectionChromeStyle(
                selectedFillOpacity: 0.0,
                selectedBorderOpacity: 0.0,
                layersSelectedWashOverBackingPlate: false
            )
        }
        if reduceTransparency {
            return SelectionChromeStyle(
                selectedFillOpacity: isDark ? 0.28 : 0.20,
                selectedBorderOpacity: highContrast ? 1.0 : 0.92,
                layersSelectedWashOverBackingPlate: true
            )
        }
        if highContrast {
            return SelectionChromeStyle(
                selectedFillOpacity: isDark ? 0.28 : 0.22,
                selectedBorderOpacity: 1.0,
                layersSelectedWashOverBackingPlate: true
            )
        }
        return SelectionChromeStyle(
            selectedFillOpacity: isDark ? 0.24 : 0.18,
            selectedBorderOpacity: 0.85,
            layersSelectedWashOverBackingPlate: false
        )
    }

    static func chromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isSelected: Bool,
        isMinimized: Bool
    ) -> ChromeStyle {
        let borderWidth: CGFloat
        if highContrast {
            borderWidth = isSelected ? 1.5 : 1.25
        } else if reduceTransparency {
            borderWidth = isSelected ? 1.4 : 1.0
        } else {
            borderWidth = isSelected ? 1.2 : 0.75
        }
        let foregroundOpacity: Double
        if isMinimized && !isSelected {
            foregroundOpacity = highContrast ? 0.90 : (reduceTransparency ? 0.85 : 0.72)
        } else {
            foregroundOpacity = 1.0
        }
        return ChromeStyle(
            borderWidth: borderWidth,
            foregroundOpacity: foregroundOpacity
        )
    }

    internal static func resolvedWidth(_ width: CGFloat?) -> CGFloat? {
        guard let width, width.isFinite, width > 0 else { return nil }
        return width
    }

    nonisolated internal static func selectionGlowOpacity(
        reduceTransparency: Bool,
        isSelected: Bool
    ) -> Double {
        (!reduceTransparency && isSelected) ? 0.35 : 0.0
    }

    let window: AppWindowSummary
    let chrome: ArcChipChrome
    let isSelected: Bool
    var width: CGFloat? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule(style: .circular)
        let resolvedWidth = Self.resolvedWidth(width)
        let style = Self.chromeStyle(
            highContrast: chrome.highContrast,
            reduceTransparency: chrome.reduceTransparency,
            isSelected: isSelected,
            isMinimized: window.isMinimized
        )
        let selectionStyle = Self.selectionChromeStyle(
            highContrast: chrome.highContrast,
            reduceTransparency: chrome.reduceTransparency,
            isDark: chrome.isDark,
            isSelected: isSelected
        )
        let selectionGlowOpacity = Self.selectionGlowOpacity(
            reduceTransparency: chrome.reduceTransparency,
            isSelected: isSelected
        )
        let label = HStack(spacing: 5) {
            Image(systemName: window.isMinimized ? "minus.rectangle" : "macwindow")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 13)
                .accessibilityHidden(true)
            Text(verbatim: window.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(isSelected ? chrome.labelActive : chrome.labelIdle)
        .opacity(style.foregroundOpacity)
        .padding(.horizontal, 9)
        .frame(maxWidth: resolvedWidth != nil ? .infinity : nil, alignment: .leading)
        .frame(height: ArcWindowShelfLayout.capsuleHeight)

        Button(action: action) {
            Group {
                if !chrome.usesTranslucentMaterial {
                    label
                        .background {
                            ZStack {
                                shape.fill(chrome.labelPlateFill)
                                if isSelected, selectionStyle.selectedFillOpacity > 0 {
                                    shape.fill(Color.accentColor.opacity(selectionStyle.selectedFillOpacity))
                                }
                            }
                            .allowsHitTesting(false)
                        }
                } else if #available(macOS 26.0, *) {
                    // Apply `.glassEffect(.regular.interactive(), in: shape)` directly
                    // to `label` for both standard and High Contrast modes so macOS 26's
                    // `GlassEffectContainer` never frosts over foreground text/icons
                    // (and keep `.glassEffect` tint-free so AppKit offscreen `cacheDisplay`
                    // stays clean). Layer the adaptive tint or High Contrast backing plate
                    // (plus active accent wash when selected) between `label` and `.glassEffect`.
                    label
                        .background {
                            if chrome.highContrast {
                                ZStack {
                                    shape.fill(chrome.labelPlateFill)
                                    if selectionStyle.layersSelectedWashOverBackingPlate,
                                       selectionStyle.selectedFillOpacity > 0 {
                                        shape.fill(Color.accentColor.opacity(selectionStyle.selectedFillOpacity))
                                    }
                                }
                                .allowsHitTesting(false)
                            } else {
                                let subtleTint: Color = isSelected
                                    ? Color.accentColor.opacity(selectionStyle.selectedFillOpacity)
                                    : (chrome.isDark
                                        ? Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.22)
                                        : Color.white.opacity(0.28))
                                shape.fill(subtleTint)
                                    .allowsHitTesting(false)
                            }
                        }
                        .glassEffect(.regular.interactive(), in: shape)
                } else {
                    label
                        .background(
                            legacyCapsuleBackground(
                                shape: shape,
                                isSelected: isSelected,
                                selectedFillOpacity: selectionStyle.selectedFillOpacity
                            )
                        )
                }
            }
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(selectionStyle.selectedBorderOpacity)
                        : chrome.labelPlateStroke,
                    lineWidth: style.borderWidth
                )
                .allowsHitTesting(false)
            )
            .shadow(
                color: selectionGlowOpacity > 0 ? Color.accentColor.opacity(selectionGlowOpacity) : .clear,
                radius: 5,
                x: 0,
                y: 0
            )
            .shadow(color: Color.black.opacity(chrome.isDark ? 0.42 : 0.16), radius: 4, x: 0, y: 1.5)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(width: resolvedWidth)
        .scaleEffect(isSelected && !reduceMotion ? 1.04 : 1.0)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isSelected)
        .help(Text(verbatim: window.title))
        .accessibilityLabel(Text(verbatim: String(
            format: window.isMinimized
                ? NSLocalizedString("Minimized window: %@", comment: "Action Arc window capsule, minimized")
                : NSLocalizedString("Window: %@", comment: "Action Arc window capsule"),
            window.title
        )))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func legacyCapsuleBackground(
        shape: Capsule,
        isSelected: Bool,
        selectedFillOpacity: Double
    ) -> some View {
        ZStack {
            VisualEffectBackground(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active
            )
            .clipShape(shape)
            shape.fill(chrome.labelPlateFill)
            if isSelected, selectedFillOpacity > 0 {
                shape.fill(Color.accentColor.opacity(selectedFillOpacity))
            }
        }
        .allowsHitTesting(false)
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

/// Shifts an Action Arc chip caption pill horizontally inward by its exact
/// measured overflow so wide captions never clip past the visible display edge.
private struct ClampedChipLabelLayout: Layout {
    let chipCenterX: CGFloat
    let canvasDiameter: CGFloat
    let visibleBounds: CGRect?

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return subview.sizeThatFits(proposal)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let subviewSize = subview.sizeThatFits(.unspecified)
        let dx = ActionArcGeometry.clampedChipLabelOffsetX(
            chipCenterX: chipCenterX,
            labelWidth: subviewSize.width,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        subview.place(
            at: CGPoint(x: bounds.midX + dx, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: subviewSize.width, height: subviewSize.height)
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
