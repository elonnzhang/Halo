import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

/// Visual binding editor: a miniature Halo wheel rendered inside Settings
/// → Apps. Mirrors the live Halo's geometry (`SectorShape` + the same
/// `iconRadius` formula tied to the soft-edge mask) so the user is
/// editing exactly the layout they'll see when they summon Halo.
///
/// Interaction
/// - Tap an empty slot → opens `AppPickerSheet` to pin an app.
/// - Tap a pinned slot → opens a popover with Change / Clear / colour
///   controls anchored to that slot.
/// - Drag a pinned slot onto another slot → swap the two pins (or move
///   the source pin into an empty target, leaving the source empty).
struct BindingWheelView: View {
    @ObservedObject var prefs: AppPreferences
    let snapshot: WheelSlotSnapshot
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false

    @State private var editingTarget: WheelSlotID? = nil
    @State private var pickerTarget: WheelSlotID? = nil
    @State private var pendingPickerTask: Task<Void, Never>? = nil
    @State private var pendingPickerTarget: WheelSlotID? = nil
    @State private var draggedSlot: WheelSlotID? = nil
    @State private var hoverSlot: Int? = nil
    @State private var isPointerOutsideWheelDuringDrag = false
    @State private var cachedAppNames: [String: String] = [:]
    @State private var probedNameIDs: Set<String> = []
    @State private var cachedFallbackColors: [String: IdentityColor] = [:]
    @State private var probedFallbackColorIDs: Set<String> = []
    @State private var probedIconIDs: Set<String> = []
    @State private var iconCacheVersion: UInt64 = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.controlActiveState) private var controlActiveState

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var wheelChrome: BindingWheelChromePolicy.WheelChromeStyle {
        BindingWheelChromePolicy.wheelChrome(
            highContrast: isHighContrast,
            reduceTransparency: reduceTransparency
        )
    }

    private var shouldPauseWheelInteractions: Bool {
        WheelDragDropPolicy.shouldClearDragOnLifecycleChange(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var shouldDismissTransientEditor: Bool {
        WheelDragDropPolicy.shouldDismissTransientEditorOnLifecycleChange(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var shouldWatchExternalDropRelease: Bool {
        WheelDragDropPolicy.shouldWatchExternalDropRelease(
            hasActiveDrag: draggedSlot != nil,
            isPointerOutsideWheel: isPointerOutsideWheelDuringDrag,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private struct MetadataCacheKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let pinnedBundleIDs: [String]
        let snapshotBundleIDs: [String]
        let overriddenPinnedBundleIDs: Set<String>
    }

    private struct ColdMetadataResult: Sendable {
        let names: [String: String]
        let localizedNamesForSharedCache: [String: String]
        let probedNameIDs: Set<String>
        let colors: [String: IdentityColor]
        let probedColorIDs: Set<String>
        let probedIconIDs: Set<String>
        let prefetchedAnyIcon: Bool
    }

    private var metadataCacheKey: MetadataCacheKey {
        let pinned = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
            prefs.pinnedBundleIDs.compactMap { $0 }
        )
        let snapshotIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
            snapshot.slots.compactMap { $0.app?.bundleID }
        )
        let overridden = Set(pinned.filter { prefs.identityOverride(for: $0) != nil })
        return MetadataCacheKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            pinnedBundleIDs: pinned,
            snapshotBundleIDs: snapshotIDs,
            overriddenPinnedBundleIDs: overridden
        )
    }

    // Geometry tuned for the centered dark preview stage inside Settings → Apps.
    private let diameter: CGFloat = 256
    private let hubDiameter: CGFloat = 72
    private let iconVisualSize: CGFloat = 34
    private let iconBoxSize: CGFloat = 48      // tappable area, larger than the icon glyph

    /// Visible outer rim (where the soft mask starts fading) divided by
    /// half the deadzone — same logic as `HaloUI.Geometry.iconRadius`.
    private var iconRadius: CGFloat {
        let visibleOuter = diameter / 2 * 0.84
        let hubOuter = hubDiameter / 2
        return (visibleOuter + hubOuter) / 2
    }

    private var resolvedSlots: [Int: WheelResolvedSlot] {
        Dictionary(uniqueKeysWithValues: snapshot.slots.map { ($0.index, $0) })
    }

    private func ringLayout(for slotCount: Int) -> RadialRingLayout {
        RadialGeometry.ringLayout(
            slotCount: slotCount,
            baseDiscDiameter: diameter,
            baseTotalDiameter: diameter + 60,
            deadzoneRadius: hubDiameter / 2,
            baseIconSize: iconVisualSize,
            baseIconRadius: iconRadius,
            visibleOuterFactor: 0.84,
            softEdgeStart: 0.84,
            baseGapDegrees: 1.0,
            maxDiscDiameter: diameter
        )
    }

    var body: some View {
        let liveSlots = resolvedSlots
        let displaySlotCount = prefs.slotSource == .runningDockApps
            ? max(1, liveSlots.count)
            : prefs.slotCount
        let editingSlotLiveBundleID = editingTarget.flatMap { liveSlots[$0.slot]?.app?.bundleID }
        let layout = ringLayout(for: displaySlotCount)
        ZStack {
            wheelBackground(layout: layout)
            sectors(liveSlots: liveSlots, layout: layout)
            slotButtons(liveSlots: liveSlots, layout: layout)
            centerHub
        }
        .frame(width: diameter + 28, height: diameter + 28)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.plainText], delegate: WheelContainerDropDelegate(
            canAcceptDrop: !shouldPauseWheelInteractions,
            draggedSlot: $draggedSlot,
            hoverSlot: $hoverSlot,
            isPointerOutsideWheelDuringDrag: $isPointerOutsideWheelDuringDrag
        ))
        .onContinuousHover { _ in
            // If a pin drag was cancelled via Esc or dropped outside the wheel,
            // AppKit never calls `performDrop`. Clear stale drag state as soon
            // as the pointer moves without the primary mouse button held.
            if draggedSlot != nil,
               WheelDragDropPolicy.shouldClearDragOnDropExit(
                   pressedMouseButtons: NSEvent.pressedMouseButtons
               ) {
                clearDragState()
            }
        }
        .task(id: shouldWatchExternalDropRelease) {
            guard shouldWatchExternalDropRelease else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, shouldWatchExternalDropRelease else { break }
                if WheelDragDropPolicy.shouldClearDragOnDropExit(
                    pressedMouseButtons: NSEvent.pressedMouseButtons
                ) {
                    clearDragState()
                    break
                }
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.05)
                : .spring(response: 0.28, dampingFraction: 0.88),
            value: displaySlotCount
        )
        // Reset edit state if the user changes slot count under us.
        .compatOnChange(of: prefs.slotCount) { _ in
            resetInteractionState()
        }
        // Reset edit state if the fill source switches between usage and open apps.
        .compatOnChange(of: prefs.slotSource) { _ in
            resetInteractionState()
        }
        // Profile switch wipes drag state so a half-finished drag from
        // the old profile doesn't carry into the new one.
        .compatOnChange(of: prefs.activeProfileID) { _ in
            resetInteractionState()
        }
        // Prune stale popover/sheet targets if the active profile is deleted
        // or its slot layout changes underneath an open editor/picker.
        .compatOnChange(of: prefs.profiles) { newProfiles in
            pruneTargetsForProfiles(newProfiles, liveSlots: liveSlots)
        }
        // Dismiss the slot editor if pin mutations, Spatial Memory Mode toggles,
        // or live slot changes (e.g. an open Dock app quitting) leave the edited
        // slot out of range, on another profile, or empty.
        .compatOnChange(of: prefs.pinnedBundleIDs) { newPins in
            dismissEditingIfSlotEmpty(
                pins: newPins,
                liveSlots: liveSlots,
                displaySlotCount: displaySlotCount
            )
        }
        .compatOnChange(of: prefs.spatialMemoryMode) { _ in
            dismissEditingIfSlotEmpty(
                pins: prefs.pinnedBundleIDs,
                liveSlots: liveSlots,
                displaySlotCount: displaySlotCount
            )
        }
        .compatOnChange(of: editingSlotLiveBundleID) { _ in
            dismissEditingIfSlotEmpty(
                pins: prefs.pinnedBundleIDs,
                liveSlots: liveSlots,
                displaySlotCount: displaySlotCount
            )
        }
        .compatOnChange(of: controlActiveState) { state in
            if state == .inactive {
                clearDragState()
            }
        }
        .compatOnChange(of: shouldPauseWheelInteractions) { shouldPause in
            if shouldPause {
                clearDragState()
            }
        }
        .compatOnChange(of: shouldDismissTransientEditor) { shouldDismiss in
            if shouldDismiss {
                cancelPendingPickerHandoff()
                editingTarget = nil
                dismissColorPanelIfVisible()
            }
        }
        .task(id: metadataCacheKey) {
            await refreshMetadataCaches(for: metadataCacheKey)
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                resetInteractionState()
                dismissColorPanelIfVisible()
                probedNameIDs = []
                probedIconIDs = []
                probedFallbackColorIDs = []
            }
        }
        .onDisappear {
            resetInteractionState()
        }
        .sheet(item: $pickerTarget) { item in
            AppPickerSheet { picked in
                guard SettingsModalPresentationPolicy.canFinishSheet(
                    isMatchingSheetActive: pickerTarget?.id == item.id,
                    hasFinished: false
                ) else { return }
                pickerTarget = nil
                guard let bid = picked,
                      let liveProfile = prefs.profiles.first(where: { $0.id == item.profileID }) else {
                    return
                }
                let liveSlotCount = max(4, min(12, liveProfile.slotCount))
                guard item.slot >= 0, item.slot < liveSlotCount else { return }
                prefs.setPinnedBundleID(bid, at: item.slot, for: item.profileID)
            }
        }
    }

    // MARK: Layers

    @ViewBuilder
    private func wheelBackground(layout: RadialRingLayout) -> some View {
        let chrome = wheelChrome
        ZStack {
            // Smoked obsidian glass disc tuned for the dark preview stage.
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.11), location: 0.0),
                            .init(color: Color.white.opacity(0.05), location: 0.55),
                            .init(color: Color.black.opacity(0.32), location: 1.0),
                        ],
                        center: UnitPoint(x: 0.44, y: 0.30),
                        startRadius: 8,
                        endRadius: diameter / 2
                    )
                )
                .background(
                    Circle().fill(
                        Color(red: 0.12, green: 0.135, blue: 0.165)
                            .opacity(chrome.discFillOpacity)
                    )
                )
            // Top-lit outer rim stroke + subtle specular arc.
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(chrome.outerRingStrokeOpacity),
                            Color.white.opacity(chrome.outerRingMidStrokeOpacity),
                            Color.white.opacity(chrome.outerRingBottomStrokeOpacity),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: chrome.outerRingStrokeWidth
                )
            if layout.isMultiRing {
                ForEach(0..<(layout.rings.count - 1), id: \.self) { i in
                    let dividerRadius = (layout.rings[i].outerRadius + layout.rings[i + 1].innerRadius) / 2
                    Circle()
                        .strokeBorder(
                            Color.white.opacity(chrome.ringDividerStrokeOpacity),
                            lineWidth: chrome.ringDividerStrokeWidth
                        )
                        .frame(width: dividerRadius * 2, height: dividerRadius * 2)
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.42), radius: 18, x: 0, y: 8)
    }

    private func sectors(liveSlots: [Int: WheelResolvedSlot], layout: RadialRingLayout) -> some View {
        let chrome = wheelChrome
        return ForEach(0..<layout.slotCount, id: \.self) { slot in
            if layout.isMultiRing, let ring = layout.ring(forSlot: slot) {
                let localIndex = slot - ring.startIndex
                let shape = AnnularSectorShape(
                    index: localIndex,
                    sectorCount: ring.count,
                    innerRadius: ring.innerRadius,
                    outerRadius: ring.outerRadius,
                    gapDegrees: ring.gapDegrees
                )
                shape
                    .fill(sectorFill(for: slot, resolved: liveSlots[slot]))
                    .overlay(
                        shape.stroke(
                            Color.white.opacity(chrome.spokeStrokeOpacity),
                            lineWidth: chrome.spokeStrokeWidth
                        )
                    )
                    .frame(width: diameter, height: diameter)
                    .allowsHitTesting(false)
            } else {
                let gap = layout.slotCount > 1 ? 1.0 : 0.0
                SectorShape(
                    index: slot,
                    sectorCount: layout.slotCount,
                    gapDegrees: gap
                )
                .fill(sectorFill(for: slot, resolved: liveSlots[slot]))
                .overlay(
                    SectorShape(index: slot, sectorCount: layout.slotCount, gapDegrees: gap)
                        .stroke(
                            Color.white.opacity(chrome.spokeStrokeOpacity),
                            lineWidth: chrome.spokeStrokeWidth
                        )
                )
                .frame(width: diameter, height: diameter)
                .allowsHitTesting(false)
            }
        }
    }

    private func slotButtons(liveSlots: [Int: WheelResolvedSlot], layout: RadialRingLayout) -> some View {
        ForEach(0..<layout.slotCount, id: \.self) { slot in
            let ring = layout.ring(forSlot: slot)
            let visualSize = ring?.iconSize ?? iconVisualSize
            let boxSize = layout.isMultiRing ? min(iconBoxSize, visualSize + 8) : iconBoxSize
            slotButton(
                slot: slot,
                resolved: liveSlots[slot],
                visualSize: visualSize,
                boxSize: boxSize,
                showAutoBadge: !layout.isMultiRing
            )
            .offset(slotOffset(slot: slot, layout: layout))
        }
    }

    @ViewBuilder
    private var centerHub: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.14, green: 0.155, blue: 0.185),
                            Color(red: 0.09, green: 0.10, blue: 0.125),
                        ],
                        center: UnitPoint(x: 0.5, y: 0.35),
                        startRadius: 2,
                        endRadius: hubDiameter / 2
                    )
                )
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: isHighContrast
                            ? [Color.white.opacity(0.58), Color.white.opacity(0.32)]
                            : [Color.white.opacity(0.26), Color.white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: isHighContrast ? 1.25 : 0.9
                )
            Circle()
                .strokeBorder(
                    Color.white.opacity(isHighContrast ? 0.28 : 0.10),
                    lineWidth: isHighContrast ? 1.0 : 0.75
                )
                .padding(11)
        }
        .frame(width: hubDiameter, height: hubDiameter)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .allowsHitTesting(false)
    }

    // MARK: Slot button

    @ViewBuilder
    private func slotButton(
        slot: Int,
        resolved: WheelResolvedSlot?,
        visualSize: CGFloat,
        boxSize: CGFloat,
        showAutoBadge: Bool
    ) -> some View {
        let activeProfileID = prefs.activeProfileID
        let canPin = slot < prefs.slotCount
        let pinnedID = canPin ? (prefs.pinnedBundleIDs[safe: slot] ?? nil) : nil
        let isPinned = pinnedID != nil
        let canReorder = canPin && isPinned && prefs.slotCount > 1
        let autoApp = isPinned ? nil : resolved?.app
        let effectiveBundleID = pinnedID ?? autoApp?.bundleID
        let isDragSource = draggedSlot == WheelSlotID(slot: slot, profileID: activeProfileID)
        let isDropTarget = canPin
            && hoverSlot == slot
            && draggedSlot?.profileID == activeProfileID
            && draggedSlot?.slot != slot

        let resolvedColor: Color? = resolved.flatMap {
            $0.hasChromaticColor ? $0.identityColor.swiftUIColor : nil
        }

        let popoverDisplayName: String = {
            if let id = pinnedID {
                return resolvedPinnedAppName(bundleID: id, resolved: resolved)
            }
            if let autoApp { return resolvedDisplayName(for: autoApp) }
            return NSLocalizedString("Auto", comment: "")
        }()

        Button {
            cancelPendingPickerHandoff()
            clearDragState()
            let nextTarget = WheelSlotID(slot: slot, profileID: prefs.activeProfileID)
            if isPinned || autoApp != nil {
                guard SettingsModalPresentationPolicy.canPresentLocalModal(
                    hasLocalModal: pickerTarget != nil,
                    canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                ) else { return }
                if editingTarget != nextTarget {
                    dismissColorPanelIfVisible()
                }
                editingTarget = nextTarget
            } else if canPin {
                openPicker(for: nextTarget)
            }
        } label: {
            slotIcon(
                bundleID: effectiveBundleID,
                isPinned: isPinned,
                visualSize: visualSize,
                showAutoBadge: showAutoBadge
            )
            .frame(width: boxSize, height: boxSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDragSource ? 0.40 : 1.0)
        .overlay(dropTargetOverlay(isHighlighted: isDropTarget))
        .popover(isPresented: editingBinding(for: slot), arrowEdge: .top) {
            let targetProfileID = editingTarget?.profileID ?? prefs.activeProfileID
            SlotEditorPopover(
                slot: slot,
                profileID: targetProfileID,
                autoApp: autoApp,
                displayName: popoverDisplayName,
                resolvedColor: resolvedColor,
                canPin: canPin,
                iconCacheVersion: iconCacheVersion,
                prefs: prefs,
                onChangeApp: {
                    openPicker(for: WheelSlotID(slot: slot, profileID: targetProfileID))
                },
                onClose: {
                    editingTarget = nil
                    dismissColorPanelIfVisible()
                }
            )
        }
        .help(helpText(slot: slot, pinnedID: pinnedID, autoApp: autoApp, resolved: resolved, canPin: canPin))
        .accessibilityLabel(Text(verbatim: slotAccessibilityLabel(
            slot: slot,
            pinnedID: pinnedID,
            autoApp: autoApp,
            resolved: resolved
        )))
        .accessibilityHint(Text(verbatim: slotAccessibilityHint(
            isPinned: isPinned,
            autoApp: autoApp,
            canPin: canPin
        )))
        .modifier(SlotReorderAccessibilityActions(
            slot: slot,
            profileID: activeProfileID,
            slotCount: prefs.slotCount,
            enabled: canReorder,
            prefs: prefs
        ))
        // Only pinned slots can be drag sources — dragging an empty
        // slot would surprise users by clearing an unrelated pin via
        // the swap semantic.
        .modifier(SlotDragSource(
            slot: slot,
            profileID: activeProfileID,
            enabled: isPinned && canPin,
            canStartDrag: !shouldPauseWheelInteractions,
            draggedSlot: $draggedSlot,
            hoverSlot: $hoverSlot,
            isPointerOutsideWheelDuringDrag: $isPointerOutsideWheelDuringDrag
        ))
        .onDrop(of: [UTType.plainText], delegate: SlotDropDelegate(
            targetSlot: slot,
            targetProfileID: activeProfileID,
            enabled: canPin,
            canAcceptDrop: !shouldPauseWheelInteractions,
            prefs: prefs,
            draggedSlot: $draggedSlot,
            hoverSlot: $hoverSlot,
            isPointerOutsideWheelDuringDrag: $isPointerOutsideWheelDuringDrag
        ))
    }

    /// 2pt accent stroke around the drop-target slot during a drag.
    /// Inset enough to read clearly without clipping the icon glyph.
    @ViewBuilder
    private func dropTargetOverlay(isHighlighted: Bool) -> some View {
        if isHighlighted {
            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .padding(2)
        }
    }

    @ViewBuilder
    private func slotIcon(
        bundleID: String?,
        isPinned: Bool,
        visualSize: CGFloat,
        showAutoBadge: Bool
    ) -> some View {
        let corner = max(5, round(visualSize * 0.24))
        if let id = bundleID {
            let _ = iconCacheVersion
            let cachedIcon = AppIconResolver.cachedIcon(for: id)
            ZStack {
                if let icon = cachedIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: visualSize, height: visualSize)
                        .opacity(isPinned ? 1.0 : 0.84)
                        .accessibilityHidden(true)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                        Image(systemName: "app.fill")
                            .font(.system(size: max(12, round(visualSize * 0.44)), weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                    .frame(width: visualSize, height: visualSize)
                    .opacity(isPinned ? 1.0 : 0.84)
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                if !isPinned {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(isHighContrast ? 0.62 : 0.32),
                            style: StrokeStyle(lineWidth: isHighContrast ? 1.25 : 0.9, dash: [3, 2.5])
                        )
                        .padding(-1.5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: visualSize < 26 ? 6.5 : 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(visualSize < 26 ? 2 : 3)
                        .background(Circle().fill(Color.accentColor))
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .offset(x: 3, y: -3)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if !isPinned && showAutoBadge {
                    let chrome = wheelChrome
                    Text(prefs.slotSource == .runningDockApps ? "Open" : "Auto")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(isHighContrast ? 1.0 : 0.92))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .circular)
                                .fill(Color.black.opacity(chrome.badgeFillOpacity))
                        )
                        .overlay(
                            Capsule(style: .circular)
                                .strokeBorder(
                                    Color.white.opacity(chrome.badgeBorderOpacity),
                                    lineWidth: chrome.badgeBorderWidth
                                )
                        )
                        .offset(y: 6)
                        .accessibilityHidden(true)
                }
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(isHighContrast ? 0.58 : 0.26),
                        style: StrokeStyle(lineWidth: isHighContrast ? 1.4 : 1, dash: [3, 3])
                    )
                Image(systemName: "plus")
                    .font(.system(size: max(10, round(visualSize * 0.36)), weight: .medium))
                    .foregroundStyle(Color.white.opacity(isHighContrast ? 0.85 : 0.55))
                    .accessibilityHidden(true)
            }
            .frame(width: visualSize, height: visualSize)
        }
    }

    // MARK: Helpers

    private func sectorFill(for slot: Int, resolved: WheelResolvedSlot?) -> Color {
        if let resolved {
            if resolved.hasChromaticColor {
                return resolved.identityColor.swiftUIColor.opacity(resolved.isPinned ? 0.16 : 0.08)
            }
            return Color.white.opacity(resolved.isPinned ? 0.05 : 0.03)
        }
        guard let id = prefs.pinnedBundleIDs[safe: slot] ?? nil else {
            return Color.white.opacity(0.03)
        }
        if let override = prefs.identityOverride(for: id) {
            return override.swiftUIColor.opacity(0.16)
        }
        if let extracted = cachedFallbackColors[id] {
            return extracted.swiftUIColor.opacity(0.16)
        }
        return Color.white.opacity(0.05)
    }

    private func refreshMetadataCaches(for currentKey: MetadataCacheKey) async {
        guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: currentKey.isWindowOpen,
            isMiniaturized: currentKey.isWindowMiniaturized,
            isSystemSuspended: currentKey.isSystemSuspended
        ) else { return }
        let pinnedBundleIDs = Set(
            SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
                prefs.pinnedBundleIDs.compactMap { $0 }
            )
        )
        var rawBundleIDs = Array(pinnedBundleIDs)
        var snapshotBundleIDs: Set<String> = []
        var snapshotNames: [String: String] = [:]
        var snapshotColors: [String: IdentityColor] = [:]

        for slot in snapshot.slots {
            guard let app = slot.app else { continue }
            let trimmedID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else { continue }
            rawBundleIDs.append(trimmedID)
            snapshotBundleIDs.insert(trimmedID)
            if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: app.name,
                forBundleID: trimmedID
            ) {
                snapshotNames[trimmedID] = validName
            }
            if slot.hasChromaticColor, prefs.identityOverride(for: trimmedID) == nil {
                snapshotColors[trimmedID] = slot.identityColor
            }
        }

        let orderedBundleIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(rawBundleIDs)
        let bundleIDs = Set(orderedBundleIDs)

        var nextNames = cachedAppNames
        var nextProbedNameIDs = probedNameIDs
        SettingsAppMetadataPolicy.applyResolvedNames(
            snapshotNames,
            probedIDs: [],
            activeSet: bundleIDs,
            into: &nextNames,
            probedMissingIDs: &nextProbedNameIDs
        )

        let coldNameIDs = Set(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: orderedBundleIDs,
                snapshotNames: snapshotNames,
                cachedNames: nextNames,
                probedMissingIDs: nextProbedNameIDs
            )
        )

        var nextColors: [String: IdentityColor] = [:]
        nextColors.reserveCapacity(bundleIDs.count)
        let nextProbedColorIDs = probedFallbackColorIDs.intersection(bundleIDs)
        let nextProbedIconIDs = probedIconIDs.intersection(bundleIDs)

        var coldColorIDs: Set<String> = []
        var coldIconIDs: Set<String> = []

        for id in orderedBundleIDs {
            if let color = snapshotColors[id] ?? cachedFallbackColors[id] {
                nextColors[id] = color
            } else if pinnedBundleIDs.contains(id),
                      !snapshotBundleIDs.contains(id),
                      prefs.identityOverride(for: id) == nil,
                      !nextProbedColorIDs.contains(id) {
                coldColorIDs.insert(id)
            }

            if AppIconResolver.cachedIcon(for: id) == nil, !nextProbedIconIDs.contains(id) {
                coldIconIDs.insert(id)
            }
        }

        cachedAppNames = nextNames
        probedNameIDs = nextProbedNameIDs
        cachedFallbackColors = nextColors
        probedFallbackColorIDs = nextProbedColorIDs
        probedIconIDs = nextProbedIconIDs

        guard !coldNameIDs.isEmpty || !coldColorIDs.isEmpty || !coldIconIDs.isEmpty else { return }

        let targetNameIDs = coldNameIDs
        let targetColorIDs = coldColorIDs
        let targetIconIDs = coldIconIDs
        let workIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
            targetNameIDs.union(targetColorIDs).union(targetIconIDs)
        )

        let fetchTask = Task.detached(priority: .userInitiated) { () -> ColdMetadataResult in
            let extractor = DominantColorExtractor()
            var resolvedNames: [String: String] = [:]
            var localizedNamesForSharedCache: [String: String] = [:]
            var completedNameIDs: Set<String> = []
            var resolvedColors: [String: IdentityColor] = [:]
            var completedColorIDs: Set<String> = []
            var completedIconIDs: Set<String> = []
            var prefetchedAnyIcon = false

            for id in workIDs {
                guard !Task.isCancelled else { break }

                var resolvedURL: URL?
                var didResolveURL = false
                func appURL() -> URL? {
                    if !didResolveURL {
                        didResolveURL = true
                        resolvedURL = AppIconResolver.applicationURL(for: id)
                    }
                    return resolvedURL
                }

                if targetNameIDs.contains(id) {
                    if let url = appURL() {
                        let localized = AppIconResolver.localizedAppName(for: url)
                        if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                            candidate: localized,
                            forBundleID: id
                        ) {
                            resolvedNames[id] = validName
                            localizedNamesForSharedCache[id] = validName
                        }
                    }
                    completedNameIDs.insert(id)
                }

                if targetColorIDs.contains(id) {
                    guard !Task.isCancelled else { break }
                    let cg: CGImage?
                    if let cached = AppIconResolver.cachedCGIcon(for: id) {
                        cg = cached
                    } else if let url = appURL() {
                        cg = AppIconResolver.cgIcon(for: id, url: url)
                    } else {
                        cg = nil
                    }
                    if let cg, let extracted = extractor.extract(from: cg) {
                        resolvedColors[id] = extracted
                    }
                    completedColorIDs.insert(id)
                }

                if targetIconIDs.contains(id) {
                    guard !Task.isCancelled else { break }
                    if AppIconResolver.cachedIcon(for: id) == nil, let url = appURL() {
                        AppIconResolver.prefetchIcon(bundleID: id, url: url)
                    }
                    if AppIconResolver.cachedIcon(for: id) != nil {
                        prefetchedAnyIcon = true
                    }
                    completedIconIDs.insert(id)
                }
            }

            return ColdMetadataResult(
                names: resolvedNames,
                localizedNamesForSharedCache: localizedNamesForSharedCache,
                probedNameIDs: completedNameIDs,
                colors: resolvedColors,
                probedColorIDs: completedColorIDs,
                probedIconIDs: completedIconIDs,
                prefetchedAnyIcon: prefetchedAnyIcon
            )
        }

        let result = await withTaskCancellationHandler {
            await fetchTask.value
        } onCancel: {
            fetchTask.cancel()
        }

        guard !Task.isCancelled,
              currentKey == metadataCacheKey,
              SettingsWindowVisibilityPolicy.shouldRunWarmup(
                  isWindowOpen: isWindowOpen,
                  isMiniaturized: isWindowMiniaturized,
                  isSystemSuspended: isSystemSuspended
              ) else { return }
        SettingsAppMetadataPolicy.applyResolvedNames(
            result.names,
            probedIDs: result.probedNameIDs,
            activeSet: bundleIDs,
            into: &cachedAppNames,
            probedMissingIDs: &probedNameIDs
        )
        if !result.localizedNamesForSharedCache.isEmpty {
            (NSApp.delegate as? AppDelegate)?.seedNameCache(result.localizedNamesForSharedCache)
        }
        for (id, color) in result.colors {
            cachedFallbackColors[id] = color
        }
        probedFallbackColorIDs.formUnion(result.probedColorIDs)
        probedIconIDs.formUnion(result.probedIconIDs)
        if result.prefetchedAnyIcon {
            iconCacheVersion &+= 1
        }
    }

    private func slotOffset(slot: Int, layout: RadialRingLayout) -> CGSize {
        let p = layout.iconCenter(forSlot: slot)
        return CGSize(width: p.x, height: -p.y)
    }

    private func editingBinding(for slot: Int) -> Binding<Bool> {
        Binding(
            get: { editingTarget == WheelSlotID(slot: slot, profileID: prefs.activeProfileID) },
            set: { isOn in
                let expected = WheelSlotID(slot: slot, profileID: prefs.activeProfileID)
                if !isOn && editingTarget == expected {
                    editingTarget = nil
                    dismissColorPanelIfVisible()
                }
            }
        )
    }

    private func dismissColorPanelIfVisible() {
        if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
    }

    private func cancelPendingPickerHandoff() {
        pendingPickerTask?.cancel()
        pendingPickerTask = nil
        pendingPickerTarget = nil
    }

    private func canPinSlot(_ target: WheelSlotID) -> Bool {
        guard let activeProfile = prefs.profiles.first(where: { $0.id == prefs.activeProfileID }),
              activeProfile.id == target.profileID else {
            return false
        }
        let activeSlotCount = max(4, min(12, activeProfile.slotCount))
        return target.slot >= 0 && target.slot < activeSlotCount
    }

    private func openPicker(for target: WheelSlotID) {
        guard SettingsModalPresentationPolicy.canPresentSlotPicker(
            hasActivePicker: pickerTarget != nil || pendingPickerTarget != nil,
            canPinSlot: canPinSlot(target),
            canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
        ) else { return }
        dismissColorPanelIfVisible()
        cancelPendingPickerHandoff()
        if editingTarget != nil {
            editingTarget = nil
            pendingPickerTarget = target
            pendingPickerTask = Task { @MainActor in
                await Task.yield()
                guard !Task.isCancelled else { return }
                pendingPickerTask = nil
                pendingPickerTarget = nil
                guard SettingsModalPresentationPolicy.canCompletePopoverToSheetHandoff(
                    hasActiveEditing: editingTarget != nil,
                    hasActivePicker: pickerTarget != nil,
                    isSameProfile: prefs.activeProfileID == target.profileID,
                    isSlotInBounds: target.slot >= 0 && target.slot < prefs.slotCount,
                    canPinSlot: canPinSlot(target),
                    canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                ) else {
                    return
                }
                pickerTarget = target
            }
        } else {
            pickerTarget = target
        }
    }

    private func clearDragState() {
        draggedSlot = nil
        hoverSlot = nil
        isPointerOutsideWheelDuringDrag = false
    }

    private func resetInteractionState() {
        cancelPendingPickerHandoff()
        editingTarget = nil
        pickerTarget = nil
        clearDragState()
        dismissColorPanelIfVisible()
    }

    private func pruneTargetsForProfiles(
        _ newProfiles: [BindingProfile],
        liveSlots: [Int: WheelResolvedSlot]
    ) {
        guard let activeProfile = newProfiles.first(where: { $0.id == prefs.activeProfileID }) else {
            resetInteractionState()
            return
        }
        let activeSlotCount = max(4, min(12, activeProfile.slotCount))
        let displaySlotCount = activeProfile.slotSource == .runningDockApps
            ? max(1, liveSlots.count)
            : activeSlotCount

        if let target = editingTarget {
            let inBounds = target.profileID == activeProfile.id
                && target.slot >= 0
                && target.slot < displaySlotCount
            let pinnedID = (inBounds && target.slot < activeSlotCount)
                ? (activeProfile.pinnedBundleIDs[safe: target.slot] ?? nil)
                : nil
            let autoApp = (inBounds && pinnedID == nil) ? liveSlots[target.slot]?.app : nil
            if !inBounds || (pinnedID == nil && autoApp == nil) {
                editingTarget = nil
                dismissColorPanelIfVisible()
            }
        }

        if let target = pickerTarget {
            let valid = target.profileID == activeProfile.id
                && target.slot >= 0
                && target.slot < activeSlotCount
            if !valid {
                pickerTarget = nil
            }
        }

        if let pendingTarget = pendingPickerTarget {
            let valid = pendingTarget.profileID == activeProfile.id
                && pendingTarget.slot >= 0
                && pendingTarget.slot < activeSlotCount
            if !valid {
                cancelPendingPickerHandoff()
            }
        }

        if let dragged = draggedSlot,
           dragged.profileID != activeProfile.id || dragged.slot < 0 || dragged.slot >= activeSlotCount {
            clearDragState()
        }
    }

    private func dismissEditingIfSlotEmpty(
        pins: [String?],
        liveSlots: [Int: WheelResolvedSlot],
        displaySlotCount: Int
    ) {
        guard let target = editingTarget else { return }
        guard target.profileID == prefs.activeProfileID,
              target.slot >= 0,
              target.slot < displaySlotCount else {
            editingTarget = nil
            dismissColorPanelIfVisible()
            return
        }
        let pinnedID = target.slot < prefs.slotCount ? (pins[safe: target.slot] ?? nil) : nil
        let autoApp = pinnedID == nil ? liveSlots[target.slot]?.app : nil
        if pinnedID == nil && autoApp == nil {
            editingTarget = nil
            dismissColorPanelIfVisible()
        }
    }

    private func resolvedDisplayName(for app: AppRef) -> String {
        if let normalized = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: app.name,
            forBundleID: app.bundleID
        ) {
            return normalized
        }
        let normalizedID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: cachedAppNames[normalizedID],
            forBundleID: normalizedID
        ) ?? app.bundleID
    }

    private func resolvedPinnedAppName(bundleID: String, resolved: WheelResolvedSlot?) -> String {
        let normalizedID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let app = resolved?.app,
           app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedID,
           let normalized = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
               candidate: app.name,
               forBundleID: normalizedID
           ) {
            return normalized
        }
        return SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: cachedAppNames[normalizedID],
            forBundleID: normalizedID
        ) ?? bundleID
    }

    private func helpText(
        slot: Int,
        pinnedID: String?,
        autoApp: AppRef?,
        resolved: WheelResolvedSlot?,
        canPin: Bool
    ) -> String {
        if let id = pinnedID {
            let name = resolvedPinnedAppName(bundleID: id, resolved: resolved)
            return String(format: NSLocalizedString("%@ (Pinned) · drag to swap slots",
                                                    comment: "Slot tooltip when pinned"),
                          name)
        }
        if let autoApp {
            let autoName = resolvedDisplayName(for: autoApp)
            if !canPin {
                return "\(autoName) · \(NSLocalizedString("Open in Dock", comment: "Slot badge"))"
            }
            let key = prefs.slotSource == .runningDockApps
                ? "%@ (Open in Dock) · click to pin to this slot"
                : "%@ (Auto-filled) · click to pin to this slot"
            return String(format: NSLocalizedString(key,
                                                    comment: "Slot tooltip when auto-filled"),
                          autoName)
        }
        return NSLocalizedString("Empty · click to pin an app",
                                 comment: "Slot tooltip when empty")
    }

    private func slotAccessibilityLabel(
        slot: Int,
        pinnedID: String?,
        autoApp: AppRef?,
        resolved: WheelResolvedSlot?
    ) -> String {
        let slotNumber = slot + 1
        if let id = pinnedID {
            let name = resolvedPinnedAppName(bundleID: id, resolved: resolved)
            return String(
                format: NSLocalizedString("Slot %1$d, %2$@, %3$@", comment: "VoiceOver label for populated wheel slot"),
                slotNumber,
                name,
                NSLocalizedString("Pinned", comment: "Slot badge")
            )
        }
        if let autoApp {
            let state = NSLocalizedString(
                prefs.slotSource == .runningDockApps ? "Open in Dock" : "Auto-filled",
                comment: "Slot badge"
            )
            return String(
                format: NSLocalizedString("Slot %1$d, %2$@, %3$@", comment: "VoiceOver label for populated wheel slot"),
                slotNumber,
                resolvedDisplayName(for: autoApp),
                state
            )
        }
        return String(
            format: NSLocalizedString("Slot %1$d, %2$@", comment: "VoiceOver label for empty wheel slot"),
            slotNumber,
            NSLocalizedString("Empty", comment: "Empty slot status")
        )
    }

    private func slotAccessibilityHint(isPinned: Bool, autoApp: AppRef?, canPin: Bool) -> String {
        if isPinned {
            return NSLocalizedString(
                "Opens slot options to change app, colour, or position",
                comment: "VoiceOver hint for pinned wheel slot"
            )
        }
        if autoApp != nil {
            if canPin {
                return NSLocalizedString(
                    "Opens slot options to pin this app or change its colour",
                    comment: "VoiceOver hint for pinnable auto-filled wheel slot"
                )
            }
            return NSLocalizedString(
                "Opens slot options to change its identity colour",
                comment: "VoiceOver hint for dynamic open-in-Dock wheel slot"
            )
        }
        if canPin {
            return NSLocalizedString(
                "Choose an app to pin to this slot",
                comment: "VoiceOver hint for empty wheel slot"
            )
        }
        return ""
    }
}

