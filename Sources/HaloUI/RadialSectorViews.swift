import AppKit
import SwiftUI
import HaloCore

extension RadialView {
    /// Whether the sector overlay (hover tint, inner glow, High Contrast
    /// border, and Practice hit/miss wash) should be feathered by the disc's
    /// radial `softEdgeStart` mask.
    ///
    /// `.classic` and `.glass` sectors extend to the disc rim and fade out in
    /// lockstep with `wheelBackground`. Self-bounded silhouettes (`.leaf`,
    /// `.petal`, `.bubble`) reach past `softEdgeStart` (e.g. `0.88R` on
    /// single-ring botanicals), so leaving them unmasked prevents clipping
    /// active hover tint, inner glow, High Contrast borders, and Practice
    /// feedback overlays.
    internal static func usesSoftEdgeSectorMask(for shape: StudioTheme.Shape) -> Bool {
        shape == .classic || shape == .glass
    }

    /// Resolves the per-app `StudioTheme.Petal` override for `slot`, redacting
    /// it to `nil` while the slot's identity is hidden in Practice Color Memory
    /// mode so sector washes, hover outlines, and High Contrast strokes match
    /// `StudioBotanicalWheel`'s uniform `length = 1.0` blades without leaking
    /// per-app petal geometry.
    internal static func effectivePetalStyle(
        for slot: HaloSlot,
        in theme: StudioTheme,
        hideIdentity: Bool
    ) -> StudioTheme.Petal? {
        guard !hideIdentity else { return nil }
        return slot.app.flatMap { theme.petal(for: $0.bundleID) }
    }

    /// Whether `sectorView` should paint `StudioSectorFill` underneath the
    /// sector's hover/identity wash.
    ///
    /// - Botanical shapes (`.leaf`, `.petal`) are always rendered by
    ///   `StudioBotanicalWheel`.
    /// - While Practice Arena Color Memory hides slot identities, `.classic`
    ///   and `.glass` rely on `wheelBackground` while `.bubble` keeps its
    ///   uniform sanitized bubble surface (with `effectivePetalStyle == nil`
    ///   preventing per-app color/length leakage).
    /// - In normal mode, non-`.classic` shapes or slots with custom petal
    ///   colors or a theme texture paint `StudioSectorFill`.
    internal static func shouldPaintStudioSectorFill(
        shape: StudioTheme.Shape,
        isHiddenIdentity: Bool,
        hasCustomPetalColor: Bool,
        hasTexture: Bool
    ) -> Bool {
        guard !shape.isBotanical else { return false }
        if isHiddenIdentity {
            return shape == .bubble
        }
        return shape != .classic || hasCustomPetalColor || hasTexture
    }

    /// Opacity applied to `StudioSectorFill` inside `sectorView`.
    ///
    /// `.glass` uses `0.45` so the glass disc shines through. Under Practice
    /// Arena Color Memory mode, `.bubble` also softens to `0.45` (unless
    /// Reduce Transparency is enabled) so the per-slot identity hue wash reads
    /// clearly on top of the uniform bubble surface.
    internal static func studioSectorFillOpacity(
        shape: StudioTheme.Shape,
        isHiddenIdentity: Bool,
        reduceTransparency: Bool
    ) -> Double {
        if shape == .glass { return 0.45 }
        if isHiddenIdentity && shape == .bubble && !reduceTransparency {
            return 0.45
        }
        return 1.0
    }

    /// Construct the exact `StudioSector` silhouette used by `sectorView` for a
    /// Practice Arena Guided-mode pulse overlay, matching single-ring vs
    /// multi-ring radial fractions, Studio shape contour (`curve`/`shoulder`),
    /// and per-app `petal(for: bundleID)?.length`.
    internal static func practicePulseSector(
        for slotIndex: Int,
        layout: RadialRingLayout,
        theme: StudioTheme,
        slots: [HaloSlot]
    ) -> StudioSector {
        let style = slots.first(where: { $0.id == slotIndex })?.app.flatMap { theme.petal(for: $0.bundleID) }
        let length = style?.length ?? 1
        if let ring = layout.ring(forSlot: slotIndex) {
            return StudioSector(
                slot: slotIndex,
                ring: ring,
                layout: layout,
                theme: theme,
                length: length
            )
        }
        let radius = layout.discDiameter / 2
        let iconRadius = (radius.isFinite && radius > 0)
            ? Double(layout.rings.first?.iconRadius ?? HaloUI.Geometry.iconRadius) / Double(radius)
            : 0.60
        return StudioSector(
            index: slotIndex,
            count: max(1, layout.slotCount),
            theme: theme,
            length: length,
            iconRadius: iconRadius
        )
    }

    /// Active/feedback sector border highlight style across standard translucent
    /// glass (blurred inner glow) and Reduce Transparency (crisp unblurred inner
    /// border clipped to the sector silhouette).
    internal struct ActiveSectorHighlightStyle: Equatable, Sendable {
        let usesBlurredGlow: Bool
        let strokeOpacity: Double
        let strokeWidth: CGFloat
        let blurRadius: CGFloat
    }

    internal static func activeSectorHighlightStyle(
        showsInnerGlow: Bool,
        reduceTransparency: Bool,
        highContrast: Bool,
        isMultiRing: Bool
    ) -> ActiveSectorHighlightStyle {
        guard showsInnerGlow else {
            return ActiveSectorHighlightStyle(
                usesBlurredGlow: false,
                strokeOpacity: 0,
                strokeWidth: 0,
                blurRadius: 0
            )
        }
        if !reduceTransparency {
            return ActiveSectorHighlightStyle(
                usesBlurredGlow: true,
                strokeOpacity: 0.55,
                strokeWidth: isMultiRing ? 5 : 6,
                blurRadius: isMultiRing ? 6 : 8
            )
        }
        return ActiveSectorHighlightStyle(
            usesBlurredGlow: false,
            strokeOpacity: highContrast ? 0.95 : 0.85,
            strokeWidth: highContrast ? 2.0 : 1.5,
            blurRadius: 0
        )
    }

    /// Opacity of the active `KeyHint` accent glow shadow. Zeroed under Reduce
    /// Transparency so keycap digits remain crisp on the solid wheel disc.
    internal static func keyHintGlowOpacity(
        isActive: Bool,
        reduceTransparency: Bool
    ) -> Double {
        (isActive && !reduceTransparency) ? 0.75 : 0.0
    }

