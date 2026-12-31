import AppKit
import SwiftUI
import HaloCore

/// Full-screen ALL launcher view hosting `HoneycombLensView` and streamlined
/// Liquid Glass chrome.
///
/// Performance isolation:
/// - Does NOT observe `HoneycombLensModel` or `GridState.SelectionState`
///   directly, so 120 Hz panning/zooming and pointer hover/selection sweeps
///   never re-evaluate `HoneycombGridView.body`, `backdrop`, `topChrome`,
///   `ProfileTabBar`, or `searchPill`.
/// - Only the dedicated child overlays (`ZoomBadgeOverlay`,
///   `GridAtmosphereOverlay`, `SelectionBadgeOverlay`) observe those
///   high-frequency sub-models.
public struct HoneycombGridView: View {
    @ObservedObject var state: HaloState
    @ObservedObject var gridState: GridState
    @ObservedObject private var prefs = AppPreferences.shared
    private let reduceTransparencyOverride: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var entryTask: Task<Void, Never>?
    @State private var entrySuppressionGeneration: UInt64 = 0

    public static let baseIconSize = HoneycombLensGeometry.baseIconSize
    public static let baseSpacing = HoneycombLensGeometry.baseSpacing

    private static let runningDotGreen = Color(red: 0.19, green: 0.84, blue: 0.36)

    /// Backdrop material and vignette opacity tokens for the ALL Launchpad
    /// background across standard translucent vibrancy and Reduce Transparency.
    public struct BackdropStyle: Equatable, Sendable {
        public let usesVisualEffect: Bool
        public let visualEffectAlpha: Double
        public let solidBaseOpacity: Double
        public let radialInnerOpacity: Double
        public let radialMidOpacity: Double
        public let radialOuterOpacity: Double

        public init(
            usesVisualEffect: Bool,
            visualEffectAlpha: Double,
            solidBaseOpacity: Double,
            radialInnerOpacity: Double,
            radialMidOpacity: Double,
            radialOuterOpacity: Double
        ) {
            self.usesVisualEffect = usesVisualEffect
            self.visualEffectAlpha = visualEffectAlpha
            self.solidBaseOpacity = solidBaseOpacity
            self.radialInnerOpacity = radialInnerOpacity
            self.radialMidOpacity = radialMidOpacity
            self.radialOuterOpacity = radialOuterOpacity
        }
    }

    /// Resolves whether the ALL backdrop uses behind-window vibrancy or an
    /// opaque dark slate plate (under Reduce Transparency, ignoring low
    /// `opacity` so desktop blur never leaks through).
    public static func backdropStyle(
        opacity: Double,
        reduceTransparency: Bool,
        highContrast: Bool
    ) -> BackdropStyle {
        if !reduceTransparency {
            return BackdropStyle(
                usesVisualEffect: true,
                visualEffectAlpha: opacity,
                solidBaseOpacity: 0.0,
                radialInnerOpacity: 0.28 * opacity,
                radialMidOpacity: 0.42 * opacity,
                radialOuterOpacity: 0.58 * opacity
            )
        }
        return BackdropStyle(
            usesVisualEffect: false,
            visualEffectAlpha: 0.0,
            solidBaseOpacity: 0.98,
            radialInnerOpacity: highContrast ? 0.16 : 0.10,
            radialMidOpacity: highContrast ? 0.28 : 0.20,
            radialOuterOpacity: highContrast ? 0.44 : 0.34
        )
    }