/// Conditional VoiceOver rotor actions for nudging a pinned slot
/// counter-clockwise or clockwise without opening `SlotEditorPopover`.
private struct SlotReorderAccessibilityActions: ViewModifier {
    let slot: Int
    let profileID: UUID
    let slotCount: Int
    let enabled: Bool
    let prefs: AppPreferences

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: Text("Move slot counter-clockwise")) {
                    if let target = SlotCycle.adjacentSlot(
                        from: slot,
                        delta: -1,
                        slotCount: slotCount
                    ) {
                        prefs.swapPins(at: slot, and: target, for: profileID)
                    }
                }
                .accessibilityAction(named: Text("Move slot clockwise")) {
                    if let target = SlotCycle.adjacentSlot(
                        from: slot,
                        delta: 1,
                        slotCount: slotCount
                    ) {
                        prefs.swapPins(at: slot, and: target, for: profileID)
                    }
                }
        } else {
            content
        }
    }
}

/// Conditional `.onDrag` modifier. Only pinned slots may be drag
/// sources — applying `.onDrag` to an empty slot would let the user
/// initiate a swap with an empty payload, which under the swap semantic
/// would silently clear the destination's pin. Side-effecting set of
/// `draggedSlot` happens in the closure so the source pill dims as soon
/// as SwiftUI starts the drag.
private struct SlotDragSource: ViewModifier {
    let slot: Int
    let profileID: UUID
    let enabled: Bool
    let canStartDrag: Bool
    @Binding var draggedSlot: WheelSlotID?
    @Binding var hoverSlot: Int?
    @Binding var isPointerOutsideWheelDuringDrag: Bool

