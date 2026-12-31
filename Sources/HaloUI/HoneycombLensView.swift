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
    let reduceTransparencyOverride: Bool?
    let isControlSummonModifierHeld: (() -> Bool)?
    let onCommit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @GestureState private var isDragGestureActive = false

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    /// High Contrast, Reduce Transparency, and appearance tokens for the ALL
    /// empty search results state and its interactive action capsules.
    internal struct EmptyStateChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let actionOpaqueBackingOpacity: Double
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
    /// appearance when `highContrast == false && reduceTransparency == false`,
    /// switches to an opaque dark capsule when `reduceTransparency == true`,
    /// and aligns with `HoneycombGridView.capsuleChromeStyle` when
    /// `highContrast == true`.
    internal static func emptyStateChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool
    ) -> EmptyStateChromeStyle {
        if reduceTransparency {
            let capsule = HoneycombGridView.capsuleChromeStyle(
                highContrast: highContrast,
                reduceTransparency: true,
                isDark: isDark,
                isActive: true
            )
            return EmptyStateChromeStyle(
                usesTranslucentMaterial: false,
                actionOpaqueBackingOpacity: capsule.opaqueBackingOpacity,
                iconOpacity: highContrast ? 0.82 : 0.52,
                titleOpacity: highContrast ? capsule.primaryInkOpacity : 0.92,
                queryOpacity: highContrast ? 0.94 : 0.78,
                secondaryMessageOpacity: highContrast ? capsule.secondaryInkOpacity : 0.68,
                actionForegroundOpacity: highContrast ? capsule.primaryInkOpacity : 0.96,
                shortcutBadgeInkOpacity: highContrast ? capsule.secondaryInkOpacity : 0.78,
                shortcutBadgeFillOpacity: highContrast ? 0.22 : 0.16,
                actionGlassBackingOpacity: capsule.opaqueBackingOpacity,
                actionFallbackBackingOpacity: capsule.opaqueBackingOpacity,
                actionBorderOpacity: capsule.borderOpacity,
                actionBorderWidth: capsule.borderWidth
            )
        }
        if !highContrast {
            return EmptyStateChromeStyle(
                usesTranslucentMaterial: true,
                actionOpaqueBackingOpacity: 0.0,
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
            usesTranslucentMaterial: true,
            actionOpaqueBackingOpacity: 0.0,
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

    /// High Contrast and appearance tokens for the ALL Launchpad inline
    /// Canvas micro-label pill drawn beneath hovered or search-narrowed icons.
    internal struct MicroLabelChromeStyle: Equatable, Sendable {
        let backingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let textOpacity: Double
    }

    /// One app paired with its resolved world-space honeycomb cell for a
    /// single `HoneycombLensCanvas` frame.
    internal struct RenderItem: Equatable, Sendable {
        let app: GridState.GridApp
        let cell: CGPoint
    }

    /// Snapshot resolved before projecting `HoneycombLensCanvas` so 1-frame
    /// lags between `gridState.filteredApps` mutations and `lens.sync(...)`
    /// never flash blank or pair new apps with stale coordinates.
    internal struct RenderSnapshot: Equatable, Sendable {
        let items: [RenderItem]
        let cameraOverride: CGPoint?
    }

    /// Resolves the `(app, cell)` pairs and optional camera override for a
    /// single `HoneycombLensCanvas` frame without mutating any `@Published`
    /// state during drawing:
    /// - Empty `filteredApps` → empty snapshot (keeps empty-search state clean).
    /// - Tier 1 (synchronized fast path): `lensIDs` matches `filteredApps` in
    ///   count and order and aligns with `displayCells` → draw directly.
    /// - Tier 2 (1-frame reflow-lag bridge): `lensIDs` is non-empty and aligns
    ///   with `displayCells` → resolve previous frame's apps by bundle ID via
    ///   `appLookup` (falling back to `filteredApps`) so icons stay anchored
    ///   until `syncModel` starts the animated reflow on the next tick.
    /// - Tier 3 (empty `displayCells` / empty-bridge fallback, e.g. `0 → N` or
    ///   cold mount before `.onAppear`): compute fresh lattice cells and center
    ///   the camera override on `selectedBundleID` (or index 0).
    internal static func resolveRenderSnapshot(
        filteredApps: [GridState.GridApp],
        lensIDs: [String],
        displayCells: [CGPoint],
        appLookup: (String) -> GridState.GridApp?,
        selectedBundleID: String?,
        metrics: HoneycombLensGeometry.Metrics
    ) -> RenderSnapshot {
        guard !filteredApps.isEmpty else {
            return RenderSnapshot(items: [], cameraOverride: nil)
        }

        // Tier 1: Synchronized fast path.
        if lensIDs.count == displayCells.count, lensIDs.count == filteredApps.count {
            var allMatch = true
            for i in filteredApps.indices where lensIDs[i] != filteredApps[i].bundleID {
                allMatch = false
                break
            }
            if allMatch {
                var items: [RenderItem] = []
                items.reserveCapacity(filteredApps.count)
                for i in filteredApps.indices {
                    items.append(RenderItem(app: filteredApps[i], cell: displayCells[i]))
                }
                return RenderSnapshot(items: items, cameraOverride: nil)
            }
        }

        // Tier 2: 1-frame reflow-lag bridge using the previous frame's IDs/cells.
        if !lensIDs.isEmpty, lensIDs.count == displayCells.count {
            var bridgedItems: [RenderItem] = []
            bridgedItems.reserveCapacity(lensIDs.count)
            var filteredFallbackByID: [String: GridState.GridApp]?
            for i in lensIDs.indices {
                let id = lensIDs[i]
                let resolvedApp: GridState.GridApp?
                if let lookedUp = appLookup(id) {
                    resolvedApp = lookedUp
                } else {
                    if filteredFallbackByID == nil {
                        var map: [String: GridState.GridApp] = [:]
                        map.reserveCapacity(filteredApps.count)
                        for candidate in filteredApps {
                            map[candidate.bundleID] = candidate
                        }
                        filteredFallbackByID = map
                    }
                    resolvedApp = filteredFallbackByID?[id]
                }
                if let resolvedApp {
                    bridgedItems.append(RenderItem(app: resolvedApp, cell: displayCells[i]))
                }
            }
            if !bridgedItems.isEmpty {
                return RenderSnapshot(items: bridgedItems, cameraOverride: nil)
            }
        }

        // Tier 3: Empty displayCells / empty-bridge fallback (e.g. 0 → N or cold mount).
        let fallbackCells = HoneycombLensGeometry.cells(
            count: filteredApps.count,
            spacing: metrics.spacing,
            stretch: metrics.stretch
        )
        let pairCount = min(filteredApps.count, fallbackCells.count)
        var fallbackItems: [RenderItem] = []
        fallbackItems.reserveCapacity(pairCount)
        for i in 0..<pairCount {
            fallbackItems.append(RenderItem(app: filteredApps[i], cell: fallbackCells[i]))
        }
        let selectedIndex = selectedBundleID.flatMap { id in
            filteredApps.firstIndex(where: { $0.bundleID == id })
        } ?? 0
        let cameraOverride = fallbackCells.indices.contains(selectedIndex)
            ? fallbackCells[selectedIndex]
            : nil
        return RenderSnapshot(items: fallbackItems, cameraOverride: cameraOverride)
    }

    /// Pure render-pass input describing one visible honeycomb item for
    /// deterministic two-pass z-order verification.
    internal struct RenderPassInput: Equatable, Sendable {
        let id: String
        let hasMicroLabel: Bool
        let isElevated: Bool
    }

    /// Ordered draw event emitted by `renderPassSequence(items:)`.
    internal enum RenderPassEvent: Equatable, Sendable {
        case icon(String)
        case microLabel(String)
    }

    /// Computes the exact two-pass draw order for `HoneycombLensCanvas`:
    /// Pass 1 emits `.icon(id)` for all non-elevated items then all elevated
    /// items; Pass 2 emits `.microLabel(id)` for all non-elevated items with
    /// `hasMicroLabel == true` then all elevated items with
    /// `hasMicroLabel == true`, guaranteeing that no icon ever occludes any
    /// micro-label and elevated micro-labels stay strictly on top.
    internal static func renderPassSequence(items: [RenderPassInput]) -> [RenderPassEvent] {
        var events: [RenderPassEvent] = []
        events.reserveCapacity(items.count * 2)
        for item in items where !item.isElevated {
            events.append(.icon(item.id))
        }
        for item in items where item.isElevated {
            events.append(.icon(item.id))
        }
        for item in items where !item.isElevated && item.hasMicroLabel {
            events.append(.microLabel(item.id))
        }
        for item in items where item.isElevated && item.hasMicroLabel {
            events.append(.microLabel(item.id))
        }
        return events
    }

    /// Resolves pill backing, border, and text ink contrast for the inline
    /// micro-label drawn inside `HoneycombLensCanvas`. Preserves exact
    /// standard defaults when `highContrast == false && reduceTransparency == false`,
    /// adds a stronger dark backing with a crisp white border when
    /// `highContrast == true`, and switches to an opaque high-legibility
    /// capsule when `reduceTransparency == true`.
    internal static func microLabelChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false
    ) -> MicroLabelChromeStyle {
        if reduceTransparency {
            return MicroLabelChromeStyle(
                backingOpacity: 0.96,
                borderOpacity: highContrast ? 0.72 : 0.38,
                borderWidth: highContrast ? 1.25 : 1.0,
                textOpacity: 1.0
            )
        }
        if !highContrast {
            return MicroLabelChromeStyle(
                backingOpacity: 0.52,
                borderOpacity: 0.0,
                borderWidth: 0.0,
                textOpacity: 0.96
            )
        }
        return MicroLabelChromeStyle(
            backingOpacity: 0.86,
            borderOpacity: 0.58,
            borderWidth: 1.0,
            textOpacity: 1.0
        )
    }

    /// Whether `HoneycombLensCanvas` paints the additive `.plusLighter` ambient
    /// halo behind hovered/selected/committing icons. Suppressed under macOS
    /// Reduce Transparency in favor of a crisp focus/selection ring.
    internal static func showsIconAmbientGlow(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    /// Whether `HoneycombLensCanvas` paints the soft radial glow beneath the
    /// green running-app indicator dot. Suppressed under macOS Reduce
    /// Transparency in favor of a crisp perimeter border.
    internal static func showsRunningDotGlow(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    /// High Contrast / Reduce Transparency focus/selection ring tokens drawn
    /// around active icons in `HoneycombLensCanvas` so keyboard selection and
    /// hover remain unmistakable under Increase Contrast, Reduce Transparency,
    /// and Reduce Motion (where lift, repulsion, ambient glow, and hover
    /// micro-labels are suppressed) and over bright app icons.
    internal struct SelectionRingChromeStyle: Equatable, Sendable {
        let showsRing: Bool
        let outerLineWidth: CGFloat
        let outerOpacity: Double
        let innerLineWidth: CGFloat
        let innerOpacity: Double
        let outset: CGFloat
    }

    /// Resolves outer dark halo and inner bright ring tokens for an active icon
    /// in `HoneycombLensCanvas`. Returns `showsRing == false` whenever both
    /// `highContrast` and `reduceTransparency` are `false` or the icon is idle
    /// so standard rendering stays pixel-for-pixel identical.
    internal static func selectionRingChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isSelected: Bool,
        isHovered: Bool,
        isCommitting: Bool
    ) -> SelectionRingChromeStyle {
        guard isSelected || isHovered || isCommitting else {
            return SelectionRingChromeStyle(
                showsRing: false,
                outerLineWidth: 0.0,
                outerOpacity: 0.0,
                innerLineWidth: 0.0,
                innerOpacity: 0.0,
                outset: 0.0
            )
        }
        let emphasized = isSelected || isCommitting
        if highContrast {
            return SelectionRingChromeStyle(
                showsRing: true,
                outerLineWidth: emphasized ? 4.0 : 3.5,
                outerOpacity: 0.85,
                innerLineWidth: emphasized ? 2.25 : 1.75,
                innerOpacity: isCommitting ? 1.0 : (isSelected ? 0.96 : 0.85),
                outset: emphasized ? 4.0 : 3.0
            )
        }
        if reduceTransparency {
            return SelectionRingChromeStyle(
                showsRing: true,
                outerLineWidth: emphasized ? 3.0 : 2.5,
                outerOpacity: 0.72,
                innerLineWidth: emphasized ? 1.5 : 1.25,
                innerOpacity: isCommitting ? 0.96 : (isSelected ? 0.88 : 0.72),
                outset: emphasized ? 3.5 : 2.5
            )
        }
        return SelectionRingChromeStyle(
            showsRing: false,
            outerLineWidth: 0.0,
            outerOpacity: 0.0,
            innerLineWidth: 0.0,
            innerOpacity: 0.0,
            outset: 0.0
        )
    }

    /// High Contrast / Reduce Transparency chrome tokens for the running-app
    /// green indicator dot drawn beneath icons in `HoneycombLensCanvas`.
    internal struct RunningDotChromeStyle: Equatable, Sendable {
        let sizeScale: CGFloat
        let borderWidth: CGFloat
        let borderOpacity: Double
    }

    /// Resolves scale and dark perimeter border tokens for the ALL honeycomb
    /// running dot. Preserves exact standard sizing and zero border when
    /// `highContrast == false && reduceTransparency == false`, adds a crisp
    /// perimeter border when `reduceTransparency == true`, and adds a larger
    /// dot with a stronger dark border (matching `RadialSectorViews.StatusDot`)
    /// when `highContrast == true`.
    internal static func runningDotChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false
    ) -> RunningDotChromeStyle {
        if highContrast {
            return RunningDotChromeStyle(
                sizeScale: 1.25,
                borderWidth: 1.5,
                borderOpacity: 0.88
            )
        }
        if reduceTransparency {
            return RunningDotChromeStyle(
                sizeScale: 1.0,
                borderWidth: 1.0,
                borderOpacity: 0.72
            )
        }
        return RunningDotChromeStyle(
            sizeScale: 1.0,
            borderWidth: 0.0,
            borderOpacity: 0.0
        )
    }

    /// Scale multiplier applied to an icon in the ALL honeycomb canvas on
    /// hover or keyboard selection. Under macOS Reduce Motion this stays fixed
    /// at `1.0` so pointer hover and keyboard focus communicate via ambient
    /// halo and micro-label without an abrupt 12%/5% zoom pop.
    internal static func iconLiftScale(
        isHovered: Bool,
        isSelected: Bool,
        hoverStrength: CGFloat,
        reduceMotion: Bool
    ) -> CGFloat {
        guard !reduceMotion else { return 1.0 }
        if isHovered {
            let strength = hoverStrength.isFinite ? max(0, min(1, hoverStrength)) : 0
            return 1 + 0.12 * strength
        } else if isSelected {
            return 1.05
        } else {
            return 1.0
        }
    }

    /// Computes the rounded pill rect and strictly-contained text rect for an
    /// inline Canvas micro-label centered at `(center.x, labelY)`. Sanitizes
    /// non-finite and extreme finite inputs, rounds up measured CoreText sizes
    /// with `ceil` (clamped to `maxTextWidth`) to avoid fractional ULP shrink,
    /// clamps the pill inside `viewportSize` (respecting `topSafeInset`,
    /// `bottomSafeInset`, and `edgeMargin`) when provided, and centers
    /// `textRect` on the final `pillRect` so `pillRect.contains(textRect)`
    /// always holds.
    internal static func microLabelRects(
        textSize: CGSize,
        center: CGPoint,
        labelY: CGFloat,
        maxTextWidth: CGFloat = 136,
        viewportSize: CGSize? = nil,
        topSafeInset: CGFloat = 0,
        bottomSafeInset: CGFloat = 0,
        edgeMargin: CGFloat = 8
    ) -> (pillRect: CGRect, textRect: CGRect) {
        let safeMaxWidth: CGFloat = maxTextWidth.isFinite ? max(0, maxTextWidth) : 136
        let rawTextW: CGFloat = textSize.width.isFinite ? max(0, textSize.width) : 0
        let textW: CGFloat = min(ceil(rawTextW), safeMaxWidth)
        let rawTextH: CGFloat = textSize.height.isFinite ? max(0, textSize.height) : 0
        let textH: CGFloat = ceil(rawTextH)

        let rawPillW = textW + 14
        let pillW: CGFloat = rawPillW.isFinite ? rawPillW : 14
        let rawPillH = max(16, textH + 5)
        let pillH: CGFloat = rawPillH.isFinite ? rawPillH : 16

        let clampedTextW = min(textW, max(0, pillW - 14))
        let clampedTextH = min(textH, max(0, pillH - 5))

        let safeCenterX: CGFloat = center.x.isFinite ? center.x : 0
        let safeLabelY: CGFloat = labelY.isFinite ? labelY : 0

        let rawPillX = safeCenterX - pillW / 2
        let rawPillY = safeLabelY - pillH / 2
        let validCenterX: CGFloat = (rawPillX.isFinite && (rawPillX + pillW).isFinite) ? safeCenterX : 0
        let validLabelY: CGFloat = (rawPillY.isFinite && (rawPillY + pillH).isFinite) ? safeLabelY : 0

        var pillX = validCenterX - pillW / 2
        var pillY = validLabelY - pillH / 2

        if let viewportSize,
           viewportSize.width.isFinite, viewportSize.width > 0,
           viewportSize.height.isFinite, viewportSize.height > 0 {
            let safeMargin: CGFloat = edgeMargin.isFinite ? max(0, edgeMargin) : 8
            let safeTop: CGFloat = topSafeInset.isFinite ? max(0, topSafeInset) : 0
            let safeBottom: CGFloat = bottomSafeInset.isFinite ? max(0, bottomSafeInset) : 0

            let doubleMargin = 2 * safeMargin
            let requiredWidth = pillW + doubleMargin
            if requiredWidth.isFinite && viewportSize.width >= requiredWidth {
                let minX = safeMargin
                let maxX = max(minX, viewportSize.width - safeMargin - pillW)
                pillX = min(max(pillX, minX), maxX)
            } else {
                pillX = (viewportSize.width - pillW) / 2
            }

            let minY = min(safeTop + safeMargin, max(0, viewportSize.height - pillH))
            let rawMaxY = viewportSize.height - safeBottom - safeMargin - pillH
            let maxY = max(minY, min(viewportSize.height - pillH, rawMaxY))
            pillY = min(max(pillY, minY), maxY)
        }

        let safePillX = pillX.isFinite ? pillX : 0
        let safePillY = pillY.isFinite ? pillY : 0
        let pillRect = CGRect(
            x: safePillX,
            y: safePillY,
            width: pillW,
            height: pillH
        )
        let textX = pillRect.midX - clampedTextW / 2
        let textY = pillRect.midY - clampedTextH / 2
        let textRect = CGRect(
            x: textX.isFinite ? textX : safePillX,
            y: textY.isFinite ? textY : safePillY,
            width: clampedTextW,
            height: clampedTextH
        )
        return (pillRect, textRect)
    }

    /// Returns the normalized, lowercased set of pinned bundle ID keys for the
    /// active profile. Always returns `[]` when `slotSource == .runningDockApps`
    /// because pins are inactive in Running Dock Apps mode.
    internal static func normalizedPinnedBundleIDKeys(
        slotSource: ProfileSlotSource,
        pinnedBundleIDs: [String?],
        overflowPinnedBundleIDs: [String]
    ) -> Set<String> {
        guard slotSource == .usageAndPins else { return [] }
        var pinned = Set<String>()
        for raw in pinnedBundleIDs.compactMap({ $0 }) + overflowPinnedBundleIDs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                pinned.insert(trimmed.lowercased())
            }
        }
        return pinned
    }

    /// Formats the VoiceOver accessibility value for the selected icon on the
    /// ALL honeycomb canvas, combining the app name with localized Running and
    /// Pinned statuses via `HoneycombGridView.selectionAccessibilityValue`.
    internal static func canvasAccessibilityValue(
        appName: String,
        isRunning: Bool,
        isPinned: Bool
    ) -> String {
        let status = HoneycombGridView.selectionAccessibilityValue(
            isRunning: isRunning,
            isPinned: isPinned
        )
        return status.isEmpty ? appName : "\(appName), \(status)"
    }

    /// Formats the VoiceOver accessibility value for the selected icon on the
    /// ALL honeycomb canvas by checking `bundleID` case-insensitively against
    /// `activePinnedBundleIDKeys`.
    internal static func canvasAccessibilityValue(
        appName: String,
        bundleID: String,
        isRunning: Bool,
        activePinnedBundleIDKeys: Set<String>
    ) -> String {
        let trimmedID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPinned = !trimmedID.isEmpty && activePinnedBundleIDKeys.contains(trimmedID.lowercased())
        return canvasAccessibilityValue(
            appName: appName,
            isRunning: isRunning,
            isPinned: isPinned
        )
    }

    /// Returns `false` when the ALL honeycomb has zero filtered apps due to an
    /// active (non-whitespace) search query or running-only filter, so
    /// `HoneycombLensCanvas` (plus its full-screen drag gesture, secondary-click
    /// catcher, and VoiceOver node) is not mounted behind an empty-state overlay.
    internal static func shouldRenderLensCanvas(
        searchQuery: String,
        runningOnlyFilter: Bool,
        filteredCount: Int
    ) -> Bool {
        let hasActiveSearch = !GridState.trimmedSearchQuery(searchQuery).isEmpty
        return !(filteredCount == 0 && (hasActiveSearch || runningOnlyFilter))
    }

    /// Returns `true` when ALL Launchpad should present the "No matching apps"
    /// empty search state. Whitespace-only queries are treated as empty.
    internal static func shouldShowEmptySearchState(
        searchQuery: String,
        filteredCount: Int
    ) -> Bool {
        !GridState.trimmedSearchQuery(searchQuery).isEmpty && filteredCount == 0
    }

    /// Returns `true` when ALL Launchpad lens interactions (drag, tap-to-launch,
    /// context menu, VoiceOver activation, and empty-search actions) may be
    /// processed. Blocks trailing events during dismiss/leave fades
    /// (`active == false`) and while a launch commit is already in flight
    /// (`committingBundleID != nil`).
    internal static func canHandleInteraction(
        active: Bool,
        committingBundleID: String?
    ) -> Bool {
        active && committingBundleID == nil
    }

    @MainActor
    internal static func handleDragChanged(
        to location: CGPoint,
        gridState: GridState,
        active: Bool
    ) {
        guard canHandleInteraction(active: active, committingBundleID: gridState.committingBundleID) else {
            return
        }
        gridState.lens.drag(to: location)
    }

    @MainActor
    internal static func handleDragEnded(
        at location: CGPoint,
        viewSize: CGSize,
        topSafeInset: CGFloat,
        gridState: GridState,
        active: Bool,
        onCommit: () -> Void
    ) {
        guard canHandleInteraction(active: active, committingBundleID: gridState.committingBundleID) else {
            gridState.lens.cancelDrag()
            return
        }
        guard gridState.lens.endDrag() else { return }
        guard gridState.isLensSyncedWithFilteredApps,
              let hitID = gridState.lens.hitTest(
                  viewPoint: location,
                  viewSize: viewSize,
                  topSafeInset: topSafeInset
              ),
              gridState.isFilteredApp(hitID)
        else { return }
        handleLaunch(hitID, gridState: gridState, active: active, onCommit: onCommit)
    }

    @MainActor
    internal static func handleContextMenu(
        at viewPoint: CGPoint,
        screenPoint: CGPoint,
        viewSize: CGSize,
        topSafeInset: CGFloat,
        gridState: GridState,
        active: Bool
    ) {
        guard canHandleInteraction(active: active, committingBundleID: gridState.committingBundleID),
              !gridState.isContextMenuOpen,
              gridState.isLensSyncedWithFilteredApps,
              let hitID = gridState.lens.hitTest(viewPoint: viewPoint, viewSize: viewSize, topSafeInset: topSafeInset),
              gridState.isFilteredApp(hitID),
              let app = gridState.app(forBundleID: hitID)
        else { return }
        gridState.selectedBundleID = hitID
        gridState.onContextMenuRequest?(app, screenPoint)
    }

    @MainActor
    internal static func handleLaunch(
        _ bundleID: String,
        gridState: GridState,
        active: Bool,
        onCommit: () -> Void
    ) {
        guard canHandleInteraction(active: active, committingBundleID: gridState.committingBundleID),
              gridState.isFilteredApp(bundleID)
        else {
            return
        }
        gridState.lens.stop()
        gridState.selectedBundleID = bundleID
        onCommit()
    }

    @MainActor
    internal static func handleAccessibilityActivate(
        gridState: GridState,
        active: Bool,
        onCommit: () -> Void
    ) {
        guard canHandleInteraction(active: active, committingBundleID: gridState.committingBundleID) else {
            return
        }
        onCommit()
    }

    private var isHighContrast: Bool {
        prefs.highContrastWheel || colorSchemeContrast == .increased
    }

    private var activePinnedBundleIDs: Set<String> {
        Self.normalizedPinnedBundleIDKeys(
            slotSource: prefs.slotSource,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            overflowPinnedBundleIDs: prefs.overflowPinnedBundleIDs
        )
    }

    init(
        gridState: GridState,
        active: Bool,
        topSafeInset: CGFloat,
        reduceTransparencyOverride: Bool? = nil,
        isControlSummonModifierHeld: (() -> Bool)? = nil,
        onCommit: @escaping () -> Void
    ) {
        self.gridState = gridState
        self.active = active
        self.topSafeInset = topSafeInset
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.isControlSummonModifierHeld = isControlSummonModifierHeld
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
            let isEmptySearch = Self.shouldShowEmptySearchState(
                searchQuery: gridState.searchQuery,
                filteredCount: gridState.filteredApps.count
            )
            let shouldRenderCanvas = Self.shouldRenderLensCanvas(
                searchQuery: gridState.searchQuery,
                runningOnlyFilter: gridState.runningOnlyFilter,
                filteredCount: gridState.filteredApps.count
            )
            let tickActive = active || gridState.committingBundleID != nil
            let canInteract = Self.canHandleInteraction(
                active: active,
                committingBundleID: gridState.committingBundleID
            )

            ZStack {
                if isEmptySearch {
                    emptySearchView
                } else if shouldRenderCanvas {
                    HoneycombLensCanvas(
                        gridState: gridState,
                        selection: gridState.selection,
                        lens: gridState.lens,
                        metrics: lensMetrics,
                        topSafeInset: topSafeInset,
                        active: active,
                        tickActive: tickActive,
                        reduceMotion: reduceMotion,
                        highContrast: isHighContrast,
                        reduceTransparency: reduceTransparency,
                        activePinnedBundleIDs: activePinnedBundleIDs,
                        onCommit: onCommit
                    )
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(viewSize: size))
                    .overlay(
                        SecondaryClickCatcher(
                            isControlSummonModifierHeld: isControlSummonModifierHeld
                        ) { viewPoint, screenPoint in
                            requestContextMenu(at: viewPoint, screenPoint: screenPoint, viewSize: size)
                        }
                    )
                }
            }
            .allowsHitTesting(canInteract)
            .frame(width: size.width, height: size.height)
            .onAppear {
                syncModel(lensMetrics, animated: false)
                if active { gridState.lens.startEntryBloom(reduceMotion: reduceMotion) }
            }
            .onDisappear {
                gridState.lens.cancelDrag()
            }
            .compatOnChange(of: isDragGestureActive) { isActive in
                if !isActive {
                    gridState.lens.cancelDrag()
                }
            }
            .compatOnChange(of: active) { visible in
                guard visible else {
                    gridState.lens.cancelDrag()
                    return
                }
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
            reduceTransparency: reduceTransparency,
            isDark: colorScheme == .dark
        )
        let actionButtons = HStack(spacing: 8) {
            emptyStateActionButton(
                title: "Clear search",
                shortcut: "⌘⌫",
                style: style,
                highContrast: highContrast
            ) {
                guard Self.canHandleInteraction(
                    active: active,
                    committingBundleID: gridState.committingBundleID
                ) else { return }
                gridState.clearSearch()
            }

            if gridState.runningOnlyFilter {
                emptyStateActionButton(
                    title: "All applications",
                    shortcut: "⌘L",
                    style: style,
                    highContrast: highContrast
                ) {
                    guard Self.canHandleInteraction(
                        active: active,
                        committingBundleID: gridState.committingBundleID
                    ) else { return }
                    gridState.toggleRunningOnlyFilter()
                    LiveCurationFeedback.selectionTick()
                }
            }
        }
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

            Group {
                if style.usesTranslucentMaterial {
                    actionButtons.compatGlassEffectContainer(spacing: 8)
                } else {
                    actionButtons
                }
            }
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
            .modifier(EmptyStateCapsuleSurfaceModifier(style: style, highContrast: highContrast))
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

    private struct EmptyStateCapsuleSurfaceModifier: ViewModifier {
        let style: EmptyStateChromeStyle
        let highContrast: Bool

        func body(content: Content) -> some View {
            let shape = Capsule(style: .continuous)
            if !style.usesTranslucentMaterial {
                content
                    .background(
                        shape
                            .fill(Color(.sRGB, red: 0.11, green: 0.12, blue: 0.15, opacity: style.actionOpaqueBackingOpacity))
                            .allowsHitTesting(false)
                    )
            } else if #available(macOS 26.0, *) {
                // Apply `.glassEffect` directly to `content` so macOS 26's
                // `GlassEffectContainer` keeps button text crisp on top of
                // the glass instead of frosting over it.
                content
                    .background {
                        if style.actionGlassBackingOpacity > 0 {
                            shape
                                .fill(Color.black.opacity(style.actionGlassBackingOpacity))
                                .allowsHitTesting(false)
                        }
                    }
                    .glassEffect(.regular.interactive(true), in: shape)
            } else if highContrast {
                content
                    .background {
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
                    }
            } else {
                content
                    .background(shape.fill(Color.white.opacity(style.actionFallbackBackingOpacity)))
            }
        }
    }

    private func syncModel(_ metrics: HoneycombLensGeometry.Metrics, animated: Bool) {
        PerfSignpost.measure("lensSync") {
            gridState.lens.sync(ids: gridState.filteredApps.map(\.bundleID), metrics: metrics, animated: animated)
        }
    }

    private func dragGesture(viewSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isDragGestureActive) { _, state, _ in
                if !state {
                    state = true
                }
            }
            .onChanged { value in
                Self.handleDragChanged(
                    to: value.location,
                    gridState: gridState,
                    active: active
                )
            }
            .onEnded { value in
                Self.handleDragEnded(
                    at: value.location,
                    viewSize: viewSize,
                    topSafeInset: topSafeInset,
                    gridState: gridState,
                    active: active,
                    onCommit: onCommit
                )
            }
    }

    /// Secondary click over an icon: resolve the app under the click and
    /// hand it to `onContextMenuRequest`. Leaves the lens in motion so a
    /// right-click never stops an inertial pan.
    private func requestContextMenu(at viewPoint: CGPoint, screenPoint: CGPoint, viewSize: CGSize) {
        Self.handleContextMenu(
            at: viewPoint,
            screenPoint: screenPoint,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: active
        )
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
    let active: Bool
    let tickActive: Bool
    let reduceMotion: Bool
    let highContrast: Bool
    let reduceTransparency: Bool
    let activePinnedBundleIDs: Set<String>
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

    /// Deferred inline micro-label captured during Pass 1 (`drawIconPass`) so
    /// Pass 2 (`drawMicroLabelPass`) paints every label strictly above every
    /// icon without repeating layout projection.
    private struct PendingMicroLabel {
        let appName: String
        let drawCenter: CGPoint
        let drawSide: CGFloat
        let dotAlpha: Double
        let dotSize: CGFloat
        let finalAlpha: Double
        let labelAlpha: Double
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !tickActive || !lens.needsDisplayTick)) { timeline in
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasSize in
                // Touch low-frequency triggers so SwiftUI invalidates Canvas
                // on direct input, async icon/color completion, or selection changes.
                _ = lens.inputRevision
                _ = lens.zoomBadgePercent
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
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .compatOnChange(of: selection.hoveredBundleID) { _ in
            lens.notifyHoverChanged()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NSLocalizedString("All applications", comment: "")))
        .accessibilityValue(accessibilityValueText)
        .accessibilityAction {
            HoneycombLensView.handleAccessibilityActivate(
                gridState: gridState,
                active: active,
                onCommit: onCommit
            )
        }
    }

    private var accessibilityValueText: Text {
        guard let selectedID = selection.selectedBundleID,
              let selected = gridState.app(forBundleID: selectedID)
        else { return Text(verbatim: "") }
        let isRunning = gridState.isRunning(selected)
        return Text(
            verbatim: HoneycombLensView.canvasAccessibilityValue(
                appName: selected.name,
                bundleID: selected.bundleID,
                isRunning: isRunning,
                activePinnedBundleIDKeys: activePinnedBundleIDs
            )
        )
    }

    // MARK: - Two-pass Metal Canvas drawing (all icons, then all micro-labels)

    private func drawHoneycomb(
        in context: inout GraphicsContext,
        size: CGSize,
        metrics: HoneycombLensGeometry.Metrics
    ) {
        guard size.width > 0, size.height > 0 else { return }
        let snapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: gridState.filteredApps,
            lensIDs: lens.ids,
            displayCells: lens.displayCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: selection.selectedBundleID,
            metrics: metrics
        )
        guard !snapshot.items.isEmpty else { return }

        let effectiveHeight = max(1, size.height - topSafeInset)
        let centre = CGPoint(x: size.width / 2, y: topSafeInset + effectiveHeight / 2)
        let maxRadius = hypot(size.width / 2, effectiveHeight / 2)
        let zoom = lens.zoom
        let at = snapshot.cameraOverride ?? lens.at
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
        baseVisible.reserveCapacity(min(snapshot.items.count, 160))
        var elevatedVisible: [DrawItem] = []
        elevatedVisible.reserveCapacity(3)

        var hoveredCenter: CGPoint?
        var commitAnchor: CGPoint = centre

        PerfSignpost.measure("lensProject") {
            for (i, renderItem) in snapshot.items.enumerated() {
                let placement = HoneycombLensGeometry.place(
                    cell: renderItem.cell,
                    at: at,
                    viewSize: size,
                    metrics: metrics,
                    zoom: zoom,
                    centre: centre
                )
                guard placement.opacity > 0.015 else { continue }
                let app = renderItem.app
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
                    isRunning: gridState.isRunning(app),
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
        let showSearchLabels = gridState.hasActiveSearchQuery && totalVisibleCount <= 14

        var pendingBaseLabels: [PendingMicroLabel] = []
        if showSearchLabels {
            pendingBaseLabels.reserveCapacity(baseVisible.count)
        }
        var pendingElevatedLabels: [PendingMicroLabel] = []
        pendingElevatedLabels.reserveCapacity(elevatedVisible.count)

        // Pass 1: Draw all icons (base first, elevated on top) and defer micro-labels.
        for item in baseVisible {
            if let pending = drawIconPass(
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
            ) {
                pendingBaseLabels.append(pending)
            }
        }
        for item in elevatedVisible {
            if let pending = drawIconPass(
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
            ) {
                pendingElevatedLabels.append(pending)
            }
        }

        // Pass 2: Draw all deferred micro-labels above every icon (base first, elevated last).
        if !pendingBaseLabels.isEmpty || !pendingElevatedLabels.isEmpty {
            drawMicroLabelPass(
                baseLabels: pendingBaseLabels,
                elevatedLabels: pendingElevatedLabels,
                in: &context,
                canvasSize: size
            )
        }
    }

    private func drawIconPass(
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
    ) -> PendingMicroLabel? {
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

        let liftScale = HoneycombLensView.iconLiftScale(
            isHovered: item.isHovered,
            isSelected: item.isSelected,
            hoverStrength: hoverStrength,
            reduceMotion: reduceMotion
        )

        let finalAlpha = Double(item.placement.opacity * entry.opacity * commit.opacity)
        guard finalAlpha > 0.01 else { return nil }

        let drawSide = item.placement.size * entry.scale * commit.scale * liftScale
        let drawCenter = CGPoint(
            x: entry.center.x + repulsion.width + commit.offset.width,
            y: entry.center.y + repulsion.height + commit.offset.height
        )
        let active = item.isHovered || item.isSelected || item.isCommitting

        // 1. Identity-color ambient glow behind active icon ("lit from within")
        if active && HoneycombLensView.showsIconAmbientGlow(reduceTransparency: reduceTransparency) {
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

        // 3b. High Contrast / Reduce Transparency focus/selection ring around active icon
        let ringStyle = HoneycombLensView.selectionRingChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency,
            isSelected: item.isSelected,
            isHovered: item.isHovered,
            isCommitting: item.isCommitting
        )
        if ringStyle.showsRing {
            let ringRect = iconRect.insetBy(dx: -ringStyle.outset, dy: -ringStyle.outset)
            let cornerRadius = min(ringRect.width, ringRect.height) * 0.24
            let ringPath = Path(roundedRect: ringRect, cornerRadius: cornerRadius, style: .continuous)
            var ringCtx = context
            let ringStrength = (item.isSelected || item.isCommitting) ? 1.0 : Double(hoverStrength)
            ringCtx.opacity = finalAlpha * ringStrength
            ringCtx.stroke(
                ringPath,
                with: .color(Color.black.opacity(ringStyle.outerOpacity)),
                lineWidth: ringStyle.outerLineWidth
            )
            ringCtx.stroke(
                ringPath,
                with: .color(Color.white.opacity(ringStyle.innerOpacity)),
                lineWidth: ringStyle.innerLineWidth
            )
        }

        // 4. Running status green dot
        let dotAlpha = item.isRunning ? Double(min(max((drawSide - 26) / 22, 0), 1)) : 0
        let dotStyle = HoneycombLensView.runningDotChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency
        )
        let dotSize = max(4, min(6, drawSide * 0.08)) * dotStyle.sizeScale
        if dotAlpha > 0.02 {
            let dotCenter = CGPoint(x: drawCenter.x, y: drawCenter.y + drawSide * 0.5 + dotSize * 0.85)
            let dotRect = CGRect(
                x: dotCenter.x - dotSize / 2,
                y: dotCenter.y - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
            var dotCtx = context
            dotCtx.opacity = finalAlpha * dotAlpha
            if HoneycombLensView.showsRunningDotGlow(reduceTransparency: reduceTransparency) {
                let glowR = dotSize * 1.4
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
            }
            dotCtx.fill(
                Path(ellipseIn: dotRect),
                with: .color(Self.runningDotGreen)
            )
            if dotStyle.borderWidth > 0 && dotStyle.borderOpacity > 0 {
                let borderRect = dotRect.insetBy(dx: -dotStyle.borderWidth / 2, dy: -dotStyle.borderWidth / 2)
                dotCtx.stroke(
                    Path(ellipseIn: borderRect),
                    with: .color(Color.black.opacity(dotStyle.borderOpacity)),
                    lineWidth: dotStyle.borderWidth
                )
            }
        }

        // 5. Defer inline micro-label on hover or narrowed search to Pass 2
        let labelAlpha: Double
        if item.isHovered && committingID == nil && drawSide >= 38 {
            labelAlpha = Double(hoverStrength)
        } else if showSearchLabels && committingID == nil && drawSide >= 40 {
            labelAlpha = 0.92
        } else {
            labelAlpha = 0
        }

        guard labelAlpha > 0.03 else { return nil }
        return PendingMicroLabel(
            appName: item.app.name,
            drawCenter: drawCenter,
            drawSide: drawSide,
            dotAlpha: dotAlpha,
            dotSize: dotSize,
            finalAlpha: finalAlpha,
            labelAlpha: labelAlpha
        )
    }

    private func drawMicroLabelPass(
        baseLabels: [PendingMicroLabel],
        elevatedLabels: [PendingMicroLabel],
        in context: inout GraphicsContext,
        canvasSize: CGSize
    ) {
        let style = HoneycombLensView.microLabelChromeStyle(
            highContrast: highContrast,
            reduceTransparency: reduceTransparency
        )
        let bottomSafeInset = HoneycombGridView.viewportBottomSafeInset(
            hasSelectionBadge: selection.selectedBundleID != nil,
            hasZoomBadge: lens.showZoomBadge
        )
        let pillFillColor = reduceTransparency
            ? Color(.sRGB, red: 0.08, green: 0.09, blue: 0.11, opacity: style.backingOpacity)
            : Color.black.opacity(style.backingOpacity)

        for label in baseLabels {
            drawMicroLabel(
                label,
                in: &context,
                canvasSize: canvasSize,
                style: style,
                bottomSafeInset: bottomSafeInset,
                pillFillColor: pillFillColor
            )
        }
        for label in elevatedLabels {
            drawMicroLabel(
                label,
                in: &context,
                canvasSize: canvasSize,
                style: style,
                bottomSafeInset: bottomSafeInset,
                pillFillColor: pillFillColor
            )
        }
    }

    private func drawMicroLabel(
        _ label: PendingMicroLabel,
        in context: inout GraphicsContext,
        canvasSize: CGSize,
        style: HoneycombLensView.MicroLabelChromeStyle,
        bottomSafeInset: CGFloat,
        pillFillColor: Color
    ) {
        let resolvedText = context.resolve(
            Text(label.appName)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.white.opacity(style.textOpacity))
        )
        let maxLabelTextWidth: CGFloat = 136
        let textSize = resolvedText.measure(in: CGSize(width: maxLabelTextWidth, height: 20))
        let labelY = label.drawCenter.y + label.drawSide * 0.5 + (label.dotAlpha > 0.02 ? label.dotSize * 2.2 + 11 : 13)
        let (pillRect, textRect) = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: label.drawCenter,
            labelY: labelY,
            maxTextWidth: maxLabelTextWidth,
            viewportSize: canvasSize,
            topSafeInset: topSafeInset,
            bottomSafeInset: bottomSafeInset
        )
        var labelCtx = context
        labelCtx.opacity = label.finalAlpha * label.labelAlpha
        labelCtx.fill(
            Path(roundedRect: pillRect, cornerRadius: pillRect.height / 2),
            with: .color(pillFillColor)
        )
        if style.borderWidth > 0 && style.borderOpacity > 0 {
            let strokeRect = pillRect.insetBy(dx: style.borderWidth / 2, dy: style.borderWidth / 2)
            labelCtx.stroke(
                Path(roundedRect: strokeRect, cornerRadius: strokeRect.height / 2),
                with: .color(Color.white.opacity(style.borderOpacity)),
                lineWidth: style.borderWidth
            )
        }
        labelCtx.draw(resolvedText, in: textRect)
    }
}