    /// Shared High Contrast, Reduce Transparency, and appearance tokens for ALL
    /// Launchpad capsule surfaces (`searchPill`, `runningFilterPill`,
    /// `SelectionBadgeOverlay`, `ZoomBadgeOverlay`, and `GlassCapsuleSurface`).
    internal struct CapsuleChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let opaqueBackingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let containerOpacity: Double
        let primaryInkOpacity: Double
        let secondaryInkOpacity: Double
        let glassBackingOpacity: Double
        let fallbackBackingOpacity: Double
        let activeAccentBorderOpacity: Double
        let activeAccentTintOpacity: Double
    }

    /// Dark-calibrated sRGB foreground, fill, and border tokens for ALL's
    /// `searchMatchSummaryBadge` across match/no-match, Increase Contrast,
    /// and Reduce Transparency states.
    internal struct SearchMatchBadgeStyle: Equatable, Sendable {
        let foregroundRed: Double
        let foregroundGreen: Double
        let foregroundBlue: Double
        let foregroundOpacity: Double
        let fillRed: Double
        let fillGreen: Double
        let fillBlue: Double
        let fillOpacity: Double
        let borderRed: Double
        let borderGreen: Double
        let borderBlue: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let usesOpaqueFill: Bool
    }

    /// Resolves dark-calibrated sRGB tokens for `searchMatchSummaryBadge`.
    /// Never uses dynamic `Color.orange` so no-match contrast stays stable
    /// across macOS Light and Dark appearances on the dark ALL search pill.
    internal static func searchMatchBadgeStyle(
        noMatch: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> SearchMatchBadgeStyle {
        if noMatch {
            let fgR = 1.00
            let fgG = highContrast ? 0.84 : 0.72
            let fgB = highContrast ? 0.42 : 0.25
            let fgOpacity = highContrast ? 1.0 : 0.96

            let fillR: Double
            let fillG: Double
            let fillB: Double
            let fillOpacity: Double
            if reduceTransparency {
                fillR = 0.24
                fillG = 0.16
                fillB = 0.06
                fillOpacity = 1.0
            } else {
                fillR = 1.00
                fillG = 0.72
                fillB = 0.25
                fillOpacity = highContrast ? 0.22 : 0.18
            }

            let borderR: Double
            let borderG: Double
            let borderB: Double
            let borderOpacity: Double
            let borderWidth: CGFloat
            if highContrast {
                borderR = 1.00
                borderG = 0.84
                borderB = 0.42
                borderOpacity = reduceTransparency ? 0.90 : 0.85
                borderWidth = reduceTransparency ? 1.25 : 1.0
            } else if reduceTransparency {
                borderR = 1.00
                borderG = 0.72
                borderB = 0.25
                borderOpacity = 0.60
                borderWidth = 1.0
            } else {
                borderR = 1.00
                borderG = 0.72
                borderB = 0.25
                borderOpacity = 0.0
                borderWidth = 0.0
            }

            return SearchMatchBadgeStyle(
                foregroundRed: fgR,
                foregroundGreen: fgG,
                foregroundBlue: fgB,
                foregroundOpacity: fgOpacity,
                fillRed: fillR,
                fillGreen: fillG,
                fillBlue: fillB,
                fillOpacity: fillOpacity,
                borderRed: borderR,
                borderGreen: borderG,
                borderBlue: borderB,
                borderOpacity: borderOpacity,
                borderWidth: borderWidth,
                usesOpaqueFill: reduceTransparency
            )
        }

        let fgOpacity: Double = highContrast ? 1.0 : (reduceTransparency ? 0.92 : 0.82)
        let fillR: Double
        let fillG: Double
        let fillB: Double
        let fillOpacity: Double
        if reduceTransparency {
            fillR = 0.20
            fillG = 0.22
            fillB = 0.26
            fillOpacity = 1.0
        } else {
            fillR = 1.0
            fillG = 1.0
            fillB = 1.0
            fillOpacity = highContrast ? 0.20 : 0.14
        }

        let borderOpacity: Double
        let borderWidth: CGFloat
        if highContrast {
            borderOpacity = 0.55
            borderWidth = 1.0
        } else if reduceTransparency {
            borderOpacity = 0.30
            borderWidth = 0.8
        } else {
            borderOpacity = 0.0
            borderWidth = 0.0
        }

        return SearchMatchBadgeStyle(
            foregroundRed: 1.0,
            foregroundGreen: 1.0,
            foregroundBlue: 1.0,
            foregroundOpacity: fgOpacity,
            fillRed: fillR,
            fillGreen: fillG,
            fillBlue: fillB,
            fillOpacity: fillOpacity,
            borderRed: 1.0,
            borderGreen: 1.0,
            borderBlue: 1.0,
            borderOpacity: borderOpacity,
            borderWidth: borderWidth,
            usesOpaqueFill: reduceTransparency
        )
    }

    /// Resolved pre-scale proposal/placement width and final post-scale layout
    /// size for `ProfileTabBar` inside `HoneycombGridView.topChrome`.
    public struct ProfileTabBarLayoutMetrics: Equatable, Sendable {
        public let proposedPreScaleWidth: CGFloat
        public let placedPreScaleWidth: CGFloat
        public let scaledSize: CGSize

        public init(
            proposedPreScaleWidth: CGFloat,
            placedPreScaleWidth: CGFloat,
            scaledSize: CGSize
        ) {
            self.proposedPreScaleWidth = proposedPreScaleWidth
            self.placedPreScaleWidth = placedPreScaleWidth
            self.scaledSize = scaledSize
        }
    }

    /// Computes the horizontal width cap for `ProfileTabBar` inside the ALL
    /// viewport so scaled multi-profile strips stay within `viewportWidth`
    /// with 16pt breathing room on each edge.
    nonisolated internal static func profileTabBarMaxWidth(
        viewportWidth: CGFloat,
        scale: CGFloat
    ) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0,
              scale.isFinite, scale > 0 else {
            return 0
        }
        let clampedScale = min(max(scale, 0.5), 1.15)
        let available = max(0, (viewportWidth - 32) / clampedScale)
        return available.isFinite ? available : 0
    }

    /// Resolves pre-scale proposal/placement width and final post-scale layout
    /// size for `ProfileTabBar` inside `HoneycombGridView.topChrome`.
    ///
    /// When `scale < 1.0`, `ProfileTabBar` may measure wider than
    /// `viewportWidth` (up to `(viewportWidth - 32) / scale`) and still fit
    /// strictly inside `viewportWidth - 32` once `.scaleEffect(scale)` is
    /// applied. Reporting `scaledSize` to the parent `VStack` also reserves the
    /// true scaled height so `scale > 1.0` never collides with `searchBarRow`.
    nonisolated public static func profileTabBarLayoutMetrics(
        naturalWidth: CGFloat,
        naturalHeight: CGFloat,
        viewportWidth: CGFloat,
        scale: CGFloat
    ) -> ProfileTabBarLayoutMetrics {
        let clampedScale = scale.isFinite ? min(max(scale, 0.5), 1.15) : 1.0
        let preScaleMaxWidth = profileTabBarMaxWidth(
            viewportWidth: viewportWidth,
            scale: clampedScale
        )
        let outerLimit: CGFloat = (viewportWidth.isFinite && viewportWidth > 0)
            ? max(0, viewportWidth - 32)
            : 0
        let safeNaturalWidth: CGFloat = naturalWidth.isFinite ? max(0, naturalWidth) : 0
        let safeNaturalHeight: CGFloat = naturalHeight.isFinite ? max(0, naturalHeight) : 0
        let placedPreScaleWidth = preScaleMaxWidth > 0
            ? min(safeNaturalWidth, preScaleMaxWidth)
            : safeNaturalWidth
        let rawScaledWidth = placedPreScaleWidth * clampedScale
        let scaledWidth: CGFloat = outerLimit > 0
            ? min(rawScaledWidth, outerLimit)
            : rawScaledWidth
        let scaledHeight = safeNaturalHeight * clampedScale
        return ProfileTabBarLayoutMetrics(
            proposedPreScaleWidth: preScaleMaxWidth,
            placedPreScaleWidth: placedPreScaleWidth,
            scaledSize: CGSize(
                width: scaledWidth.isFinite ? max(0, scaledWidth) : 0,
                height: scaledHeight.isFinite ? max(0, scaledHeight) : 0
            )
        )
    }

    /// Maximum width for the typed search query inside ALL's `searchPill` so
    /// long queries truncate smoothly instead of pushing `runningFilterPill`
    /// off-screen. Reserves horizontal room for outer viewport margins,
    /// `runningFilterPill`, the search icon, match-count badge, and clear
    /// button, clamping the result to `[80, 360]`.
    internal static func searchQueryMaxWidth(viewportWidth: CGFloat) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else {
            return 80
        }
        // Horizontal budget outside the query text: outer margins (32pt) +
        // runningFilterPill (~160pt) + inter-pill spacing (8pt) + searchPill
        // fixed chrome (icon, match badge, clear button, paddings ≈ 168pt).
        let reservedChrome: CGFloat = 368
        let available = viewportWidth - reservedChrome
        return min(360, max(80, available))
    }

    /// Maximum width for the app name inside ALL's bottom `SelectionBadgeOverlay`
    /// so long display names truncate cleanly instead of overflowing narrow or
    /// portrait viewports. Reserves outer horizontal margins (32pt) plus badge
    /// chrome (20pt icon, pin/running indicators, Return keycap, spacings, and
    /// padding ≈ 136pt), clamping to `[80, 420]`.
    internal static func selectionBadgeNameMaxWidth(viewportWidth: CGFloat) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else {
            return 80
        }
        let reservedChrome: CGFloat = 168
        let available = viewportWidth - reservedChrome
        return min(420, max(80, available))
    }

    /// Bottom safe inset reserved for ALL Launchpad's bottom chrome overlays
    /// (`SelectionBadgeOverlay` and `ZoomBadgeOverlay` with 24pt bottom padding)
    /// so inline micro-labels clamp cleanly above active bottom capsules.
    nonisolated internal static func viewportBottomSafeInset(
        hasSelectionBadge: Bool,
        hasZoomBadge: Bool
    ) -> CGFloat {
        switch (hasSelectionBadge, hasZoomBadge) {
        case (false, false): return 0
        case (true, false): return 64
        case (false, true): return 52
        case (true, true): return 94
        }
    }

    /// Resolves capsule border, foreground ink, container opacity, and backing
    /// plate strength for ALL Launchpad pills. Preserves the default refined
    /// appearance when `highContrast == false && reduceTransparency == false`,
    /// switches to an opaque dark capsule when `reduceTransparency == true`,
    /// and boosts contrast across macOS 26 Liquid Glass and macOS 13–25
    /// fallbacks when `highContrast == true`.
    internal static func capsuleChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool,
        isActive: Bool
    ) -> CapsuleChromeStyle {
        if reduceTransparency {
            let opaqueOpacity: Double = isActive ? 0.96 : 0.94
            let baseBorderOpacity: Double = highContrast
                ? (isActive ? (isDark ? 0.72 : 0.78) : (isDark ? 0.56 : 0.64))
                : (isActive ? 0.18 : 0.12)
            return CapsuleChromeStyle(
                usesTranslucentMaterial: false,
                opaqueBackingOpacity: opaqueOpacity,
                borderOpacity: max(baseBorderOpacity, isActive ? 0.42 : 0.34),
                borderWidth: highContrast ? (isActive ? 1.5 : 1.25) : 1.0,
                containerOpacity: 1.0,
                primaryInkOpacity: highContrast ? 1.0 : (isActive ? 0.98 : 0.92),
                secondaryInkOpacity: highContrast ? (isActive ? 0.92 : 0.86) : (isActive ? 0.84 : 0.78),
                glassBackingOpacity: opaqueOpacity,
                fallbackBackingOpacity: opaqueOpacity,
                activeAccentBorderOpacity: highContrast ? 0.88 : 0.64,
                activeAccentTintOpacity: highContrast ? 0.38 : 0.30
            )
        }
        if !highContrast {
            return CapsuleChromeStyle(
                usesTranslucentMaterial: true,
                opaqueBackingOpacity: 0.0,
                borderOpacity: isActive ? 0.18 : 0.12,
                borderWidth: isActive ? 0.8 : 0.6,
                containerOpacity: isActive ? 1.0 : 0.92,
                primaryInkOpacity: isActive ? 0.96 : 0.86,
                secondaryInkOpacity: isActive ? 0.78 : 0.72,
                glassBackingOpacity: 0.0,
                fallbackBackingOpacity: isActive ? 0.36 : 0.24,
                activeAccentBorderOpacity: 0.48,
                activeAccentTintOpacity: 0.28
            )
        }
        return CapsuleChromeStyle(
            usesTranslucentMaterial: true,
            opaqueBackingOpacity: 0.0,
            borderOpacity: isActive ? (isDark ? 0.72 : 0.78) : (isDark ? 0.56 : 0.64),
            borderWidth: isActive ? 1.5 : 1.25,
            containerOpacity: 1.0,
            primaryInkOpacity: 1.0,
            secondaryInkOpacity: isActive ? 0.92 : 0.86,
            glassBackingOpacity: isDark ? (isActive ? 0.62 : 0.54) : (isActive ? 0.72 : 0.64),
            fallbackBackingOpacity: isDark ? (isActive ? 0.74 : 0.66) : (isActive ? 0.80 : 0.72),
            activeAccentBorderOpacity: 0.88,
            activeAccentTintOpacity: 0.38
        )
    }

    /// Inner HUD chrome tokens (running-dot glows/opacities, keycaps, clear
    /// button, and placeholder glyph) across standard, Increase Contrast, and
    /// Reduce Transparency modes.
    internal struct InnerChromeStyle: Equatable, Sendable {
        let runningDotGlowOpacity: Double
        let selectionRunningDotGlowOpacity: Double
        let runningDotOpacity: Double
        let emptyRunningDotOpacity: Double
        let runningCountForegroundOpacity: Double
        let runningCountFillOpacity: Double
        let clearButtonOpacity: Double
        let returnKeycapForegroundOpacity: Double
        let returnKeycapFillOpacity: Double
        let shortcutKeycapForegroundOpacity: Double
        let shortcutKeycapFillOpacity: Double
        let placeholderIconOpacity: Double
    }

    internal static func innerChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool,
        isActive: Bool
    ) -> InnerChromeStyle {
        InnerChromeStyle(
            runningDotGlowOpacity: reduceTransparency ? 0.0 : (isActive ? 0.85 : 0.35),
            selectionRunningDotGlowOpacity: reduceTransparency ? 0.0 : 0.75,
            runningDotOpacity: (isActive || highContrast || reduceTransparency) ? 1.0 : 0.75,
            emptyRunningDotOpacity: highContrast ? 0.90 : (reduceTransparency ? 0.85 : 0.45),
            runningCountForegroundOpacity: isActive
                ? (highContrast ? 1.0 : (reduceTransparency ? 0.98 : 0.94))
                : (reduceTransparency
                    ? (highContrast ? 0.92 : 0.90)
                    : (highContrast ? 0.86 : 0.76)),
            runningCountFillOpacity: isActive
                ? (highContrast ? 0.24 : (reduceTransparency ? 0.22 : 0.16))
                : (highContrast ? 0.20 : (reduceTransparency ? 0.18 : 0.12)),
            clearButtonOpacity: highContrast ? 0.92 : (reduceTransparency ? 0.84 : 0.55),
            returnKeycapForegroundOpacity: highContrast ? 0.92 : (reduceTransparency ? 0.84 : 0.55),
            returnKeycapFillOpacity: highContrast ? 0.22 : (reduceTransparency ? 0.18 : 0.10),
            shortcutKeycapForegroundOpacity: highContrast ? 0.92 : (reduceTransparency ? 0.86 : 0.62),
            shortcutKeycapFillOpacity: highContrast ? 0.22 : (reduceTransparency ? 0.20 : 0.12),
            placeholderIconOpacity: highContrast ? 0.65 : (reduceTransparency ? 0.58 : 0.28)
        )
    }

    /// Combines localized Running and Pinned states for VoiceOver announcements
    /// on the ALL selection badge without introducing new localization keys.
    internal static func selectionAccessibilityValue(
        isRunning: Bool,
        isPinned: Bool
    ) -> String {
        var parts: [String] = []
        if isRunning {
            parts.append(NSLocalizedString("Running", comment: "App running status for VoiceOver"))
        }
        if isPinned {
            parts.append(NSLocalizedString("Pinned", comment: "Slot pin status for VoiceOver"))
        }
        return parts.joined(separator: ", ")
    }

    /// Returns `true` when ALL Launchpad should present the "No running apps"
    /// empty state rather than the canvas or "No matching apps" search state.
    /// Whitespace-only queries count as empty so typing spaces while filtering
    /// running apps still routes to "No running apps".
    internal static func shouldShowEmptyRunningState(
        runningOnlyFilter: Bool,
        searchQuery: String,
        filteredCount: Int
    ) -> Bool {
        runningOnlyFilter
            && GridState.trimmedSearchQuery(searchQuery).isEmpty
            && filteredCount == 0
    }

    /// Returns `true` when ALL Launchpad should mount its translucent
    /// content-aware `.plusLighter` ambient glow behind the honeycomb.
    /// Suppressed under Reduce Transparency so the opaque dark slate backdrop
    /// stays crisp without translucent radial washes.
    internal static func showsAtmosphereOverlay(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    /// Returns `true` when ALL chrome controls (`ProfileTabBar`, search clear,
    /// running-only filter, and empty-running reset) may respond to pointer or
    /// VoiceOver interaction. Blocks late taps during dismiss/leave fades
    /// (`isGridMode == false`) and while a launch commit is already in flight
    /// (`committingBundleID != nil`).
    internal static func canHandleChromeInteraction(
        isGridMode: Bool,
        committingBundleID: String?
    ) -> Bool {
        isGridMode && committingBundleID == nil
    }

    private var canInteractWithChrome: Bool {
        Self.canHandleChromeInteraction(
            isGridMode: state.isGridMode,
            committingBundleID: gridState.committingBundleID
        )
    }

    private var isHighContrast: Bool {
        prefs.highContrastWheel || colorSchemeContrast == .increased
    }

    private var isReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    public init(state: HaloState, reduceTransparencyOverride: Bool? = nil) {
        self.state = state
        self.gridState = state.gridState
        self.reduceTransparencyOverride = reduceTransparencyOverride
    }

    private var topSafeInset: CGFloat {
        GridState.viewportTopSafeInset(
            profilePillCount: state.profilePills.count,
            menuBarInset: gridState.menuBarInset,
            panelScale: HaloUI.Geometry.panelScale
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                backdrop
                if Self.showsAtmosphereOverlay(reduceTransparency: isReduceTransparency) {
                    GridAtmosphereOverlay(
                        gridState: gridState,
                        selection: gridState.selection,
                        viewSize: proxy.size,
                        topSafeInset: topSafeInset,
                        reduceTransparency: isReduceTransparency
                    )
                }

                if gridState.isLoading && gridState.apps.isEmpty {
                    loadingHint
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let isEmptyRunning = Self.shouldShowEmptyRunningState(
                        runningOnlyFilter: gridState.runningOnlyFilter,
                        searchQuery: gridState.searchQuery,
                        filteredCount: gridState.filteredApps.count
                    )
                    HoneycombLensView(
                        gridState: gridState,
                        active: state.isGridMode,
                        topSafeInset: topSafeInset,
                        reduceTransparencyOverride: isReduceTransparency,
                        isControlSummonModifierHeld: state.isControlSummonModifierHeld,
                        onCommit: { state.onCommit?() }
                    )
                    .allowsHitTesting(!isEmptyRunning)
                    .accessibilityHidden(isEmptyRunning)
                    if isEmptyRunning {
                        emptyRunningView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                topChrome(viewportWidth: proxy.size.width)
                bottomChrome(viewportWidth: proxy.size.width)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onAppear {
                if state.isGridMode { suppressHoverBriefly() }
            }
            .compatOnChange(of: state.isGridMode) { visible in
                if visible { suppressHoverBriefly() }
                else { stopEntrySuppression() }
            }
            .onDisappear { stopEntrySuppression() }
        }
    }

    // MARK: - Backdrop & content-aware atmosphere

    @ViewBuilder
    private var backdrop: some View {
        let style = Self.backdropStyle(
            opacity: prefs.backdropOpacity,
            reduceTransparency: isReduceTransparency,
            highContrast: isHighContrast
        )
        ZStack {
            if style.usesVisualEffect {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active,
                    emphasized: true,
                    alpha: CGFloat(style.visualEffectAlpha)
                )
            } else {
                Color(.sRGB, red: 0.08, green: 0.09, blue: 0.11, opacity: style.solidBaseOpacity)
            }
            RadialGradient(
                colors: [
                    Color.black.opacity(style.radialInnerOpacity),
                    Color.black.opacity(style.radialMidOpacity),
                    Color.black.opacity(style.radialOuterOpacity),
                ],
                center: .center,
                startRadius: 180,
                endRadius: 1080
            )
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var loadingHint: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.large)
            Text("Indexing applications...")
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.7))
        }
    }

    // MARK: - Unified top chrome (ProfileTabBar + subtle search bar row)

    @ViewBuilder
    private func topChrome(viewportWidth: CGFloat) -> some View {
        let canInteract = canInteractWithChrome
        let tabBarScale = min(max(HaloUI.Geometry.panelScale, 0.5), 1.15)
        let tabBarMaxWidth = Self.profileTabBarMaxWidth(
            viewportWidth: viewportWidth,
            scale: tabBarScale
        )
        VStack(spacing: 10) {
            if state.profilePills.count > 1 {
                ScaledWidthLayout(
                    preScaleMaxWidth: tabBarMaxWidth,
                    scale: tabBarScale,
                    viewportWidth: viewportWidth
                ) {
                    ProfileTabBar(
                        pills: state.profilePills,
                        activeID: state.activeProfileID,
                        onSwitch: { id in
                            guard Self.canHandleChromeInteraction(
                                isGridMode: state.isGridMode,
                                committingBundleID: gridState.committingBundleID
                            ) else { return }
                            state.onSwitchProfile?(id)
                        },
                        maxWidth: tabBarMaxWidth,
                        reduceTransparencyOverride: isReduceTransparency
                    )
                    .scaleEffect(tabBarScale)
                }
                .allowsHitTesting(canInteract)
            }
            searchBarRow(viewportWidth: viewportWidth)
        }
        .padding(.top, GridState.topChromeTopPadding(menuBarInset: gridState.menuBarInset))
        .frame(maxWidth: .infinity, alignment: .top)
        .allowsHitTesting(canInteract)
    }

    @ViewBuilder
    private func searchBarRow(viewportWidth: CGFloat) -> some View {
        let row = HStack(spacing: 8) {
            searchPill(viewportWidth: viewportWidth)
            runningFilterPill
        }
        if isReduceTransparency {
            row
        } else {
            row.compatGlassEffectContainer(spacing: 8)
        }
    }

    @ViewBuilder
    private func searchPill(viewportWidth: CGFloat) -> some View {
        let hasQuery = gridState.hasActiveSearchQuery
        let highContrast = isHighContrast
        let reduceTransparency = isReduceTransparency
        let dark = isDark
        let style = Self.capsuleChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isDark: dark,
            isActive: hasQuery
        )
        let innerStyle = Self.innerChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isActive: hasQuery
        )
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: hasQuery ? 13 : 11, weight: .medium))
                .foregroundStyle(
                    Color.white.opacity(
                        hasQuery
                            ? (highContrast ? style.primaryInkOpacity : 0.88)
                            : style.secondaryInkOpacity
                    )
                )

            if hasQuery {
                CappedWidthLayout(
                    maxWidth: Self.searchQueryMaxWidth(viewportWidth: viewportWidth)
                ) {
                    Text(gridState.searchQuery)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(style.primaryInkOpacity))
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                if let summary = gridState.searchMatchSummary {
                    searchMatchSummaryBadge(
                        summary,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                }

                Button {
                    guard Self.canHandleChromeInteraction(
                        isGridMode: state.isGridMode,
                        committingBundleID: gridState.committingBundleID
                    ) else { return }
                    gridState.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(innerStyle.clearButtonOpacity))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            } else {
                Text("Type to search")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(style.secondaryInkOpacity))

                if let summary = gridState.searchMatchSummary {
                    searchMatchSummaryBadge(
                        summary,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                }
            }
        }
        .padding(.horizontal, hasQuery ? 14 : 12)
        .padding(.vertical, hasQuery ? 7 : 5)
        .frame(minHeight: 27)
        .glassCapsuleSurface(
            emphasized: hasQuery,
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isDark: dark
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    Color.white.opacity(style.borderOpacity),
                    lineWidth: (highContrast || reduceTransparency) ? style.borderWidth : 0.6
                )
        )
        .shadow(color: .black.opacity(hasQuery ? 0.36 : 0.16), radius: hasQuery ? 10 : 5, y: 2)
        .opacity(style.containerOpacity)
        .allowsHitTesting(hasQuery && canInteractWithChrome)
        .animation(reduceMotion ? nil : .Halo.echo(reduceMotion: false), value: hasQuery)
        .animation(reduceMotion ? nil : .Halo.echo(reduceMotion: false), value: gridState.runningOnlyFilter)
    }

    @ViewBuilder
    private func searchMatchSummaryBadge(
        _ summary: (matched: Int, total: Int),
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> some View {
        let noMatch = summary.matched == 0
        let badgeStyle = Self.searchMatchBadgeStyle(
            noMatch: noMatch,
            highContrast: highContrast,
            reduceTransparency: reduceTransparency
        )
        Text(verbatim: "\(summary.matched) / \(summary.total)")
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(
                Color(
                    .sRGB,
                    red: badgeStyle.foregroundRed,
                    green: badgeStyle.foregroundGreen,
                    blue: badgeStyle.foregroundBlue,
                    opacity: badgeStyle.foregroundOpacity
                )
            )
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        Color(
                            .sRGB,
                            red: badgeStyle.fillRed,
                            green: badgeStyle.fillGreen,
                            blue: badgeStyle.fillBlue,
                            opacity: badgeStyle.fillOpacity
                        )
                    )
            )
            .overlay {
                if badgeStyle.borderWidth > 0 && badgeStyle.borderOpacity > 0 {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color(
                                .sRGB,
                                red: badgeStyle.borderRed,
                                green: badgeStyle.borderGreen,
                                blue: badgeStyle.borderBlue,
                                opacity: badgeStyle.borderOpacity
                            ),
                            lineWidth: badgeStyle.borderWidth
                        )
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(Text(String(format: NSLocalizedString("%1$d of %2$d apps match", bundle: .main, comment: "ALL search pill: matched over total app count"), summary.matched, summary.total)))
    }

    @ViewBuilder
    private var runningFilterPill: some View {
        let isActive = gridState.runningOnlyFilter
        let runningCount = gridState.runningAppsCount
        let highContrast = isHighContrast
        let reduceTransparency = isReduceTransparency
        let dark = isDark
        let style = Self.capsuleChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isDark: dark,
            isActive: isActive
        )
        let innerStyle = Self.innerChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isActive: isActive
        )
        let tooltip = NSLocalizedString(
            "Show running apps only (⌘L)",
            bundle: .main,
            comment: "ALL running-only filter pill tooltip"
        )
        Button {
            guard Self.canHandleChromeInteraction(
                isGridMode: state.isGridMode,
                committingBundleID: gridState.committingBundleID
            ) else { return }
            gridState.toggleRunningOnlyFilter()
            LiveCurationFeedback.selectionTick()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6, weight: .regular))
                    .foregroundStyle(Self.runningDotGreen.opacity(innerStyle.runningDotOpacity))
                    .shadow(
                        color: innerStyle.runningDotGlowOpacity > 0
                            ? Self.runningDotGreen.opacity(innerStyle.runningDotGlowOpacity)
                            : .clear,
                        radius: innerStyle.runningDotGlowOpacity > 0 ? (isActive ? 3 : 1.5) : 0
                    )

                Text("Running")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(style.primaryInkOpacity))

                Text(verbatim: "\(runningCount)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(innerStyle.runningCountForegroundOpacity))
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(innerStyle.runningCountFillOpacity))
                    )
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(minHeight: 27)
            .glassCapsuleSurface(
                emphasized: isActive,
                tint: isActive ? Self.runningDotGreen.opacity(style.activeAccentTintOpacity) : nil,
                interactive: true,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: dark
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isActive
                            ? Self.runningDotGreen.opacity(style.activeAccentBorderOpacity)
                            : Color.white.opacity((highContrast || reduceTransparency) ? style.borderOpacity : 0.12),
                        lineWidth: style.borderWidth
                    )
            )
            .shadow(
                color: .black.opacity(isActive ? 0.34 : 0.16),
                radius: isActive ? 8 : 5,
                y: 2
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canInteractWithChrome)
        .opacity(style.containerOpacity)
        .fixedSize()
        .help(tooltip)
        .accessibilityLabel(Text("Running"))
        .accessibilityValue(Text(verbatim: "\(runningCount)"))
        .accessibilityHint(Text(tooltip))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .animation(reduceMotion ? nil : .Halo.echo(reduceMotion: false), value: isActive)
    }

    @ViewBuilder
    private var emptyRunningView: some View {
        let highContrast = isHighContrast
        let reduceTransparency = isReduceTransparency
        let dark = isDark
        let style = Self.capsuleChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isDark: dark,
            isActive: true
        )
        let innerStyle = Self.innerChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isActive: true
        )
        VStack(spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(Self.runningDotGreen.opacity(innerStyle.emptyRunningDotOpacity))

            Text("No running apps")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(highContrast ? style.primaryInkOpacity : 0.86))

            Button {
                guard Self.canHandleChromeInteraction(
                    isGridMode: state.isGridMode,
                    committingBundleID: gridState.committingBundleID
                ) else { return }
                gridState.toggleRunningOnlyFilter()
                LiveCurationFeedback.selectionTick()
            } label: {
                HStack(spacing: 6) {
                    Text("All applications")
                        .font(.system(size: 12, weight: .medium))
                    Text(verbatim: "⌘L")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(innerStyle.shortcutKeycapForegroundOpacity))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(innerStyle.shortcutKeycapFillOpacity))
                        )
                }
                .foregroundStyle(Color.white.opacity(highContrast ? style.primaryInkOpacity : 0.92))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassCapsuleSurface(
                    emphasized: true,
                    interactive: true,
                    highContrast: highContrast,
                    reduceTransparency: reduceTransparency,
                    isDark: dark
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.white.opacity((highContrast || reduceTransparency) ? style.borderOpacity : 0.18),
                            lineWidth: (highContrast || reduceTransparency) ? style.borderWidth : 0.6
                        )
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(EmptyStateCapsuleButtonStyle(reduceMotion: reduceMotion))
            .padding(.top, 4)
        }
        .allowsHitTesting(canInteractWithChrome)
    }

    // MARK: - Bottom chrome (isolated zoom pill + selection capsule)

    @ViewBuilder
    private func bottomChrome(viewportWidth: CGFloat) -> some View {
        let highContrast = isHighContrast
        let reduceTransparency = isReduceTransparency
        let dark = isDark
        let stack = VStack(spacing: 8) {
            ZoomBadgeOverlay(
                lens: gridState.lens,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: dark
            )
            SelectionBadgeOverlay(
                gridState: gridState,
                selection: gridState.selection,
                runningBundleIDKeys: gridState.runningBundleIDKeys,
                appsRevision: gridState.filteredAppsRevision,
                viewportWidth: viewportWidth,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: dark
            )
        }
        Group {
            if reduceTransparency {
                stack
            } else {
                stack.compatGlassEffectContainer(spacing: 8)
            }
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }

    // MARK: - Brief hover suppression during entry bloom

    nonisolated internal static func shouldClearEntrySuppression(
        isTaskCancelled: Bool,
        currentGeneration: UInt64,
        taskGeneration: UInt64,
        isGridMode: Bool
    ) -> Bool {
        !isTaskCancelled && currentGeneration == taskGeneration && isGridMode
    }

    private func suppressHoverBriefly() {
        entryTask?.cancel()
        entryTask = nil
        entrySuppressionGeneration &+= 1
        let generation = entrySuppressionGeneration
        gridState.pointerSelectionSuppressed = true
        entryTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: reduceMotion ? 40_000_000 : 260_000_000) }
            catch { return }
            guard Self.shouldClearEntrySuppression(
                isTaskCancelled: Task.isCancelled,
                currentGeneration: entrySuppressionGeneration,
                taskGeneration: generation,
                isGridMode: state.isGridMode
            ) else { return }
            gridState.pointerSelectionSuppressed = false
            entryTask = nil
        }
    }

    private func stopEntrySuppression() {
        entrySuppressionGeneration &+= 1
        entryTask?.cancel()
        entryTask = nil
        gridState.pointerSelectionSuppressed = false
    }
}

