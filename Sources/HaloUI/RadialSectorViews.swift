import AppKit
import SwiftUI
import HaloCore

extension RadialView {
    // MARK: - Sector

    func sectorView(slot: HaloSlot) -> some View {
        let isHovered    = isHovered(slot.id)
        let isPreviewing = isPreviewing(slot.id)
        let isCommitting = isCommitting(slot.id)
        let isActive     = isHovered || isPreviewing
        let isFeedbackHit = practice?.feedbackTargetSlot == slot.id
        let isFeedbackWrong = practice?.feedbackWrongSlot == slot.id
        let isHiddenIdentity = isIdentityHidden(for: slot.id)
        let hasChromatic = slot.app != nil && slot.identityColor.chroma > 0

        let feedbackHitColor = Color(red: 0.20, green: 0.80, blue: 0.45)
        let feedbackWrongColor = Color(red: 0.95, green: 0.38, blue: 0.32)
        let accent: Color = {
            if isFeedbackHit { return feedbackHitColor }
            if isFeedbackWrong { return feedbackWrongColor }
            return slot.identityColor.swiftUIColor
        }()

        // Idle sectors: completely invisible on the live wheel. In Color
        // Memory blind mode, chromatic slots carry a gentle idle identity wash
        // so the user can read the wheel's hues without icons or labels.
        let idleFill = chrome.sectorIdleFill

        let innerFill: Color
        let outerFill: Color
        if isFeedbackHit {
            innerFill = feedbackHitColor.opacity(0.88)
            outerFill = feedbackHitColor.opacity(0.28)
        } else if isFeedbackWrong {
            innerFill = feedbackWrongColor.opacity(0.75)
            outerFill = feedbackWrongColor.opacity(0.22)
        } else if isPreviewing {
            innerFill = accent.opacity(0.88)
            outerFill = accent.opacity(0.16)
        } else if isHovered {
            innerFill = accent.opacity(0.70)
            outerFill = accent.opacity(0.10)
        } else if isHiddenIdentity && hasChromatic {
            innerFill = accent.opacity(0.50)
            outerFill = accent.opacity(0.16)
        } else {
            innerFill = idleFill
            outerFill = idleFill
        }

        let theme = state.artwork.theme
        let style = slot.app.flatMap { theme.petals[$0.bundleID] }
        let sector = StudioSector(index: slot.id, count: state.slotCount, theme: theme,
                                  length: style?.length ?? 1,
                                  iconRadius: HaloUI.Geometry.iconRadius * 2 / HaloUI.Geometry.haloDiameter)

        return ZStack {
            if !isHiddenIdentity && (theme.shape != .classic || style?.color != nil || state.artwork.texture != nil) {
                StudioSectorFill(sector: sector, artwork: state.artwork,
                                 color: Color(studioHex: style?.color ?? theme.color))
                    .frame(width: HaloUI.Geometry.haloDiameter, height: HaloUI.Geometry.haloDiameter)
                    .opacity(theme.shape == .glass ? 0.45 : 1)
                    .allowsHitTesting(false)
            }
            sector
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: innerFill, location: 0.0),
                            .init(color: innerFill, location: 0.15),
                            .init(color: outerFill, location: 0.55),
                            .init(color: outerFill, location: 1.0),
                        ],
                        center: .center,
                        startRadius: HaloUI.Geometry.deadzoneDiameter / 2,
                        endRadius: HaloUI.Geometry.haloDiameter / 2
                    )
                )
                // Inner glow on active sectors (and practice feedback sectors).
                .overlay {
                    sector
                        .stroke(accent.opacity(0.55), lineWidth: 6)
                        .blur(radius: 8)
                        .mask(sector)
                        .opacity((isActive || isFeedbackHit || isFeedbackWrong) ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .frame(
                    width: HaloUI.Geometry.haloDiameter,
                    height: HaloUI.Geometry.haloDiameter
                )
                // Same soft-edge mask the disc uses, so sector fill / stroke /
                // inner glow fade out in lockstep with the visible disc rim
                // instead of punching a hard wedge into the panel's halo area.
                // Stays in lockstep with `wheelBackground`'s mask via the
                // shared `softEdgeStart` constant.
                .mask(
                    Circle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black, location: HaloUI.Geometry.softEdgeStart),
                                    .init(color: .clear, location: 1.0),
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: HaloUI.Geometry.haloDiameter / 2
                            )
                        )
                )

            sectorContent(slot: slot, isActive: isActive, accent: accent, style: style)
                .allowsHitTesting(false)
        }
        // Motion ⑤ companion: the committed slot punches forward as the
        // wheel scales out, so the user's eye tracks the chosen app
        // rather than the dissolving disc. 1.18 is loud enough to
        // read at the 180ms dismiss duration without clipping the
        // chip label that was sitting next to it.
        .scaleEffect(isCommitting ? 1.18 : 1.0)
        // Hover transitions standardised at `snap` (100ms easeOut). The
        // earlier 140ms `echo` here ran longer than the 100ms used by
        // halo glow + key hint + the chipPop spring on isCommitting, so
        // the hovered slot read as "jumping" while the surrounding wash
        // had already finished. Aligning every hover-driven curve to a
        // single 100ms duration kills the cross-curve mismatch the user
        // perceived as a jolt when the cursor crossed into a slot from
        // the deadzone (post-summon) or from outside the wheel.
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isCommitting)
    }

    private func sectorContent(slot: HaloSlot, isActive: Bool, accent: Color, style: StudioTheme.Petal?) -> some View {
        let iconCenter = RadialGeometry.center(
            of: slot.id,
            sectorCount: state.slotCount,
            radius: HaloUI.Geometry.iconRadius
        )
        // Digit-key hint (1–9 0 − =) sits on the wheel's OUTER rim — a single
        // uniform ring of labels well past the icons. Anchored to
        // `visibleOuterRadius` (where the disc's soft-edge alpha starts
        // feathering) so the labels track the rim if the user resizes the
        // wheel. Floor at iconRadius + half icon + 10 protects against
        // pathological tuning (huge icons + small wheel) collapsing the label
        // ring into the icons.
        let rimRadius = HaloUI.Geometry.visibleOuterRadius - 10
        let hintFloor = HaloUI.Geometry.iconRadius
            + HaloUI.Geometry.iconSize / 2
            + 10
        let hintRadius = max(rimRadius, hintFloor)
        let hintCenter = RadialGeometry.center(
            of: slot.id,
            sectorCount: state.slotCount,
            radius: hintRadius
        )
        // Status dot sits on an INNER ring, hub-facing side of each icon.
        // Free of the icon's top-trailing corner so the digit hint, the
        // running-status indicator, and the icon itself never share a
        // visual quadrant. Floor at hub edge + 8 keeps the dot off the
        // central hub even with aggressive tuning.
        let innerRadius = HaloUI.Geometry.iconRadius
            - HaloUI.Geometry.iconSize / 2
            - 7
        let dotFloor = HaloUI.Geometry.deadzoneDiameter / 2 + 8
        let dotRadius = max(innerRadius, dotFloor)
        let dotCenter = RadialGeometry.center(
            of: slot.id,
            sectorCount: state.slotCount,
            radius: dotRadius
        )
        // Layer-1 digit hints disappear when the Action Arc is up. The
        // digit keys are remapped to commit arc chips while the arc is
        // active, so showing slot digits would be misleading; the hints
        // also visually clashed with the arc's anchor line in early builds.
        let showKeyHint = AppPreferences.shared.numberKeyCommit && state.activeArc == nil
        let glyph = Self.keyGlyph(forSlot: slot.id)
        let hiddenIdentity = isIdentityHidden(for: slot.id)
        let directionLabel = practice?.directionLabels[slot.id] ?? "\(slot.id + 1)"
        return ZStack {
            if hiddenIdentity {
                Text(verbatim: directionLabel)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(isActive ? chrome.keyHintActive : chrome.emptyMarkTextActive)
                    .scaleEffect(isActive ? 1.12 : 1.0)
                    .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
                    .frame(width: HaloUI.Geometry.iconSize,
                           height: HaloUI.Geometry.iconSize)
                    .offset(x: iconCenter.x, y: -iconCenter.y)
            } else {
                SlotContent(
                    slot: slot,
                    isActive: isActive,
                    accent: accent,
                    wheelHovered: state.currentHoverSlot != nil
                )
                    .frame(width: HaloUI.Geometry.iconSize,
                           height: HaloUI.Geometry.iconSize)
                    .background(StudioMount(mount: style?.mount ?? .none))
                    .scaleEffect(style?.iconScale ?? 1)
                    .offset(x: iconCenter.x, y: -iconCenter.y)

                if let dotColor = Self.statusDotColor(for: slot.runState) {
                    StatusDot(color: dotColor)
                        .offset(x: dotCenter.x, y: -dotCenter.y)
                }
            }

            if showKeyHint, let glyph {
                KeyHint(glyph: glyph, isActive: isActive, accent: accent)
                    .offset(x: hintCenter.x, y: -hintCenter.y)
            }
        }
    }

    @ViewBuilder
    func practicePulsingOverlay(slotIndex: Int) -> some View {
        PracticeGuidedPulse(
            index: slotIndex,
            sectorCount: state.slotCount,
            gapDegrees: state.slotCount > 1 ? HaloUI.Geometry.slotGapDegrees : 0
        )
        .frame(width: HaloUI.Geometry.haloDiameter, height: HaloUI.Geometry.haloDiameter)
        .mask(
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: HaloUI.Geometry.softEdgeStart),
                            .init(color: .clear, location: 1.0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: HaloUI.Geometry.haloDiameter / 2
                    )
                )
        )
        .allowsHitTesting(false)
    }

    /// Returns the dot tint for a slot's run-state, or `nil` for states that
    /// shouldn't render a dot (empty / launchable / launching).
    private static func statusDotColor(for runState: HaloSlot.RunState) -> Color? {
        switch runState {
        case .running: return Color(red: 0.11, green: 0.73, blue: 0.33)
        case .failed:  return Color(red: 1.00, green: 0.27, blue: 0.23)
        case .empty, .launchable, .launching: return nil
        }
    }

    /// Map slot index → printable key glyph the user can press to commit
    /// that slot. Mirrors the keyCode table in `InputMonitorCoordinator.handleKeyDown`
    /// (1–9, 0, `-`, `=`). Returns `nil` for slots beyond the 12-key range.
    private static func keyGlyph(forSlot index: Int) -> String? {
        let table = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "−", "="]
        return table.indices.contains(index) ? table[index] : nil
    }

    // MARK: - Label overlay & chip (glass capsule)

    @ViewBuilder
    var labelOverlay: some View {
        // Action Arc up → hide the slot label overlay entirely. The arc
        // chip ring (radius +110pt past the visible rim) sits in the
        // same orbital band as the label chips after we pulled labels
        // closer (+32pt past rim), so any neighbour-label-while-arc
        // still produced visible collisions. The hub already shows
        // the anchored app's icon while arc is up; identity context
        // doesn't go missing.
        if state.activeArc == nil,
           let slot = hoveredSlot,
           slot.app != nil,
           !isIdentityHidden(for: slot.id) {
            if #available(macOS 26.0, *) {
                GlassEffectContainer {
                    labelChip(for: slot)
                }
            } else {
                labelChip(for: slot)
            }
        }
    }

    private func labelChip(for slot: HaloSlot) -> some View {
        // Per-slot label radius. The chip is a horizontal capsule, so
        // slots at 3 / 9 o'clock would invade the wheel rim if we
        // centred them at the fixed `HaloUI.Geometry.labelRadius` —
        // the chip's INNER (rim-facing) edge is what we want to keep
        // at a fixed clearance, not the chip's centre. Projection of
        // chip half-extents onto the radial direction:
        //
        //     proj = halfWidth × |sin θ| + halfHeight × |cos θ|
        //
        // For θ=0 / 180 (top / bottom) the chip extends mostly
        // horizontally so only `halfHeight` projects radially → chip
        // stays close. For θ=90 / 270 (sides) `halfWidth` is the
        // projection → chip pushes outward by ~halfWidth to keep its
        // left/right edge clear of the wheel.
        let chipHalfW: CGFloat = 50   // typical chip width estimate
        let chipHalfH: CGFloat = 14
        let rimGap: CGFloat = 8
        let bearingRad = Double(slot.id) * 2 * .pi / Double(max(state.slotCount, 1))
        let proj = chipHalfW * CGFloat(abs(sin(bearingRad)))
            + chipHalfH * CGFloat(abs(cos(bearingRad)))
        let innerEdgeRadius = HaloUI.Geometry.haloDiameter / 2 + rimGap + proj
        let centerRadius = max(HaloUI.Geometry.labelRadius, innerEdgeRadius)
        let center = RadialGeometry.center(
            of: slot.id,
            sectorCount: state.slotCount,
            radius: centerRadius
        )
        return Text(slot.app?.name ?? "")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(chrome.labelText)
            .lineLimit(2)
            .minimumScaleFactor(0.82)
            .multilineTextAlignment(.center)
            .truncationMode(.tail)
            // Tight legibility shadow on the text glyphs themselves (not the
            // capsule). Glass vibrancy can desaturate the foreground; the
            // shadow restores contrast without darkening the chip background.
            // Flips to white in light mode so it still bumps glyphs off the
            // light chip backdrop.
            .shadow(color: chrome.labelTextShadow, radius: 1.5, x: 0, y: 0.5)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .modifier(GlassChipBackground(namespace: glassNamespace, slotID: slot.id))
            .shadow(color: .black.opacity(0.38), radius: 10, x: 0, y: 5)
            .frame(maxWidth: HaloUI.Geometry.labelMaxWidth)
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: center.x, y: -center.y)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .animation(Animation.Halo.echo(reduceMotion: reduceMotion), value: slot.id)
    }
}

