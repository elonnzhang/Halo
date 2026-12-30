import AppKit
import SwiftUI
import HaloCore

extension RadialView {
    // MARK: - Halo glow

    /// Resolves the soft-mist aura color: hovered slot's identity color wins;
    /// otherwise the active profile's explicit tint; otherwise, on non-`.classic`
    /// Studio themes, a subtle OKLCH tone derived from `theme.color` so Pond /
    /// Spring / Starry Sky / Glass wheels breathe in a matching atmospheric mist.
    static func resolvedHaloGlowColor(
        hoveredSlotColor: IdentityColor?,
        profileTint: IdentityColor?,
        theme: StudioTheme
    ) -> IdentityColor? {
        if let hoveredSlotColor { return hoveredSlotColor }
        if let profileTint { return profileTint }
        guard theme.shape != .classic else { return nil }
        return IdentityColor.fromStudioHex(theme.color)
    }

    /// Returns the hovered slot's identity color only when that slot holds an app.
    /// Hovering an empty slot returns `nil` so its neutral placeholder color does
    /// not override the active profile tint, Studio theme glow, or idle glass state.
    internal static func hoveredGlowColor(for slot: HaloSlot?) -> IdentityColor? {
        slot?.app != nil ? slot?.identityColor : nil
    }

    @ViewBuilder
    var haloGlow: some View {
        let layout = ringLayout
        let activeHoveredColor = Self.hoveredGlowColor(for: hoveredSlot)
        let glowColor = Self.resolvedHaloGlowColor(
            hoveredSlotColor: activeHoveredColor,
            profileTint: state.profileTint,
            theme: state.artwork.theme
        )
        SoftMistHaloView(
            identityColor: glowColor,
            isHovering: activeHoveredColor != nil,
            isPresented: Self.shouldAnimateSoftMist(
                phase: state.phase,
                isGridMode: state.isGridMode,
                isPracticeMode: isPracticeMode,
                isWindowActive: controlActiveState != .inactive,
                isAnimationPaused: practice?.isAnimationPaused ?? false
            ),
            isDark: colorScheme == .dark,
            highContrast: isHighContrast,
            reduceMotion: reduceMotion,
            reduceTransparency: isReduceTransparency,
            haloDiameter: layout.discDiameter,
            totalDiameter: layout.totalDiameter
        )
    }

    // MARK: - Wheel background (liquid glass)

    /// Diameter of the unmasked High Contrast rim stroke: sits right on the
    /// visible disc rim (`visibleOuterRadius * 2`), outside every sector icon
    /// and digit-key hint on both single-ring and multi-ring layouts.
    internal static func highContrastRimDiameter(for layout: RadialRingLayout) -> CGFloat {
        layout.visibleOuterRadius * 2
    }