    /// Stroke width of the emphasized `KeyHint` badge border across Increase
    /// Contrast and Reduce Transparency modes.
    internal static func keyHintBorderWidth(
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> CGFloat {
        reduceTransparency
            ? (highContrast ? 1.1 : 1.0)
            : (highContrast ? 1.1 : 0.7)
    }

    /// Stroke contrast tokens for `StatusDot` across run states, Increase
    /// Contrast, and Reduce Transparency.
    internal struct StatusDotStrokeStyle: Equatable, Sendable {
        let strokeOpacity: Double
        let lineWidth: CGFloat
    }

    internal static func statusDotStrokeStyle(
        runState: HaloSlot.RunState,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> StatusDotStrokeStyle {
        switch runState {
        case .running:
            if reduceTransparency {
                return StatusDotStrokeStyle(
                    strokeOpacity: highContrast ? 0.92 : 0.82,
                    lineWidth: highContrast ? 1.1 : 0.9
                )
            }
            return StatusDotStrokeStyle(
                strokeOpacity: highContrast ? 0.85 : 0.55,
                lineWidth: highContrast ? 1.0 : 0.6
            )
        case .launchable:
            if reduceTransparency {
                return StatusDotStrokeStyle(
                    strokeOpacity: highContrast ? 0.94 : 0.80,
                    lineWidth: highContrast ? 1.6 : 1.4
                )
            }
            return StatusDotStrokeStyle(
                strokeOpacity: highContrast ? 0.82 : 0.50,
                lineWidth: highContrast ? 1.6 : 1.2
            )
        case .failed:
            if reduceTransparency {
                return StatusDotStrokeStyle(
                    strokeOpacity: highContrast ? 0.95 : 0.85,
                    lineWidth: highContrast ? 1.1 : 0.95
                )
            }
            return StatusDotStrokeStyle(
                strokeOpacity: highContrast ? 0.90 : 0.65,
                lineWidth: 0.8
            )
        case .empty, .launching:
            return StatusDotStrokeStyle(strokeOpacity: 0, lineWidth: 0)
        }
    }

    // MARK: - Sector

    func sectorView(slot: HaloSlot, layout: RadialRingLayout) -> some View {
        let isHovered    = isHovered(slot.id)
        let isPreviewing = isPreviewing(slot.id)
        let isCommitting = isCommitting(slot.id)
        let isActive     = isHovered || isPreviewing
        let isFeedbackHit = practice?.feedbackTargetSlot == slot.id
        let isFeedbackWrong = practice?.feedbackWrongSlot == slot.id
        let showsInnerGlow = isActive || isFeedbackHit || isFeedbackWrong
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
        let style = Self.effectivePetalStyle(for: slot, in: theme, hideIdentity: isHiddenIdentity)
        let paintSlot = Self.shouldPaintStudioSectorFill(
            shape: theme.shape,
            isHiddenIdentity: isHiddenIdentity,
            hasCustomPetalColor: style?.color != nil,
            hasTexture: state.artwork.texture != nil
        )
        let fillOpacity = Self.studioSectorFillOpacity(
            shape: theme.shape,
            isHiddenIdentity: isHiddenIdentity,
            reduceTransparency: isReduceTransparency
        )
        let highlightStyle = Self.activeSectorHighlightStyle(
            showsInnerGlow: showsInnerGlow,
            reduceTransparency: isReduceTransparency,
            highContrast: isHighContrast,
            isMultiRing: layout.isMultiRing
        )

        return ZStack {
            if layout.isMultiRing, let ring = layout.ring(forSlot: slot.id) {
                let discRadius = layout.discDiameter / 2
                let sector = StudioSector(slot: slot.id, ring: ring, layout: layout,
                                          theme: theme, length: style?.length ?? 1)
                if paintSlot {
                    StudioSectorFill(
                        sector: sector,
                        artwork: state.artwork,
                        color: Color(studioHex: style?.color ?? theme.color),
                        discDiameter: layout.discDiameter,
                        innerRadius: ring.innerRadius,
                        outerRadius: ring.outerRadius,
                        reduceTransparency: isReduceTransparency
                    )
                    .frame(width: layout.discDiameter, height: layout.discDiameter)
                    .opacity(fillOpacity)
                    .allowsHitTesting(false)
                }
                sector
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: innerFill, location: 0.0),
                                .init(color: innerFill, location: 0.18),
                                .init(color: outerFill, location: 0.65),
                                .init(color: outerFill, location: 1.0),
                            ],
                            center: .center,
                            startRadius: ring.innerRadius,
                            endRadius: ring.outerRadius
                        )
                    )
                    .overlay {
                        if highlightStyle.strokeOpacity > 0 {
                            if highlightStyle.usesBlurredGlow {
                                sector
                                    .stroke(accent.opacity(highlightStyle.strokeOpacity), lineWidth: highlightStyle.strokeWidth)
                                    .blur(radius: highlightStyle.blurRadius)
                                    .mask(sector)
                                    .allowsHitTesting(false)
                            } else {
                                // StudioSector is a Shape (not InsettableShape): centering
                                // a 2× stroke on the boundary and masking to `sector` clips
                                // the outer half, yielding an exact crisp `strokeWidth`
                                // inner border with zero blur.
                                sector
                                    .stroke(accent.opacity(highlightStyle.strokeOpacity), lineWidth: highlightStyle.strokeWidth * 2)
                                    .mask(sector)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay {
                        if isHighContrast {
                            sector
                                .stroke(chrome.highContrastSectorStroke, lineWidth: 0.9)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(
                        width: layout.discDiameter,
                        height: layout.discDiameter
                    )
                    .mask {
                        if !isReduceTransparency && Self.usesSoftEdgeSectorMask(for: theme.shape) {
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
                                        endRadius: discRadius
                                    )
                                )
                        } else {
                            Rectangle()
                        }
                    }
            } else {
                let sector = StudioSector(
                    index: slot.id,
                    count: state.slotCount,
                    theme: theme,
                    length: style?.length ?? 1,
                    iconRadius: HaloUI.Geometry.iconRadius * 2 / HaloUI.Geometry.haloDiameter
                )
                if paintSlot {
                    StudioSectorFill(
                        sector: sector,
                        artwork: state.artwork,
                        color: Color(studioHex: style?.color ?? theme.color),
                        reduceTransparency: isReduceTransparency
                    )
                        .frame(width: HaloUI.Geometry.haloDiameter, height: HaloUI.Geometry.haloDiameter)
                        .opacity(fillOpacity)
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
                    // Inner glow on active sectors (and practice feedback sectors),
                    // or a crisp unblurred inner border under Reduce Transparency.
                    .overlay {
                        if highlightStyle.strokeOpacity > 0 {
                            if highlightStyle.usesBlurredGlow {
                                sector
                                    .stroke(accent.opacity(highlightStyle.strokeOpacity), lineWidth: highlightStyle.strokeWidth)
                                    .blur(radius: highlightStyle.blurRadius)
                                    .mask(sector)
                                    .allowsHitTesting(false)
                            } else {
                                sector
                                    .stroke(accent.opacity(highlightStyle.strokeOpacity), lineWidth: highlightStyle.strokeWidth * 2)
                                    .mask(sector)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay {
                        if isHighContrast {
                            sector
                                .stroke(chrome.highContrastSectorStroke, lineWidth: 0.9)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(
                        width: HaloUI.Geometry.haloDiameter,
                        height: HaloUI.Geometry.haloDiameter
                    )
                    // Soft-edge mask matching `wheelBackground` for `.classic`
                    // and `.glass` so sector fill / stroke / inner glow fade
                    // out in lockstep with the visible disc rim instead of
                    // punching a hard wedge into the panel's halo area.
                    // Self-bounded silhouettes (`.leaf`, `.petal`, `.bubble`)
                    // stay unclipped so outer hover tint, inner glow, High
                    // Contrast borders, and Practice overlays reach their tips.
                    .mask {
                        if !isReduceTransparency && Self.usesSoftEdgeSectorMask(for: theme.shape) {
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
                        } else {
                            Rectangle()
                        }
                    }
            }

            sectorContent(slot: slot, isActive: isActive, accent: accent, style: style, layout: layout)
                .allowsHitTesting(false)
        }
        // Motion ⑤ companion: the committed slot punches forward as the
        // wheel scales out, so the user's eye tracks the chosen app
        // rather than the dissolving disc. 1.18 is loud enough to
        // read at the 180ms dismiss duration without clipping the
        // chip label that was sitting next to it.
        .scaleEffect(isCommitting && !reduceMotion ? 1.18 : 1.0)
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
        .animation(Animation.Halo.gridReflow(reduceMotion: reduceMotion), value: state.slotCount)
    }

    private func sectorContent(
        slot: HaloSlot,
        isActive: Bool,
        accent: Color,
        style: StudioTheme.Petal?,
        layout: RadialRingLayout
    ) -> some View {
        let ring = layout.ring(forSlot: slot.id)
        let localIndex = layout.localIndex(forSlot: slot.id) ?? slot.id
        let ringSectorCount = ring?.count ?? state.slotCount
        let effectiveIconRadius = ring?.iconRadius ?? HaloUI.Geometry.iconRadius
        let effectiveIconSize = ring?.iconSize ?? HaloUI.Geometry.iconSize

        let iconCenter = RadialGeometry.center(
            of: localIndex,
            sectorCount: ringSectorCount,
            radius: effectiveIconRadius
        )

        // Digit-key hint (1–9 0 − =) sits on the wheel's OUTER rim in
        // single-ring wheels — anchored to `visibleOuterRadius` with a floor
        // past the icon radius. Multi-ring wheels delegate to
        // `RadialView.keyHintPlacement` so compact badges stay inside their
        // concentric band and shift onto the clockwise outer shoulder whenever
        // the radial midline would overlap the drawn icon box.
        let rimRadius = HaloUI.Geometry.visibleOuterRadius - 10
        let hintFloor = HaloUI.Geometry.iconRadius
            + HaloUI.Geometry.iconSize / 2
            + 10
        let hintPlacement = Self.keyHintPlacement(
            forSlot: slot.id,
            layout: layout,
            center: .zero,
            highContrast: isHighContrast,
            singleRingRimRadius: rimRadius,
            singleRingHintFloor: hintFloor
        )
        let hintCenter = hintPlacement.center

        let dotRadius: CGFloat
        if layout.isMultiRing, let ring {
            let preferredDot = effectiveIconRadius - effectiveIconSize / 2 - 5
            dotRadius = max(ring.innerRadius + 5, preferredDot)
        } else {
            // Status dot sits on an INNER ring, hub-facing side of each icon.
            // Free of the icon's top-trailing corner so the digit hint, the
            // running-status indicator, and the icon itself never share a
            // visual quadrant. Floor at hub edge + 8 keeps the dot off the
            // central hub even with aggressive tuning.
            let innerRadius = HaloUI.Geometry.iconRadius
                - HaloUI.Geometry.iconSize / 2
                - 7
            let dotFloor = HaloUI.Geometry.deadzoneDiameter / 2 + 8
            dotRadius = max(innerRadius, dotFloor)
        }
        let dotCenter = RadialGeometry.center(
            of: localIndex,
            sectorCount: ringSectorCount,
            radius: dotRadius
        )
        // Layer-1 digit hints disappear when the Action Arc is up. The
        // digit keys are remapped to commit arc chips while the arc is
        // active, so showing slot digits would be misleading; the hints
        // also visually clashed with the arc's anchor line in early builds.
        let showKeyHint = prefs.numberKeyCommit && state.activeArc == nil
        let glyph = Self.keyGlyph(forSlot: slot.id)
        let hiddenIdentity = isIdentityHidden(for: slot.id)
        let directionLabel = practice?.directionLabels[slot.id] ?? "\(slot.id + 1)"
        let compactDot = effectiveIconSize < 38
        let slotActivate: (() -> Void)? = (practice == nil || practice?.interactive == true)
            ? { [state] in
                RadialView.handleSlotActivate(slotID: slot.id, on: state)
            }
            : nil
        return ZStack {
            if hiddenIdentity {
                let slotTitle = String(
                    format: NSLocalizedString("Slot %d", comment: "Color Memory blind slot VoiceOver label"),
                    slot.id + 1
                )
                let hiddenSlotLabel = directionLabel == "\(slot.id + 1)"
                    ? slotTitle
                    : "\(slotTitle), \(directionLabel)"
                Text(verbatim: directionLabel)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(isActive ? chrome.keyHintActive : chrome.emptyMarkTextActive)
                    .scaleEffect(isActive && !reduceMotion ? 1.12 : 1.0)
                    .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
                    .frame(width: effectiveIconSize,
                           height: effectiveIconSize)
                    .offset(x: iconCenter.x, y: -iconCenter.y)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: hiddenSlotLabel))
                    .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
                    .modifier(OptionalAccessibilityActivate(action: slotActivate))
            } else {
                let resolvedSlotSource = Self.effectiveSlotSource(practice: practice, fallback: prefs.slotSource)
                let showsPin = Self.showsPinIndicator(for: slot, slotSource: resolvedSlotSource)
                let theme = state.artwork.theme
                let isLightClassicSurface = !chrome.isDark
                    && theme.shape == .classic
                    && style?.color == nil
                    && state.artwork.texture == nil
                SlotContent(
                    slot: slot,
                    isActive: isActive,
                    accent: accent,
                    wheelHovered: state.currentHoverSlot != nil,
                    iconSize: effectiveIconSize,
                    highContrast: isHighContrast,
                    reduceTransparency: isReduceTransparency,
                    showsPin: showsPin,
                    slotSource: resolvedSlotSource,
                    isPracticeMode: practice != nil,
                    isAnimationPaused: practice?.isAnimationPaused ?? false,
                    onActivate: slotActivate
                )
                    .frame(width: effectiveIconSize,
                           height: effectiveIconSize)
                    .background(
                        StudioMount(
                            mount: style?.mount ?? .none,
                            iconSize: effectiveIconSize,
                            isLightClassicSurface: isLightClassicSurface,
                            highContrast: isHighContrast,
                            reduceTransparency: isReduceTransparency
                        )
                    )
                    .scaleEffect(style?.iconScale ?? 1)
                    .offset(x: iconCenter.x, y: -iconCenter.y)

                if slot.runState != .empty && slot.runState != .launching {
                    StatusDot(
                        runState: slot.runState,
                        highContrast: isHighContrast,
                        compact: compactDot,
                        reduceTransparency: isReduceTransparency
                    )
                    .offset(x: dotCenter.x, y: -dotCenter.y)
                }
            }

            if showKeyHint, let glyph {
                KeyHint(
                    glyph: glyph,
                    isActive: isActive,
                    accent: accent,
                    large: prefs.effectiveLargeSlotNumbers && !layout.isMultiRing,
                    highContrast: isHighContrast,
                    compact: hintPlacement.compactBadge,
                    reduceTransparency: isReduceTransparency
                )
                .offset(x: hintCenter.x, y: -hintCenter.y)
            }
        }
    }

    @ViewBuilder
    func practicePulsingOverlay(slotIndex: Int, layout: RadialRingLayout) -> some View {
        let theme = state.artwork.theme
        let sector = Self.practicePulseSector(
            for: slotIndex,
            layout: layout,
            theme: theme,
            slots: state.slots
        )
        let pulse = PracticeGuidedPulse(
            sector: sector,
            isAnimationPaused: practice?.isAnimationPaused ?? false,
            reduceTransparency: isReduceTransparency
        )
            .id("\(slotIndex)-\(reduceMotion)")
            .frame(width: layout.discDiameter, height: layout.discDiameter)
        if !isReduceTransparency && Self.usesSoftEdgeSectorMask(for: theme.shape) {
            pulse
                .mask {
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
                                endRadius: layout.discDiameter / 2
                            )
                        )
                }
                .allowsHitTesting(false)
        } else {
            pulse
                .allowsHitTesting(false)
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
    func labelOverlay(layout: RadialRingLayout, canvasDiameter: CGFloat) -> some View {
        // Action Arc up → hide the slot label overlay entirely.
        // Multi-ring wheels (13–36 slots) keep the hover-only label: 20+
        // always-on labels would pile up on the rim and hit ProfileTabBar.
        // Spatial Memory Mode (outside Presenter Mode) also keeps labels
        // hover-only so the resting wheel reads as direction + colour + icon.
        if state.activeArc == nil {
            let showCompactLabels = !layout.isMultiRing && Self.shouldShowCompactSlotLabels(
                alwaysShow: prefs.alwaysShowSlotLabels,
                presenterMode: prefs.presenterModeEnabled,
                activeProfileSpatialMemory: prefs.activeProfile.isSpatialMemoryActive,
                practiceOverlay: practice
            )
            ZStack {
                if showCompactLabels {
                    ForEach(state.slots) { slot in
                        if slot.app != nil, !isIdentityHidden(for: slot.id), hoveredSlot?.id != slot.id {
                            compactSlotLabel(for: slot, layout: layout, canvasDiameter: canvasDiameter)
                        }
                    }
                }
                hoveredLabelChipContainer(layout: layout, canvasDiameter: canvasDiameter)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Keeps `GlassEffectContainer` stably mounted on macOS 26+ while the
    /// pointer sweeps across the deadzone or empty slots so hovered label
    /// chips morph smoothly between slots via `glassEffectID`. Skips the
    /// glass container when Reduce Transparency is active.
    @ViewBuilder
    private func hoveredLabelChipContainer(layout: RadialRingLayout, canvasDiameter: CGFloat) -> some View {
        if !isReduceTransparency, #available(macOS 26.0, *) {
            GlassEffectContainer {
                if let slot = hoveredSlot,
                   slot.app != nil,
                   !isIdentityHidden(for: slot.id) {
                    labelChip(for: slot, layout: layout, canvasDiameter: canvasDiameter)
                }
            }
        } else if let slot = hoveredSlot,
                  slot.app != nil,
                  !isIdentityHidden(for: slot.id) {
            labelChip(for: slot, layout: layout, canvasDiameter: canvasDiameter)
        }
    }

    /// Pure label-chip center placement in math coordinates (wheel-center
    /// origin, y-up).
    ///
    /// - Single-ring (`!layout.isMultiRing`) preserves exact legacy placement
    ///   anchored to `layout.discDiameter / 2` and `singleRingLabelRadius`.
    /// - Multi-ring (`layout.isMultiRing`) anchors outside
    ///   `max(layout.visibleOuterRadius + 4, layout.visibleOuterRadius * 1.02)`
    ///   instead of the padded `discDiameter / 2` soft-edge dead-band, so
    ///   12/6 o'clock chips clear `ProfileTabBar` and 3/9 o'clock chips stay
    ///   well inside the canvas horizontal boundary while every slot clears
    ///   botanical 1.02 petal tips, High Contrast outer ring strokes, and
    ///   outer key hints.
    internal static func labelCenter(
        forSlot slotID: Int,
        chipHalfW: CGFloat,
        chipHalfH: CGFloat,
        rimGap: CGFloat,
        layout: RadialRingLayout,
        singleRingLabelRadius: CGFloat
    ) -> CGPoint {
        let safeChipHalfW: CGFloat = (chipHalfW.isFinite && chipHalfW > 0) ? chipHalfW : 0
        let safeChipHalfH: CGFloat = (chipHalfH.isFinite && chipHalfH > 0) ? chipHalfH : 0
        let safeRimGap: CGFloat = (rimGap.isFinite && rimGap > 0) ? rimGap : 0
        let safeSingleRingLabelRadius: CGFloat = (singleRingLabelRadius.isFinite && singleRingLabelRadius > 0)
            ? singleRingLabelRadius
            : 0

        let rawAngle = layout.bearingRadians(forSlot: slotID)
        let angle = rawAngle.isFinite ? rawAngle : .pi / 2
        let bearingRad = .pi / 2 - angle
        let proj = safeChipHalfW * CGFloat(abs(sin(bearingRad)))
            + safeChipHalfH * CGFloat(abs(cos(bearingRad)))

        let centerRadius: CGFloat
        if layout.isMultiRing {
            let safeVisibleOuter: CGFloat = (layout.visibleOuterRadius.isFinite && layout.visibleOuterRadius > 0)
                ? layout.visibleOuterRadius
                : 0
            let anchorRadius = max(safeVisibleOuter + 4, safeVisibleOuter * 1.02)
            let innerEdgeRadius = anchorRadius + safeRimGap + proj
            let minLabelRadius = anchorRadius + safeRimGap + safeChipHalfH
            let rawCenterRadius = max(minLabelRadius, innerEdgeRadius)
            let safeTotalHalf: CGFloat = (layout.totalDiameter.isFinite && layout.totalDiameter > 0)
                ? layout.totalDiameter / 2
                : 0
            let maxCenterRadius = max(minLabelRadius, safeTotalHalf - safeChipHalfH - 4)
            let clamped = min(rawCenterRadius, maxCenterRadius)
            centerRadius = clamped.isFinite ? clamped : (minLabelRadius.isFinite ? minLabelRadius : 0)
        } else {
            let safeDiscHalf: CGFloat = (layout.discDiameter.isFinite && layout.discDiameter > 0)
                ? layout.discDiameter / 2
                : 0
            let innerEdgeRadius = safeDiscHalf + safeRimGap + proj
            let rawCenterRadius = max(safeSingleRingLabelRadius, innerEdgeRadius)
            centerRadius = rawCenterRadius.isFinite ? rawCenterRadius : safeSingleRingLabelRadius
        }

        let x = CGFloat(cos(angle)) * centerRadius
        let y = CGFloat(sin(angle)) * centerRadius
        return CGPoint(
            x: x.isFinite ? x : 0,
            y: y.isFinite ? y : 0
        )
    }

    /// Pure horizontal width and dual-axis screen-edge clamping for floating
    /// wheel labels (`labelChip` and `compactSlotLabel`).
    ///
    /// - Caps `maxWidth` symmetrically from `center.x` to the panel canvas
    ///   edge (`2 * (canvasHalf - abs(center.x) - edgeMargin)`), keeping 12/6
    ///   o'clock at full `baseMaxWidth` while shrinking 3/9 o'clock smoothly
    ///   so pills, borders, and shadows never clip against the `NSPanel`.
    /// - When `visibleBounds` is non-nil (panel overhanging a screen edge),
    ///   shifts `center.x` inward within `[leftBound, rightBound]` (relaxing the
    ///   unshifted symmetric canvas cap back up to `min(baseMaxWidth, max(minWidth, visibleSpan))`
    ///   when a label is horizontally clipped by a screen edge) and shifts
    ///   `center.y` (math y-up) inward within `[bottomBound, topBound]` inset
    ///   by `chipHalfHeight` so top/bottom/corner edge labels stay on-screen.
    /// - When `hasVisibleProfileStrip` is `true`, additionally reserves the
    ///   vertical band occupied by `ProfileTabBar` (top by default, or bottom
    ///   when `edgeAnchor == .top`) plus `profileStripGap`, preventing 12/6
    ///   o'clock floating labels from overlapping the profile strip even when
    ///   `visibleBounds` is `nil`.
    /// - When `visibleBounds` is `nil` and `hasVisibleProfileStrip` is `false`,
    ///   returns `center` untouched.
    internal static func clampedLabelLayout(
        center: CGPoint,
        canvasHalf: CGFloat,
        visibleBounds: CGRect?,
        baseMaxWidth: CGFloat,
        minWidth: CGFloat = 88,
        edgeMargin: CGFloat = 8,
        chipHalfHeight: CGFloat = 14,
        hasVisibleProfileStrip: Bool = false,
        edgeAnchor: SummonEdgeAnchor = .none,
        profileStripGap: CGFloat = 6,
        profileStripHeight: CGFloat = 36
    ) -> (center: CGPoint, maxWidth: CGFloat) {
        let safeCenter = CGPoint(
            x: center.x.isFinite ? center.x : 0,
            y: center.y.isFinite ? center.y : 0
        )
        let safeCanvasHalf: CGFloat = (canvasHalf.isFinite && canvasHalf > 0) ? canvasHalf : 0
        let safeBaseMaxWidth: CGFloat = (baseMaxWidth.isFinite && baseMaxWidth > 0) ? baseMaxWidth : 0
        let rawMinWidth: CGFloat = (minWidth.isFinite && minWidth > 0) ? minWidth : 0
        let safeMinWidth = min(safeBaseMaxWidth, rawMinWidth)
        let safeMargin: CGFloat = (edgeMargin.isFinite && edgeMargin > 0) ? edgeMargin : 0
        let safeChipHalfH: CGFloat = (chipHalfHeight.isFinite && chipHalfHeight > 0) ? chipHalfHeight : 0
        let safeStripGap: CGFloat = (profileStripGap.isFinite && profileStripGap >= 0) ? profileStripGap : 6
        let safeStripHeight: CGFloat = (profileStripHeight.isFinite && profileStripHeight > 0) ? profileStripHeight : 36

        let halfAvailable = safeCanvasHalf - abs(safeCenter.x) - safeMargin
        let canvasAvailable: CGFloat
        if halfAvailable.isFinite, halfAvailable > 0 {
            let doubled = halfAvailable * 2
            canvasAvailable = doubled.isFinite ? doubled : safeBaseMaxWidth
        } else {
            canvasAvailable = 0
        }
        var effectiveMaxWidth = max(safeMinWidth, min(safeBaseMaxWidth, canvasAvailable))
        var clampedX = safeCenter.x
        var clampedY = safeCenter.y

        let validVisibleBounds: CGRect? = {
            guard let visibleBounds,
                  !visibleBounds.isNull,
                  !visibleBounds.isInfinite,
                  visibleBounds.origin.x.isFinite,
                  visibleBounds.origin.y.isFinite,
                  visibleBounds.size.width.isFinite,
                  visibleBounds.size.height.isFinite,
                  visibleBounds.minX.isFinite,
                  visibleBounds.maxX.isFinite,
                  visibleBounds.minY.isFinite,
                  visibleBounds.maxY.isFinite,
                  visibleBounds.size.width > 0,
                  visibleBounds.size.height > 0 else {
                return nil
            }
            return visibleBounds
        }()

        var shouldClampY = false
        var bottomBound: CGFloat = 0
        var topBound: CGFloat = 0

        if let vb = validVisibleBounds {
            let leftBound = max(-safeCanvasHalf, vb.minX) + safeMargin
            let rightBound = min(safeCanvasHalf, vb.maxX) - safeMargin
            if leftBound.isFinite, rightBound.isFinite, rightBound > leftBound {
                let visibleSpan = rightBound - leftBound
                if visibleSpan.isFinite {
                    let currentHalfWidth = effectiveMaxWidth / 2
                    let clipEpsilon: CGFloat = 1e-6
                    let isHorizontallyClipped =
                        (safeCenter.x - currentHalfWidth) < (leftBound - clipEpsilon)
                        || (safeCenter.x + currentHalfWidth) > (rightBound + clipEpsilon)
                    if isHorizontallyClipped {
                        effectiveMaxWidth = min(safeBaseMaxWidth, max(safeMinWidth, visibleSpan))
                    } else {
                        effectiveMaxWidth = min(effectiveMaxWidth, max(safeMinWidth, visibleSpan))
                    }
                    if visibleSpan >= effectiveMaxWidth {
                        let halfWidth = effectiveMaxWidth / 2
                        clampedX = min(max(safeCenter.x, leftBound + halfWidth), rightBound - halfWidth)
                    } else {
                        clampedX = (leftBound + rightBound) / 2
                    }
                }
            }

            // Convert SwiftUI center-origin y-down visibleBounds into math y-up.
            let visibleTopY = -vb.minY
            let visibleBottomY = -vb.maxY
            bottomBound = max(-safeCanvasHalf, visibleBottomY) + safeMargin
            topBound = min(safeCanvasHalf, visibleTopY) - safeMargin
            shouldClampY = true
        } else if hasVisibleProfileStrip, safeCanvasHalf > 0 {
            bottomBound = -safeCanvasHalf + safeMargin
            topBound = safeCanvasHalf - safeMargin
            shouldClampY = true
        }

        if shouldClampY, hasVisibleProfileStrip, safeCanvasHalf > 0 {
            let placeBelow = (edgeAnchor == .top)
            let stripPadding = RadialGeometry.profileTabStripVerticalPadding(
                canvasDiameter: safeCanvasHalf * 2,
                placeBelow: placeBelow,
                visibleBounds: validVisibleBounds,
                stripHeight: safeStripHeight
            )
            if !placeBelow {
                let stripInnerY = safeCanvasHalf - stripPadding - safeStripHeight
                if stripInnerY.isFinite {
                    let candidateTop = min(topBound, stripInnerY - safeStripGap)
                    if candidateTop.isFinite, candidateTop > bottomBound {
                        topBound = candidateTop
                    }
                }
            } else {
                let stripInnerY = -(safeCanvasHalf - stripPadding - safeStripHeight)
                if stripInnerY.isFinite {
                    let candidateBottom = max(bottomBound, stripInnerY + safeStripGap)
                    if candidateBottom.isFinite, topBound > candidateBottom {
                        bottomBound = candidateBottom
                    }
                }
            }
        }

        if shouldClampY, bottomBound.isFinite, topBound.isFinite, topBound > bottomBound {
            let verticalSpan = topBound - bottomBound
            if verticalSpan.isFinite {
                if verticalSpan >= 2 * safeChipHalfH {
                    clampedY = min(max(safeCenter.y, bottomBound + safeChipHalfH), topBound - safeChipHalfH)
                } else {
                    clampedY = bottomBound + verticalSpan / 2
                }
            }
        }

        let finalX = clampedX.isFinite ? clampedX : 0
        let finalY = clampedY.isFinite ? clampedY : 0
        let finalMaxWidth = (effectiveMaxWidth.isFinite && effectiveMaxWidth >= 0) ? effectiveMaxWidth : 0
        return (CGPoint(x: finalX, y: finalY), finalMaxWidth)
    }

    private func labelPosition(
        for slot: HaloSlot,
        chipHalfW: CGFloat,
        chipHalfH: CGFloat,
        rimGap: CGFloat,
        layout: RadialRingLayout
    ) -> CGPoint {
        Self.labelCenter(
            forSlot: slot.id,
            chipHalfW: chipHalfW,
            chipHalfH: chipHalfH,
            rimGap: rimGap,
            layout: layout,
            singleRingLabelRadius: HaloUI.Geometry.labelRadius
        )
    }

    private func compactSlotLabel(
        for slot: HaloSlot,
        layout: RadialRingLayout,
        canvasDiameter: CGFloat
    ) -> some View {
        let rawCenter = labelPosition(for: slot, chipHalfW: 38, chipHalfH: 10, rimGap: 6, layout: layout)
        let clamped = Self.clampedLabelLayout(
            center: rawCenter,
            canvasHalf: canvasDiameter / 2,
            visibleBounds: practice == nil ? state.visibleCanvasBounds : nil,
            baseMaxWidth: 94,
            minWidth: 56,
            edgeMargin: 6,
            chipHalfHeight: 11,
            hasVisibleProfileStrip: practice == nil && state.activeArc == nil && state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor
        )
        let fill: Color = {
            if isReduceTransparency {
                return colorScheme == .dark
                    ? Color(.sRGB, red: 0.12, green: 0.13, blue: 0.16, opacity: 0.96)
                    : Color(.sRGB, red: 0.95, green: 0.96, blue: 0.98, opacity: 0.98)
            }
            return colorScheme == .dark
                ? Color.black.opacity(isHighContrast ? 0.82 : 0.52)
                : Color.white.opacity(isHighContrast ? 0.92 : 0.72)
        }()
        let borderOpacity: Double = isHighContrast
            ? (colorScheme == .dark ? 0.55 : 0.35)
            : (isReduceTransparency ? (colorScheme == .dark ? 0.30 : 0.24) : (colorScheme == .dark ? 0.16 : 0.12))
        let borderWidth: CGFloat = (isHighContrast || isReduceTransparency) ? 1.0 : 0.5
        return CappedWidthLayout(maxWidth: clamped.maxWidth) {
            Text(slot.app?.name ?? "")
                .font(.system(size: isHighContrast ? 11.5 : 10.5, weight: .semibold))
                .foregroundStyle(chrome.labelText.opacity(isHighContrast ? 1.0 : 0.90))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(fill)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    (colorScheme == .dark ? Color.white : Color.black).opacity(borderOpacity),
                                    lineWidth: borderWidth
                                )
                        )
                )
        }
        .fixedSize(horizontal: false, vertical: true)
        .offset(x: clamped.center.x, y: -clamped.center.y)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func statusSubtitle(for runState: HaloSlot.RunState) -> String? {
        switch runState {
        case .launchable: return NSLocalizedString("Not running", comment: "Slot status subtitle")
        case .failed:     return NSLocalizedString("Failed to open", comment: "Slot status subtitle")
        case .running:    return isHighContrast ? NSLocalizedString("Running", comment: "Slot status subtitle") : nil
        case .empty, .launching: return nil
        }
    }

    /// Resolves the effective `ProfileSlotSource` for the wheel: uses the
    /// embedded overlay's profile-specific override when present, falling back
    /// to the global active profile's `slotSource`.
    internal static func effectiveSlotSource(
        practice: RadialPracticeOverlay?,
        fallback: ProfileSlotSource
    ) -> ProfileSlotSource {
        practice?.slotSource ?? fallback
    }

    /// Whether the hovered slot's floating label chip should show the live pin
    /// indicator. Only meaningful for `.usageAndPins` profiles where `⌘P`
    /// pins/unpins slots on the wheel.
    static func showsPinIndicator(for slot: HaloSlot, slotSource: ProfileSlotSource) -> Bool {
        slot.isPinned && slotSource == .usageAndPins
    }

    private func labelChip(
        for slot: HaloSlot,
        layout: RadialRingLayout,
        canvasDiameter: CGFloat
    ) -> some View {
        let subtitle = statusSubtitle(for: slot.runState)
        let rawCenter = labelPosition(for: slot, chipHalfW: 50, chipHalfH: 14, rimGap: 8, layout: layout)
        let clamped = Self.clampedLabelLayout(
            center: rawCenter,
            canvasHalf: canvasDiameter / 2,
            visibleBounds: practice == nil ? state.visibleCanvasBounds : nil,
            baseMaxWidth: HaloUI.Geometry.labelMaxWidth,
            minWidth: 88,
            edgeMargin: 8,
            chipHalfHeight: subtitle == nil ? 16 : 22,
            hasVisibleProfileStrip: practice == nil && state.activeArc == nil && state.profilePills.count > 1,
            edgeAnchor: state.edgeAnchor
        )
        let resolvedSlotSource = Self.effectiveSlotSource(practice: practice, fallback: prefs.slotSource)
        let showsPin = Self.showsPinIndicator(for: slot, slotSource: resolvedSlotSource)
        return CappedWidthLayout(maxWidth: clamped.maxWidth) {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    if showsPin {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(chrome.labelText.opacity(isHighContrast ? 0.92 : 0.72))
                            .shadow(color: chrome.labelTextShadow, radius: 1.5, x: 0, y: 0.5)
                            .accessibilityHidden(true)
                    }
                    Text(slot.app?.name ?? "")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(chrome.labelText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)
                        .multilineTextAlignment(.center)
                        .truncationMode(.tail)
                        .shadow(color: chrome.labelTextShadow, radius: 1.5, x: 0, y: 0.5)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(
                            slot.runState == .failed
                                ? chrome.failedLabelText
                                : chrome.labelText.opacity(isHighContrast ? 0.90 : 0.75)
                        )
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(showsPin ? Text(NSLocalizedString("Pinned", comment: "Slot pin status for VoiceOver")) : Text(""))
            .padding(.horizontal, 14)
            .padding(.vertical, subtitle == nil ? 7 : 5)
            .modifier(
                GlassChipBackground(
                    namespace: glassNamespace,
                    slotID: slot.id,
                    isPracticeMode: isPracticeMode,
                    isHighContrast: isHighContrast,
                    isReduceTransparency: isReduceTransparency
                )
            )
            .shadow(color: .black.opacity(0.38), radius: 10, x: 0, y: 5)
        }
        .fixedSize(horizontal: false, vertical: true)
        .offset(x: clamped.center.x, y: -clamped.center.y)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        .animation(Animation.Halo.echo(reduceMotion: reduceMotion), value: slot.id)
    }
}

// MARK: - Hue directional beam

extension RadialView {
    /// Whether the additive directional beam should be drawn for the hovered
    /// slot. Suppressed whenever the preference is off, Reduce Motion is on,
    /// or Reduce Transparency is active (avoiding a `.plusLighter` translucent
    /// wash over the solid Reduce Transparency wheel disc).
    internal static func shouldRenderDirectionalBeam(
        enabled: Bool,
        reduceMotion: Bool,
        reduceTransparency: Bool
    ) -> Bool {
        enabled && !reduceMotion && !reduceTransparency
    }

    /// Soft identity-coloured beam projected from the centre hub toward the
    /// hovered slot's icon. Rendered only when the preference is on, Reduce
    /// Motion is off, Reduce Transparency is off, and the cursor is over a
    /// populated slot. Cross-fades on slot-to-slot change so the wedge never
    /// spins the long way round the wheel.
    @ViewBuilder
    func directionalBeamLayer(layout: RadialRingLayout) -> some View {
        let slot = hoveredSlot
        let geometry = slot.flatMap { beamGeometry(for: $0, layout: layout) }
        ZStack {
            if Self.shouldRenderDirectionalBeam(
                enabled: prefs.effectiveDirectionalBeamEnabled,
                reduceMotion: reduceMotion,
                reduceTransparency: isReduceTransparency
            ),
               let slot,
               slot.app != nil,
               let geometry {
                DirectionalBeam(
                    bearingRadians: geometry.bearing,
                    color: slot.identityColor.swiftUIColor,
                    hubRadius: HaloUI.Geometry.deadzoneDiameter / 2,
                    tipRadius: geometry.tipRadius,
                    isDark: colorScheme == .dark,
                    highContrast: isHighContrast,
                    presenterMode: prefs.presenterModeEnabled
                )
                .id(slot.id)
                .transition(.opacity)
            }
        }
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: state.currentHoverSlot)
        .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: prefs.effectiveDirectionalBeamEnabled)
        .allowsHitTesting(false)
    }

    /// Bearing (math convention, y-up, 0 at 3 o'clock) and beam tip radius for
    /// `slot`. Works for single-ring and concentric multi-ring layouts: the
    /// beam follows the slot's own ring radius and stops just short of the
    /// icon's inner edge so it never covers the glyph.
    func beamGeometry(for slot: HaloSlot, layout: RadialRingLayout) -> (bearing: Double, tipRadius: CGFloat)? {
        guard let ring = layout.ring(forSlot: slot.id) else { return nil }
        let iconCenter = layout.iconCenter(forSlot: slot.id)
        let distance = hypot(iconCenter.x, iconCenter.y)
        guard distance > 0 else { return nil }
        let hubRadius = HaloUI.Geometry.deadzoneDiameter / 2
        let tip = max(hubRadius + 4, distance - ring.iconSize / 2 - 4)
        return (atan2(Double(iconCenter.y), Double(iconCenter.x)), tip)
    }
}

/// GPU-cheap directional beam: a radial identity-colour fade masked by a
/// narrow angular-gradient wedge. No blur passes, so it stays light at
/// 120 Hz and renders identically on macOS 13–25 and macOS 26. Drawn pointing
/// right (3 o'clock) and rotated so the math-convention bearing maps onto
/// SwiftUI's y-down screen — slot 0 lands at 12 o'clock.
struct DirectionalBeam: View {
    let bearingRadians: Double
    let color: Color
    let hubRadius: CGFloat
    let tipRadius: CGFloat
    let isDark: Bool
    let highContrast: Bool
    var presenterMode: Bool = false

    /// Half-width of the wedge. Narrow enough to read as a beam rather than a
    /// second sector fill; tightened in high contrast so it stays restrained.
    private var halfAngleRadians: Double {
        (highContrast ? 12.0 : 14.0) * .pi / 180
    }

    var body: some View {
        let diameter = max(tipRadius * 2, 1)
        let basePeak: Double = highContrast ? 0.34 : (isDark ? 0.32 : 0.25)
        let peak: Double = presenterMode ? min(0.46, basePeak + 0.10) : basePeak
        let fill = RadialGradient(
            stops: [
                .init(color: color.opacity(peak), location: 0.0),
                .init(color: color.opacity(peak * 0.55), location: 0.45),
                .init(color: color.opacity(0), location: 1.0),
            ],
            center: .center,
            startRadius: hubRadius * 0.96,
            endRadius: tipRadius
        )
        let wedgeMask = AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.5),
                .init(color: .clear, location: 1.0),
            ]),
            center: .center,
            startAngle: .radians(-halfAngleRadians),
            endAngle: .radians(halfAngleRadians)
        )
        Circle()
            .fill(fill)
            .frame(width: diameter, height: diameter)
            .mask(wedgeMask)
            .rotationEffect(.radians(-bearingRadians))
            .blendMode(isDark ? .plusLighter : .normal)
    }
}