/// Isolated subview for the content-aware ambient halo behind the honeycomb so
/// hover / selection / async identity-color updates never invalidate
/// `HoneycombGridView.body`, `backdrop`, or `topChrome`.
internal struct GridAtmosphereOverlay: View {
    let gridState: GridState
    @ObservedObject var selection: GridState.SelectionState
    let viewSize: CGSize
    let topSafeInset: CGFloat
    let reduceTransparency: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    internal init(
        gridState: GridState,
        selection: GridState.SelectionState,
        viewSize: CGSize,
        topSafeInset: CGFloat,
        reduceTransparency: Bool = false
    ) {
        self.gridState = gridState
        self.selection = selection
        self.viewSize = viewSize
        self.topSafeInset = topSafeInset
        self.reduceTransparency = reduceTransparency
    }

    var body: some View {
        if HoneycombGridView.showsAtmosphereOverlay(reduceTransparency: reduceTransparency) {
            let _ = selection.identityColorRevision
            let activeID = selection.hoveredBundleID ?? selection.selectedBundleID
            let accent = activeID.flatMap { gridState.identityColor(for: $0) }
            let tintColor = accent?.swiftUIColor ?? Color.white
            let hasActiveTint = accent != nil
            let diameter = min(viewSize.width, viewSize.height) * 0.88

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            tintColor.opacity(hasActiveTint ? 0.15 : 0.055),
                            tintColor.opacity(hasActiveTint ? 0.045 : 0.015),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: diameter * 0.5
                    )
                )
                .frame(width: diameter, height: diameter)
                .blendMode(.plusLighter)
                .position(x: viewSize.width / 2, y: topSafeInset + (viewSize.height - topSafeInset) / 2)
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .Halo.surface(reduceMotion: false), value: activeID)
        }
    }
}