/// Transparent AppKit overlay that claims only secondary clicks (right
/// click, two-finger tap, ⌃-click) and lets every other event fall through
/// to the SwiftUI drag / hover / scroll handling underneath.
struct SecondaryClickCatcher: NSViewRepresentable {
    var isControlSummonModifierHeld: (() -> Bool)? = nil
    /// View point (top-left origin, y-down) and screen point (Cocoa, y-up).
    let onSecondaryClick: (CGPoint, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onSecondaryClick = onSecondaryClick
        view.isControlSummonModifierHeld = isControlSummonModifierHeld
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onSecondaryClick = onSecondaryClick
        nsView.isControlSummonModifierHeld = isControlSummonModifierHeld
    }

    final class CatcherView: NSView {
        var onSecondaryClick: ((CGPoint, CGPoint) -> Void)?
        var isControlSummonModifierHeld: (() -> Bool)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let ignoreControl = isControlSummonModifierHeld?() ?? false
            guard let event = NSApp.currentEvent,
                  Self.isSecondaryClick(event, ignoreControlClick: ignoreControl)
            else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            deliver(event)
        }

        override func mouseDown(with event: NSEvent) {
            // Only ⌃-click reaches here (see `hitTest`); re-check defensively.
            let ignoreControl = isControlSummonModifierHeld?() ?? false
            guard Self.isSecondaryClick(event, ignoreControlClick: ignoreControl) else {
                super.mouseDown(with: event)
                return
            }
            deliver(event)
        }

        private func deliver(_ event: NSEvent) {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let screenPoint = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            onSecondaryClick?(viewPoint, screenPoint)
        }

        internal static func isSecondaryClick(
            type: NSEvent.EventType,
            modifierFlags: NSEvent.ModifierFlags,
            ignoreControlClick: Bool = false
        ) -> Bool {
            switch type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
                return true
            case .leftMouseDown:
                guard !ignoreControlClick else { return false }
                let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
                return modifiers.contains(.control) && modifiers.isDisjoint(with: [.command, .option, .shift])
            default:
                return false
            }
        }

        internal static func isSecondaryClick(
            _ event: NSEvent,
            ignoreControlClick: Bool = false
        ) -> Bool {
            isSecondaryClick(
                type: event.type,
                modifierFlags: event.modifierFlags,
                ignoreControlClick: ignoreControlClick
            )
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