    private func clearDragState() {
        if draggedSlot != nil { draggedSlot = nil }
        if hoverSlot != nil { hoverSlot = nil }
        if isPointerOutsideWheelDuringDrag { isPointerOutsideWheelDuringDrag = false }
    }

    func body(content: Content) -> some View {
        if enabled {
            content.onDrag {
                guard canStartDrag else {
                    clearDragState()
                    return NSItemProvider()
                }
                isPointerOutsideWheelDuringDrag = false
                draggedSlot = WheelSlotID(slot: slot, profileID: profileID)
                return NSItemProvider(object: String(slot) as NSString)
            }
        } else {
            content
        }
    }
}

/// Drop delegate for one wheel slot. Source identity comes from the
/// view-local `draggedSlot` `@State` (set by `SlotDragSource`) — we
/// don't read the NSItemProvider payload because the binding is
/// always available within the same view tree and avoids the async
/// load-back dance. `performDrop` routes through
/// `AppPreferences.swapPins(at:and:for:)` so the originating profile is
/// mutated atomically even if an auto-switch occurs mid-drag.
private struct SlotDropDelegate: DropDelegate {
    let targetSlot: Int
    let targetProfileID: UUID
    let enabled: Bool
    let canAcceptDrop: Bool
    let prefs: AppPreferences
    @Binding var draggedSlot: WheelSlotID?
    @Binding var hoverSlot: Int?
    @Binding var isPointerOutsideWheelDuringDrag: Bool