/// Isolated subview for the bottom selection capsule so hover / selection /
/// icon-cache updates never re-evaluate `HoneycombGridView.body`, `backdrop`,
/// or `topChrome` (`ProfileTabBar`).
internal struct SelectionBadgeOverlay: View {
    let gridState: GridState
    @ObservedObject var selection: GridState.SelectionState
    let runningBundleIDKeys: Set<String>
    let appsRevision: UInt64
    let viewportWidth: CGFloat
    let highContrast: Bool
    let reduceTransparency: Bool
    let isDark: Bool
    @ObservedObject private var prefs = AppPreferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    internal init(
        gridState: GridState,
        selection: GridState.SelectionState,
        runningBundleIDKeys: Set<String>,
        appsRevision: UInt64,
        viewportWidth: CGFloat,
        highContrast: Bool,
        reduceTransparency: Bool,
        isDark: Bool
    ) {
        self.gridState = gridState
        self.selection = selection
        self.runningBundleIDKeys = runningBundleIDKeys
        self.appsRevision = appsRevision
        self.viewportWidth = viewportWidth
        self.highContrast = highContrast
        self.reduceTransparency = reduceTransparency
        self.isDark = isDark
    }

    internal init(
        gridState: GridState,
        selection: GridState.SelectionState,
        runningBundleIDs: Set<String>,
        appsRevision: UInt64,
        viewportWidth: CGFloat,
        highContrast: Bool,
        reduceTransparency: Bool,
        isDark: Bool
    ) {
        self.init(
            gridState: gridState,
            selection: selection,
            runningBundleIDKeys: GridState.normalizedBundleIDKeys(runningBundleIDs),
            appsRevision: appsRevision,
            viewportWidth: viewportWidth,
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isDark: isDark
        )
    }