// MARK: - Slot content (icon / empty mark / status)

private struct SlotContent: View {
    let slot: HaloSlot
    let isActive: Bool
    let accent: Color
    /// Cursor is over the wheel (any slot). Only used to gate the empty-
    /// slot dashed-border breathing animation, which would otherwise burn
    /// CPU for no reason while Halo sits idle on screen.
    let wheelHovered: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        iconCanvas
            .scaleEffect(isActive ? 1.08 : 1.0)
            .overlay {
                // Always laid out; opacity-driven so the stroke fades
                // in/out under the surrounding `.animation(value:isActive)`
                // instead of popping with the conditional view's identity.
                // The previous `if isActive { Stroke }` rendered as a
                // structural change SwiftUI couldn't smooth out, which
                // contributed to the "jolt" the user reported when the
                // cursor crossed into a slot.
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(accent, lineWidth: 1.4)
                    .opacity(isActive ? 1 : 0)
            }
            // Snap (100ms easeOut) — paces with the sector fill,
            // halo glow, and key-hint scale so all hover-driven
            // visuals settle in lockstep.
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(accessibilityLabel))
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var iconCanvas: some View {
        if let app = slot.app {
            if let icon = AppIconResolver.icon(for: app.bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(
                        width: HaloUI.Geometry.iconSize - 6,
                        height: HaloUI.Geometry.iconSize - 6
                    )
                    .opacity(iconOpacity)
                    .overlay {
                        if slot.runState == .launching {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .scaleEffect(0.85)
                        }
                    }
            } else {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(accent)
                    .overlay {
                        Text(app.name.prefix(1).uppercased())
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.black.opacity(0.78))
                    }
                    .frame(
                        width: HaloUI.Geometry.iconSize - 6,
                        height: HaloUI.Geometry.iconSize - 6
                    )
            }
        } else {
            // Match the on-screen size of real app icons (iconCanvas above
            // draws into `iconSize - 6`) so the dashed placeholder shares
            // the wheel's visual rhythm.
            EmptySlotMark(active: wheelHovered)
                .frame(width: HaloUI.Geometry.iconSize - 6,
                       height: HaloUI.Geometry.iconSize - 6)
        }
    }

    private var iconOpacity: Double {
        switch slot.runState {
        case .launchable, .launching: return 0.62
        case .failed:                 return 0.55
        default:                      return 1.0
        }
    }

    private var accessibilityLabel: String {
        if let app = slot.app { return "Switch to \(app.name)" }
        return "Empty slot — tap to pin an app"
    }
}

