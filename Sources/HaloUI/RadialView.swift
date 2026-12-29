import SwiftUI
import HaloCore

/// Optional presentation overrides used when `RadialView` is embedded inside
/// Practice Arena so the training wheel renders the exact same Liquid Glass
/// disc, sectors, hub, label chip, and animations as live Halo while
/// supporting Guided pulses, Color Memory blind mode, and hit/miss feedback.
public struct RadialPracticeOverlay: Equatable, Sendable {
    /// Target frame size inside the Practice Arena window; the wheel scales
    /// proportionally from `HaloUI.Geometry.totalDiameter` to fit without
    /// clipping floating label chips or outer halo glow.
    public var fitDiameter: CGFloat
    /// False while an unavailable-mode banner is shown (renders a calm preview).
    public var interactive: Bool
    /// True in Color Memory mode: hides app icons, labels, running dots, and
    /// center-hub previews for unrevealed slots while softly showing each
    /// slot's resolved identity colour.
    public var hideIdentities: Bool
    /// Slots whose icon & identity are currently revealed (during hit/miss feedback).
    public var revealedSlots: Set<Int>
    /// Compass/number labels shown in hidden Color Memory slots.
    public var directionLabels: [Int: String]
    /// Guided-mode target slot that shows a soft pulsing accent ring.
    public var pulsingTargetSlot: Int?
    /// Feedback highlight for the target slot after an attempt (hit or miss).
    public var feedbackTargetSlot: Int?
    /// Feedback highlight for a wrongly chosen slot after a miss.
    public var feedbackWrongSlot: Int?
    /// True when compact resting rim labels should be suppressed for the
    /// embedded wheel (for example, a practiced profile using Spatial Memory
    /// Mode outside Presenter Mode), isolating Practice Arena from the global
    /// active profile.
    public var suppressCompactLabels: Bool
    /// Optional profile slot-source override for the embedded wheel (for
    /// example, when Practice Arena or Halo Studio previews an inactive
    /// profile whose `slotSource` differs from the global active profile).
    /// When `nil`, `RadialView` falls back to `prefs.slotSource`.
    public var slotSource: ProfileSlotSource?
    /// True when the hosting window is closed, miniaturized, or system-suspended
    /// so embedded wheel animations (the 30 fps `SoftMistHaloView` timeline,
    /// `EmptySlotMark` breathing, and `PracticeGuidedPulse`) pause immediately.
    public var isAnimationPaused: Bool

    public init(
        fitDiameter: CGFloat,
        interactive: Bool = true,
        hideIdentities: Bool = false,
        revealedSlots: Set<Int> = [],
        directionLabels: [Int: String] = [:],
        pulsingTargetSlot: Int? = nil,
        feedbackTargetSlot: Int? = nil,
        feedbackWrongSlot: Int? = nil,
        suppressCompactLabels: Bool = false,
        slotSource: ProfileSlotSource? = nil,
        isAnimationPaused: Bool = false
    ) {
        self.fitDiameter = fitDiameter
        self.interactive = interactive
        self.hideIdentities = hideIdentities
        self.revealedSlots = revealedSlots
        self.directionLabels = directionLabels
        self.pulsingTargetSlot = pulsingTargetSlot
        self.feedbackTargetSlot = feedbackTargetSlot
        self.feedbackWrongSlot = feedbackWrongSlot
        self.suppressCompactLabels = suppressCompactLabels
        self.slotSource = slotSource
        self.isAnimationPaused = isAnimationPaused
    }
}