// MARK: - Slot content (icon / empty mark / status)

struct OptionalAccessibilityActivate: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.accessibilityAction { action() }
        } else {
            content
        }
    }
}

extension RadialView {
    /// Selects crisp white ink (`true`) on dark accent colors or dark ink
    /// (`false`) on light accent colors using WCAG 2.1 relative luminance.
    internal static func monogramUsesLightInk(for identityColor: IdentityColor) -> Bool {
        identityColor.prefersLightForeground
    }

    public struct KeyHintPlacement: Equatable, Sendable {
        public let center: CGPoint
        public let compactBadge: Bool
        public let badgeRadius: CGFloat

        public init(center: CGPoint, compactBadge: Bool, badgeRadius: CGFloat) {
            self.center = center
            self.compactBadge = compactBadge
            self.badgeRadius = badgeRadius
        }
    }

    /// Pure geometry placement for a slot's digit-key hint (`1–9 0 − =`) in
    /// math coordinates (centered at `center`, y-up).
    ///
    /// - Single-ring (`!layout.isMultiRing`) preserves exact legacy rim
    ///   placement (`max(singleRingRimRadius, singleRingHintFloor)` along the
    ///   slot centerline, `compactBadge = false`).
    /// - Multi-ring (`layout.isMultiRing`) uses a compact badge clamped inside
    ///   `[ring.innerRadius + 1, ring.outerRadius - 1]` and searches clockwise
    ///   outer-shoulder positions inside the same sector wedge whenever the
    ///   radial centerline would encroach on the drawn icon box
    ///   (`max(14, ring.iconSize - 6)`).
    nonisolated public static func keyHintPlacement(
        forSlot slotIndex: Int,
        layout: RadialRingLayout,
        center: CGPoint = .zero,
        highContrast: Bool,
        singleRingRimRadius: CGFloat,
        singleRingHintFloor: CGFloat
    ) -> KeyHintPlacement {
        let safeCenter = CGPoint(
            x: center.x.isFinite ? center.x : 0,
            y: center.y.isFinite ? center.y : 0
        )
        let isMultiRing = layout.isMultiRing
        let hintHalf: CGFloat = isMultiRing
            ? (highContrast ? 8.0 : 6.0)
            : (highContrast ? 10.0 : 6.0)

        guard let ring = layout.ring(forSlot: slotIndex),
              ring.count > 0 else {
            return KeyHintPlacement(
                center: safeCenter,
                compactBadge: isMultiRing,
                badgeRadius: hintHalf
            )
        }

        let slotAngle = layout.bearingRadians(forSlot: slotIndex)
        guard slotAngle.isFinite else {
            return KeyHintPlacement(
                center: safeCenter,
                compactBadge: isMultiRing,
                badgeRadius: hintHalf
            )
        }

        if !isMultiRing {
            let safeRim: CGFloat = (singleRingRimRadius.isFinite && singleRingRimRadius >= 0)
                ? singleRingRimRadius
                : 0
            let safeFloor: CGFloat = (singleRingHintFloor.isFinite && singleRingHintFloor >= 0)
                ? singleRingHintFloor
                : 0
            let hintRadius = max(safeRim, safeFloor)
            let x = safeCenter.x + CGFloat(cos(slotAngle) * Double(hintRadius))
            let y = safeCenter.y + CGFloat(sin(slotAngle) * Double(hintRadius))
            let resolved = (x.isFinite && y.isFinite) ? CGPoint(x: x, y: y) : safeCenter
            return KeyHintPlacement(
                center: resolved,
                compactBadge: false,
                badgeRadius: hintHalf
            )
        }

        guard ring.innerRadius.isFinite,
              ring.outerRadius.isFinite,
              ring.iconRadius.isFinite,
              ring.iconSize.isFinite,
              ring.innerRadius >= 0,
              ring.outerRadius > ring.innerRadius else {
            return KeyHintPlacement(
                center: safeCenter,
                compactBadge: true,
                badgeRadius: hintHalf
            )
        }

        let halfSlice = Double.pi / Double(max(1, ring.count))
        let iconHalf = max(14.0, ring.iconSize - 6.0) * 0.5
        let iconCenter = CGPoint(
            x: safeCenter.x + CGFloat(cos(slotAngle) * Double(ring.iconRadius)),
            y: safeCenter.y + CGFloat(sin(slotAngle) * Double(ring.iconRadius))
        )
        guard iconCenter.x.isFinite, iconCenter.y.isFinite else {
            return KeyHintPlacement(
                center: safeCenter,
                compactBadge: true,
                badgeRadius: hintHalf
            )
        }

        let bandPadding: CGFloat = 1.0
        let rawMinR = ring.innerRadius + hintHalf + bandPadding
        let rawMaxR = ring.outerRadius - hintHalf - bandPadding
        let minR: CGFloat
        let maxR: CGFloat
        if rawMinR <= rawMaxR {
            minR = rawMinR
            maxR = rawMaxR
        } else {
            let midR = (ring.innerRadius + ring.outerRadius) * 0.5
            minR = midR
            maxR = midR
        }

        func point(radius: CGFloat, angle: Double) -> CGPoint {
            let x = safeCenter.x + CGFloat(cos(angle) * Double(radius))
            let y = safeCenter.y + CGFloat(sin(angle) * Double(radius))
            return (x.isFinite && y.isFinite) ? CGPoint(x: x, y: y) : safeCenter
        }

        func clearance(at candidate: CGPoint) -> CGFloat {
            let dx = abs(candidate.x - iconCenter.x) - iconHalf
            let dy = abs(candidate.y - iconCenter.y) - iconHalf
            let boxDistance: CGFloat
            if dx > 0 || dy > 0 {
                boxDistance = hypot(max(dx, 0), max(dy, 0))
            } else {
                boxDistance = max(dx, dy)
            }
            return boxDistance - hintHalf
        }

        // Candidate 1: preferred radial midline at the outer band ceiling.
        let midlineCandidate = point(radius: maxR, angle: slotAngle)
        let midlineClearance = clearance(at: midlineCandidate)
        if midlineClearance >= 1.5 {
            return KeyHintPlacement(
                center: midlineCandidate,
                compactBadge: true,
                badgeRadius: hintHalf
            )
        }

        // Candidate 2+: search outer-shoulder positions inside the same sector
        // wedge across 5 radii from `maxR` down to `minR`, trying clockwise
        // offsets first and counter-clockwise as fallback.
        let radiusSteps = 5
        let angleSteps = 8
        let wedgePadding: CGFloat = 1.5
        let preferredClearance: CGFloat = 2.0

        var bestPoint = midlineCandidate
        var bestClearance = midlineClearance

        for rIdx in 0..<radiusSteps {
            let fraction = CGFloat(rIdx) / CGFloat(radiusSteps - 1)
            let r = maxR - (maxR - minR) * fraction
            guard r.isFinite, r > 0 else { continue }

            let sinRatio = Double(hintHalf + wedgePadding) / Double(r)
            guard sinRatio.isFinite, sinRatio < 1.0 else { continue }
            let maxDelta = halfSlice - asin(sinRatio)
            guard maxDelta > 0 else { continue }

            for direction in [-1.0, 1.0] {
                for aStep in 1...angleSteps {
                    let delta = maxDelta * (Double(aStep) / Double(angleSteps))
                    let candidate = point(radius: r, angle: slotAngle + direction * delta)
                    let candidateClearance = clearance(at: candidate)
                    if candidateClearance > bestClearance {
                        bestClearance = candidateClearance
                        bestPoint = candidate
                    }
                    if candidateClearance >= preferredClearance {
                        return KeyHintPlacement(
                            center: candidate,
                            compactBadge: true,
                            badgeRadius: hintHalf
                        )
                    }
                }
            }
        }

        return KeyHintPlacement(
            center: bestPoint,
            compactBadge: true,
            badgeRadius: hintHalf
        )
    }