/// Radial key-press hint sitting on the wheel's outer rim — one uniform
/// ring of labels orbiting just inside the disc's feathered edge. Pure
/// typography (no chip, no border) so it blends with Halo's Liquid Glass
/// language and never competes with the green running-status dot at the
/// icon's top-trailing corner.
///
/// - Idle: quiet white at low opacity, no shadow. The rim glass is already
///   dark enough for white text to sit cleanly without legibility crutches.
/// - Active (hovering / previewing the slot): full white with a soft
///   accent-coloured glow, so the highlighted shortcut announces itself
///   from peripheral vision while the other eleven stay quiet.
private struct KeyHint: View {
    let glyph: String
    let isActive: Bool
    let accent: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let chrome = WheelChrome(isDark: colorScheme == .dark)
        return Text(glyph)
            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
            .tracking(0.3)
            .foregroundStyle(isActive ? chrome.keyHintActive : chrome.keyHintIdle)
            // Subtle accent halo on the active slot only. Idle digits stay
            // flat — the rim glass behind them is dark enough that any
            // shadow reads as crud instead of polish.
            .shadow(
                color: isActive ? accent.opacity(0.75) : .clear,
                radius: 5
            )
            .scaleEffect(isActive ? 1.18 : 1.0)
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
            .allowsHitTesting(false)
    }
}

private struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .overlay {
                Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.6)
            }
    }
}

private struct EmptySlotMark: View {
    /// True while the wheel is being hovered. The dashed-border / glyph
    /// breathing animation only runs in this state — when Halo is idle on
    /// screen the placeholder stays fully static, so we don't drive a
    /// `repeatForever` animation per empty slot for nothing.
    let active: Bool

    @State private var animating = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// macOS app icons follow a squircle with ~22 % corner radius. For our
    /// 42 pt drawn-icon footprint that's ~9 pt; rounding to 11 keeps it in
    /// step with the `RoundedRectangle(cornerRadius: 11)` fallback used by
    /// `iconCanvas` for apps whose icon failed to resolve.
    private let cornerRadius: CGFloat = 11

    var body: some View {
        let chrome = WheelChrome(isDark: colorScheme == .dark)
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    animating ? chrome.emptyMarkStrokeActive : chrome.emptyMarkStroke,
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            Text("+")
                .font(.system(size: 20, weight: .light, design: .rounded))
                .foregroundStyle(animating ? chrome.emptyMarkTextActive : chrome.emptyMarkText)
        }
        .onAppear { syncBreathing(to: active) }
        .compatOnChange(of: active) { syncBreathing(to: $0) }
    }

    private func syncBreathing(to shouldBreathe: Bool) {
        guard !reduceMotion else {
            // Reduce Motion: never animate. Show the brighter "active"
            // state while the wheel is hovered as a static cue.
            animating = shouldBreathe
            return
        }
        if shouldBreathe {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                animating = true
            }
        } else {
            // A short non-repeating ease-out lets the dashed border settle
            // back to idle without snapping mid-cycle.
            withAnimation(.easeOut(duration: 0.20)) {
                animating = false
            }
        }
    }
}