    var wheelBackground: some View {
        let layout = ringLayout
        let d = layout.discDiameter
        let activeHoveredColor = Self.hoveredGlowColor(for: hoveredSlot)
        let tint = activeHoveredColor?.swiftUIColor ?? .clear
        let isHovering = activeHoveredColor != nil
        // Liquid Glass already produces content-aware refraction; keep the
        // manual tint subtle there. On the legacy NSVisualEffectView path the
        // material is inert, so the manual tint is the only carrier of the
        // hovered identity colour and needs to be stronger.
        let hoverTintAlpha: Double = {
            if #available(macOS 26.0, *) { return 0.06 }
            return 0.14
        }()
        return ZStack {
            // 1a. Base glass. NSVisualEffectView under a convex depth gradient
            // on macOS 14/15; native Liquid Glass on macOS 26+.
            glassDisc(diameter: d)

            // 1b. Convex depth gradient: brighter near the top-left (simulated
            // light), dimmer at the far rim so the disc reads as a polished
            // glass pebble rather than a flat black coin. Theme-aware so light
            // mode keeps the lit-from-above cue without going washed-out.
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            chrome.depthHigh,
                            chrome.depthMid,
                            chrome.depthLow,
                        ],
                        center: UnitPoint(x: 0.42, y: 0.34),
                        startRadius: 0,
                        endRadius: d / 2
                    )
                )

            // 2. Content-aware tint. Glass picks up ~5% of the hovered
            // sector's identity colour, like a prism catching a light source.
            // Masked to the donut: the hub stays neutral so the selected
            // colour reads on the ring only, not on the deadzone lens.
            Circle()
                .fill(tint.opacity(isHovering ? hoverTintAlpha : 0))
                .blendMode(.plusLighter)
                .mask(
                    Circle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .clear, location: HaloUI.Geometry.deadzoneDiameter / d),
                                    .init(color: .black, location: HaloUI.Geometry.deadzoneDiameter / d),
                                    .init(color: .black, location: 1.0),
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: d / 2
                            )
                        )
                )
                .animation(
                    Animation.Halo.surface(reduceMotion: reduceMotion),
                    value: state.currentHoverSlot
                )
                .allowsHitTesting(false)

            // 3. Weight shadow at the bottom. The disc looks like it's resting
            // on something, the lower half catches less light. Kept subtle so
            // the soft-edge mask below can carry most of the rim falloff.
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.clear, chrome.weightShadow],
                        startPoint: UnitPoint(x: 0.5, y: 0.55),
                        endPoint: .bottom
                    )
                )
                .allowsHitTesting(false)

            // 4. Specular arc. The signature liquid-glass move: a narrow
            // bright sliver at 12 o'clock, soft blur, fading at the ends so
            // it doesn't read as a drawn stroke. (Was previously layer 5; the
            // explicit rim stroke between this and the weight gradient was
            // removed so the disc edge feathers out naturally.)
            SpecularArc(startAngleDegrees: -135, endAngleDegrees: -45)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0),
                            chrome.specularBright,
                            Color.white.opacity(0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                )
                .blur(radius: 0.35)
                .padding(1.2)
                .allowsHitTesting(false)

            if chrome.highContrast {
                Circle()
                    .fill(chrome.highContrastPlate)
                    .allowsHitTesting(false)
            }

            if layout.isMultiRing {
                ForEach(0..<(layout.rings.count - 1), id: \.self) { i in
                    let dividerRadius = (layout.rings[i].outerRadius + layout.rings[i + 1].innerRadius) / 2
                    Circle()
                        .strokeBorder(
                            chrome.ringDividerStroke,
                            lineWidth: chrome.highContrast ? 1.0 : 0.7
                        )
                        .frame(width: dividerRadius * 2, height: dividerRadius * 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: d, height: d)
        .compositingGroup()
        // Soft-edge mask: opaque from center to 80 % radius, then a linear
        // alpha falloff to the rim. Was 84 %; widened to 80 % so the
        // alpha gradient slope is gentler — the previous narrow band
        // rasterized into a visible "tire-tread" stair-step (most painful
        // on dark mode, where black weight-shadow stacked on a black
        // background highlighted every alpha step).
        //
        // Under Reduce Transparency (`!chrome.usesTranslucentBackdrop`), skip
        // the feathered transparency mask completely so desktop pixels never
        // leak through the outer rim; clip cleanly to the opaque disc circle.
        //
        // The matching `softEdgeStart` constant in `sectorView`'s mask
        // must stay in lockstep so sector strokes/glow fade out together
        // with the disc, not past it.
        .modifier(WheelDiscEdgeMask(diameter: d, usesSoftEdge: chrome.usesTranslucentBackdrop))
        // One unified soft drop. The previous double-shadow stack
        // (radius 32 + radius 8) compounded the rim alpha steps into a
        // visibly notched "tire" silhouette; one larger, slightly
        // weaker pass reads cleaner at every backdrop value.
        //
        // We deliberately do NOT wrap the disc in `.drawingGroup()` for
        // anti-aliasing on legacy systems — Apple's docs are explicit
        // that drawingGroup's offscreen buffer "won't include effects,
        // like vibrancy, that depend on the surrounding context to
        // render." On macOS 12/13 that breaks `NSVisualEffectView`'s
        // behind-window vibrancy and the disc renders as a solid
        // accent-tinted opaque puck (the user-reported red/yellow blob
        // bug on macOS 12). The widened soft-edge mask alone gives a
        // good-enough rim feathering without forfeiting vibrancy.
        .shadow(color: .black.opacity(0.34), radius: 28, x: 0, y: 14)
        .overlay {
            if !chrome.usesTranslucentBackdrop {
                Circle()
                    .strokeBorder(chrome.opaqueRimStroke, lineWidth: chrome.opaqueRimWidth)
                    .frame(width: d, height: d)
                    .allowsHitTesting(false)
            } else if chrome.highContrast {
                let rimDiameter = Self.highContrastRimDiameter(for: layout)
                Circle()
                    .strokeBorder(chrome.highContrastRim, lineWidth: 1.5)
                    .frame(width: rimDiameter, height: rimDiameter)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Base glass disc. Opaque adaptive circle under Reduce Transparency;
    /// Liquid Glass on macOS 26+, `NSVisualEffectView` (`.hudWindow` /
    /// `.behindWindow`) elsewhere. The wheel's signature finish — depth
    /// gradient, weight shadow, rim stroke, specular arc — is rendered on
    /// top in `wheelBackground`, regardless of OS.
    @ViewBuilder
    private func glassDisc(diameter d: CGFloat) -> some View {
        if !chrome.usesTranslucentBackdrop {
            Circle()
                .fill(chrome.opaqueDiscFill)
                .frame(width: d, height: d)
        } else if #available(macOS 26.0, *) {
            Circle()
                .fill(.clear)
                .glassEffect(in: Circle())
                .frame(width: d, height: d)
        } else {
            visualEffectDisc(diameter: d)
        }
    }

    private func visualEffectDisc(diameter d: CGFloat) -> some View {
        VisualEffectBackground(
            material: .hudWindow,
            blendingMode: isPracticeMode ? .withinWindow : .behindWindow,
            state: .active
        )
        .clipShape(Circle())
        .frame(width: d, height: d)
    }

    // MARK: - Center hub (recessed lens)

    var centerHub: some View {
        let d = HaloUI.Geometry.deadzoneDiameter
        return ZStack {
            // Recessed base. Darker than the outer glass so the hub reads as
            // a depression, not a raised button.
            Circle()
                .fill(chrome.hubFill)

            // Inner shadow at the top edge. Fakes the "looking down into a
            // hole" effect: a dark, blurred stroke whose gradient is opaque
            // at 12 o'clock and clear by 6 o'clock, bleeding inward via the
            // blur so the upper interior reads as recessed.
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [
                            chrome.hubInnerShadow,
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 3
                )
                .blur(radius: 2.6)
                .allowsHitTesting(false)

            // Lens rim. Hairline around the edge, brighter up top.
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            chrome.hubRimTop,
                            chrome.hubRimBottom,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )

            // (The mini lens specular at -120°/-60° used to live here. It
            // harmonised with the disc's hard rim stroke. Now that the disc
            // edge is a feathered alpha mask the lens specular reads as a
            // stray white sliver, so the lens rim's top-bright gradient
            // carries the "light from above" cue on its own.)

            centerHubIcon
                .allowsHitTesting(false)
        }
        .frame(width: d, height: d)
        .shadow(color: .black.opacity(0.42), radius: 6, x: 0, y: 3)
        .allowsHitTesting(false)
    }

    internal enum CenterHubPresentation: Equatable {
        case icon(bundleID: String)
        case monogram(letter: String, color: IdentityColor)
        case empty
    }

    internal static func centerHubPresentation(
        activeArc: ActiveArc?,
        slots: [HaloSlot],
        hoveredSlot: HaloSlot?,
        isHoveredIdentityHidden: Bool,
        summonOriginBundleID: String?,
        hasIcon: (String) -> Bool
    ) -> CenterHubPresentation {
        if let arc = activeArc {
            if hasIcon(arc.bundleID) {
                return .icon(bundleID: arc.bundleID)
            }
            let arcSlotColor = slots.first(where: { $0.id == arc.slotIndex && $0.app?.bundleID == arc.bundleID })?.identityColor
                ?? slots.first(where: { $0.app?.bundleID == arc.bundleID })?.identityColor
                ?? slots.first(where: { $0.id == arc.slotIndex })?.identityColor
                ?? IdentityConflictResolver.neutral
            return .monogram(
                letter: centerHubMonogramLetter(appName: arc.appName, fallback: arc.bundleID),
                color: arcSlotColor
            )
        }
        if let hovered = hoveredSlot,
           !isHoveredIdentityHidden,
           let previewed = hovered.app {
            if hasIcon(previewed.bundleID) {
                return .icon(bundleID: previewed.bundleID)
            }
            return .monogram(
                letter: centerHubMonogramLetter(appName: previewed.name, fallback: previewed.bundleID),
                color: hovered.identityColor
            )
        }
        if let originID = summonOriginBundleID, hasIcon(originID) {
            return .icon(bundleID: originID)
        }
        return .empty
    }

    private static func centerHubMonogramLetter(appName: String, fallback bundleID: String) -> String {
        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmedName.first {
            return String(first).uppercased()
        }
        let trimmedID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmedID.first {
            return String(first).uppercased()
        }
        return "?"
    }

    /// Resolves the highest-priority bundle ID that the center hub would like
    /// to display as an icon, used to warm cold icons asynchronously off-main.
    internal static func centerHubTargetBundleID(
        activeArc: ActiveArc?,
        hoveredSlot: HaloSlot?,
        isHoveredIdentityHidden: Bool,
        summonOriginBundleID: String?
    ) -> String? {
        if let arc = activeArc {
            return arc.bundleID
        }
        if let hovered = hoveredSlot,
           !isHoveredIdentityHidden,
           let previewed = hovered.app {
            return previewed.bundleID
        }
        return summonOriginBundleID
    }

    private var centerHubIcon: some View {
        let hovered = hoveredSlot
        let isHoveredHidden = hovered.map { isIdentityHidden(for: $0.id) } ?? false
        return CenterHubIconView(
            activeArc: state.activeArc,
            slots: state.slots,
            hoveredSlot: hovered,
            isHoveredIdentityHidden: isHoveredHidden,
            summonOriginBundleID: state.summonOriginBundleID,
            iconSide: HaloUI.Geometry.deadzoneDiameter * 0.62,
            chrome: chrome,
            reduceMotion: reduceMotion
        )
    }
}

private struct CenterHubIconView: View {
    let activeArc: ActiveArc?
    let slots: [HaloSlot]
    let hoveredSlot: HaloSlot?
    let isHoveredIdentityHidden: Bool
    let summonOriginBundleID: String?
    let iconSide: CGFloat
    let chrome: WheelChrome
    let reduceMotion: Bool

    @State private var loadedIcon: (bundleID: String, image: NSImage)?

    private func cachedOrLoadedIcon(for bundleID: String) -> NSImage? {
        if let cached = AppIconResolver.cachedIcon(for: bundleID) {
            return cached
        }
        if let loaded = loadedIcon, loaded.bundleID == bundleID {
            return loaded.image
        }
        return nil
    }

    private func resolveCenterHub() -> (presentation: RadialView.CenterHubPresentation, icon: NSImage?) {
        var resolvedIcon: NSImage?
        let presentation = RadialView.centerHubPresentation(
            activeArc: activeArc,
            slots: slots,
            hoveredSlot: hoveredSlot,
            isHoveredIdentityHidden: isHoveredIdentityHidden,
            summonOriginBundleID: summonOriginBundleID,
            hasIcon: { bundleID in
                if let image = cachedOrLoadedIcon(for: bundleID) {
                    resolvedIcon = image
                    return true
                }
                return false
            }
        )
        return (presentation, resolvedIcon)
    }

    private func centerHubMonogram(letter: String, color: IdentityColor, size: CGFloat) -> some View {
        let ink: Color = RadialView.monogramUsesLightInk(for: color)
            ? .white
            : .black
        return Circle()
            .fill(color.swiftUIColor)
            .overlay(
                Circle()
                    .strokeBorder(
                        ink.opacity(chrome.highContrast ? 0.55 : 0.18),
                        lineWidth: chrome.highContrast ? 1.25 : 0.75
                    )
            )
            .overlay {
                Text(letter)
                    .font(.system(size: round(size * 0.50), weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    var body: some View {
        let resolved = resolveCenterHub()
        let isHoverPreview = activeArc == nil && hoveredSlot?.app != nil && !isHoveredIdentityHidden
        let targetBundleID = RadialView.centerHubTargetBundleID(
            activeArc: activeArc,
            hoveredSlot: hoveredSlot,
            isHoveredIdentityHidden: isHoveredIdentityHidden,
            summonOriginBundleID: summonOriginBundleID
        )
        let coldBundleID: String? = {
            guard let targetBundleID else { return nil }
            return cachedOrLoadedIcon(for: targetBundleID) == nil ? targetBundleID : nil
        }()

        Group {
            switch resolved.presentation {
            case .icon(let bundleID):
                if let icon = resolved.icon {
                    if let arc = activeArc {
                        // Arc up: hub keeps the target app's icon visible so the user
                        // stays oriented while picking a chip. No "ACTIONS" subtitle —
                        // the arc itself signals "you're on layer 2".
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: iconSide, height: iconSide)
                            .id("arc-hub-\(arc.bundleID)")
                    } else if isHoverPreview {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: iconSide, height: iconSide)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                            .id(bundleID)
                    } else {
                        // Pre-summon frontmost app — "where you came from". We can't call
                        // `NSWorkspace.shared.frontmostApplication` here because Halo has
                        // already activated itself by the time Halo is rendering.
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: iconSide, height: iconSide)
                            .id(bundleID)
                    }
                }
            case .monogram(let letter, let color):
                if let arc = activeArc {
                    centerHubMonogram(letter: letter, color: color, size: iconSide)
                        .id("arc-hub-monogram-\(arc.bundleID)")
                } else if let previewed = hoveredSlot?.app, !isHoveredIdentityHidden {
                    centerHubMonogram(letter: letter, color: color, size: iconSide)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                        .id("hover-monogram-\(previewed.bundleID)")
                } else {
                    centerHubMonogram(letter: letter, color: color, size: iconSide)
                }
            case .empty:
                Image(systemName: "circle.dotted")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(chrome.hubFallback)
            }
        }
        .task(id: coldBundleID) {
            guard let targetID = coldBundleID else { return }
            if let warm = AppIconResolver.cachedIcon(for: targetID) {
                loadedIcon = (targetID, warm)
                return
            }
            let fetchTask = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                AppIconResolver.prefetchIcon(bundleID: targetID)
            }
            await withTaskCancellationHandler {
                await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            guard !Task.isCancelled else { return }
            if let resolved = AppIconResolver.cachedIcon(for: targetID) {
                loadedIcon = (targetID, resolved)
            }
        }
    }
}

private struct WheelDiscEdgeMask: ViewModifier {
    let diameter: CGFloat
    let usesSoftEdge: Bool

    func body(content: Content) -> some View {
        if usesSoftEdge {
            content.mask(
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black, location: HaloUI.Geometry.softEdgeStart),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: diameter / 2
                        )
                    )
            )
        } else {
            content.clipShape(Circle())
        }
    }
}