    internal struct EmptySlotAccessibility: Equatable {
        let labelKey: String
        let allowsActivate: Bool
    }

    /// Resolves the VoiceOver label key and activation capability for an empty
    /// wheel slot across live `.usageAndPins`, live `.runningDockApps`, and
    /// embedded Practice / Onboarding wheels.
    internal static func emptySlotAccessibility(
        slotSource: ProfileSlotSource,
        isPracticeMode: Bool,
        isInteractive: Bool
    ) -> EmptySlotAccessibility {
        if !isPracticeMode && slotSource == .usageAndPins {
            return EmptySlotAccessibility(
                labelKey: "Empty slot — tap to pin an app",
                allowsActivate: isInteractive
            )
        }
        if !isPracticeMode && slotSource == .runningDockApps {
            return EmptySlotAccessibility(
                labelKey: "Empty slot",
                allowsActivate: false
            )
        }
        return EmptySlotAccessibility(
            labelKey: "Empty slot",
            allowsActivate: isInteractive
        )
    }
}

private struct SlotContent: View {
    let slot: HaloSlot
    let isActive: Bool
    let accent: Color
    /// Cursor is over the wheel (any slot). Only used to gate the empty-
    /// slot dashed-border breathing animation, which would otherwise burn
    /// CPU for no reason while Halo sits idle on screen.
    let wheelHovered: Bool
    let iconSize: CGFloat
    let highContrast: Bool
    var reduceTransparency: Bool = false
    let showsPin: Bool
    let slotSource: ProfileSlotSource
    let isPracticeMode: Bool
    var isAnimationPaused: Bool = false
    var onActivate: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loadedIcon: (bundleID: String, image: NSImage)?