    nonisolated internal static func isSelectedAppRunning(
        _ app: GridState.GridApp,
        runningBundleIDKeys: Set<String>
    ) -> Bool {
        guard !runningBundleIDKeys.isEmpty,
              let key = app.normalizedBundleIDKey
        else { return false }
        return runningBundleIDKeys.contains(key)
    }

    nonisolated internal static func isSelectedAppRunning(
        bundleID: String,
        runningBundleIDKeys: Set<String>
    ) -> Bool {
        guard !runningBundleIDKeys.isEmpty,
              let key = GridState.normalizedBundleIDKey(bundleID)
        else { return false }
        return runningBundleIDKeys.contains(key)
    }

    nonisolated internal static func isSelectedAppRunning(
        bundleID: String,
        runningBundleIDs: Set<String>
    ) -> Bool {
        isSelectedAppRunning(
            bundleID: bundleID,
            runningBundleIDKeys: GridState.normalizedBundleIDKeys(runningBundleIDs)
        )
    }

    private static let runningDotGreen = Color(red: 0.19, green: 0.84, blue: 0.36)

    var body: some View {
        let _ = appsRevision
        if let selectedID = selection.selectedBundleID,
           let selected = gridState.app(forBundleID: selectedID) {
            let _ = selection.iconCacheRevision
            let isRunning = Self.isSelectedAppRunning(
                selected,
                runningBundleIDKeys: runningBundleIDKeys
            )
            let isPinned = prefs.slotSource == .usageAndPins && prefs.isPinnedInActiveProfile(selected.bundleID)
            let style = HoneycombGridView.capsuleChromeStyle(
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: isDark,
                isActive: true
            )
            let innerStyle = HoneycombGridView.innerChromeStyle(
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isActive: true
            )
            HStack(spacing: 8) {
                if let cgIcon = AppIconResolver.cachedCGIcon(for: selected.bundleID) {
                    Image(decorative: cgIcon, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Color.white.opacity(innerStyle.placeholderIconOpacity))
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                        .onAppear {
                            gridState.requestIconDecode(bundleID: selected.bundleID, url: selected.url)
                        }
                        .compatOnChange(of: selected.bundleID) { _ in
                            gridState.requestIconDecode(bundleID: selected.bundleID, url: selected.url)
                        }
                }
                CappedWidthLayout(
                    maxWidth: HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: viewportWidth)
                ) {
                    Text(selected.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(highContrast ? style.primaryInkOpacity : 0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(highContrast ? style.secondaryInkOpacity : 0.76))
                        .accessibilityHidden(true)
                }

                if isRunning {
                    Circle()
                        .fill(Self.runningDotGreen)
                        .frame(width: 5.5, height: 5.5)
                        .shadow(
                            color: innerStyle.selectionRunningDotGlowOpacity > 0
                                ? Self.runningDotGreen.opacity(innerStyle.selectionRunningDotGlowOpacity)
                                : .clear,
                            radius: innerStyle.selectionRunningDotGlowOpacity > 0 ? 2.5 : 0
                        )
                        .accessibilityHidden(true)
                }

                Text("↵")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(innerStyle.returnKeycapForegroundOpacity))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(innerStyle.returnKeycapFillOpacity))
                    )
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(
                Text(
                    verbatim: HoneycombGridView.selectionAccessibilityValue(
                        isRunning: isRunning,
                        isPinned: isPinned
                    )
                )
            )
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .glassCapsuleSurface(
                emphasized: true,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: isDark
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity((highContrast || reduceTransparency) ? style.borderOpacity : 0.14),
                        lineWidth: (highContrast || reduceTransparency) ? style.borderWidth : 0.6
                    )
            )
            .shadow(color: .black.opacity(0.36), radius: 10, y: 3)
            .fixedSize()
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: selectedID)
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: isPinned)
        }
    }
}