// MARK: - Practice guided pulse overlay

private struct PracticeGuidedPulse: View {
    let index: Int
    let sectorCount: Int
    let gapDegrees: Double
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sector = SectorShape(index: index, sectorCount: sectorCount, gapDegrees: gapDegrees)
        sector
            .stroke(Color.accentColor, lineWidth: 3)
            .shadow(color: Color.accentColor.opacity(0.8), radius: pulse ? 14 : 4)
            .opacity(reduceMotion ? 0.85 : (pulse ? 0.95 : 0.35))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .id(index)
    }
}

// MARK: - Glass chip background

/// Capsule background for the floating label chip. macOS 26+ uses
/// `glassEffect` + `glassEffectID` so the chip morphs between slots inside
/// the shared `GlassEffectContainer`. Older systems fall back to the manual
/// `VisualEffectBackground` + capsule rim composition.
private struct GlassChipBackground: ViewModifier {
    let namespace: Namespace.ID
    let slotID: Int

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: Capsule(style: .continuous))
                .glassEffectID("halo.label.\(slotID)", in: namespace)
        } else {
            legacyChip(content)
        }
    }

    @ViewBuilder
    private func legacyChip(_ content: Content) -> some View {
        let isDark = colorScheme == .dark
        // White-on-glass works in dark; in light a black tint reads better
        // since the chip is sampling a brighter underlying disc.
        let tintFill: Color = isDark ? .white.opacity(0.06) : .black.opacity(0.05)
        let rimTop:   Color = isDark ? .white.opacity(0.28) : .black.opacity(0.20)
        let rimBot:   Color = isDark ? .white.opacity(0.04) : .black.opacity(0.04)
        content.background {
            Capsule(style: .continuous)
                .fill(tintFill)
                .background(
                    VisualEffectBackground(
                        material: .hudWindow,
                        blendingMode: .behindWindow,
                        state: .active
                    )
                    .clipShape(Capsule(style: .continuous))
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [rimTop, rimBot],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.6
                        )
                }
        }
    }
}
