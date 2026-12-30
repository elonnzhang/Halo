import AppKit
import SwiftUI
import HaloCore

/// Pure prefetch pause-gating policy for `AppConstellationView`.
public enum ConstellationPrefetchPolicy {
    public static func shouldPrefetch(isEnabled: Bool, coldBundleIDCount: Int) -> Bool {
        isEnabled && coldBundleIDCount > 0
    }
}

/// Pure interaction-gating policy for `AppConstellationView` so hover, tap,
/// and VoiceOver selection remain inert while a parent modal or confirmation
/// dialog is active.
public enum ConstellationInteractionPolicy: Sendable {
    public static func resolvedHoverID(
        isInteractive: Bool,
        hitID: String?
    ) -> String? {
        isInteractive ? hitID : nil
    }

    public static func shouldAcceptSelectionChange(isInteractive: Bool) -> Bool {
        isInteractive
    }

    public static func shouldClearHoverOnInteractiveChange(isInteractive: Bool) -> Bool {
        !isInteractive
    }
}

/// 7-day App Constellation: wheel-slot apps on an inner orbit and runner-ups
/// on an outer orbit, each drawn as an identity-colour star sized by usage.
/// Hovering previews an app's details in the bottom legend; clicking pins a
/// star so its details stay visible after the pointer leaves.
///
/// Static by design: no `TimelineView` or repeating animation, so the view
/// only redraws when its inputs, hovered star, or selected star change.
/// Layout and hit-testing live in `ConstellationGeometry`.
public struct AppConstellationView: View {
    internal enum FooterLayoutPolicy: Sendable {
        static let singleRowMinHeight: CGFloat = 38
        static let verticalPadding: CGFloat = 7
        static let singleRowAppNameMinWidth: CGFloat = 72
        static let singleRowLegendMinInnerWidth: CGFloat = 550
        static let singleRowLegendWithOpenMinInnerWidth: CGFloat = 600
        static let singleRowDetailsMinInnerWidth: CGFloat = 520
        static let singleRowDetailsWithPinMinInnerWidth: CGFloat = 600

        static func usesCompactLegendLayout(availableWidth: CGFloat, hasOpenSource: Bool) -> Bool {
            let threshold = hasOpenSource ? singleRowLegendWithOpenMinInnerWidth : singleRowLegendMinInnerWidth
            guard availableWidth.isFinite, availableWidth > 0 else { return true }
            return availableWidth < threshold
        }

        static func usesCompactDetailsLayout(availableWidth: CGFloat, showsPinButton: Bool) -> Bool {
            let threshold = showsPinButton ? singleRowDetailsWithPinMinInnerWidth : singleRowDetailsMinInnerWidth
            guard availableWidth.isFinite, availableWidth > 0 else { return true }
            return availableWidth < threshold
        }
    }

    internal struct ChromeStyle: Equatable, Sendable {
        let innerOrbitOpacity: Double
        let outerOrbitOpacity: Double
        let orbitLineWidth: CGFloat
        let stageBorderTopOpacity: Double
        let stageBorderMidOpacity: Double
        let stageBorderBottomOpacity: Double
        let stageBorderBottomUsesLightInk: Bool
        let stageBorderWidth: CGFloat
        let footerBackgroundOpacity: Double
        let footerDividerOpacity: Double
        let footerDividerHeight: CGFloat
        let selectionHaloOpacity: Double
        let selectionHaloWidth: CGFloat
        let secondaryTextOpacity: Double
        let legendInnerRingOpacity: Double
        let legendOuterRingOpacity: Double
        let legendRingWidth: CGFloat
        let sourceBadgeBorderOpacity: Double
        let sourceBadgeBorderWidth: CGFloat
        let starDiscFillOpacity: Double
        let nebulaOpacityMultiplier: Double
        let sourceBadgeUsesOpaqueBase: Bool
        let sourceBadgeOpaqueBaseWhite: Double
        let sourceBadgeTintOverlayOpacity: Double
    }

    internal struct PrefetchTaskKey: Equatable {
        let ids: [String]
        let isEnabled: Bool
    }

