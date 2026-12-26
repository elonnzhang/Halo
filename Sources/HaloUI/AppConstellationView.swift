import AppKit
import SwiftUI
import HaloCore

/// 7-day App Constellation: wheel-slot apps on an inner orbit and runner-ups
/// on an outer orbit, each drawn as an identity-colour star sized by usage.
/// Hovering previews an app's details in the bottom legend; clicking pins a
/// star so its details stay visible after the pointer leaves.
///
/// Static by design: no `TimelineView` or repeating animation, so the view
/// only redraws when its inputs, hovered star, or selected star change.
/// Layout and hit-testing live in `ConstellationGeometry`.
public struct AppConstellationView: View {
    public let nodes: [ConstellationNodeInput]
    public var canTogglePin: Bool = false
    public var pinnedBundleIDs: Set<String>? = nil
    public var onTogglePin: ((String) -> Void)? = nil
    public var onSelectionChange: ((String?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredID: String?
    @State private var selectedID: String?

    private var activeID: String? { hoveredID ?? selectedID }

    private static let cornerRadius: CGFloat = 12
    private static let infoBarHeight: CGFloat = 38

    public init(
        nodes: [ConstellationNodeInput],
        canTogglePin: Bool = false,
        pinnedBundleIDs: Set<String>? = nil,
        onTogglePin: ((String) -> Void)? = nil,
        onSelectionChange: ((String?) -> Void)? = nil
    ) {
        self.nodes = nodes
        self.canTogglePin = canTogglePin
        self.pinnedBundleIDs = pinnedBundleIDs
        self.onTogglePin = onTogglePin
        self.onSelectionChange = onSelectionChange
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            GeometryReader { proxy in
                stage(size: proxy.size)
            }
            infoBar
                .frame(height: Self.infoBarHeight)
        }
        .background(stageBackground(shape))
        .clipShape(shape)
        .overlay(stageRim(shape))
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : Animation.Halo.snap(), value: hoveredID)
        .animation(reduceMotion ? nil : Animation.Halo.snap(), value: selectedID)
        .compatOnChange(of: selectedID) { newID in
            onSelectionChange?(newID)
        }
        .compatOnChange(of: nodes) { newNodes in
            if let hoveredID, !newNodes.contains(where: { $0.id == hoveredID }) {
                self.hoveredID = nil
            }
            if let selectedID, !newNodes.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
        }
        .onDisappear {
            onSelectionChange?(nil)
        }
    }

    // MARK: - Stage