    private func clearDragState() {
        if draggedSlot != nil { draggedSlot = nil }
        if hoverSlot != nil { hoverSlot = nil }
        if isPointerOutsideWheelDuringDrag { isPointerOutsideWheelDuringDrag = false }
    }

    func validateDrop(info: DropInfo) -> Bool {
        guard canAcceptDrop else {
            clearDragState()
            return false
        }
        return draggedSlot != nil
    }

    func dropEntered(info: DropInfo) {
        guard canAcceptDrop else {
            clearDragState()
            return
        }
        isPointerOutsideWheelDuringDrag = false
        guard enabled, let source = draggedSlot, source.profileID == targetProfileID else { return }
        hoverSlot = source.slot == targetSlot ? nil : targetSlot
    }

    func dropExited(info: DropInfo) {
        if hoverSlot == targetSlot { hoverSlot = nil }
        guard draggedSlot != nil else {
            isPointerOutsideWheelDuringDrag = false
            return
        }
        if !canAcceptDrop || WheelDragDropPolicy.shouldClearDragOnDropExit(
            pressedMouseButtons: NSEvent.pressedMouseButtons
        ) {
            clearDragState()
        } else {
            isPointerOutsideWheelDuringDrag = true
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard canAcceptDrop else {
            clearDragState()
            return DropProposal(operation: .forbidden)
        }
        guard let source = draggedSlot else {
            return DropProposal(operation: .forbidden)
        }
        isPointerOutsideWheelDuringDrag = false
        guard enabled, source.profileID == targetProfileID else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { clearDragState() }
        guard canAcceptDrop, enabled, let source = draggedSlot, source.profileID == targetProfileID else {
            return false
        }
        if source.slot != targetSlot {
            prefs.swapPins(at: source.slot, and: targetSlot, for: targetProfileID)
        }
        return true
    }
}

/// Fallback drop delegate on the wheel container so dropping a dragged pin on
/// the hub, gaps, or margin around slots resets `draggedSlot` and `hoverSlot`
/// cleanly instead of leaving the source slot permanently dimmed.
private struct WheelContainerDropDelegate: DropDelegate {
    let canAcceptDrop: Bool
    @Binding var draggedSlot: WheelSlotID?
    @Binding var hoverSlot: Int?
    @Binding var isPointerOutsideWheelDuringDrag: Bool