    public let nodes: [ConstellationNodeInput]
    public var canTogglePin: Bool = false
    public var pinnedBundleIDs: Set<String>? = nil
    public var onTogglePin: ((String) -> Void)? = nil
    public var onSelectionChange: ((String?) -> Void)? = nil
    public var clearSelectionToken: UInt64 = 0
    public var highContrastOverride: Bool? = nil
    public var reduceTransparencyOverride: Bool? = nil
    public var isPrefetchEnabled: Bool = true
    public var isInteractive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var hostColorScheme
    @State private var hoveredID: String?
    @State private var selectedID: String?
    @State private var iconCacheVersion: UInt64 = 0

    private var activeID: String? { hoveredID ?? selectedID }

    private var isHighContrast: Bool {
        highContrastOverride ?? (colorSchemeContrast == .increased)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var currentChromeStyle: ChromeStyle {
        Self.chromeStyle(
            highContrast: isHighContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: hostColorScheme == .dark
        )
    }

    private static let cornerRadius: CGFloat = 12

    internal static func chromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool = true
    ) -> ChromeStyle {
        if reduceTransparency {
            return ChromeStyle(
                innerOrbitOpacity: highContrast ? 0.40 : 0.24,
                outerOrbitOpacity: highContrast ? 0.36 : 0.20,
                orbitLineWidth: highContrast ? 1.25 : 1.0,
                stageBorderTopOpacity: highContrast ? 0.66 : 0.36,
                stageBorderMidOpacity: highContrast ? (isDark ? 0.48 : 0.42) : 0.22,
                stageBorderBottomOpacity: highContrast ? (isDark ? 0.44 : 0.52) : 0.32,
                stageBorderBottomUsesLightInk: highContrast ? isDark : false,
                stageBorderWidth: highContrast ? 1.5 : 1.0,
                footerBackgroundOpacity: highContrast ? 0.98 : 0.96,
                footerDividerOpacity: highContrast ? 0.44 : 0.26,
                footerDividerHeight: 1.0,
                selectionHaloOpacity: highContrast ? 1.0 : 0.92,
                selectionHaloWidth: highContrast ? 2.25 : 1.75,
                secondaryTextOpacity: highContrast ? 0.92 : 0.82,
                legendInnerRingOpacity: highContrast ? 0.88 : 0.68,
                legendOuterRingOpacity: highContrast ? 0.84 : 0.62,
                legendRingWidth: highContrast ? 1.25 : 1.0,
                sourceBadgeBorderOpacity: highContrast ? 0.82 : 0.58,
                sourceBadgeBorderWidth: highContrast ? 1.25 : 1.0,
                starDiscFillOpacity: highContrast ? 0.98 : 0.94,
                nebulaOpacityMultiplier: 0.0,
                sourceBadgeUsesOpaqueBase: true,
                sourceBadgeOpaqueBaseWhite: highContrast ? 0.08 : 0.12,
                sourceBadgeTintOverlayOpacity: highContrast ? 0.28 : 0.24
            )
        }
        guard highContrast else {
            return ChromeStyle(
                innerOrbitOpacity: 0.10,
                outerOrbitOpacity: 0.09,
                orbitLineWidth: 0.75,
                stageBorderTopOpacity: 0.22,
                stageBorderMidOpacity: 0.08,
                stageBorderBottomOpacity: 0.22,
                stageBorderBottomUsesLightInk: false,
                stageBorderWidth: 1.0,
                footerBackgroundOpacity: 0.18,
                footerDividerOpacity: 0.07,
                footerDividerHeight: 0.75,
                selectionHaloOpacity: 0.85,
                selectionHaloWidth: 1.5,
                secondaryTextOpacity: 0.62,
                legendInnerRingOpacity: 0.45,
                legendOuterRingOpacity: 0.40,
                legendRingWidth: 1.0,
                sourceBadgeBorderOpacity: 0.0,
                sourceBadgeBorderWidth: 0.0,
                starDiscFillOpacity: 0.38,
                nebulaOpacityMultiplier: 1.0,
                sourceBadgeUsesOpaqueBase: false,
                sourceBadgeOpaqueBaseWhite: 0.12,
                sourceBadgeTintOverlayOpacity: 0.16
            )
        }
        return ChromeStyle(
            innerOrbitOpacity: isDark ? 0.34 : 0.38,
            outerOrbitOpacity: isDark ? 0.30 : 0.34,
            orbitLineWidth: 1.25,
            stageBorderTopOpacity: isDark ? 0.62 : 0.54,
            stageBorderMidOpacity: isDark ? 0.44 : 0.38,
            stageBorderBottomOpacity: isDark ? 0.40 : 0.48,
            stageBorderBottomUsesLightInk: isDark,
            stageBorderWidth: 1.5,
            footerBackgroundOpacity: isDark ? 0.34 : 0.38,
            footerDividerOpacity: isDark ? 0.34 : 0.38,
            footerDividerHeight: 1.0,
            selectionHaloOpacity: 1.0,
            selectionHaloWidth: 2.25,
            secondaryTextOpacity: isDark ? 0.88 : 0.90,
            legendInnerRingOpacity: 0.85,
            legendOuterRingOpacity: 0.80,
            legendRingWidth: 1.25,
            sourceBadgeBorderOpacity: 0.72,
            sourceBadgeBorderWidth: 1.0,
            starDiscFillOpacity: 0.38,
            nebulaOpacityMultiplier: 1.0,
            sourceBadgeUsesOpaqueBase: false,
            sourceBadgeOpaqueBaseWhite: 0.08,
            sourceBadgeTintOverlayOpacity: 0.16
        )
    }