// MARK: - Theme-aware chrome palette

/// All the chrome colors the wheel mixes per layer — specular, depth
/// gradient, weight shadow, hub recess, sector strokes, hint glyphs, etc.
/// Picks one ramp for `colorScheme == .dark` and a softened inverted ramp
/// for light mode so the same compositional intent (lit-from-above glass
/// pebble with a recessed lens) reads correctly against either appearance.
public struct WheelChrome {
    public let isDark: Bool
    public let highContrast: Bool
    public let reduceTransparency: Bool

    public init(isDark: Bool, highContrast: Bool = false, reduceTransparency: Bool = false) {
        self.isDark = isDark
        self.highContrast = highContrast
        self.reduceTransparency = reduceTransparency
    }

    public var usesTranslucentBackdrop: Bool { !reduceTransparency }

    public var opaqueDiscFill: Color {
        isDark
            ? Color(.sRGB, red: 0.12, green: 0.13, blue: 0.16, opacity: 0.98)
            : Color(.sRGB, red: 0.95, green: 0.96, blue: 0.98, opacity: 0.98)
    }

    public var opaqueRimStroke: Color {
        if highContrast {
            return highContrastRim
        }
        return isDark ? .white.opacity(0.24) : .black.opacity(0.18)
    }

    public var opaqueRimWidth: CGFloat {
        highContrast ? 1.5 : 1.0
    }