    private var drawnIconSize: CGFloat {
        max(14, iconSize - 6)
    }

    private var cornerRadius: CGFloat {
        iconSize >= 46 ? 11 : max(6, round(drawnIconSize * 0.24))
    }

    var body: some View {
        iconCanvas
            .scaleEffect(isActive && !reduceMotion ? 1.08 : 1.0)
            .overlay {
                // Always laid out; opacity-driven so the stroke fades
                // in/out under the surrounding `.animation(value:isActive)`
                // instead of popping with the conditional view's identity.
                // The previous `if isActive { Stroke }` rendered as a
                // structural change SwiftUI couldn't smooth out, which
                // contributed to the "jolt" the user reported when the
                // cursor crossed into a slot.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(accent, lineWidth: 1.4)
                    .opacity(isActive ? 1 : 0)
            }
            // Snap (100ms easeOut) — paces with the sector fill,
            // halo glow, and key-hint scale so all hover-driven
            // visuals settle in lockstep.
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(accessibilityLabel))
            .accessibilityValue(showsPin ? Text(NSLocalizedString("Pinned", comment: "Slot pin status for VoiceOver")) : Text(""))
            .accessibilityAddTraits(accessibilityTraits)
            .modifier(OptionalAccessibilityActivate(action: effectiveActivate))
    }

    @ViewBuilder
    private var iconCanvas: some View {
        if let app = slot.app {
            let displayedIcon = AppIconResolver.cachedIcon(for: app.bundleID)
                ?? (loadedIcon?.bundleID == app.bundleID ? loadedIcon?.image : nil)
            let coldBundleID: String? = displayedIcon == nil ? app.bundleID : nil
            Group {
                if let icon = displayedIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(accent)
                        .overlay {
                            Text(app.name.prefix(1).uppercased())
                                .font(.system(size: max(13, round(drawnIconSize * 0.48)), weight: .semibold, design: .rounded))
                                .foregroundStyle(
                                    RadialView.monogramUsesLightInk(for: slot.identityColor)
                                        ? Color.white.opacity(0.95)
                                        : Color.black.opacity(0.82)
                                )
                        }
                }
            }
            .frame(
                width: drawnIconSize,
                height: drawnIconSize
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
        } else {
            // Match the on-screen size of real app icons (iconCanvas above
            // draws into `iconSize - 6`) so the dashed placeholder shares
            // the wheel's visual rhythm.
            EmptySlotMark(
                active: wheelHovered,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                drawnSize: drawnIconSize,
                isPracticeMode: isPracticeMode,
                isAnimationPaused: isAnimationPaused
            )
                .frame(width: drawnIconSize,
                       height: drawnIconSize)
        }
    }

    private var iconOpacity: Double {
        switch slot.runState {
        case .launchable, .launching: return 0.62
        case .failed:                 return 0.55
        default:                      return 1.0
        }
    }

    private var emptyAccessibility: RadialView.EmptySlotAccessibility {
        RadialView.emptySlotAccessibility(
            slotSource: slotSource,
            isPracticeMode: isPracticeMode,
            isInteractive: onActivate != nil
        )
    }

    private var effectiveActivate: (() -> Void)? {
        if slot.app == nil && !emptyAccessibility.allowsActivate {
            return nil
        }
        return onActivate
    }

    private var accessibilityTraits: AccessibilityTraits {
        let isButton = slot.app != nil || emptyAccessibility.allowsActivate
        switch (isButton, isActive) {
        case (true, true):   return [.isButton, .isSelected]
        case (true, false):  return .isButton
        case (false, true):  return .isSelected
        case (false, false): return []
        }
    }

    private var accessibilityLabel: String {
        guard let app = slot.app else {
            switch emptyAccessibility.labelKey {
            case "Empty slot — tap to pin an app":
                return NSLocalizedString("Empty slot — tap to pin an app", comment: "Slot a11y label")
            default:
                return NSLocalizedString("Empty slot", comment: "Slot a11y label")
            }
        }
        switch slot.runState {
        case .running:
            return String(format: NSLocalizedString("Switch to %@, running", comment: "Slot a11y label"), app.name)
        case .launchable:
            return String(format: NSLocalizedString("Launch %@, not running", comment: "Slot a11y label"), app.name)
        case .failed:
            return String(format: NSLocalizedString("%@, failed to open", comment: "Slot a11y label"), app.name)
        default:
            return String(format: NSLocalizedString("Switch to %@", comment: "Slot a11y label"), app.name)
        }
    }
}

