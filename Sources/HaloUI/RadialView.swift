import SwiftUI
import HaloCore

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

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    /// Shared namespace so the wheel disc and label chip morph as one Liquid
    /// Glass system on macOS 26+. Unused on older systems but the @Namespace
    /// is cheap and keeps the codepaths symmetric.
    @Namespace var glassNamespace

    public init(state: HaloState) {
        self.state = state
    }

    var chrome: WheelChrome {
        WheelChrome(isDark: colorScheme == .dark)
    }

    public var body: some View {
        ZStack {
            haloGlow
            wheelBackground
            ForEach(state.slots) { slot in
                sectorView(slot: slot)
            }
            centerHub
            // Only the label sits inside a GlassEffectContainer so the chip
            // can morph between slots via `glassEffectID`. The wheel disc is
            // a single glass element on its own — no container needed — and
            // the sector icons must NOT be inside any container or they get
            // pulled into the glass sampling and frosted.
            labelOverlay
            // Action Arc (layer 2) overlays the wheel when summoned. Lives
            // on top of every slot so chips can extend past the visible
            // disc rim. The wheel itself stays visible underneath.
            if let arc = state.activeArc {
                ActionArcView(arc: arc, hoverChip: state.arcHoverChip)
            }
            // Profile tab strip — sits above the wheel inside the
            // panel's breathing-room margin. Anchored to .top so it
            // floats independently of the wheel's centred geometry.
            profileTabStrip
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
        .frame(width: HaloUI.Geometry.totalDiameter,
               height: HaloUI.Geometry.totalDiameter)
        .scaleEffect(HaloUI.Geometry.panelScale)
        .frame(width: HaloUI.Geometry.scaledTotalDiameter,
               height: HaloUI.Geometry.scaledTotalDiameter)
        // Not a Circle: that would clip the profile strip's outer pills out of hit-testing.
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityRootLabel))
        .gesture(hoverGesture)
    }

    /// Visual scale combining the summon "explode" curve (0.40 → 1.00)
    /// and the dismiss "launch" curve (1.00 → 1.55). Stays at 1.00
    /// once the wheel is idle on screen.
    private var transformScale: CGFloat {
        let summon = 0.40 + 0.60 * state.summonProgress
        let dismiss = 0.55 * state.dismissProgress
        return summon + dismiss
    }

    /// Visual opacity. summonProgress fades in; dismissProgress fades
    /// out — combined so the dismiss starts from full opacity even if
    /// the user committed before the summon curve finished.
    private var transformOpacity: Double {
        state.summonProgress * (1 - state.dismissProgress)
    }

    private var accessibilityRootLabel: String {
        if let arc = state.activeArc {
            return "Halo action arc for \(arc.appName)"
        }
        return "Halo radial app launcher"
    }

    /// Accent colour for the halo glow + wheel tint. Returns nil when no
    /// slot is hovered (idle wheel). The arc has its own visual treatment
    /// so we don't blend its accent here.
    var currentHoverAccent: Color? {
        hoveredSlot?.identityColor.swiftUIColor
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
    private var profileTabStrip: some View {
        let placeBelow = state.edgeAnchor == .top
        return ProfileTabBar(
            pills: state.profilePills,
            activeID: state.activeProfileID,
            onSwitch: { id in state.onSwitchProfile?(id) }
        )
        .padding(.top, placeBelow ? 0 : 18)
        .padding(.bottom, placeBelow ? 18 : 0)
        .frame(width: HaloUI.Geometry.totalDiameter,
               height: HaloUI.Geometry.totalDiameter,
               alignment: placeBelow ? .bottom : .top)
        .allowsHitTesting(state.profilePills.count > 1)
        .animation(Animation.Halo.echo(reduceMotion: reduceMotion),
                   value: state.edgeAnchor)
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
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                state.updateHover(slot: sectorIndex(at: value.location))
            }
            .onEnded { value in
                if let i = sectorIndex(at: value.location) {
                    state.phase = .previewing(i)
                    state.onCommit?()
                }
            }
    }

    private func sectorIndex(at location: CGPoint) -> Int? {
        // Same `reachDiameter` outer-radius as the global cursor timer in
        // HaloWindow. Within the panel's 100pt halo/shadow buffer the
        // cursor still counts as hovering the nearest sector, matching the
        // out-of-panel global path.
        let idx = RadialGeometry.sectorIndex(
            forGestureLocation: location,
            panelScale: HaloUI.Geometry.panelScale,
            totalDiameter: HaloUI.Geometry.totalDiameter,
            sectorCount: state.slotCount,
            innerRadius: HaloUI.Geometry.deadzoneDiameter / 2,
            outerRadius: HaloUI.Geometry.reachDiameter / 2
        )
        // Mirror the cursor-poll's profile-strip dead-zone here so a
        // click landing in the corridor between the visible disc rim
        // and the pill row doesn't commit the nearest slot. Without
        // this check a user clicking just-below-pill would slip past
        // the strip's empty-space hit-test and hand the event to the
        // wheel's gesture.
        if idx != nil, state.profilePills.count > 1 {
            let scale = HaloUI.Geometry.panelScale
            let size = HaloUI.Geometry.totalDiameter
            let centeredY = (location.y / scale) - size / 2
            // SwiftUI gesture coords are y-down (origin top-left of
            // the view), opposite to the cursor-poll's y-up math
            // space. Flip the sign before comparing with the y-up
            // edgeAnchor logic.
            let centeredYUp = -centeredY
            let visibleR = HaloUI.Geometry.visibleOuterRadius
            let inCorridor: Bool
            switch state.edgeAnchor {
            case .top:
                inCorridor = centeredYUp <= -visibleR
            case .none, .bottom:
                inCorridor = centeredYUp >= visibleR
            }
            if inCorridor { return nil }
        }
        return idx
    }
}