/// Isolated subview for the fleeting Digital Crown zoom percentage pill so
/// zoom updates never invalidate `HoneycombGridView`'s backdrop or top chrome.
private struct ZoomBadgeOverlay: View {
    @ObservedObject var lens: HoneycombLensModel
    let highContrast: Bool
    let reduceTransparency: Bool
    let isDark: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let pct = lens.zoomBadgePercent {
            let style = HoneycombGridView.capsuleChromeStyle(
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: isDark,
                isActive: false
            )
            HStack(spacing: 5) {
                Image(systemName: pct < 100 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(pct)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Color.white.opacity(highContrast ? style.primaryInkOpacity : 0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassCapsuleSurface(
                emphasized: false,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: isDark
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity((highContrast || reduceTransparency) ? style.borderOpacity : 0.12),
                        lineWidth: (highContrast || reduceTransparency) ? style.borderWidth : 0.6
                    )
            )
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
        }
    }
}

/// Shared Liquid Glass capsule surface modifier (macOS 26 `.glassEffect` +
/// macOS 13–25 `NSVisualEffectView` fallback + Reduce Transparency opaque fill).
///
/// Applies `.glassEffect(..., in: shape)` directly to `content` rather than to
/// an empty `.background(shape.fill(.clear).glassEffect(...))` so macOS 26's
/// `GlassEffectContainer` renders foreground text and icons crisply on top of
/// the glass instead of frosting over them.
private struct GlassCapsuleSurfaceModifier: ViewModifier {
    let emphasized: Bool
    var tint: Color? = nil
    var interactive: Bool = false
    var highContrast: Bool = false
    var reduceTransparency: Bool? = nil
    var isDark: Bool = true

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    func body(content: Content) -> some View {
        let effectiveReduceTransparency = reduceTransparency ?? systemReduceTransparency
        let style = HoneycombGridView.capsuleChromeStyle(
            highContrast: highContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: isDark,
            isActive: emphasized
        )
        let shape = Capsule(style: .continuous)
        if !style.usesTranslucentMaterial {
            content
                .background {
                    ZStack {
                        shape
                            .fill(Color(.sRGB, red: 0.11, green: 0.12, blue: 0.15, opacity: style.opaqueBackingOpacity))
                            .allowsHitTesting(false)
                        if let tint {
                            shape
                                .fill(tint)
                                .allowsHitTesting(false)
                        }
                    }
                }
        } else if #available(macOS 26.0, *) {
            // Keep `.glassEffect` tint-free inside `GlassEffectContainer`
            // (`.regular.tint(...)` breaks macOS 26 AppKit off-screen `cacheDisplay`);
            // layer any backing / `tint` plate between `content` and `.glassEffect`.
            content
                .background {
                    if style.glassBackingOpacity > 0 {
                        shape
                            .fill(Color.black.opacity(style.glassBackingOpacity))
                            .allowsHitTesting(false)
                    }
                    if let tint {
                        shape
                            .fill(tint)
                            .allowsHitTesting(false)
                    }
                }
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
        } else {
            content
                .background {
                    ZStack {
                        VisualEffectBackground(
                            material: .hudWindow,
                            blendingMode: .behindWindow,
                            state: .active
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)

                        shape
                            .fill(Color.black.opacity(style.fallbackBackingOpacity))
                            .allowsHitTesting(false)

                        if let tint {
                            shape
                                .fill(tint)
                                .allowsHitTesting(false)
                        }
                    }
                }
        }
    }
}