private struct KeyHint: View {
    let glyph: String
    let isActive: Bool
    let accent: Color
    let large: Bool
    let highContrast: Bool
    var compact: Bool = false
    var reduceTransparency: Bool? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    var body: some View {
        let effectiveRT = reduceTransparency ?? systemReduceTransparency
        let chrome = WheelChrome(
            isDark: colorScheme == .dark,
            highContrast: highContrast,
            reduceTransparency: effectiveRT
        )
        let emphasized = large || highContrast
        let compactEmphasized = compact && highContrast && !large
        let fontSize: CGFloat = large ? 13 : (compactEmphasized ? 10.5 : (highContrast ? 11.5 : 10))
        let badgeSide: CGFloat? = emphasized ? (compactEmphasized ? 16 : 20) : nil
        let glowOpacity = RadialView.keyHintGlowOpacity(
            isActive: isActive,
            reduceTransparency: effectiveRT
        )
        return Text(glyph)
            .font(.system(size: fontSize,
                          weight: emphasized ? .bold : .semibold,
                          design: .rounded).monospacedDigit())
            .tracking(0.3)
            .foregroundStyle(isActive ? chrome.keyHintActive : chrome.keyHintIdle)
            .frame(minWidth: badgeSide, minHeight: badgeSide)
            .background {
                if emphasized {
                    Circle()
                        .fill(colorScheme == .dark
                              ? Color.black.opacity(effectiveRT ? 0.94 : (highContrast ? 0.80 : 0.48))
                              : Color.white.opacity(effectiveRT ? 0.96 : (highContrast ? 0.92 : 0.68)))
                        .overlay(
                            Circle().strokeBorder(
                                isActive ? accent.opacity(0.9) : chrome.keyHintEmphasizedStroke,
                                lineWidth: RadialView.keyHintBorderWidth(
                                    highContrast: highContrast,
                                    reduceTransparency: effectiveRT
                                )
                            )
                        )
                }
            }
            .shadow(
                color: glowOpacity > 0 ? accent.opacity(glowOpacity) : .clear,
                radius: glowOpacity > 0 ? 5 : 0
            )
            .scaleEffect(isActive && !reduceMotion ? 1.16 : 1.0)
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isActive)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Shape-coded run-state indicator so running, not-running, and failed apps are
/// distinguishable without relying solely on colour:
/// - `.running`: solid filled green dot
/// - `.launchable`: hollow ring (not running yet)
/// - `.failed`: rotated red warning diamond
private struct StatusDot: View {
    let runState: HaloSlot.RunState
    let highContrast: Bool
    var compact: Bool = false
    var reduceTransparency: Bool? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    var body: some View {
        let effectiveRT = reduceTransparency ?? systemReduceTransparency
        let chrome = WheelChrome(
            isDark: colorScheme == .dark,
            highContrast: highContrast,
            reduceTransparency: effectiveRT
        )
        let stroke = RadialView.statusDotStrokeStyle(
            runState: runState,
            highContrast: highContrast,
            reduceTransparency: effectiveRT
        )
        let size: CGFloat = compact
            ? (highContrast ? 7 : 6)
            : (highContrast ? 9 : 8)
        switch runState {
        case .running:
            Circle()
                .fill(Color(red: 0.11, green: 0.78, blue: 0.35))
                .frame(width: size, height: size)
                .overlay {
                    Circle().stroke(Color.black.opacity(stroke.strokeOpacity), lineWidth: stroke.lineWidth)
                }
        case .launchable:
            Circle()
                .strokeBorder(chrome.launchableDotStroke, lineWidth: stroke.lineWidth)
                .frame(width: size, height: size)
        case .failed:
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color(red: 1.00, green: 0.27, blue: 0.23))
                .frame(width: size, height: size)
                .overlay {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .stroke(Color.white.opacity(stroke.strokeOpacity), lineWidth: stroke.lineWidth)
                }
                .rotationEffect(.degrees(45))
        case .empty, .launching:
            EmptyView()
        }
    }
}