    // High-contrast backing plate and outer rim (only applied when `highContrast` is true).
    var highContrastPlate: Color { isDark ? .black.opacity(0.62) : .white.opacity(0.76) }
    var highContrastRim:   Color { isDark ? .white.opacity(0.65) : .black.opacity(0.48) }
    var highContrastSectorStroke: Color { isDark ? .white.opacity(0.28) : .black.opacity(0.22) }

    // Disc depth ramp — radial gradient from upper-left bright to far-rim dim.
    var depthHigh: Color { isDark ? .white.opacity(0.09) : .white.opacity(0.65) }
    var depthMid:  Color { isDark ? .white.opacity(0.02) : .white.opacity(0.18) }
    var depthLow:  Color { isDark ? .black.opacity(0.22) : .black.opacity(0.06) }

    // Bottom weight shadow, picks up "gravity" on the disc.
    var weightShadow: Color { .black.opacity(isDark ? 0.10 : 0.05) }

    // Specular arc at the top.
    var specularBright: Color { isDark ? .white.opacity(0.88) : .white.opacity(0.92) }

    // Centre hub recess.
    var hubFill: Color {
        if reduceTransparency { return isDark ? .black.opacity(0.94) : .white.opacity(0.96) }
        if highContrast { return isDark ? .black.opacity(0.76) : .white.opacity(0.88) }
        return isDark ? .black.opacity(0.32) : .black.opacity(0.10)
    }
    var hubInnerShadow: Color { isDark ? .black.opacity(0.40) : .black.opacity(0.22) }
    var hubRimTop: Color {
        if reduceTransparency {
            if highContrast { return isDark ? .white.opacity(0.78) : .black.opacity(0.62) }
            return isDark ? .white.opacity(0.38) : .black.opacity(0.30)
        }
        if highContrast { return isDark ? .white.opacity(0.72) : .black.opacity(0.55) }
        return isDark ? .white.opacity(0.24) : .black.opacity(0.18)
    }
    var hubRimBottom: Color {
        if reduceTransparency {
            if highContrast { return isDark ? .white.opacity(0.44) : .black.opacity(0.36) }
            return isDark ? .white.opacity(0.16) : .black.opacity(0.12)
        }
        if highContrast { return isDark ? .white.opacity(0.36) : .black.opacity(0.28) }
        return isDark ? .white.opacity(0.06) : .black.opacity(0.04)
    }

