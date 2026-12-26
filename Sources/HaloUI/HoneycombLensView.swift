import AppKit
import SwiftUI
import HaloCore

/// High-frame-rate Metal-backed `Canvas` renderer for the ALL watchOS
/// Launchpad honeycomb.
///
/// Renders 140+ native macOS icons, soft depth shadows, identity-color ambient
/// halos, glowing green running dots, hover lift, neighbor repulsion, radial
/// entry bloom, search reflow, and watchOS zoom-to-launch scatter in a single
/// GPU pass — driven by a VSync-locked `TimelineView(.animation)` that pauses
/// automatically (0% CPU) at rest.
struct HoneycombLensView: View {
    @ObservedObject var gridState: GridState
    @ObservedObject private var prefs = AppPreferences.shared
    let active: Bool
    let topSafeInset: CGFloat
    let onCommit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// High Contrast and appearance tokens for the ALL empty search results
    /// state and its interactive action capsules.
    internal struct EmptyStateChromeStyle: Equatable, Sendable {
        let iconOpacity: Double
        let titleOpacity: Double
        let queryOpacity: Double
        let secondaryMessageOpacity: Double
        let actionForegroundOpacity: Double
        let shortcutBadgeInkOpacity: Double
        let shortcutBadgeFillOpacity: Double
        let actionGlassBackingOpacity: Double
        let actionFallbackBackingOpacity: Double
        let actionBorderOpacity: Double
        let actionBorderWidth: CGFloat
    }

    /// Resolves foreground ink, shortcut keycap contrast, and action capsule
    /// backing/border tokens for `emptySearchView`. Preserves the default
    /// appearance when `highContrast == false` and aligns with
    /// `HoneycombGridView.capsuleChromeStyle` when `highContrast == true`.
    internal static func emptyStateChromeStyle(
        highContrast: Bool,
        isDark: Bool
    ) -> EmptyStateChromeStyle {
        if !highContrast {
            return EmptyStateChromeStyle(
                iconOpacity: 0.38,
                titleOpacity: 0.86,
                queryOpacity: 0.68,
                secondaryMessageOpacity: 0.48,
                actionForegroundOpacity: 0.92,
                shortcutBadgeInkOpacity: 0.62,
                shortcutBadgeFillOpacity: 0.12,
                actionGlassBackingOpacity: 0.0,
                actionFallbackBackingOpacity: 0.12,
                actionBorderOpacity: 0.18,
                actionBorderWidth: 0.6
            )
        }
        let capsule = HoneycombGridView.capsuleChromeStyle(
            highContrast: true,
            isDark: isDark,
            isActive: true
        )
        return EmptyStateChromeStyle(
            iconOpacity: 0.82,
            titleOpacity: capsule.primaryInkOpacity,
            queryOpacity: 0.94,
            secondaryMessageOpacity: capsule.secondaryInkOpacity,
            actionForegroundOpacity: capsule.primaryInkOpacity,
            shortcutBadgeInkOpacity: capsule.secondaryInkOpacity,
            shortcutBadgeFillOpacity: 0.22,
            actionGlassBackingOpacity: capsule.glassBackingOpacity,
            actionFallbackBackingOpacity: capsule.fallbackBackingOpacity,
            actionBorderOpacity: capsule.borderOpacity,
            actionBorderWidth: capsule.borderWidth
        )
    }

    private var isHighContrast: Bool {
        prefs.highContrastWheel || colorSchemeContrast == .increased
    }

    init(
        gridState: GridState,
        active: Bool,
        topSafeInset: CGFloat,
        onCommit: @escaping () -> Void
    ) {
        self.gridState = gridState
        self.active = active
        self.topSafeInset = topSafeInset
        self.onCommit = onCommit
    }

