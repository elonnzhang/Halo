import SwiftUI
import HaloCore
import HaloUI

struct StudioStage: View {
    @ObservedObject var model: StudioModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mover: ((StudioWidgets.Kind, StudioTheme.Widget, Bool) -> Void)? {
        if model.immersive { return nil }
        return moveWidget
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let disc = HaloUI.Geometry.haloDiameter
            let total = HaloUI.Geometry.totalDiameter
            // Fit the wheel comfortably with margin even at 900x600 and 125% wheel scale.
            let baseDiscFit = min(disc, max(160, side * 0.68))
            let maxDiscFit = max(140, side - 28)
            let targetDisc = min(maxDiscFit, baseDiscFit * model.theme.scale)
            let fitDiameter = targetDisc * (total / disc)
            let clampedFit = min(total, fitDiameter)
            let overflowScale = fitDiameter > total ? fitDiameter / total : 1.0
            let effectiveScale = (clampedFit / total) * overflowScale
            let radius = targetDisc / 2
            let safeArea = CGRect(
                x: proxy.size.width / 2 - radius,
                y: proxy.size.height / 2 - radius,
                width: radius * 2,
                height: radius * 2
            )

            ZStack {
                LinearGradient(colors: [Color(studioHex: "#334052"), Color(studioHex: "#161F23")],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                StudioBackground(artwork: model.artwork)
                if let pulse = model.pulse, model.theme.ripple, !reduceMotion {
                    RippleView(color: pulse.color)
                        .id(pulse.startedAt)
                        .allowsHitTesting(false)
                }

                // Native RadialView receives hover, center deadzone cancel, and outward drag gestures
                // directly; keyboard/VoiceOver app buttons sit behind it so they never steal drags.
                RadialView(state: model.wheel, practice: RadialPracticeOverlay(fitDiameter: clampedFit))
                    .scaleEffect(overflowScale)
                    .contentShape(Circle().inset(by: max(0, (clampedFit - targetDisc) / 2 - 10)))
                    .background { appButtons(scale: effectiveScale) }

                // Widgets render above the wheel's outer padding rectangle so they remain directly
                // clickable and draggable even in compact windows.
                StudioWidgets(
                    theme: model.theme,
                    activity: model.activity,
                    profileID: model.profileID,
                    avoiding: safeArea,
                    unit: model.immersive ? 1 : min(0.88, max(0.58, proxy.size.width / 1020)),
                    focusReset: model.stageFocusReset,
                    onMove: mover
                )
                .allowsHitTesting(!model.immersive)

                if model.showHandles, model.tab == .appearance, !model.immersive,
                   model.theme.shape == .leaf || model.theme.shape == .petal {
                    StudioHandles(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(14)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    /// Direct icon buttons give keyboard and VoiceOver users the same app selection as
    /// dragging through a sector, without intercepting mouse drags on `RadialView`.
    private func appButtons(scale: CGFloat) -> some View {
        ZStack {
            ForEach(model.wheel.slots) { slot in
                if let app = slot.app {
                    let center = RadialGeometry.center(of: slot.id, sectorCount: model.wheel.slotCount,
                                                       radius: HaloUI.Geometry.iconRadius * scale)
                    let size = HaloUI.Geometry.iconSize * scale
                    Button {
                        model.wheel.phase = .previewing(slot.id)
                        model.wheel.onCommit?()
                    } label: {
                        Color.clear.frame(width: size, height: size).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(app.name))
                    .offset(x: center.x, y: -center.y)
                }
            }
        }
    }

    private func moveWidget(_ kind: StudioWidgets.Kind, _ value: StudioTheme.Widget, _ finished: Bool) {
        var next = model.theme
        if kind == .clock { next.clock = value } else { next.agents = value }
        model.set(next, gesture: "move-widget")
        if finished { model.endGesture() }
    }
}

/// Magnified single-petal contour editor anchored off-center so the live wheel
/// remains visible while dragging the rim and shoulder handles.
private struct StudioHandles: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        let card = VStack(spacing: 8) {
            HStack {
                Text("Shape one petal").font(.headline)
                Spacer()
                Button("Done") { model.showHandles = false }
                    .controlSize(.small)
            }
            GeometryReader { proxy in
                let size = proxy.size
                let geometry = StudioHandleGeometry(size: size)
                let shape = StudioSector(index: 0, count: 5, theme: model.theme)
                shape.fill(Color(studioHex: model.theme.color).gradient)
                    .frame(width: geometry.diameter, height: geometry.diameter)
                    .position(geometry.center)
                handle(.edge, geometry: geometry)
                handle(.shoulder, geometry: geometry)
            }
            .coordinateSpace(name: "petal-drawing")
            .frame(height: 152)
            .clipped()
            Text("Drag the rim and shoulder to reshape all petals.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 268)

        if #available(macOS 26.0, *) {
            card
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        } else {
            card
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        }
    }

    private func handle(_ kind: StudioHandleGeometry.Handle, geometry: StudioHandleGeometry) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 2))
            .frame(width: 16, height: 16)
            .padding(5)
            .contentShape(Rectangle())
            .position(geometry.point(kind, theme: model.theme))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("petal-drawing"))
                    .onChanged { drag in
                        let next = geometry.update(kind, location: drag.location, theme: model.theme)
                        model.set(next, gesture: "petal-shape")
                    }
                    .onEnded { _ in model.endGesture() }
            )
    }
}