    // Sector idle fill.
    var sectorIdleFill: Color {
        if highContrast { return isDark ? .white.opacity(0.06) : .black.opacity(0.05) }
        return isDark ? .white.opacity(0.015) : .black.opacity(0.012)
    }

    /// Foreground ink anchored to `isDark` rather than `Color.primary`, so
    /// dark-mode wheel hosts (including Presenter Mode labels, Onboarding,
    /// Practice, Studio, and off-screen renders on a light macOS appearance)
    /// never fall back to black text on a dark disc.
    private var ink: Color { isDark ? .white : .black }

    // Label chip text + its tight legibility shadow.
    var labelText:       Color { ink.opacity(isDark ? 0.96 : 0.90) }
    var labelTextShadow: Color { isDark ? .black.opacity(highContrast ? 0.85 : 0.55) : .white.opacity(0.85) }

    // Failed-to-open subtitle ink calibrated for WCAG-AA (>= 4.5:1) in
    // standard mode and WCAG-AAA (>= 7.0:1) in High Contrast mode against
    // the floating label chip backing across Light and Dark appearances.
    static func failedLabelTextRGB(isDark: Bool, highContrast: Bool) -> (r: Double, g: Double, b: Double) {
        switch (isDark, highContrast) {
        case (false, false): (0.72, 0.11, 0.11)
        case (false, true):  (0.56, 0.05, 0.05)
        case (true, false):  (1.00, 0.52, 0.48)
        case (true, true):   (1.00, 0.64, 0.60)
        }
    }