    private func metrics(for size: CGSize) -> HoneycombLensGeometry.Metrics {
        HoneycombLensGeometry.Metrics.scaled(
            HaloUI.Geometry.panelScale,
            viewSize: size,
            ratio: prefs.lensEllipseAuto ? nil : prefs.lensEllipseRatio,
            maxTilt: prefs.lensTilt,
            rimFade: prefs.lensRimFade,
            topInset: topSafeInset
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let lensMetrics = metrics(for: size)
            let isEmptySearch = !gridState.searchQuery.isEmpty && gridState.filteredApps.isEmpty
            let tickActive = active || gridState.committingBundleID != nil

            ZStack {
                if isEmptySearch {
                    emptySearchView
                } else {
                    HoneycombLensCanvas(
                        gridState: gridState,
                        selection: gridState.selection,
                        lens: gridState.lens,
                        metrics: lensMetrics,
                        topSafeInset: topSafeInset,
                        tickActive: tickActive,
                        reduceMotion: reduceMotion,
                        onCommit: onCommit
                    )
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(viewSize: size))
                    .overlay(
                        SecondaryClickCatcher { viewPoint, screenPoint in
                            requestContextMenu(at: viewPoint, screenPoint: screenPoint, viewSize: size)
                        }
                    )
                }
            }
            .frame(width: size.width, height: size.height)
            .onAppear {
                syncModel(lensMetrics, animated: false)
                if active { gridState.lens.startEntryBloom(reduceMotion: reduceMotion) }
            }
            .compatOnChange(of: active) { visible in
                guard visible else { return }
                syncModel(lensMetrics, animated: false)
                gridState.lens.startEntryBloom(reduceMotion: reduceMotion)
            }
            .compatOnChange(of: lensMetrics) { syncModel($0, animated: false) }
            .compatOnChange(of: gridState.filteredAppsRevision) { _ in
                guard active else { return }
                syncModel(lensMetrics, animated: true)
            }
            .compatOnChange(of: gridState.committingBundleID) { target in
                if target != nil {
                    gridState.lens.startCommitAnimation(reduceMotion: reduceMotion)
                }
            }
        }
    }

    // MARK: - Helpers & gestures

    @ViewBuilder
    private var emptySearchView: some View {
        let highContrast = isHighContrast
        let style = Self.emptyStateChromeStyle(
            highContrast: highContrast,
            isDark: colorScheme == .dark
        )
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Color.white.opacity(style.iconOpacity))
            VStack(spacing: 4) {
                Text("No matching apps")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(style.titleOpacity))
                Text(verbatim: "“\(gridState.searchQuery)”")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(style.queryOpacity))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 280)
                Text("Try a different name or initials")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(style.secondaryMessageOpacity))
            }

            HStack(spacing: 8) {
                emptyStateActionButton(
                    title: "Clear search",
                    shortcut: "⌘⌫",
                    style: style,
                    highContrast: highContrast
                ) {
                    gridState.clearSearch()
                }

                if gridState.runningOnlyFilter {
                    emptyStateActionButton(
                        title: "All applications",
                        shortcut: "⌘L",
                        style: style,
                        highContrast: highContrast
                    ) {
                        gridState.toggleRunningOnlyFilter()
                        LiveCurationFeedback.selectionTick()
                    }
                }
            }
            .compatGlassEffectContainer(spacing: 8)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func emptyStateActionButton(
        title: LocalizedStringKey,
        shortcut: String,
        style: EmptyStateChromeStyle,
        highContrast: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(verbatim: shortcut)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(style.shortcutBadgeInkOpacity))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(style.shortcutBadgeFillOpacity))
                    )
            }
            .foregroundStyle(Color.white.opacity(style.actionForegroundOpacity))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(emptyStateCapsuleBackground(style: style, highContrast: highContrast))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(style.actionBorderOpacity),
                        lineWidth: style.actionBorderWidth
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(EmptyStateCapsuleButtonStyle(reduceMotion: reduceMotion))
    }

    @ViewBuilder
    private func emptyStateCapsuleBackground(
        style: EmptyStateChromeStyle,
        highContrast: Bool
    ) -> some View {
        let shape = Capsule(style: .continuous)
        if #available(macOS 26.0, *) {
            ZStack {
                shape
                    .fill(.clear)
                    .glassEffect(.regular.interactive(true), in: shape)
                if style.actionGlassBackingOpacity > 0 {
                    shape
                        .fill(Color.black.opacity(style.actionGlassBackingOpacity))
                        .allowsHitTesting(false)
                }
            }
        } else if highContrast {
            ZStack {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(shape)
                shape
                    .fill(Color.black.opacity(style.actionFallbackBackingOpacity))
                    .allowsHitTesting(false)
            }
        } else {
            shape.fill(Color.white.opacity(style.actionFallbackBackingOpacity))
        }
    }

    private func syncModel(_ metrics: HoneycombLensGeometry.Metrics, animated: Bool) {
        PerfSignpost.measure("lensSync") {
            gridState.lens.sync(ids: gridState.filteredApps.map(\.bundleID), metrics: metrics, animated: animated)
        }
    }

    private func dragGesture(viewSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard gridState.committingBundleID == nil else { return }
                gridState.lens.drag(to: value.location)
            }
            .onEnded { value in
                guard gridState.lens.endDrag() else { return }
                guard let hitID = gridState.lens.hitTest(
                    viewPoint: value.location,
                    viewSize: viewSize,
                    topSafeInset: topSafeInset
                ) else { return }
                launch(hitID)
            }
    }

    /// Secondary click over an icon: resolve the app under the click and
    /// hand it to `onContextMenuRequest`. Leaves the lens in motion so a
    /// right-click never stops an inertial pan.
    private func requestContextMenu(at viewPoint: CGPoint, screenPoint: CGPoint, viewSize: CGSize) {
        guard gridState.committingBundleID == nil, !gridState.isContextMenuOpen,
              let hitID = gridState.lens.hitTest(viewPoint: viewPoint, viewSize: viewSize, topSafeInset: topSafeInset),
              let app = gridState.app(forBundleID: hitID)
        else { return }
        gridState.selectedBundleID = hitID
        gridState.onContextMenuRequest?(app, screenPoint)
    }

    private func launch(_ bundleID: String) {
        guard gridState.committingBundleID == nil else { return }
        gridState.lens.stop()
        gridState.selectedBundleID = bundleID
        onCommit()
    }
}