private extension View {
    func glassCapsuleSurface(
        emphasized: Bool,
        tint: Color? = nil,
        interactive: Bool = false,
        highContrast: Bool = false,
        reduceTransparency: Bool? = nil,
        isDark: Bool = true
    ) -> some View {
        modifier(
            GlassCapsuleSurfaceModifier(
                emphasized: emphasized,
                tint: tint,
                interactive: interactive,
                highContrast: highContrast,
                reduceTransparency: reduceTransparency,
                isDark: isDark
            )
        )
    }
}

/// Shrink-to-fit single-child layout that caps width at `maxWidth` without
/// greedily expanding short content inside `.frame(maxWidth: .infinity)`
/// containers (unlike SwiftUI's `.frame(maxWidth:)`).
public struct CappedWidthLayout: Layout {
    public let maxWidth: CGFloat

    public init(maxWidth: CGFloat) {
        self.maxWidth = maxWidth
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let safeMax = maxWidth.isFinite ? max(0, maxWidth) : 0
        let limit = proposal.width.map { min($0, safeMax) } ?? safeMax
        let measured = subview.sizeThatFits(
            ProposedViewSize(width: limit, height: proposal.height)
        )
        return CGSize(width: min(measured.width, limit), height: measured.height)
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(bounds.size)
        )
    }
}