    private func clearDragState() {
        if draggedSlot != nil { draggedSlot = nil }
        if hoverSlot != nil { hoverSlot = nil }
        if isPointerOutsideWheelDuringDrag { isPointerOutsideWheelDuringDrag = false }
    }

    func validateDrop(info: DropInfo) -> Bool {
        guard canAcceptDrop else {
            clearDragState()
            return false
        }
        return draggedSlot != nil
    }

    func dropEntered(info: DropInfo) {
        guard canAcceptDrop else {
            clearDragState()
            return
        }
        isPointerOutsideWheelDuringDrag = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard canAcceptDrop else {
            clearDragState()
            return DropProposal(operation: .forbidden)
        }
        guard draggedSlot != nil else { return DropProposal(operation: .forbidden) }
        isPointerOutsideWheelDuringDrag = false
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        hoverSlot = nil
        guard draggedSlot != nil else {
            isPointerOutsideWheelDuringDrag = false
            return
        }
        if !canAcceptDrop || WheelDragDropPolicy.shouldClearDragOnDropExit(
            pressedMouseButtons: NSEvent.pressedMouseButtons
        ) {
            clearDragState()
        } else {
            isPointerOutsideWheelDuringDrag = true
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { clearDragState() }
        guard canAcceptDrop, draggedSlot != nil else { return false }
        return true
    }
}

/// Captures both the slot index and the profile active when the picker opened
/// so a background profile switch cannot redirect the pin to another profile.
private struct WheelSlotID: Identifiable, Equatable {
    let slot: Int
    let profileID: UUID
    var id: String { "\(profileID.uuidString)-\(slot)" }
}

// MARK: - Slot editor popover

private struct SlotEditorPopover: View {
    let slot: Int
    let profileID: UUID
    let autoApp: AppRef?
    let displayName: String
    let resolvedColor: Color?
    let canPin: Bool
    let iconCacheVersion: UInt64
    @ObservedObject var prefs: AppPreferences
    let onChangeApp: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private func badgeStyle(isPinned: Bool) -> BindingWheelChromePolicy.PopoverBadgeStyle {
        BindingWheelChromePolicy.popoverBadgeStyle(
            isPinned: isPinned,
            isDark: colorScheme == .dark,
            highContrast: isHighContrast,
            reduceTransparency: reduceTransparency
        )
    }