/// The radial Halo. Hue-inspired layout:
///
///   halo glow → wheel background (real NSVisualEffectView) → sectors (pie
///   slices + full-color icons) → center hub (punches donut hole, shows
///   frontmost app) → curved tooltip label floating outside the wheel.
///
/// Hover tracking uses `DragGesture(minimumDistance: 0)` instead of
/// `.onContinuousHover` — the latter doesn't fire reliably for non-key
/// windows, and Halo lives in a non-activating panel.
public struct RadialView: View {
    @ObservedObject var state: HaloState
    @ObservedObject var prefs: AppPreferences = .shared
    let practice: RadialPracticeOverlay?
    let reduceTransparencyOverride: Bool?

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var systemReduceTransparency
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.colorSchemeContrast) var colorSchemeContrast
    @Environment(\.controlActiveState) var controlActiveState

    /// Shared namespace so the wheel disc and label chip morph as one Liquid
    /// Glass system on macOS 26+. Unused on older systems but the @Namespace
    /// is cheap and keeps the codepaths symmetric.
    @Namespace var glassNamespace
    /// Prevents stationary or sub-threshold `.onContinuousHover` updates on
    /// embedded wheels (Practice Arena, Studio, Onboarding) from stealing
    /// keyboard or scroll-wheel selection.
    @State private var pointerGate = PointerReclaimGate()

    public init(
        state: HaloState,
        practice: RadialPracticeOverlay? = nil,
        reduceTransparencyOverride: Bool? = nil
    ) {
        self.state = state
        self.practice = practice
        self.reduceTransparencyOverride = reduceTransparencyOverride
    }

    var isHighContrast: Bool {
        prefs.highContrastWheel || colorSchemeContrast == .increased
    }

    var isReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    var chrome: WheelChrome {
        WheelChrome(
            isDark: colorScheme == .dark,
            highContrast: isHighContrast,
            reduceTransparency: isReduceTransparency
        )
    }

    var ringLayout: RadialRingLayout {
        RadialGeometry.liveRingLayout(slotCount: state.slotCount)
    }

    /// Fixed outer canvas envelope across profiles in the current summon
    /// session. Keeps `ProfileTabBar` motionless when switching between
    /// single-ring and multi-ring profiles while letting the wheel itself grow
    /// or shrink around the same centre. Practice mode always fits its own
    /// wheel tightly.
    private func canvasDiameter(for layout: RadialRingLayout) -> CGFloat {
        if practice != nil || state.effectiveEnvelopeSlotCount == state.slotCount {
            return layout.totalDiameter
        }
        return RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount).totalDiameter
    }

    private func effectiveScale(for layout: RadialRingLayout) -> CGFloat {
        if let practice {
            let total = max(layout.totalDiameter, 1)
            return min(1.0, practice.fitDiameter / total)
        }
        return state.wheelScale
    }

    var isPracticeMode: Bool { practice != nil }

    /// Determines whether `SoftMistHaloView`'s 30 fps breathing timeline should
    /// run. Live Wheel HUD (`!isPracticeMode`) runs whenever the wheel is
    /// visible and not hidden behind the ALL grid (never gated on
    /// `controlActiveState` because the launcher lives in a non-activating
    /// panel). Embedded previews (`isPracticeMode` — Studio, Practice,
    /// Onboarding) also pause while their host window is inactive or explicitly
    /// paused via `isAnimationPaused`.
    internal static func shouldAnimateSoftMist(
        phase: HaloState.Phase,
        isGridMode: Bool,
        isPracticeMode: Bool,
        isWindowActive: Bool,
        isAnimationPaused: Bool = false
    ) -> Bool {
        guard phase != .hidden, !isGridMode, !isAnimationPaused else { return false }
        return isPracticeMode ? isWindowActive : true
    }

    /// Resolves whether resting compact slot labels should be shown on
    /// single-ring wheels. Live wheel (`practiceOverlay == nil`) respects the
    /// global active profile's Spatial Memory Mode (overridden by Presenter
    /// Mode). Practice mode (`practiceOverlay != nil`) respects the overlay's
    /// own `suppressCompactLabels` flag instead of the global active profile.
    static func shouldShowCompactSlotLabels(
        alwaysShow: Bool,
        presenterMode: Bool,
        activeProfileSpatialMemory: Bool,
        practiceOverlay: RadialPracticeOverlay?
    ) -> Bool {
        if let practice = practiceOverlay {
            guard !practice.suppressCompactLabels else { return false }
            return alwaysShow || presenterMode
        }
        return (alwaysShow && !activeProfileSpatialMemory) || presenterMode
    }

    internal static func isSlotIdentityHidden(
        slotID: Int,
        practice: RadialPracticeOverlay?
    ) -> Bool {
        guard let practice, practice.hideIdentities else { return false }
        return !practice.revealedSlots.contains(slotID)
    }

    func isIdentityHidden(for slotID: Int) -> Bool {
        Self.isSlotIdentityHidden(slotID: slotID, practice: practice)
    }

    internal static func botanicalSlots(
        from slots: [HaloSlot],
        hideIdentities: Bool,
        isIdentityHidden: (Int) -> Bool
    ) -> [HaloSlot] {
        guard hideIdentities else { return slots }
        return slots.map { slot in
            guard isIdentityHidden(slot.id), slot.app != nil else { return slot }
            return HaloSlot(
                id: slot.id,
                app: nil,
                identityColor: slot.identityColor,
                runState: slot.runState,
                isPinned: slot.isPinned
            )
        }
    }

    public var body: some View {
        let layout = ringLayout
        let diameter = canvasDiameter(for: layout)
        let scale = effectiveScale(for: layout)
        let outerDiameter = diameter * scale
        let needsIdentityFilter = (practice?.hideIdentities == true)
        return ZStack {
            haloGlow
            if state.artwork.theme.shape == .classic || state.artwork.theme.shape == .glass {
                wheelBackground
            } else if state.artwork.theme.shape.isBotanical {
                let botanicalSlots = Self.botanicalSlots(
                    from: state.slots,
                    hideIdentities: needsIdentityFilter,
                    isIdentityHidden: isIdentityHidden(for:)
                )
                StudioBotanicalWheel(
                    artwork: state.artwork,
                    layout: layout,
                    slots: botanicalSlots,
                    reduceTransparency: isReduceTransparency
                )
                .equatable()
            }
            // Hue-style directional beam: a soft identity-coloured wedge from
            // the hub toward the hovered slot's icon. Sits above the disc /
            // botanical backdrop and below the sector icons, hub, and label
            // chip so outer-ring beams never wash over inner-ring icons.
            directionalBeamLayer(layout: layout)
            ForEach(state.slots) { slot in
                sectorView(slot: slot, layout: layout)
            }
            if let practice, practice.interactive,
               let target = practice.pulsingTargetSlot,
               practice.feedbackTargetSlot == nil {
                practicePulsingOverlay(slotIndex: target, layout: layout)
            }
            centerHub
            // Only the label sits inside a GlassEffectContainer so the chip
            // can morph between slots via `glassEffectID`. The wheel disc is
            // a single glass element on its own — no container needed — and
            // the sector icons must NOT be inside any container or they get
            // pulled into the glass sampling and frosted.
            labelOverlay(layout: layout, canvasDiameter: diameter)
            // Action Arc (layer 2) overlays the wheel when summoned. Lives
            // on top of every slot so chips can extend past the visible
            // disc rim. The wheel itself stays visible underneath.
            if practice == nil, let arc = state.activeArc {
                ActionArcView(
                    arc: arc,
                    hoverChip: state.arcHoverChip,
                    sectorCount: state.slotCount,
                    ringLayout: layout,
                    canvasDiameter: diameter,
                    isHighContrast: isHighContrast,
                    reduceTransparencyOverride: isReduceTransparency,
                    visibleBounds: state.visibleCanvasBounds,
                    selectedWindowIndex: state.activeArcWindowIndex,
                    onSelectChip: { idx in
                        Self.handleSelectArcChip(idx, on: state)
                    }
                )
            }
            // Profile tab strip — sits above the wheel inside the
            // panel's breathing-room margin. Anchored to .top so it
            // floats independently of the wheel's centred geometry.
            if practice == nil {
                profileTabStrip(canvasDiameter: diameter)
            }
        }
        // Motion ① + ⑤: scale + opacity driven by state.summonProgress
        // (0 collapsed → 1 settled) and state.dismissProgress (0 rest
        // → 1 launched). Scales the ZStack contents WITHIN the
        // surrounding constant frame so layout doesn't reflow — only
        // the visual rendering animates. Hit-test gesture lives below
        // this transform, so cursor coords keep tracking the panel's
        // fixed-size frame; during the 0.32s summon curve the cursor
        // is parked at hub centre anyway, so the brief mismatch is
        // not user-visible.
        .scaleEffect(transformScale)
        .opacity(transformOpacity)
        .frame(width: diameter,
               height: diameter)
        .scaleEffect(scale)
        .frame(width: outerDiameter,
               height: outerDiameter)
        // Not a Circle: that would clip the profile strip's outer pills out of hit-testing.
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityRootLabel))
        .onContinuousHover { phase in
            guard let practice else { return }
            switch phase {
            case .active(let location):
                Self.handleEmbeddedHoverChanged(
                    location: location,
                    pointerGate: &pointerGate,
                    on: state,
                    isInteractive: practice.interactive,
                    sectorIndex: sectorIndex(at:)
                )
            case .ended:
                Self.handleEmbeddedHoverEnded(
                    pointerGate: &pointerGate,
                    on: state,
                    isInteractive: practice.interactive
                )
            }
        }
        .gesture(hoverGesture)
    }

    /// Pure helper for the wheel's summon/dismiss scale curve so tests can
    /// verify both normal motion (`0.40 → 1.00 → 1.55`) and Reduce Motion
    /// (`1.00` throughout for a pure opacity fade).
    internal static func resolvedTransformScale(
        summonProgress: CGFloat,
        dismissProgress: CGFloat,
        reduceMotion: Bool
    ) -> CGFloat {
        guard !reduceMotion else { return 1.0 }
        let summon = 0.40 + 0.60 * summonProgress
        let dismiss = 0.55 * dismissProgress
        return summon + dismiss
    }

    /// Visual scale combining the summon "explode" curve (0.40 → 1.00)
    /// and the dismiss "launch" curve (1.00 → 1.55). Under Reduce Motion
    /// stays pinned at 1.00 so summon/dismiss is a pure opacity fade.
    private var transformScale: CGFloat {
        Self.resolvedTransformScale(
            summonProgress: state.summonProgress,
            dismissProgress: state.dismissProgress,
            reduceMotion: reduceMotion
        )
    }

    /// Visual opacity. summonProgress fades in; dismissProgress fades
    /// out — combined so the dismiss starts from full opacity even if
    /// the user committed before the summon curve finished.
    private var transformOpacity: Double {
        state.summonProgress * (1 - state.dismissProgress)
    }

    private var accessibilityRootLabel: String {
        if let arc = state.activeArc {
            return String(
                format: NSLocalizedString(
                    "Halo action arc for %@",
                    comment: "VoiceOver label when Action Arc is open"
                ),
                arc.appName
            )
        }
        return NSLocalizedString(
            "Halo radial app launcher",
            comment: "VoiceOver label for the radial wheel"
        )
    }

    /// Ambient tint for the idle wheel — the active profile's chosen
    /// colour, faded so the wheel reads as "this is the Work profile"
    /// without competing with a hovered slot's stronger accent. `nil`
    /// when the user hasn't picked a tint for the active profile.
    var profileTint: Color? {
        state.profileTint?.swiftUIColor
    }

    // MARK: - Profile tab strip (edge-aware placement)

    /// Pill switcher anchored above or below the wheel depending on
    /// `state.edgeAnchor`. `.top` (wheel pushed against the screen
    /// top) flips the strip *below* the wheel so it doesn't slam
    /// against the menu bar; `.bottom` flips it *above*; `.none`
    /// (panel in the middle of the screen) keeps the default above
    /// placement. Hidden by ProfileTabBar when there's only one
    /// profile.
    ///
    /// The 38pt inset leaves ~12pt between the strip and the top slot's
    /// hover label chip. The strip fades out while the Action Arc is up
    /// because the top slot's arc chips reach into the same band.
    internal static func isProfileTabStripAccessibilityHidden(arcActive: Bool) -> Bool {
        arcActive
    }

    nonisolated internal static func profileTabStripHorizontalBounds(
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?,
        edgeMargin: CGFloat = 8
    ) -> (left: CGFloat, right: CGFloat, maxWidth: CGFloat) {
        let canvasHalf: CGFloat = (canvasDiameter.isFinite && canvasDiameter > 0) ? canvasDiameter / 2 : 0
        let safeMargin: CGFloat = edgeMargin.isFinite ? max(0, edgeMargin) : 8
        let fallbackLeft = -canvasHalf + safeMargin
        let fallbackRight = canvasHalf - safeMargin

        if let visibleBounds,
           !visibleBounds.isNull,
           !visibleBounds.isInfinite,
           visibleBounds.origin.x.isFinite,
           visibleBounds.origin.y.isFinite,
           visibleBounds.size.width.isFinite,
           visibleBounds.size.height.isFinite,
           visibleBounds.size.width > 0,
           visibleBounds.size.height > 0,
           visibleBounds.minX.isFinite,
           visibleBounds.maxX.isFinite {
            let left = max(-canvasHalf, visibleBounds.minX) + safeMargin
            let right = min(canvasHalf, visibleBounds.maxX) - safeMargin
            if left.isFinite, right.isFinite, right > left {
                return (left, right, max(0, right - left))
            }
        }

        let left = fallbackLeft.isFinite ? fallbackLeft : 0
        let right = fallbackRight.isFinite ? fallbackRight : 0
        return (left, right, max(0, right - left))
    }

    nonisolated internal static func profileTabStripVerticalPadding(
        canvasDiameter: CGFloat,
        placeBelow: Bool,
        visibleBounds: CGRect?,
        basePadding: CGFloat = 38,
        edgeMargin: CGFloat = 8,
        stripHeight: CGFloat = 36
    ) -> CGFloat {
        let fallbackPadding: CGFloat = basePadding.isFinite ? max(0, basePadding) : 38
        guard canvasDiameter.isFinite, canvasDiameter > 0,
              basePadding.isFinite, basePadding >= 0,
              edgeMargin.isFinite, edgeMargin >= 0,
              stripHeight.isFinite, stripHeight >= 0,
              let visibleBounds,
              !visibleBounds.isNull,
              !visibleBounds.isInfinite,
              visibleBounds.origin.x.isFinite,
              visibleBounds.origin.y.isFinite,
              visibleBounds.size.width.isFinite,
              visibleBounds.size.height.isFinite,
              visibleBounds.size.width > 0,
              visibleBounds.size.height > 0,
              visibleBounds.minY.isFinite,
              visibleBounds.maxY.isFinite
        else { return fallbackPadding }

        let canvasHalf = canvasDiameter / 2
        let visibleTop = min(canvasDiameter, max(0, visibleBounds.minY + canvasHalf))
        let visibleBottom = min(canvasDiameter, max(visibleTop, visibleBounds.maxY + canvasHalf))
        let maxCanvasPadding = max(0, canvasDiameter - stripHeight)

        if !placeBelow {
            let minTopPadding = visibleTop + edgeMargin
            let maxTopPadding = max(minTopPadding, visibleBottom - stripHeight - edgeMargin)
            let desired = max(basePadding, minTopPadding)
            let clamped = min(desired, min(maxTopPadding, maxCanvasPadding))
            return clamped.isFinite ? max(0, clamped) : fallbackPadding
        } else {
            let visibleBottomInset = max(0, canvasDiameter - visibleBottom)
            let minBottomPadding = visibleBottomInset + edgeMargin
            let maxBottomPadding = max(minBottomPadding, canvasDiameter - visibleTop - stripHeight - edgeMargin)
            let desired = max(basePadding, minBottomPadding)
            let clamped = min(desired, min(maxBottomPadding, maxCanvasPadding))
            return clamped.isFinite ? max(0, clamped) : fallbackPadding
        }
    }

    nonisolated internal static func clampedHorizontalCenter(
        contentWidth: CGFloat,
        leftBound: CGFloat,
        rightBound: CGFloat
    ) -> CGFloat {
        guard leftBound.isFinite, rightBound.isFinite else { return 0 }
        let safeWidth = contentWidth.isFinite ? max(0, contentWidth) : 0
        let span = rightBound - leftBound
        let mid = span.isFinite ? (leftBound + span / 2) : (leftBound / 2 + rightBound / 2)
        guard span > 0 else { return mid.isFinite ? mid : 0 }
        if !span.isFinite || safeWidth < span {
            let half = safeWidth / 2
            let minCenter = leftBound + half
            let maxCenter = rightBound - half
            if minCenter.isFinite, maxCenter.isFinite, minCenter <= maxCenter {
                let result = min(max(0, minCenter), maxCenter)
                return result.isFinite ? result : 0
            }
        }
        return mid.isFinite ? mid : 0
    }

    private struct ClampedHorizontalStripLayout: Layout {
        let leftBound: CGFloat
        let rightBound: CGFloat

        func sizeThatFits(
            proposal: ProposedViewSize,
            subviews: Subviews,
            cache: inout ()
        ) -> CGSize {
            guard let subview = subviews.first else { return .zero }
            let maxWidth = (leftBound.isFinite && rightBound.isFinite)
                ? max(0, rightBound - leftBound)
                : 0
            let measured = subview.sizeThatFits(
                ProposedViewSize(width: maxWidth, height: proposal.height)
            )
            let width: CGFloat
            if let proposedWidth = proposal.width, proposedWidth.isFinite {
                width = proposedWidth
            } else {
                width = measured.width
            }
            return CGSize(width: width, height: measured.height)
        }

        func placeSubviews(
            in bounds: CGRect,
            proposal: ProposedViewSize,
            subviews: Subviews,
            cache: inout ()
        ) {
            guard let subview = subviews.first else { return }
            let maxWidth = (leftBound.isFinite && rightBound.isFinite)
                ? max(0, rightBound - leftBound)
                : 0
            let measured = subview.sizeThatFits(
                ProposedViewSize(width: maxWidth, height: bounds.height)
            )
            let centerX = bounds.midX + RadialView.clampedHorizontalCenter(
                contentWidth: measured.width,
                leftBound: leftBound,
                rightBound: rightBound
            )
            subview.place(
                at: CGPoint(x: centerX, y: bounds.midY),
                anchor: .center,
                proposal: ProposedViewSize(width: measured.width, height: measured.height)
            )
        }
    }

    private func profileTabStrip(canvasDiameter: CGFloat) -> some View {
        let placeBelow = state.edgeAnchor == .top
        let arcActive = state.activeArc != nil
        let hBounds = Self.profileTabStripHorizontalBounds(
            canvasDiameter: canvasDiameter,
            visibleBounds: practice == nil ? state.visibleCanvasBounds : nil
        )
        let verticalPadding = Self.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: placeBelow,
            visibleBounds: practice == nil ? state.visibleCanvasBounds : nil
        )
        return ClampedHorizontalStripLayout(leftBound: hBounds.left, rightBound: hBounds.right) {
            ProfileTabBar(
                pills: state.profilePills,
                activeID: state.activeProfileID,
                onSwitch: { id in state.onSwitchProfile?(id) },
                onSecondaryClick: arcActive ? nil : { id, point in state.onProfileContextMenu?(id, point) },
                maxWidth: hBounds.maxWidth,
                reduceTransparencyOverride: isReduceTransparency
            )
        }
        .padding(.top, placeBelow ? 0 : verticalPadding)
        .padding(.bottom, placeBelow ? verticalPadding : 0)
        .frame(width: canvasDiameter,
               height: canvasDiameter,
               alignment: placeBelow ? .bottom : .top)
        .opacity(arcActive ? 0 : 1)
        .allowsHitTesting(state.profilePills.count > 1 && !arcActive)
        .accessibilityHidden(Self.isProfileTabStripAccessibilityHidden(arcActive: arcActive))
        .animation(Animation.Halo.echo(reduceMotion: reduceMotion),
                   value: state.edgeAnchor)
        .animation(Animation.Halo.echo(reduceMotion: reduceMotion),
                   value: arcActive)
    }

    // MARK: - Phase helpers

    var hoveredSlot: HaloSlot? {
        guard let id = state.currentHoverSlot else { return nil }
        return state.slots.first { $0.id == id }
    }

    func isHovered(_ id: Int) -> Bool {
        if case .hovering(let i) = state.phase, i == id { return true }
        return false
    }

    func isPreviewing(_ id: Int) -> Bool {
        if case .previewing(let i) = state.phase, i == id { return true }
        return false
    }

    func isCommitting(_ id: Int) -> Bool {
        if case .committing(let i) = state.phase, i == id { return true }
        return false
    }

    // MARK: - Hit testing

    private var hoverGesture: some Gesture {
        // DragGesture(minimumDistance: 0) serves both hover tracking (onChanged
        // fires on every cursor update once the mouse is inside the view) and
        // click-to-commit (onEnded fires on mouse-up). A sibling
        // `.onTapGesture` gets swallowed by this drag on the mouseDown, which
        // is why menu-bar-summon → click never committed before — the tap
        // recogniser never won.
        //
        // Action Arc chips are `allowsHitTesting(false)` and sit outside the
        // arc-mode slot reach (`visibleOuterRadius`), so they're tested here
        // first; otherwise a left click on a chip would fall through to
        // nothing.
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                Self.handleGestureChanged(
                    on: state,
                    isInteractive: practice?.interactive ?? true,
                    isPracticeMode: practice != nil,
                    arcChipIndex: { arc in arcChipIndex(atGestureLocation: value.location, for: arc) },
                    arcWindowIndex: { arc in arcWindowIndex(atGestureLocation: value.location, for: arc) },
                    sectorIndex: { sectorIndex(at: value.location) }
                )
            }
            .onEnded { value in
                Self.handleGestureEnded(
                    on: state,
                    isInteractive: practice?.interactive ?? true,
                    isPracticeMode: practice != nil,
                    arcChipIndex: { arc in arcChipIndex(atGestureLocation: value.location, for: arc) },
                    arcWindowIndex: { arc in arcWindowIndex(atGestureLocation: value.location, for: arc) },
                    sectorIndex: { sectorIndex(at: value.location) }
                )
            }
    }

    /// Handles `.onContinuousHover(.active)` updates on embedded wheels
    /// (Practice Arena, Studio, Onboarding). Routes pointer coordinates through
    /// `PointerReclaimGate` so stationary or sub-threshold hover jitter never
    /// steals keyboard or scroll-wheel selection while real pointer movement
    /// reclaims it cleanly.
    @MainActor
    internal static func handleEmbeddedHoverChanged(
        location: CGPoint,
        pointerGate: inout PointerReclaimGate,
        on state: HaloState,
        isInteractive: Bool = true,
        sectorIndex: (CGPoint) -> Int?
    ) {
        guard isInteractive, state.phase != .hidden else { return }
        if case .committing = state.phase { return }
        let moved = pointerGate.pointerMoved(
            to: location,
            inputOwnsSelection: state.inputOwnsSelection,
            generation: state.inputSelectionGeneration
        )
        state.updateHover(slot: moved ? sectorIndex(location) : nil, pointerMoved: moved)
    }

    /// Handles `.onContinuousHover(.ended)` on embedded wheels. Always resets
    /// `pointerGate` so a later re-entry starts a fresh baseline, and clears
    /// hover only when interactive, visible, not committing, and not owned by
    /// keyboard/scroll selection.
    @MainActor
    internal static func handleEmbeddedHoverEnded(
        pointerGate: inout PointerReclaimGate,
        on state: HaloState,
        isInteractive: Bool = true
    ) {
        pointerGate = PointerReclaimGate()
        guard isInteractive, state.phase != .hidden, !state.inputOwnsSelection else { return }
        if case .committing = state.phase { return }
        state.updateHover(slot: nil)
    }

    /// Handles pointer drag/hover updates on the wheel while ensuring a
    /// dismissed (`.hidden`) or in-flight `.committing` wheel can never be
    /// mutated or resurrected by trailing gesture callbacks.
    @MainActor
    static func handleGestureChanged(
        on state: HaloState,
        isInteractive: Bool = true,
        isPracticeMode: Bool = false,
        arcChipIndex: (ActiveArc) -> Int?,
        arcWindowIndex: (ActiveArc) -> Int? = { _ in nil },
        sectorIndex: () -> Int?
    ) {
        guard isInteractive, state.phase != .hidden else { return }
        if case .committing = state.phase { return }
        if !isPracticeMode, let arc = state.activeArc {
            if let chip = arcChipIndex(arc) {
                guard arc.chips.indices.contains(chip) else { return }
                guard arc.isChipAvailable(at: chip) else {
                    state.updateArcPointer(chip: nil, windowIndex: nil, pointerMoved: true)
                    state.updateHover(slot: nil, pointerMoved: true)
                    return
                }
                state.updateArcPointer(chip: chip, windowIndex: nil, pointerMoved: true)
                return
            }
            if let winIdx = arcWindowIndex(arc) {
                let displayed = min(arc.windows.count, WindowSwitcher.maxDisplayedWindows)
                guard displayed >= 2, (0..<displayed).contains(winIdx) else { return }
                state.updateArcPointer(chip: nil, windowIndex: winIdx, pointerMoved: true)
                return
            }
            clearStaleArcSelectionForSlotCommit(on: state)
        }
        state.updateHover(slot: sectorIndex())
    }

    /// Handles pointer release commits on the wheel. Blocks trailing releases
    /// after dismiss (`.hidden`) and duplicate commits on the already
    /// committing slot, while preserving the ability to switch to a different
    /// slot during a cold-launch dwell.
    @MainActor
    static func handleGestureEnded(
        on state: HaloState,
        isInteractive: Bool = true,
        isPracticeMode: Bool = false,
        arcChipIndex: (ActiveArc) -> Int?,
        arcWindowIndex: (ActiveArc) -> Int? = { _ in nil },
        sectorIndex: () -> Int?
    ) {
        guard isInteractive, state.phase != .hidden else { return }
        if !isPracticeMode, let arc = state.activeArc {
            if let chip = arcChipIndex(arc) {
                guard arc.isChipAvailable(at: chip) else { return }
                handleSelectArcChip(chip, on: state)
                return
            }
            if let winIdx = arcWindowIndex(arc) {
                let displayed = min(arc.windows.count, WindowSwitcher.maxDisplayedWindows)
                guard displayed >= 2, (0..<displayed).contains(winIdx) else { return }
                state.updateArcPointer(chip: nil, windowIndex: winIdx, pointerMoved: true)
                state.onSelectArcWindow?(arc.windows[winIdx].id, arc.bundleID)
                return
            }
            // A stale chip hover or window focus must not hijack a slot commit.
            clearStaleArcSelectionForSlotCommit(on: state)
        }
        if let i = sectorIndex() {
            handleSlotActivate(slotID: i, on: state, isInteractive: isInteractive)
        }
    }

    /// Handles Action Arc chip activation (pointer click or VoiceOver action).
    /// Inert once the wheel is `.hidden`, the arc has closed, or the chip
    /// index is out of range.
    @MainActor
    static func handleSelectArcChip(_ chipIndex: Int, on state: HaloState) {
        guard state.phase != .hidden,
              let arc = state.activeArc,
              arc.chips.indices.contains(chipIndex),
              arc.isChipAvailable(at: chipIndex)
        else { return }
        state.arcSelectedWindowIndex = nil
        state.arcHoverWindowIndex = nil
        state.arcHoverChip = chipIndex
        state.onCommit?()
    }

    /// Handles direct slot activation (pointer release or VoiceOver action).
    /// Blocks `.hidden` resurrection and duplicate same-slot commits while
    /// allowing the user to redirect to a different slot during a cold launch.
    @MainActor
    static func handleSlotActivate(
        slotID: Int,
        on state: HaloState,
        isInteractive: Bool = true
    ) {
        guard isInteractive, state.phase != .hidden, (0..<state.slotCount).contains(slotID) else {
            return
        }
        if case .committing(let committingSlot) = state.phase, committingSlot == slotID {
            return
        }
        clearStaleArcSelectionForSlotCommit(on: state)
        state.phase = .previewing(slotID)
        state.onCommit?()
    }

    /// Clears stale Action Arc chip hover, pointer window hover, and keyboard
    /// window-capsule focus before hovering or committing a wheel slot via
    /// pointer drag/click so none of them can hijack the slot commit.
    @MainActor
    static func clearStaleArcSelectionForSlotCommit(on state: HaloState) {
        if state.arcHoverChip != nil {
            state.arcHoverChip = nil
        }
        if state.arcHoverWindowIndex != nil {
            state.arcHoverWindowIndex = nil
        }
        if state.arcSelectedWindowIndex != nil {
            state.arcSelectedWindowIndex = nil
        }
    }

    private func arcChipIndex(atGestureLocation location: CGPoint, for arc: ActiveArc) -> Int? {
        let layout = ringLayout
        return Self.arcChipIndex(
            atGestureLocation: location,
            for: arc,
            layout: layout,
            panelScale: effectiveScale(for: layout),
            canvasDiameter: canvasDiameter(for: layout),
            visibleBounds: state.visibleCanvasBounds
        )
    }

    private func arcWindowIndex(atGestureLocation location: CGPoint, for arc: ActiveArc) -> Int? {
        let layout = ringLayout
        return Self.arcWindowIndex(
            atGestureLocation: location,
            for: arc,
            layout: layout,
            panelScale: effectiveScale(for: layout),
            canvasDiameter: canvasDiameter(for: layout),
            visibleBounds: state.visibleCanvasBounds
        )
    }

    /// Converts a SwiftUI gesture location (y-down, origin at the top-left of
    /// the scaled `canvasDiameter` frame) to unscaled wheel-centre y-up
    /// coordinates, matching the cursor poll's `centeredPoint`.
    static func centeredPoint(
        forGestureLocation location: CGPoint,
        panelScale: CGFloat,
        canvasDiameter: CGFloat
    ) -> CGPoint {
        let scale = max(panelScale, 0.001)
        return CGPoint(
            x: location.x / scale - canvasDiameter / 2,
            y: canvasDiameter / 2 - location.y / scale
        )
    }

    /// Action Arc chip under a SwiftUI gesture location, or nil. Shares
    /// `ActionArcGeometry.chipIndex` with the cursor poll so click and hover
    /// agree on every chip.
    @MainActor
    static func arcChipIndex(
        atGestureLocation location: CGPoint,
        for arc: ActiveArc,
        layout: RadialRingLayout,
        panelScale: CGFloat,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect? = nil
    ) -> Int? {
        ActionArcGeometry.chipIndex(
            forCenteredPoint: centeredPoint(
                forGestureLocation: location,
                panelScale: panelScale,
                canvasDiameter: canvasDiameter
            ),
            slotIndex: arc.slotIndex,
            layout: layout,
            chipCount: arc.chips.count,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
    }

    /// Action Arc window capsule under a SwiftUI gesture location, or nil.
    /// Shares `ArcWindowShelfLayout.windowIndex` with the cursor poll so drag,
    /// click, and hover agree on every capsule.
    @MainActor
    static func arcWindowIndex(
        atGestureLocation location: CGPoint,
        for arc: ActiveArc,
        layout: RadialRingLayout,
        panelScale: CGFloat,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect? = nil
    ) -> Int? {
        guard arc.windows.count >= 2 else { return nil }
        let centered = centeredPoint(
            forGestureLocation: location,
            panelScale: panelScale,
            canvasDiameter: canvasDiameter
        )
        let chipCenters = (0..<arc.chips.count).map {
            ActionArcGeometry.chipCenter(
                chipIndex: $0,
                slotIndex: arc.slotIndex,
                layout: layout,
                chipCount: arc.chips.count,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            )
        }
        return ArcWindowShelfLayout.windowIndex(
            forCenteredPoint: centered,
            slotAngle: layout.bearingRadians(forSlot: arc.slotIndex),
            windowCount: arc.windows.count,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds,
            discRadius: layout.visibleOuterRadius,
            chipCenters: chipCenters
        )
    }

    private func sectorIndex(at location: CGPoint) -> Int? {
        let layout = ringLayout
        let scale = effectiveScale(for: layout)
        let size = canvasDiameter(for: layout)
        // Same `reachRadius` outer-radius as the global cursor timer in
        // HaloWindow. Within the panel's halo/shadow buffer the cursor
        // still counts as hovering the nearest sector, matching the
        // out-of-panel global path. While the Action Arc is open, clamp
        // hits to the visible wheel disc so clicking a gap between window
        // capsules in the panel margin never triggers an opposite slot.
        let reachRadius: CGFloat
        if practice != nil {
            reachRadius = layout.discDiameter / 2 + 24
        } else if state.activeArc != nil {
            reachRadius = layout.visibleOuterRadius
        } else {
            reachRadius = layout.reachRadius
        }
        let idx = layout.sectorIndex(
            forGestureLocation: location,
            panelScale: scale,
            outerReachRadius: reachRadius,
            canvasDiameter: size
        )
        // Mirror the cursor-poll's profile-strip dead-zone here so a
        // click landing in the corridor between the visible disc rim
        // and the pill row doesn't commit the nearest slot. Without
        // this check a user clicking just-below-pill would slip past
        // the strip's empty-space hit-test and hand the event to the
        // wheel's gesture.
        if practice == nil, idx != nil {
            let centered = Self.centeredPoint(
                forGestureLocation: location,
                panelScale: scale,
                canvasDiameter: size
            )
            let envelopeLayout = RadialGeometry.liveRingLayout(
                slotCount: state.effectiveEnvelopeSlotCount
            )
            if RadialGeometry.isInProfileStripCorridor(
                centeredPoint: centered,
                edgeAnchor: state.edgeAnchor,
                visibleOuterRadius: RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: layout.visibleOuterRadius,
                    envelopeVisibleOuterRadius: envelopeLayout.visibleOuterRadius
                ),
                profileCount: state.profilePills.count
            ) {
                return nil
            }
        }
        return idx
    }
}