    var failedLabelTextRGB: (r: Double, g: Double, b: Double) {
        Self.failedLabelTextRGB(isDark: isDark, highContrast: highContrast)
    }

    var failedLabelText: Color {
        let rgb = failedLabelTextRGB
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1.0)
    }

    // Empty-slot dashed placeholder.
    var emptyMarkStroke: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.68 : (isDark ? 0.42 : 0.48))
        }
        return ink.opacity(highContrast ? 0.55 : (isDark ? 0.24 : 0.32))
    }
    var emptyMarkStrokeActive: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.92 : (isDark ? 0.64 : 0.68))
        }
        return ink.opacity(highContrast ? 0.85 : (isDark ? 0.42 : 0.50))
    }
    var emptyMarkText: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.84 : (isDark ? 0.62 : 0.64))
        }
        return ink.opacity(highContrast ? 0.72 : (isDark ? 0.42 : 0.45))
    }
    var emptyMarkTextActive: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.98 : (isDark ? 0.82 : 0.84))
        }
        return ink.opacity(highContrast ? 0.95 : (isDark ? 0.68 : 0.70))
    }

    // Outer-ring digit-key hint glyph.
    var keyHintIdle: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.96 : (isDark ? 0.72 : 0.68))
        }
        return ink.opacity(highContrast ? 0.92 : (isDark ? 0.52 : 0.48))
    }
    var keyHintActive: Color { ink }
    var keyHintEmphasizedStroke: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.58 : 0.38)
        }
        return ink.opacity(highContrast ? 0.45 : 0.22)
    }

    // Multi-ring divider & launchable (hollow) run-state ring.
    var ringDividerStroke: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.32 : 0.18)
        }
        return ink.opacity(highContrast ? 0.24 : 0.09)
    }
    var launchableDotStroke: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.94 : 0.80)
        }
        return ink.opacity(highContrast ? 0.82 : 0.50)
    }

    // Centre-hub idle fallback glyph (`circle.dotted`).
    var hubFallback: Color {
        if reduceTransparency {
            return ink.opacity(highContrast ? 0.86 : (isDark ? 0.68 : 0.70))
        }
        return ink.opacity(highContrast ? 0.75 : (isDark ? 0.48 : 0.50))
    }
}

extension IdentityColor {
    /// Converts a `#RRGGBB` Studio theme hex color into an OKLCH `IdentityColor`.
    static func fromStudioHex(_ hex: String) -> IdentityColor? {
        guard hex.utf8.count == 7, hex.first == "#" else { return nil }
        let digits = hex.dropFirst()
        guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let rgb = UInt32(digits, radix: 16)
        else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return IdentityColor.fromSRGB(r: r, g: g, b: b)
    }
}