    @ViewBuilder
    private func popoverBadgeBackground(isPinned: Bool) -> some View {
        let style = badgeStyle(isPinned: isPinned)
        let shape = Capsule(style: .circular)
        let borderColor: Color = isPinned
            ? Color.accentColor
            : (colorScheme == .dark ? Color.white : Color.black)
        ZStack {
            if style.usesOpaqueBase {
                shape.fill(Color(white: style.opaqueBaseWhite).opacity(style.opaqueBaseOpacity))
                if style.tintOverlayOpacity > 0 {
                    shape.fill(Color.accentColor.opacity(style.tintOverlayOpacity))
                }
            } else {
                shape.fill(
                    isPinned
                        ? Color.accentColor.opacity(style.tintOverlayOpacity)
                        : SettingsLayout.controlFill
                )
            }
        }
        .overlay {
            if style.borderWidth > 0 {
                shape.strokeBorder(
                    borderColor.opacity(style.borderOpacity),
                    lineWidth: style.borderWidth
                )
            }
        }
    }

    private var targetProfile: BindingProfile? {
        prefs.profiles.first { $0.id == profileID }
    }

    private var slotCount: Int {
        guard let count = targetProfile?.slotCount else { return 0 }
        return max(4, min(12, count))
    }

    private var slotSource: ProfileSlotSource {
        targetProfile?.slotSource ?? .usageAndPins
    }