    public init(
        nodes: [ConstellationNodeInput],
        canTogglePin: Bool = false,
        pinnedBundleIDs: Set<String>? = nil,
        onTogglePin: ((String) -> Void)? = nil,
        onSelectionChange: ((String?) -> Void)? = nil,
        clearSelectionToken: UInt64 = 0,
        highContrastOverride: Bool? = nil,
        reduceTransparencyOverride: Bool? = nil,
        isPrefetchEnabled: Bool = true,
        isInteractive: Bool = true
    ) {
        self.nodes = nodes
        self.canTogglePin = canTogglePin
        self.pinnedBundleIDs = pinnedBundleIDs
        self.onTogglePin = onTogglePin
        self.onSelectionChange = onSelectionChange
        self.clearSelectionToken = clearSelectionToken
        self.highContrastOverride = highContrastOverride
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.isPrefetchEnabled = isPrefetchEnabled
        self.isInteractive = isInteractive
    }

    internal init(
        nodes: [ConstellationNodeInput],
        canTogglePin: Bool = false,
        pinnedBundleIDs: Set<String>? = nil,
        onTogglePin: ((String) -> Void)? = nil,
        onSelectionChange: ((String?) -> Void)? = nil,
        clearSelectionToken: UInt64 = 0,
        highContrastOverride: Bool? = nil,
        reduceTransparencyOverride: Bool? = nil,
        isPrefetchEnabled: Bool = true,
        isInteractive: Bool = true,
        initialSelectedID: String?
    ) {
        self.nodes = nodes
        self.canTogglePin = canTogglePin
        self.pinnedBundleIDs = pinnedBundleIDs
        self.onTogglePin = onTogglePin
        self.onSelectionChange = onSelectionChange
        self.clearSelectionToken = clearSelectionToken
        self.highContrastOverride = highContrastOverride
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.isPrefetchEnabled = isPrefetchEnabled
        self.isInteractive = isInteractive
        self._selectedID = State(initialValue: initialSelectedID)
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let plotted = ConstellationGeometry.plottedNodes(from: nodes)
        let activeNode = plotted.first(where: { $0.id == activeID })
        VStack(spacing: 0) {
            GeometryReader { proxy in
                stage(size: proxy.size, plotted: plotted)
            }
            ConstellationFooterBar(
                activeNode: activeNode,
                hasOpenSource: plotted.contains(where: { $0.isSlotted && $0.source == .openApp }),
                isSelected: activeNode.map { $0.id == selectedID } ?? false,
                isPinned: activeNode.map(isPinned) ?? false,
                canTogglePin: canTogglePin,
                isInteractive: isInteractive,
                highContrastOverride: highContrastOverride,
                reduceTransparencyOverride: effectiveReduceTransparency,
                hostIsDarkOverride: hostColorScheme == .dark,
                onTogglePin: onTogglePin
            )
        }
        .background(stageBackground(shape))
        .clipShape(shape)
        .overlay(stageRim(shape))
        .allowsHitTesting(isInteractive)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : Animation.Halo.snap(), value: hoveredID)
        .animation(reduceMotion ? nil : Animation.Halo.snap(), value: selectedID)
        .compatOnChange(of: isInteractive) { newValue in
            if ConstellationInteractionPolicy.shouldClearHoverOnInteractiveChange(isInteractive: newValue) {
                hoveredID = nil
            }
        }
        .compatOnChange(of: selectedID) { newID in
            onSelectionChange?(newID)
        }
        .compatOnChange(of: clearSelectionToken) { _ in
            if selectedID != nil {
                selectedID = nil
            }
        }
        .compatOnChange(of: nodes) { newNodes in
            let plottedIDs = Set(ConstellationGeometry.plottedNodes(from: newNodes).map(\.id))
            if let hoveredID, !plottedIDs.contains(hoveredID) {
                self.hoveredID = nil
            }
            if let selectedID, !plottedIDs.contains(selectedID) {
                self.selectedID = nil
            }
        }
        .onDisappear {
            hoveredID = nil
            selectedID = nil
            onSelectionChange?(nil)
        }
        .task(id: PrefetchTaskKey(ids: plotted.map(\.id), isEnabled: isPrefetchEnabled)) {
            guard isPrefetchEnabled else { return }
            let coldIDs = plotted.compactMap { node -> String? in
                AppIconResolver.cachedIcon(for: node.id) == nil ? node.id : nil
            }
            guard ConstellationPrefetchPolicy.shouldPrefetch(
                isEnabled: isPrefetchEnabled,
                coldBundleIDCount: coldIDs.count
            ) else { return }
            let worker = Task.detached(priority: .userInitiated) { () -> Bool in
                var warmedAny = false
                for bundleID in coldIDs {
                    guard !Task.isCancelled else { return false }
                    AppIconResolver.prefetchIcon(bundleID: bundleID)
                    if AppIconResolver.cachedIcon(for: bundleID) != nil {
                        warmedAny = true
                    }
                }
                return warmedAny
            }
            let warmedAny = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, isPrefetchEnabled, warmedAny else { return }
            iconCacheVersion &+= 1
        }
    }

    // MARK: - Stage

    private func stage(size: CGSize, plotted: [ConstellationNodeInput]) -> some View {
        let layout = PerfSignpost.measure("constellation.layout") {
            ConstellationGeometry.layout(nodes: nodes, in: size)
        }
        let axes = ConstellationGeometry.orbitAxes(in: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        let style = currentChromeStyle

        return ZStack(alignment: .topLeading) {
            if style.nebulaOpacityMultiplier > 0 {
                nebula(
                    axes: axes.outer,
                    plotted: plotted,
                    opacityMultiplier: style.nebulaOpacityMultiplier
                )
                .position(center)
            }

            Ellipse()
                .strokeBorder(Color.white.opacity(style.innerOrbitOpacity), lineWidth: style.orbitLineWidth)
                .frame(width: axes.inner.width * 2, height: axes.inner.height * 2)
                .position(center)
                .allowsHitTesting(false)

            Ellipse()
                .strokeBorder(
                    Color.white.opacity(style.outerOrbitOpacity),
                    style: StrokeStyle(lineWidth: style.orbitLineWidth, dash: [2, 4])
                )
                .frame(width: axes.outer.width * 2, height: axes.outer.height * 2)
                .position(center)
                .allowsHitTesting(false)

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
                let hitID = isInteractive
                    ? ConstellationGeometry.hitTest(point: point, nodes: layout)?.id
                    : nil
                let id = ConstellationInteractionPolicy.resolvedHoverID(
                    isInteractive: isInteractive,
                    hitID: hitID
                )
                if id != hoveredID { hoveredID = id }
            case .ended:
                if hoveredID != nil { hoveredID = nil }
            }
        }
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    guard ConstellationInteractionPolicy.shouldAcceptSelectionChange(
                        isInteractive: isInteractive
                    ) else { return }
                    if let hit = ConstellationGeometry.hitTest(point: value.location, nodes: layout) {
                        selectedID = (hit.id == selectedID) ? nil : hit.id
                    } else {
                        selectedID = nil
                    }
                }
        )
    }

    private func nebula(
        axes: CGSize,
        plotted: [ConstellationNodeInput],
        opacityMultiplier: Double
    ) -> some View {
        let tint = plotted.first(where: \.isSlotted)?.color.swiftUIColor ?? Color.white
        // Elliptical gradient fades to clear inside its own frame, so the
        // glow has no hard edge on a wide, flat stage.
        return Rectangle()
            .fill(
                EllipticalGradient(
                    colors: [
                        tint.opacity(0.16 * opacityMultiplier),
                        Color.white.opacity(0.04 * opacityMultiplier),
                        Color.clear,
                    ],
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
    private func applySelectionAccessibilityAction<V: View>(
        to view: V,
        node: ConstellationNodeLayout,
        isSelected: Bool
    ) -> some View {
        if ConstellationInteractionPolicy.shouldAcceptSelectionChange(isInteractive: isInteractive) {
            view
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    guard ConstellationInteractionPolicy.shouldAcceptSelectionChange(
                        isInteractive: isInteractive
                    ) else { return }
                    selectedID = (node.id == selectedID) ? nil : node.id
                }
        } else {
            view
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
    }

    @ViewBuilder
    private func applyPinAccessibilityAction<V: View>(
        to view: V,
        node: ConstellationNodeInput
    ) -> some View {
        if isInteractive, canTogglePin, let onTogglePin {
            let pinned = isPinned(node)
            let actionLabel = pinned
                ? NSLocalizedString("Unpin from active profile", bundle: .main, comment: "Constellation pin button tooltip")
                : NSLocalizedString("Pin to active profile", bundle: .main, comment: "Constellation pin button tooltip")
            view.accessibilityAction(named: Text(verbatim: actionLabel)) {
                guard isInteractive, canTogglePin else { return }
                onTogglePin(node.id)
            }
        } else {
            view
        }
    }

    private func star(_ node: ConstellationNodeLayout, isHovered: Bool, isSelected: Bool) -> some View {
        let style = currentChromeStyle
        let r = node.radius
        let color = node.input.color.swiftUIColor
        let lifted = isHovered && !reduceMotion
        let base = ZStack {
            if style.nebulaOpacityMultiplier > 0 {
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
            }

            if isSelected {
                Circle()
                    .strokeBorder(
                        Color.white.opacity(style.selectionHaloOpacity),
                        lineWidth: style.selectionHaloWidth
                    )
                    .frame(width: r * 2 + 6, height: r * 2 + 6)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92)))
            }

            Circle()
                .fill(
                    effectiveReduceTransparency
                        ? Color(.sRGB, white: isHighContrast ? 0.06 : 0.09, opacity: style.starDiscFillOpacity)
                        : Color.black.opacity(style.starDiscFillOpacity)
                )
                .frame(width: r * 2, height: r * 2)

            starCore(node)

            Circle()
                .strokeBorder(
                    color.opacity(isHovered ? 0.95 : (effectiveReduceTransparency ? 0.85 : 0.62)),
                    lineWidth: isHovered ? 1.6 : (effectiveReduceTransparency ? 1.2 : 1)
                )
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
        let selectable = applySelectionAccessibilityAction(to: base, node: node, isSelected: isSelected)
        return applyPinAccessibilityAction(to: selectable, node: node.input)
    }

    /// Resolves the fallback monogram foreground colour drawn inside a dark
    /// star disc before the app icon is cached. High Contrast uses crisp white;
    /// standard mode lifts dark OKLCH colours (`lightness < 0.72`) while
    /// preserving hue and capping chroma against neon clipping.
    internal static func fallbackMonogramColor(
        for identityColor: IdentityColor,
        highContrast: Bool
    ) -> Color {
        if highContrast {
            return .white
        }
        let safe = identityColor.sanitized()
        if safe.lightness < 0.72 {
            return IdentityColor(
                lightness: max(0.76, safe.lightness),
                chroma: min(safe.chroma, 0.14),
                hue: safe.hue
            ).swiftUIColor
        }
        return safe.swiftUIColor
    }

    @ViewBuilder
    private func starCore(_ node: ConstellationNodeLayout) -> some View {
        let _ = iconCacheVersion
        let side = node.radius * 1.5
        if let icon = AppIconResolver.cachedIcon(for: node.input.id) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
        } else {
            Text(verbatim: initial(of: node.input.label))
                .font(.system(size: node.radius * 0.9, weight: .semibold, design: .rounded))
                .foregroundStyle(
                    Self.fallbackMonogramColor(
                        for: node.input.color,
                        highContrast: isHighContrast
                    )
                )
        }
    }

    // MARK: - Stage chrome

    /// Dark smoked stage matching Settings' wheel preview surface so the
    /// identity-colour stars keep contrast in Light and Dark appearance.
    @ViewBuilder
    private func stageBackground(_ shape: RoundedRectangle) -> some View {
        if effectiveReduceTransparency {
            shape.fill(
                isHighContrast
                    ? Color(.sRGB, red: 0.11, green: 0.12, blue: 0.15, opacity: 1.0)
                    : Color(.sRGB, red: 0.14, green: 0.155, blue: 0.19, opacity: 1.0)
            )
        } else {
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
    }

    private func stageRim(_ shape: RoundedRectangle) -> some View {
        let style = currentChromeStyle
        let bottomColor = style.stageBorderBottomUsesLightInk
            ? Color.white.opacity(style.stageBorderBottomOpacity)
            : Color.black.opacity(style.stageBorderBottomOpacity)
        return shape.strokeBorder(
            LinearGradient(
                colors: [
                    Color.white.opacity(style.stageBorderTopOpacity),
                    Color.white.opacity(style.stageBorderMidOpacity),
                    bottomColor,
                ],
                startPoint: .top,
                endPoint: .bottom
            ),
            lineWidth: style.stageBorderWidth
        )
        .allowsHitTesting(false)
    }

    // MARK: - Text & colour helpers

    /// WCAG-AA / WCAG-AAA calibrated sRGB colours for slot-source indicators,
    /// legend dots, and the bottom status capsule on the always-dark smoked
    /// constellation stage (`#21252D` top gradient, `#1E2128`–`#1B1E25` footer).
    /// Using explicit dark-stage sRGB tints prevents macOS Light + Increase
    /// Contrast from resolving dynamic system colours to dark inks on the dark footer.
    public static func sourceColorComponents(
        for source: SlotSource,
        isSlotted: Bool,
        highContrast: Bool
    ) -> (r: Double, g: Double, b: Double) {
        guard isSlotted else {
            return highContrast ? (0.88, 0.90, 0.94) : (0.72, 0.75, 0.80)
        }
        switch source {
        case .pinned:
            return highContrast ? (0.58, 0.82, 1.00) : (0.42, 0.72, 1.00)
        case .mfu:
            return highContrast ? (0.86, 0.72, 1.00) : (0.78, 0.58, 1.00)
        case .mru:
            return highContrast ? (0.48, 0.92, 0.95) : (0.32, 0.84, 0.88)
        case .openApp:
            return highContrast ? (0.52, 0.94, 0.68) : (0.36, 0.86, 0.56)
        case .empty:
            return highContrast ? (0.88, 0.90, 0.94) : (0.72, 0.75, 0.80)
        }
    }

    internal static func sourceColor(
        for source: SlotSource,
        isSlotted: Bool,
        highContrast: Bool
    ) -> Color {
        let components = sourceColorComponents(
            for: source,
            isSlotted: isSlotted,
            highContrast: highContrast
        )
        return Color(.sRGB, red: components.r, green: components.g, blue: components.b, opacity: 1.0)
    }

    private func sourceColor(for node: ConstellationNodeInput) -> Color {
        Self.sourceColor(for: node.source, isSlotted: node.isSlotted, highContrast: isHighContrast)
    }

    /// `Slot 2 · Pinned`, or `Runner-up` for apps without a wheel slot.
    internal static func sourceText(_ node: ConstellationNodeInput) -> String {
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

    internal static func activationsText(_ node: ConstellationNodeInput) -> String {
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
        "\(node.label), \(Self.sourceText(node)), \(Self.activationsText(node))"
    }

    private func initial(of label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
    }
}

/// Mounted footer bar for `AppConstellationView` that switches cleanly between
/// single-row and compact two-row layouts for both the hovered/selected app
/// details bar and the ring/source legend without clipping.
internal struct ConstellationFooterBar: View {
    let activeNode: ConstellationNodeInput?
    let hasOpenSource: Bool
    let isSelected: Bool
    let isPinned: Bool
    let canTogglePin: Bool
    let isInteractive: Bool
    let highContrastOverride: Bool?
    let reduceTransparencyOverride: Bool?
    let hostIsDarkOverride: Bool?
    let onTogglePin: ((String) -> Void)?

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme

    init(
        activeNode: ConstellationNodeInput?,
        hasOpenSource: Bool,
        isSelected: Bool = false,
        isPinned: Bool = false,
        canTogglePin: Bool = false,
        isInteractive: Bool = true,
        highContrastOverride: Bool? = nil,
        reduceTransparencyOverride: Bool? = nil,
        hostIsDarkOverride: Bool? = nil,
        onTogglePin: ((String) -> Void)? = nil
    ) {
        self.activeNode = activeNode
        self.hasOpenSource = hasOpenSource
        self.isSelected = isSelected
        self.isPinned = isPinned
        self.canTogglePin = canTogglePin
        self.isInteractive = isInteractive
        self.highContrastOverride = highContrastOverride
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.hostIsDarkOverride = hostIsDarkOverride
        self.onTogglePin = onTogglePin
    }

    private var isHighContrast: Bool {
        highContrastOverride ?? (colorSchemeContrast == .increased)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var isHostDark: Bool {
        hostIsDarkOverride ?? (colorScheme == .dark)
    }

    private var style: AppConstellationView.ChromeStyle {
        AppConstellationView.chromeStyle(
            highContrast: isHighContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: isHostDark
        )
    }

    var body: some View {
        ZStack {
            if let active = activeNode {
                hoverDetails(active)
                    .transition(.opacity)
            } else {
                legend
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, AppConstellationView.FooterLayoutPolicy.verticalPadding)
        .frame(maxWidth: .infinity, minHeight: AppConstellationView.FooterLayoutPolicy.singleRowMinHeight)
        .background(
            effectiveReduceTransparency
                ? Color(.sRGB, white: isHighContrast ? 0.05 : 0.08, opacity: style.footerBackgroundOpacity)
                : Color.black.opacity(style.footerBackgroundOpacity)
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(style.footerDividerOpacity))
                .frame(height: style.footerDividerHeight)
                .allowsHitTesting(false)
        }
    }

    private func hoverDetails(_ node: ConstellationNodeInput) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Circle()
                    .fill(node.color.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text(verbatim: node.label)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                activationsLabel(for: node)
                    .fixedSize()
                Spacer(minLength: 8)
                sourceBadge(for: node)
                    .fixedSize()
                pinToggleButton(for: node)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(node.color.swiftUIColor)
                        .frame(width: 8, height: 8)
                    Text(verbatim: node.label)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    sourceBadge(for: node)
                        .fixedSize()
                    pinToggleButton(for: node)
                }
                activationsLabel(for: node)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func activationsLabel(for node: ConstellationNodeInput) -> some View {
        Text(verbatim: AppConstellationView.activationsText(node))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(
                (isHighContrast || effectiveReduceTransparency)
                    ? AnyShapeStyle(Color.white.opacity(style.secondaryTextOpacity))
                    : AnyShapeStyle(.secondary)
            )
            .lineLimit(1)
    }

    private func sourceBadge(for node: ConstellationNodeInput) -> some View {
        let badgeColor = AppConstellationView.sourceColor(
            for: node.source,
            isSlotted: node.isSlotted,
            highContrast: isHighContrast
        )
        return Text(verbatim: AppConstellationView.sourceText(node))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(badgeColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                if style.sourceBadgeUsesOpaqueBase {
                    ZStack {
                        Capsule()
                            .fill(Color(.sRGB, white: style.sourceBadgeOpaqueBaseWhite, opacity: 1.0))
                        Capsule()
                            .fill(badgeColor.opacity(style.sourceBadgeTintOverlayOpacity))
                    }
                    .allowsHitTesting(false)
                } else {
                    Capsule()
                        .fill(badgeColor.opacity(style.sourceBadgeTintOverlayOpacity))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if style.sourceBadgeBorderWidth > 0 {
                    Capsule()
                        .strokeBorder(
                            badgeColor.opacity(style.sourceBadgeBorderOpacity),
                            lineWidth: style.sourceBadgeBorderWidth
                        )
                        .allowsHitTesting(false)
                }
            }
            .lineLimit(1)
    }

    @ViewBuilder
    private func pinToggleButton(for node: ConstellationNodeInput) -> some View {
        if isInteractive, canTogglePin, isSelected, let onTogglePin {
            Button {
                guard isInteractive else { return }
                onTogglePin(node.id)
            } label: {
                Label(
                    isPinned
                        ? NSLocalizedString("Unpin", bundle: .main, comment: "Constellation action: unpin selected app")
                        : NSLocalizedString("Pin", bundle: .main, comment: "Constellation action: pin selected app"),
                    systemImage: isPinned ? "pin.slash" : "pin.fill"
                )
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .fixedSize()
            .help(
                Text(
                    verbatim: isPinned
                        ? NSLocalizedString("Unpin from active profile", bundle: .main, comment: "Constellation pin button tooltip")
                        : NSLocalizedString("Pin to active profile", bundle: .main, comment: "Constellation pin button tooltip")
                )
            )
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                legendInnerRingItem.fixedSize()
                legendOuterRingItem.fixedSize()
                Spacer(minLength: 8)
                legendSourceDots
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    legendInnerRingItem.fixedSize()
                    legendOuterRingItem.fixedSize()
                }
                HStack(spacing: 12) {
                    legendSourceDots
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(
            (isHighContrast || effectiveReduceTransparency)
                ? AnyShapeStyle(Color.white.opacity(style.secondaryTextOpacity))
                : AnyShapeStyle(.secondary)
        )
        .lineLimit(1)
    }

    private var legendInnerRingItem: some View {
        HStack(spacing: 5) {
            Circle()
                .strokeBorder(
                    Color.white.opacity(style.legendInnerRingOpacity),
                    lineWidth: style.legendRingWidth
                )
                .frame(width: 9, height: 9)
            Text("Inner ring · Wheel")
        }
    }

    private var legendOuterRingItem: some View {
        HStack(spacing: 5) {
            Circle()
                .strokeBorder(
                    Color.white.opacity(style.legendOuterRingOpacity),
                    style: StrokeStyle(lineWidth: style.legendRingWidth, dash: [1.5, 1.5])
                )
                .frame(width: 9, height: 9)
            Text("Outer ring · Runner-ups")
        }
    }

    @ViewBuilder
    private var legendSourceDots: some View {
        legendDot(
            AppConstellationView.sourceColor(for: .pinned, isSlotted: true, highContrast: isHighContrast),
            "Pinned"
        ).fixedSize()
        legendDot(
            AppConstellationView.sourceColor(for: .mfu, isSlotted: true, highContrast: isHighContrast),
            "MFU"
        ).fixedSize()
        legendDot(
            AppConstellationView.sourceColor(for: .mru, isSlotted: true, highContrast: isHighContrast),
            "MRU"
        ).fixedSize()
        if hasOpenSource {
            legendDot(
                AppConstellationView.sourceColor(for: .openApp, isSlotted: true, highContrast: isHighContrast),
                "Open"
            ).fixedSize()
        }
        legendDot(
            AppConstellationView.sourceColor(for: .empty, isSlotted: false, highContrast: isHighContrast),
            "Runner-up"
        ).fixedSize()
    }

    private func legendDot(_ color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
        }
    }
}