    private func stage(size: CGSize) -> some View {
        let layout = PerfSignpost.measure("constellation.layout") {
            ConstellationGeometry.layout(nodes: nodes, in: size)
        }
        let axes = ConstellationGeometry.orbitAxes(in: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        return ZStack(alignment: .topLeading) {
            nebula(axes: axes.outer)
                .position(center)

            Ellipse()
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                .frame(width: axes.inner.width * 2, height: axes.inner.height * 2)
                .position(center)

            Ellipse()
                .strokeBorder(Color.white.opacity(0.09), style: StrokeStyle(lineWidth: 0.75, dash: [2, 4]))
                .frame(width: axes.outer.width * 2, height: axes.outer.height * 2)
                .position(center)

            ForEach(layout) { node in
                let isHovered = node.id == hoveredID
                let isSelected = node.id == selectedID
                star(node, isHovered: isHovered, isSelected: isSelected)
                    .position(node.center)
                    .zIndex(isHovered ? 2 : (isSelected ? 1 : 0))
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let point):
                let id = ConstellationGeometry.hitTest(point: point, nodes: layout)?.id
                if id != hoveredID { hoveredID = id }
            case .ended:
                if hoveredID != nil { hoveredID = nil }
            }
        }
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    if let hit = ConstellationGeometry.hitTest(point: value.location, nodes: layout) {
                        selectedID = (hit.id == selectedID) ? nil : hit.id
                    } else {
                        selectedID = nil
                    }
                }
        )
    }

    private func nebula(axes: CGSize) -> some View {
        let tint = nodes.first(where: \.isSlotted)?.color.swiftUIColor ?? Color.white
        // Elliptical gradient fades to clear inside its own frame, so the
        // glow has no hard edge on a wide, flat stage.
        return Rectangle()
            .fill(
                EllipticalGradient(
                    colors: [tint.opacity(0.16), Color.white.opacity(0.04), Color.clear],
                    center: .center,
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.5
                )
            )
            .frame(width: max(0, axes.width * 1.6), height: max(0, axes.height * 1.8))
            .allowsHitTesting(false)
    }

    private func isPinned(_ node: ConstellationNodeInput) -> Bool {
        pinnedBundleIDs?.contains(node.id)
            ?? (node.isSlotted && node.source == .pinned)
    }

    @ViewBuilder
    private func applyPinAccessibilityAction<V: View>(
        to view: V,
        node: ConstellationNodeInput
    ) -> some View {
        if canTogglePin, let onTogglePin {
            let pinned = isPinned(node)
            let actionLabel = pinned
                ? NSLocalizedString("Unpin from active profile", bundle: .main, comment: "Constellation pin button tooltip")
                : NSLocalizedString("Pin to active profile", bundle: .main, comment: "Constellation pin button tooltip")
            view.accessibilityAction(named: Text(verbatim: actionLabel)) {
                onTogglePin(node.id)
            }
        } else {
            view
        }
    }

    private func star(_ node: ConstellationNodeLayout, isHovered: Bool, isSelected: Bool) -> some View {
        let r = node.radius
        let color = node.input.color.swiftUIColor
        let lifted = isHovered && !reduceMotion
        let base = ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [color.opacity(isHovered ? 0.55 : 0.34), color.opacity(0)],
                        center: .center,
                        startRadius: r * 0.6,
                        endRadius: r * 1.7
                    )
                )
                .frame(width: r * 3.4, height: r * 3.4)

            if isSelected {
                Circle()
                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
                    .frame(width: r * 2 + 6, height: r * 2 + 6)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92)))
            }

            Circle()
                .fill(Color.black.opacity(0.38))
                .frame(width: r * 2, height: r * 2)

            starCore(node, color: color)

            Circle()
                .strokeBorder(color.opacity(isHovered ? 0.95 : 0.62), lineWidth: isHovered ? 1.6 : 1)
                .frame(width: r * 2, height: r * 2)

            Circle()
                .fill(sourceColor(for: node.input))
                .frame(width: 6, height: 6)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
                .offset(x: r * 0.72, y: r * 0.72)
        }
        .scaleEffect(lifted ? 1.12 : 1)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilitySummary(node.input)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            selectedID = (node.id == selectedID) ? nil : node.id
        }
        return applyPinAccessibilityAction(to: base, node: node.input)
    }

    @ViewBuilder
    private func starCore(_ node: ConstellationNodeLayout, color: Color) -> some View {
        let side = node.radius * 1.5
        if let icon = AppIconResolver.icon(for: node.input.id) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
        } else {
            Text(verbatim: initial(of: node.input.label))
                .font(.system(size: node.radius * 0.9, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
    }

    // MARK: - Info bar

    @ViewBuilder
    private var infoBar: some View {
        ZStack {
            if let active = nodes.first(where: { $0.id == activeID }) {
                hoverDetails(active)
                    .transition(.opacity)
            } else {
                legend
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.18))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 0.75)
        }
    }

    private func hoverDetails(_ node: ConstellationNodeInput) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(node.color.swiftUIColor)
                .frame(width: 8, height: 8)
            Text(verbatim: node.label)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(verbatim: activationsText(node))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: sourceText(node))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(sourceColor(for: node))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(sourceColor(for: node).opacity(0.16)))
                .lineLimit(1)
            if canTogglePin, selectedID == node.id, let onTogglePin {
                let pinned = isPinned(node)
                Button {
                    onTogglePin(node.id)
                } label: {
                    Label(
                        pinned
                            ? NSLocalizedString("Unpin", bundle: .main, comment: "Constellation action: unpin selected app")
                            : NSLocalizedString("Pin", bundle: .main, comment: "Constellation action: pin selected app"),
                        systemImage: pinned ? "pin.slash" : "pin.fill"
                    )
                }
                .compatGlassButtonStyle()
                .controlSize(.small)
                .fixedSize()
                .help(
                    Text(
                        verbatim: pinned
                            ? NSLocalizedString("Unpin from active profile", bundle: .main, comment: "Constellation pin button tooltip")
                            : NSLocalizedString("Pin to active profile", bundle: .main, comment: "Constellation pin button tooltip")
                    )
                )
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle()
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    .frame(width: 9, height: 9)
                Text("Inner ring · Wheel")
            }
            HStack(spacing: 5) {
                Circle()
                    .strokeBorder(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [1.5, 1.5]))
                    .frame(width: 9, height: 9)
                Text("Outer ring · Runner-ups")
            }
            Spacer(minLength: 8)
            legendDot(Self.pinnedColor, "Pinned")
            legendDot(Self.mfuColor, "MFU")
            legendDot(Self.mruColor, "MRU")
            if nodes.contains(where: { $0.isSlotted && $0.source == .openApp }) {
                legendDot(Self.openAppColor, "Open")
            }
            legendDot(Self.runnerUpColor, "Runner-up")
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func legendDot(_ color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
        }
    }

    // MARK: - Stage chrome

    /// Dark smoked stage matching Settings' wheel preview surface so the
    /// identity-colour stars keep contrast in Light and Dark appearance.
    private func stageBackground(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.20, green: 0.22, blue: 0.26),
                        Color(red: 0.13, green: 0.145, blue: 0.175),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            shape.fill(
                RadialGradient(
                    colors: [Color.white.opacity(0.07), Color.clear],
                    center: UnitPoint(x: 0.5, y: 0.1),
                    startRadius: 10,
                    endRadius: 260
                )
            )
        }
    }

    private func stageRim(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(
            LinearGradient(
                colors: [
                    Color.white.opacity(0.22),
                    Color.white.opacity(0.08),
                    Color.black.opacity(0.22),
                ],
                startPoint: .top,
                endPoint: .bottom
            ),
            lineWidth: 1
        )
        .allowsHitTesting(false)
    }

    // MARK: - Text & colour helpers

    // Same palette as the Diagnostics slot list's source badges.
    private static let pinnedColor = Color.accentColor
    private static let mfuColor = Color.purple
    private static let mruColor = Color.teal
    private static let openAppColor = Color.green
    private static let runnerUpColor = Color.white.opacity(0.5)

    private func sourceColor(for node: ConstellationNodeInput) -> Color {
        guard node.isSlotted else { return Self.runnerUpColor }
        switch node.source {
        case .pinned:  return Self.pinnedColor
        case .mfu:     return Self.mfuColor
        case .mru:     return Self.mruColor
        case .openApp: return Self.openAppColor
        case .empty:   return Self.runnerUpColor
        }
    }

    /// `Slot 2 · Pinned`, or `Runner-up` for apps without a wheel slot.
    private func sourceText(_ node: ConstellationNodeInput) -> String {
        guard node.isSlotted, let slotIndex = node.slotIndex else {
            return NSLocalizedString("Runner-up", bundle: .main, comment: "Constellation: app without a wheel slot")
        }
        let slot = String(
            format: NSLocalizedString("Slot %d", bundle: .main, comment: "Wheel slot number"),
            slotIndex + 1
        )
        let source: String
        switch node.source {
        case .pinned:  source = NSLocalizedString("Pinned", bundle: .main, comment: "Slot source")
        case .mfu:     source = NSLocalizedString("MFU", bundle: .main, comment: "Slot source")
        case .mru:     source = NSLocalizedString("MRU", bundle: .main, comment: "Slot source")
        case .openApp: source = NSLocalizedString("Open", bundle: .main, comment: "Slot source: open Dock app")
        case .empty:   return slot
        }
        return "\(slot) · \(source)"
    }

    private func activationsText(_ node: ConstellationNodeInput) -> String {
        let share = node.activationShare.isFinite ? max(0, min(1, node.activationShare)) : 0
        return String(
            format: NSLocalizedString(
                "%d activations in 7 days · %@ of total",
                bundle: .main,
                comment: "Constellation hover detail: activation count and share"
            ),
            node.activations7d,
            share.formatted(.percent.precision(.fractionLength(0...1)))
        )
    }

    private func accessibilitySummary(_ node: ConstellationNodeInput) -> String {
        "\(node.label), \(sourceText(node)), \(activationsText(node))"
    }

    private func initial(of label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
    }
}