/// Single-child layout that proposes `preScaleMaxWidth` to a `.scaleEffect`-ed
/// child (such as `ProfileTabBar`), places it centered at its clamped pre-scale
/// size, and reports the post-scale `CGSize` to the parent container so
/// `scale < 1.0` preserves pre-scale width and `scale > 1.0` reserves true
/// vertical clearance.
internal struct ScaledWidthLayout: Layout {
    internal let preScaleMaxWidth: CGFloat
    internal let scale: CGFloat
    internal let viewportWidth: CGFloat

    internal init(
        preScaleMaxWidth: CGFloat,
        scale: CGFloat,
        viewportWidth: CGFloat
    ) {
        self.preScaleMaxWidth = preScaleMaxWidth
        self.scale = scale
        self.viewportWidth = viewportWidth
    }

    internal func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let safePreScaleMax = preScaleMaxWidth.isFinite ? max(0, preScaleMaxWidth) : 0
        let measured = subview.sizeThatFits(
            ProposedViewSize(
                width: safePreScaleMax > 0 ? safePreScaleMax : proposal.width,
                height: proposal.height
            )
        )
        let metrics = HoneycombGridView.profileTabBarLayoutMetrics(
            naturalWidth: measured.width,
            naturalHeight: measured.height,
            viewportWidth: viewportWidth,
            scale: scale
        )
        return metrics.scaledSize
    }

    internal func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let safePreScaleMax = preScaleMaxWidth.isFinite ? max(0, preScaleMaxWidth) : 0
        let measured = subview.sizeThatFits(
            ProposedViewSize(
                width: safePreScaleMax > 0 ? safePreScaleMax : proposal.width,
                height: proposal.height
            )
        )
        let placedWidth = safePreScaleMax > 0
            ? min(measured.width, safePreScaleMax)
            : measured.width
        subview.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: placedWidth, height: measured.height)
        )
    }
}