    private var effectiveCanPin: Bool {
        canPin && (targetProfile == nil || slot < slotCount)
    }

    private var pinnedBundleID: String? {
        guard effectiveCanPin, let profile = targetProfile else { return nil }
        return profile.pinnedBundleIDs[safe: slot] ?? nil
    }

    private var isPinned: Bool { pinnedBundleID != nil }

    private var canReorder: Bool {
        effectiveCanPin && isPinned && slotCount > 1
    }

    private var bundleID: String? {
        pinnedBundleID ?? autoApp?.bundleID
    }

    var body: some View {
        let _ = iconCacheVersion
        VStack(alignment: .leading, spacing: 14) {
            // Header — icon + name + pinned/auto slot badge
            HStack(spacing: 10) {
                if let id = bundleID, let icon = AppIconResolver.cachedIcon(for: id) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(slotLabel)
                            .font(HaloFont.micro)
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(isPinned
                             ? NSLocalizedString("Pinned", comment: "Slot badge")
                             : NSLocalizedString(
                                slotSource == .runningDockApps ? "Open in Dock" : "Auto-filled",
                                comment: "Slot badge"
                             ))
                            .font(HaloFont.microSemibold)
                            .foregroundStyle(isPinned ? Color.accentColor : (isHighContrast ? Color.primary : Color.secondary))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(popoverBadgeBackground(isPinned: isPinned))
                    }
                    Text(displayName)
                        .font(HaloFont.sectionTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }

            if !isPinned, autoApp != nil {
                Text(
                    !effectiveCanPin
                    ? "Dynamic ring slot synced from apps currently open in the Dock. You can customize its identity colour here."
                    : (slotSource == .runningDockApps
                        ? "Filled automatically from apps currently open in the Dock. Pin it to keep it locked in this direction."
                        : "Filled automatically from your recent usage. Pin it to keep it locked in this direction.")
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // Identity colour row
            HStack {
                Text("Identity colour")
                    .font(.callout)
                Spacer()
                ColorPicker("Identity colour", selection: swatchBinding, supportsOpacity: false)
                    .labelsHidden()
                    .disabled(targetProfile == nil || bundleID == nil)
                Button("Reset") {
                    if let id = bundleID {
                        prefs.setIdentityOverride(nil, for: id, in: profileID)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(targetProfile == nil || bundleID.flatMap { prefs.identityOverride(for: $0, in: profileID) } == nil)
            }

            if let id = bundleID {
                let actionCount = min(prefs.actions(forBundleID: id).count, HaloAction.maxCustomChipsPerApp)
                Divider()

                // Action Arc row
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Action Arc")
                            .font(.callout)
                        Text(verbatim: "\(actionCount)/\(HaloAction.maxCustomChipsPerApp)")
                            .font(HaloFont.monoCaption)
                            .foregroundStyle(isHighContrast ? Color.primary : Color.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(popoverBadgeBackground(isPinned: false))
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button("Configure…") {
                        onClose()
                        SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: id)
                    }
                    .compatGlassButtonStyle()
                    .controlSize(.small)
                }
            }

            if canReorder {
                Divider()

                // Position row
                HStack {
                    Text("Position")
                        .font(.callout)
                    Spacer()
                    HStack(spacing: 6) {
                        Button {
                            moveSlot(by: -1)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .compatGlassButtonStyle()
                        .controlSize(.small)
                        .help("Move slot counter-clockwise")
                        .accessibilityLabel(Text("Move slot counter-clockwise"))

                        Button {
                            moveSlot(by: 1)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .compatGlassButtonStyle()
                        .controlSize(.small)
                        .help("Move slot clockwise")
                        .accessibilityLabel(Text("Move slot clockwise"))
                    }
                    .compatGlassEffectContainer(spacing: 6)
                }
            }

            if effectiveCanPin {
                Divider()

                // Action row
                HStack {
                    if !isPinned, let autoID = autoApp?.bundleID {
                        Button {
                            prefs.setPinnedBundleID(autoID, at: slot, for: profileID)
                            onClose()
                        } label: {
                            Label("Pin to this slot", systemImage: "pin.fill")
                        }
                        .compatGlassProminentButtonStyle()
                        Spacer()
                        Button("Change…") { onChangeApp() }
                            .compatGlassButtonStyle()
                    } else if isPinned {
                        Button("Change…") { onChangeApp() }
                            .compatGlassButtonStyle()
                        Spacer()
                        Button("Clear pin", role: .destructive) {
                            prefs.setPinnedBundleID(nil, at: slot, for: profileID)
                            onClose()
                        }
                        .compatGlassButtonStyle()
                    } else {
                        Button("Change…") { onChangeApp() }
                            .compatGlassButtonStyle()
                        Spacer()
                    }
                }
                .disabled(targetProfile == nil)
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .padding(16)
        .frame(width: 296)
    }

    private var currentDisplayColor: Color {
        if let id = bundleID, let override = prefs.identityOverride(for: id, in: profileID) {
            return override.swiftUIColor
        }
        return resolvedColor ?? .gray
    }

    private var swatchBinding: Binding<Color> {
        Binding(
            get: { currentDisplayColor },
            set: { new in
                guard targetProfile != nil else { return }
                guard !Self.sameSRGBBytes(new, currentDisplayColor) else { return }
                if let id = bundleID,
                   let identity = IdentityColor.fromSwiftUI(new) {
                    prefs.setIdentityOverride(identity, for: id, in: profileID)
                }
            }
        )
    }

    private static func sameSRGBBytes(_ lhs: Color, _ rhs: Color) -> Bool {
        guard let a = NSColor(lhs).usingColorSpace(.sRGB),
              let b = NSColor(rhs).usingColorSpace(.sRGB) else { return false }
        let quantize: (CGFloat) -> Int = { Int((max(0, min(1, $0)) * 255).rounded()) }
        return quantize(a.redComponent) == quantize(b.redComponent)
            && quantize(a.greenComponent) == quantize(b.greenComponent)
            && quantize(a.blueComponent) == quantize(b.blueComponent)
    }

    private var slotLabel: String {
        String(format: NSLocalizedString("Slot %d", comment: "Slot index label in editor"), slot + 1)
    }

    private func moveSlot(by delta: Int) {
        guard slotCount > 1,
              let target = SlotCycle.adjacentSlot(
                  from: slot,
                  delta: delta,
                  slotCount: slotCount
              ) else { return }
        prefs.swapPins(at: slot, and: target, for: profileID)
        onClose()
    }
}

// MARK: - Small utility

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