/// Isolated `TimelineView` + Metal `Canvas` observer for `HoneycombLensModel`
/// so 60–120 Hz `lens.inputRevision` bumps never re-evaluate
/// `HoneycombLensView.body` or its `.compatOnChange` modifiers.
private struct HoneycombLensCanvas: View {
    @ObservedObject var gridState: GridState
    @ObservedObject var selection: GridState.SelectionState
    @ObservedObject var lens: HoneycombLensModel
    let metrics: HoneycombLensGeometry.Metrics
    let topSafeInset: CGFloat
    let tickActive: Bool
    let reduceMotion: Bool
    let onCommit: () -> Void

    private static let runningDotGreen = Color(red: 0.19, green: 0.84, blue: 0.36)
    private static let contactShadowGradient = Gradient(colors: [Color.black.opacity(0.75), Color.clear])
    private static let runningDotGlowGradient = Gradient(colors: [runningDotGreen.opacity(0.65), Color.clear])

    private struct DrawItem {
        let index: Int
        let app: GridState.GridApp
        let placement: HoneycombLensGeometry.Placement
        let isSelected: Bool
        let isHovered: Bool
        let isCommitting: Bool
        let isRunning: Bool
        let zRank: Int
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !tickActive || !lens.needsDisplayTick)) { timeline in
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasSize in
                // Touch low-frequency triggers so SwiftUI invalidates Canvas
                // on direct input, async icon/color completion, or selection changes.
                _ = lens.inputRevision
                _ = gridState.filteredAppsRevision
                _ = selection.iconCacheRevision
                _ = selection.identityColorRevision
                _ = selection.selectedBundleID
                _ = selection.hoveredBundleID
                _ = gridState.committingBundleID

                if tickActive && lens.needsDisplayTick {
                    lens.stepDisplay(at: timeline.date)
                }

                drawHoneycomb(
                    in: &context,
                    size: canvasSize,
                    metrics: metrics
                )
            }
        }
        .compatOnChange(of: selection.hoveredBundleID) { _ in
            lens.notifyHoverChanged()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NSLocalizedString("All applications", comment: "")))
        .accessibilityValue(accessibilityValueText)
        .accessibilityAction { onCommit() }
    }

    private var accessibilityValueText: Text {
        guard let selectedID = selection.selectedBundleID,
              let selected = gridState.app(forBundleID: selectedID)
        else { return Text(verbatim: "") }
        if gridState.runningBundleIDs.contains(selected.bundleID) {
            return Text(verbatim: "\(selected.name), \(NSLocalizedString("Running", comment: ""))")
        }
        return Text(verbatim: selected.name)
    }

    // MARK: - Single-pass Metal Canvas drawing

    private func drawHoneycomb(
        in context: inout GraphicsContext,
        size: CGSize,
        metrics: HoneycombLensGeometry.Metrics
    ) {
        let apps = gridState.filteredApps
        let cells = lens.displayCells
        guard !apps.isEmpty, apps.count == cells.count, size.width > 0, size.height > 0 else { return }

        let effectiveHeight = max(1, size.height - topSafeInset)
        let centre = CGPoint(x: size.width / 2, y: topSafeInset + effectiveHeight / 2)
        let maxRadius = hypot(size.width / 2, effectiveHeight / 2)
        let zoom = lens.zoom
        let at = lens.at
        let running = gridState.runningBundleIDs
        let selectedID = selection.selectedBundleID
        let hoveredID = lens.isMoving ? nil : (selection.hoveredBundleID ?? lens.lastHoveredID)
        let committingID = gridState.committingBundleID
        let hoverStrength = reduceMotion ? (selection.hoveredBundleID == nil ? 0 : 1) : lens.hoverBlend
        let entryP = reduceMotion ? CGFloat(1) : lens.entryProgress
        let commitP = lens.commitProgress

        // Two-bucket zero-sort partition: base (zRank == 0) items are already
        // in ascending index order; only the <= 3 elevated items (selected /
        // hovered / committing) are deferred and drawn last above neighbors.
        var baseVisible: [DrawItem] = []
        baseVisible.reserveCapacity(min(apps.count, 160))
        var elevatedVisible: [DrawItem] = []
        elevatedVisible.reserveCapacity(3)

        var hoveredCenter: CGPoint?
        var commitAnchor: CGPoint = centre

        PerfSignpost.measure("lensProject") {
            for i in cells.indices {
                let placement = HoneycombLensGeometry.place(
                    cell: cells[i],
                    at: at,
                    viewSize: size,
                    metrics: metrics,
                    zoom: zoom,
                    centre: centre
                )
                guard placement.opacity > 0.015 else { continue }
                let app = apps[i]
                let isSel = app.bundleID == selectedID
                let isHov = app.bundleID == hoveredID && hoverStrength > 0.01
                let isCom = app.bundleID == committingID
                if isHov { hoveredCenter = placement.center }
                if isCom { commitAnchor = placement.center }
                let zRank = isCom ? 3 : (isHov ? 2 : (isSel ? 1 : 0))
                let item = DrawItem(
                    index: i,
                    app: app,
                    placement: placement,
                    isSelected: isSel,
                    isHovered: isHov,
                    isCommitting: isCom,
                    isRunning: running.contains(app.bundleID),
                    zRank: zRank
                )
                if zRank == 0 {
                    baseVisible.append(item)
                } else {
                    elevatedVisible.append(item)
                }
            }
        }

        if elevatedVisible.count > 1 {
            elevatedVisible.sort { lhs, rhs in
                if lhs.zRank != rhs.zRank { return lhs.zRank < rhs.zRank }
                return lhs.index < rhs.index
            }
        }

        let pitch = metrics.spacing * zoom
        let totalVisibleCount = baseVisible.count + elevatedVisible.count
        let showSearchLabels = !gridState.searchQuery.isEmpty && totalVisibleCount <= 14

        for item in baseVisible {
            drawItem(
                item,
                in: &context,
                centre: centre,
                maxRadius: maxRadius,
                pitch: pitch,
                hoveredCenter: hoveredCenter,
                commitAnchor: commitAnchor,
                committingID: committingID,
                hoverStrength: hoverStrength,
                entryP: entryP,
                commitP: commitP,
                showSearchLabels: showSearchLabels
            )
        }
        for item in elevatedVisible {
            drawItem(
                item,
                in: &context,
                centre: centre,
                maxRadius: maxRadius,
                pitch: pitch,
                hoveredCenter: hoveredCenter,
                commitAnchor: commitAnchor,
                committingID: committingID,
                hoverStrength: hoverStrength,
                entryP: entryP,
                commitP: commitP,
                showSearchLabels: showSearchLabels
            )
        }
    }

    private func drawItem(
        _ item: DrawItem,
        in context: inout GraphicsContext,
        centre: CGPoint,
        maxRadius: CGFloat,
        pitch: CGFloat,
        hoveredCenter: CGPoint?,
        commitAnchor: CGPoint,
        committingID: String?,
        hoverStrength: CGFloat,
        entryP: CGFloat,
        commitP: CGFloat,
        showSearchLabels: Bool
    ) {
        let entry = entryP >= 0.999
            ? (center: item.placement.center, scale: CGFloat(1), opacity: CGFloat(1))
            : HoneycombLensGeometry.entryTransform(
                for: item.placement,
                centre: centre,
                progress: entryP,
                maxRadius: maxRadius
            )

        let repulsion: CGSize
        if !reduceMotion, let hoverPt = hoveredCenter, !item.isHovered, committingID == nil, hoverStrength > 0.01 {
            let raw = HoneycombLensGeometry.repulsionOffset(
                for: item.placement.center,
                from: hoverPt,
                pitch: pitch
            )
            repulsion = CGSize(width: raw.width * hoverStrength, height: raw.height * hoverStrength)
        } else {
            repulsion = .zero
        }

        let commit: (offset: CGSize, scale: CGFloat, opacity: CGFloat)
        if committingID != nil {
            if reduceMotion {
                commit = (.zero, 1, item.isCommitting ? 1 : 0.15)
            } else {
                commit = HoneycombLensGeometry.commitTransform(
                    for: item.placement,
                    anchor: commitAnchor,
                    isTarget: item.isCommitting,
                    progress: commitP
                )
            }
        } else {
            commit = (.zero, 1, 1)
        }

        let liftScale: CGFloat
        if item.isHovered {
            liftScale = 1 + 0.12 * hoverStrength
        } else if item.isSelected {
            liftScale = 1.05
        } else {
            liftScale = 1.0
        }

        let finalAlpha = Double(item.placement.opacity * entry.opacity * commit.opacity)
        guard finalAlpha > 0.01 else { return }

        let drawSide = item.placement.size * entry.scale * commit.scale * liftScale
        let drawCenter = CGPoint(
            x: entry.center.x + repulsion.width + commit.offset.width,
            y: entry.center.y + repulsion.height + commit.offset.height
        )
        let active = item.isHovered || item.isSelected || item.isCommitting

        // 1. Identity-color ambient glow behind active icon ("lit from within")
        if active {
            let accent = gridState.identityColor(for: item.app.bundleID)
            let haloColor = accent?.swiftUIColor ?? Color.white
            let haloStrength = item.isCommitting
                ? 1.0
                : (item.isHovered ? Double(0.4 + 0.6 * hoverStrength) : 0.65)
            let haloRadius = drawSide * 0.80
            let haloRect = CGRect(
                x: drawCenter.x - haloRadius,
                y: drawCenter.y - haloRadius,
                width: haloRadius * 2,
                height: haloRadius * 2
            )
            var glowCtx = context
            glowCtx.opacity = finalAlpha * haloStrength
            glowCtx.blendMode = .plusLighter
            glowCtx.fill(
                Path(ellipseIn: haloRect),
                with: .radialGradient(
                    Gradient(colors: [
                        haloColor.opacity(0.52),
                        haloColor.opacity(0.18),
                        Color.clear,
                    ]),
                    center: drawCenter,
                    startRadius: drawSide * 0.12,
                    endRadius: haloRadius
                )
            )
        }

        // 2. Fast contact shadow disc (zero offscreen Gaussian blur pass)
        if drawSide >= 24 {
            let shadowR = drawSide * (active ? 0.58 : 0.50)
            let shadowCenter = CGPoint(x: drawCenter.x, y: drawCenter.y + drawSide * (active ? 0.11 : 0.07))
            let shadowRect = CGRect(
                x: shadowCenter.x - shadowR,
                y: shadowCenter.y - shadowR,
                width: shadowR * 2,
                height: shadowR * 2
            )
            var shadowCtx = context
            shadowCtx.opacity = finalAlpha * (active ? 0.42 : 0.28)
            shadowCtx.fill(
                Path(ellipseIn: shadowRect),
                with: .radialGradient(
                    Self.contactShadowGradient,
                    center: shadowCenter,
                    startRadius: shadowR * 0.18,
                    endRadius: shadowR
                )
            )
        }

        // 3. Pre-decoded native macOS icon bitmap. Cache misses queue an
        // off-main decode and draw a placeholder until the batch lands.
        let iconRect = CGRect(
            x: drawCenter.x - drawSide / 2,
            y: drawCenter.y - drawSide / 2,
            width: drawSide,
            height: drawSide
        )
        var iconCtx = context
        iconCtx.opacity = finalAlpha
        let resolvedCG = AppIconResolver.cachedCGIcon(for: item.app.bundleID)
        if resolvedCG == nil {
            gridState.requestIconDecode(bundleID: item.app.bundleID, url: item.app.url)
        }
        if let cg = resolvedCG {
            iconCtx.draw(Image(decorative: cg, scale: 2.0), in: iconRect)
        } else {
            iconCtx.fill(
                Path(roundedRect: iconRect, cornerRadius: drawSide * 0.22),
                with: .color(Color.white.opacity(0.08))
            )
        }

        // 4. Running status green dot
        let dotAlpha = item.isRunning ? Double(min(max((drawSide - 26) / 22, 0), 1)) : 0
        let dotSize = max(4, min(6, drawSide * 0.08))
        if dotAlpha > 0.02 {
            let dotCenter = CGPoint(x: drawCenter.x, y: drawCenter.y + drawSide * 0.5 + dotSize * 0.85)
            let glowR = dotSize * 1.4
            var dotCtx = context
            dotCtx.opacity = finalAlpha * dotAlpha
            dotCtx.fill(
                Path(ellipseIn: CGRect(
                    x: dotCenter.x - glowR,
                    y: dotCenter.y - glowR,
                    width: glowR * 2,
                    height: glowR * 2
                )),
                with: .radialGradient(
                    Self.runningDotGlowGradient,
                    center: dotCenter,
                    startRadius: dotSize * 0.3,
                    endRadius: glowR
                )
            )
            dotCtx.fill(
                Path(ellipseIn: CGRect(
                    x: dotCenter.x - dotSize / 2,
                    y: dotCenter.y - dotSize / 2,
                    width: dotSize,
                    height: dotSize
                )),
                with: .color(Self.runningDotGreen)
            )
        }

        // 5. Crisp inline micro-label on hover or narrowed search
        let labelAlpha: Double
        if item.isHovered && committingID == nil && drawSide >= 38 {
            labelAlpha = Double(hoverStrength)
        } else if showSearchLabels && committingID == nil && drawSide >= 40 {
            labelAlpha = 0.92
        } else {
            labelAlpha = 0
        }

        if labelAlpha > 0.03 {
            let resolvedText = context.resolve(
                Text(item.app.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.96))
            )
            let textSize = resolvedText.measure(in: CGSize(width: 140, height: 20))
            let pillW = min(textSize.width, 136) + 14
            let pillH = textSize.height + 5
            let labelY = drawCenter.y + drawSide * 0.5 + (dotAlpha > 0.02 ? dotSize * 2.2 + 11 : 13)
            let pillRect = CGRect(
                x: drawCenter.x - pillW / 2,
                y: labelY - pillH / 2,
                width: pillW,
                height: pillH
            )
            var labelCtx = context
            labelCtx.opacity = finalAlpha * labelAlpha
            labelCtx.fill(
                Path(roundedRect: pillRect, cornerRadius: pillH / 2),
                with: .color(Color.black.opacity(0.52))
            )
            labelCtx.draw(resolvedText, at: CGPoint(x: drawCenter.x, y: labelY), anchor: .center)
        }
    }
}

/// Transparent AppKit overlay that claims only secondary clicks (right
/// click, two-finger tap, ⌃-click) and lets every other event fall through
/// to the SwiftUI drag / hover / scroll handling underneath.
private struct SecondaryClickCatcher: NSViewRepresentable {
    /// View point (top-left origin, y-down) and screen point (Cocoa, y-up).
    let onSecondaryClick: (CGPoint, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onSecondaryClick = onSecondaryClick
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onSecondaryClick = onSecondaryClick
    }

    final class CatcherView: NSView {
        var onSecondaryClick: ((CGPoint, CGPoint) -> Void)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, Self.isSecondaryClick(event) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            deliver(event)
        }

        override func mouseDown(with event: NSEvent) {
            // Only ⌃-click reaches here (see `hitTest`).
            deliver(event)
        }

        private func deliver(_ event: NSEvent) {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let screenPoint = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            onSecondaryClick?(viewPoint, screenPoint)
        }

        private static func isSecondaryClick(_ event: NSEvent) -> Bool {
            switch event.type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
                return true
            case .leftMouseDown:
                return event.modifierFlags.contains(.control)
            default:
                return false
            }
        }
    }
}

struct EmptyStateCapsuleButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