internal struct EmptySlotMark: View {
    /// True while the wheel is being hovered. The dashed-border / glyph
    /// breathing animation only runs in this state — when Halo is idle on
    /// screen the placeholder stays fully static, so we don't drive a
    /// `repeatForever` animation per empty slot for nothing.
    let active: Bool
    let highContrast: Bool
    var reduceTransparency: Bool = false
    var drawnSize: CGFloat = 42
    var isPracticeMode: Bool = false
    var isAnimationPaused: Bool = false

    @State private var animating = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    internal static func isBreathingSuspended(
        reduceMotion: Bool,
        isPracticeMode: Bool,
        isWindowActive: Bool,
        isAnimationPaused: Bool = false
    ) -> Bool {
        reduceMotion || isAnimationPaused || (isPracticeMode && !isWindowActive)
    }

    private var isBreathingSuspended: Bool {
        Self.isBreathingSuspended(
            reduceMotion: reduceMotion,
            isPracticeMode: isPracticeMode,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused
        )
    }

    internal static func shouldBreathe(
        active: Bool,
        reduceMotion: Bool,
        isPracticeMode: Bool,
        isWindowActive: Bool,
        isAnimationPaused: Bool = false
    ) -> Bool {
        active && !isBreathingSuspended(
            reduceMotion: reduceMotion,
            isPracticeMode: isPracticeMode,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused
        )
    }

    internal static func strokeWidth(highContrast: Bool, reduceTransparency: Bool = false) -> CGFloat {
        highContrast ? 1.35 : (reduceTransparency ? 1.25 : 1.0)
    }

    /// macOS app icons follow a squircle with ~22–24 % corner radius. For our
    /// default 42 pt drawn-icon footprint (`>= 40 pt`) this stays at 11 pt to
    /// match `iconCanvas`'s fallback tile, while compact and multi-ring slots
    /// scale down cleanly and stay strictly below `drawnSize / 2`.
    internal static func cornerRadius(forDrawnSize drawnSize: CGFloat) -> CGFloat {
        guard drawnSize.isFinite, drawnSize > 0 else { return 11 }
        if drawnSize >= 40 { return 11 }
        return min(max(5, round(drawnSize * 0.24)), drawnSize * 0.42)
    }

    /// Scale the `+` glyph proportionally on compact and multi-ring wheels
    /// while preserving the 20 pt size for standard (`>= 40 pt`) slots.
    internal static func plusFontSize(forDrawnSize drawnSize: CGFloat) -> CGFloat {
        guard drawnSize.isFinite, drawnSize > 0 else { return 20 }
        if drawnSize >= 40 { return 20 }
        return min(max(10, round(drawnSize * 0.48)), drawnSize * 0.72)
    }

    var body: some View {
        let chrome = WheelChrome(
            isDark: colorScheme == .dark,
            highContrast: highContrast,
            reduceTransparency: reduceTransparency
        )
        let suspended = isBreathingSuspended
        let shouldBreathe = Self.shouldBreathe(
            active: active,
            reduceMotion: reduceMotion,
            isPracticeMode: isPracticeMode,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused
        )
        let highlighted = reduceMotion ? active : (!suspended && animating)
        let cornerRadius = Self.cornerRadius(forDrawnSize: drawnSize)
        let plusFontSize = Self.plusFontSize(forDrawnSize: drawnSize)
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    highlighted ? chrome.emptyMarkStrokeActive : chrome.emptyMarkStroke,
                    style: StrokeStyle(
                        lineWidth: Self.strokeWidth(
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency
                        ),
                        dash: [3, 3]
                    )
                )
            Text("+")
                .font(.system(size: plusFontSize, weight: .light, design: .rounded))
                .foregroundStyle(highlighted ? chrome.emptyMarkTextActive : chrome.emptyMarkText)
        }
        .id(suspended)
        .onAppear { syncBreathing(to: shouldBreathe, suspended: suspended) }
        .compatOnChange(of: shouldBreathe) { syncBreathing(to: $0, suspended: isBreathingSuspended) }
        .compatOnChange(of: suspended) { newSuspended in
            syncBreathing(
                to: Self.shouldBreathe(
                    active: active,
                    reduceMotion: reduceMotion,
                    isPracticeMode: isPracticeMode,
                    isWindowActive: isWindowActive,
                    isAnimationPaused: isAnimationPaused
                ),
                suspended: newSuspended
            )
        }
    }

    private func syncBreathing(to shouldBreathe: Bool, suspended: Bool) {
        if shouldBreathe {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                animating = true
            }
        } else if suspended {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                animating = false
            }
        } else {
            // A short non-repeating ease-out lets the dashed border settle
            // smoothly back to idle on hover exit without recreating the view.
            withAnimation(.easeOut(duration: 0.20)) {
                animating = false
            }
        }
    }
}

// MARK: - Practice guided pulse overlay

internal struct PracticeGuidedPulse: View {
    let sector: StudioSector
    var isAnimationPaused: Bool = false
    var reduceTransparency: Bool = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    internal static func shouldAnimate(
        reduceMotion: Bool,
        isWindowActive: Bool,
        isAnimationPaused: Bool = false
    ) -> Bool {
        !reduceMotion && isWindowActive && !isAnimationPaused
    }

    internal static func resolvedAppearance(
        reduceMotion: Bool,
        isWindowActive: Bool = true,
        isAnimationPaused: Bool = false,
        pulsing: Bool,
        reduceTransparency: Bool = false
    ) -> (shadowRadius: CGFloat, opacity: Double) {
        if !shouldAnimate(
            reduceMotion: reduceMotion,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused
        ) {
            return (reduceTransparency ? 0 : 10, 0.85)
        }
        return (reduceTransparency ? 0 : (pulsing ? 14 : 4), pulsing ? 0.95 : 0.35)
    }

    var body: some View {
        let shouldAnimate = Self.shouldAnimate(
            reduceMotion: reduceMotion,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused
        )
        let appearance = Self.resolvedAppearance(
            reduceMotion: reduceMotion,
            isWindowActive: isWindowActive,
            isAnimationPaused: isAnimationPaused,
            pulsing: pulse,
            reduceTransparency: reduceTransparency
        )
        return sector
            .stroke(Color.accentColor, lineWidth: 3)
            .shadow(
                color: appearance.shadowRadius > 0 ? Color.accentColor.opacity(0.8) : .clear,
                radius: appearance.shadowRadius
            )
            .opacity(appearance.opacity)
            .id(shouldAnimate)
            .onAppear { syncPulse(shouldAnimate: shouldAnimate) }
            .compatOnChange(of: shouldAnimate) { syncPulse(shouldAnimate: $0) }
    }

    private func syncPulse(shouldAnimate: Bool) {
        if !shouldAnimate {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                pulse = false
            }
        } else {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

// MARK: - Glass chip background

/// Capsule background for the floating label chip. macOS 26+ uses
/// `glassEffect` + `glassEffectID` so the chip morphs between slots inside
/// the shared `GlassEffectContainer`. Older systems fall back to the manual
/// `VisualEffectBackground` + capsule rim composition. Under Reduce
/// Transparency, both branches switch to an opaque adaptive capsule + border.
struct GlassChipBackground: ViewModifier {
    struct ChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let opaqueFillOpacity: Double
        let glassBackingOpacity: Double
        let legacyBackingOpacity: Double
        let backingIsDark: Bool
        let rimTopOpacity: Double
        let rimBottomOpacity: Double
        let legacyRimTopOpacity: Double
        let legacyRimBottomOpacity: Double
        let borderWidth: CGFloat
    }

    let namespace: Namespace.ID
    let slotID: Int
    let isPracticeMode: Bool
    var isHighContrast: Bool = false
    var isReduceTransparency: Bool? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    /// Resolves backing opacity and rim stroke tokens for the floating label
    /// chip across Liquid Glass (macOS 26+), `VisualEffectBackground`
    /// (macOS 13–25), and Reduce Transparency opaque mode. Under High Contrast,
    /// raises backing legibility to match or exceed resting `compactSlotLabel`
    /// (`0.82` dark / `0.92` light).
    internal static func chromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool
    ) -> ChromeStyle {
        if reduceTransparency {
            let opaqueOpacity: Double = isDark ? 0.96 : 0.98
            let rimTop: Double = highContrast ? (isDark ? 0.65 : 0.48) : (isDark ? 0.34 : 0.26)
            let rimBot: Double = highContrast ? (isDark ? 0.55 : 0.42) : (isDark ? 0.22 : 0.18)
            return ChromeStyle(
                usesTranslucentMaterial: false,
                opaqueFillOpacity: opaqueOpacity,
                glassBackingOpacity: opaqueOpacity,
                legacyBackingOpacity: opaqueOpacity,
                backingIsDark: isDark,
                rimTopOpacity: rimTop,
                rimBottomOpacity: rimBot,
                legacyRimTopOpacity: rimTop,
                legacyRimBottomOpacity: rimBot,
                borderWidth: highContrast ? 1.25 : 1.0
            )
        }
        if !highContrast {
            return ChromeStyle(
                usesTranslucentMaterial: true,
                opaqueFillOpacity: 0.0,
                glassBackingOpacity: 0.0,
                legacyBackingOpacity: isDark ? 0.06 : 0.05,
                backingIsDark: !isDark,
                rimTopOpacity: isDark ? 0.26 : 0.16,
                rimBottomOpacity: isDark ? 0.06 : 0.04,
                legacyRimTopOpacity: isDark ? 0.28 : 0.20,
                legacyRimBottomOpacity: 0.04,
                borderWidth: 0.6
            )
        }
        return ChromeStyle(
            usesTranslucentMaterial: true,
            opaqueFillOpacity: 0.0,
            glassBackingOpacity: isDark ? 0.82 : 0.92,
            legacyBackingOpacity: isDark ? 0.84 : 0.92,
            backingIsDark: isDark,
            rimTopOpacity: isDark ? 0.65 : 0.48,
            rimBottomOpacity: isDark ? 0.55 : 0.42,
            legacyRimTopOpacity: isDark ? 0.65 : 0.48,
            legacyRimBottomOpacity: isDark ? 0.55 : 0.42,
            borderWidth: 1.25
        )
    }

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let effectiveReduceTransparency = isReduceTransparency ?? systemReduceTransparency
        let style = Self.chromeStyle(
            highContrast: isHighContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: isDark
        )
        if !style.usesTranslucentMaterial {
            let shape = Capsule(style: .continuous)
            let opaqueFill = isDark
                ? Color(.sRGB, red: 0.12, green: 0.13, blue: 0.16, opacity: style.opaqueFillOpacity)
                : Color(.sRGB, red: 0.95, green: 0.96, blue: 0.98, opacity: style.opaqueFillOpacity)
            let rimBase: Color = isDark ? .white : .black
            content
                .background {
                    shape
                        .fill(opaqueFill)
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    rimBase.opacity(style.rimTopOpacity),
                                    rimBase.opacity(style.rimBottomOpacity)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: style.borderWidth
                        )
                        .allowsHitTesting(false)
                }
        } else if #available(macOS 26.0, *) {
            let shape = Capsule(style: .continuous)
            let rimBase: Color = isDark ? .white : .black
            let rimTop = rimBase.opacity(style.rimTopOpacity)
            let rimBot = rimBase.opacity(style.rimBottomOpacity)
            let backingColor: Color = style.backingIsDark ? .black : .white
            content
                .background {
                    if style.glassBackingOpacity > 0 {
                        shape
                            .fill(backingColor.opacity(style.glassBackingOpacity))
                            .allowsHitTesting(false)
                    }
                }
                .glassEffect(.regular, in: shape)
                .glassEffectID("halo.label.\(slotID)", in: namespace)
                .overlay {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [rimTop, rimBot],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: style.borderWidth
                        )
                        .allowsHitTesting(false)
                }
        } else {
            legacyChip(content, style: style, isDark: isDark)
        }
    }

    @ViewBuilder
    private func legacyChip(_ content: Content, style: ChromeStyle, isDark: Bool) -> some View {
        let backingColor: Color = style.backingIsDark ? .black : .white
        let tintFill: Color = backingColor.opacity(style.legacyBackingOpacity)
        let rimBase: Color = isDark ? .white : .black
        let rimTop: Color = rimBase.opacity(style.legacyRimTopOpacity)
        let rimBot: Color = rimBase.opacity(style.legacyRimBottomOpacity)
        content.background {
            ZStack {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: isPracticeMode ? .withinWindow : .behindWindow,
                    state: .active
                )
                .clipShape(Capsule(style: .continuous))
                Capsule(style: .continuous)
                    .fill(tintFill)
                    .allowsHitTesting(false)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [rimTop, rimBot],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: style.borderWidth
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}
