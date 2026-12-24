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

    @State private var editingSlot: Int? = nil
    @State private var pickerForSlot: Int? = nil
    @State private var draggedSlot: Int? = nil
    @State private var hoverSlot: Int? = nil
    @State private var runningAppsRevision = 0

    // Geometry tuned for the resizable Settings detail pane. Smaller than the
    // live Halo (which is 380 pt) so it doesn't dominate the panel, but
    // proportionally identical.
    private let diameter: CGFloat = 280
    private let hubDiameter: CGFloat = 78
    private let iconVisualSize: CGFloat = 38
    private let iconBoxSize: CGFloat = 52      // tappable area, larger than the icon glyph

    /// Cheap stateless extractor — same one AppDelegate uses for the live
    /// wheel. Lets the Settings preview show the same icon-derived identity
    /// colour the user will see when they summon Halo, not just overrides.
    private let extractor = DominantColorExtractor()

    /// Visible outer rim (where the soft mask starts fading) divided by
    /// half the deadzone — same logic as `HaloUI.Geometry.iconRadius`.
    private var iconRadius: CGFloat {
        let visibleOuter = diameter / 2 * 0.84
        let hubOuter = hubDiameter / 2
        return (visibleOuter + hubOuter) / 2
    }

    private var resolvedSlots: [Int: WheelResolvedSlot] {
        _ = runningAppsRevision
        let snapshot: WheelSlotSnapshot
        if let delegate = NSApp.delegate as? AppDelegate {
            snapshot = delegate.wheelSnapshot()
        } else {
            let records = UsageStore().allRecords()
            let runningBundleIDs = prefs.slotSource == .runningDockApps
                ? AppDelegate.orderedRunningDockBundleIDs()
                : []
            snapshot = WheelSlotResolver.resolve(
                slotCount: prefs.slotCount,
                frequencyProfile: prefs.frequencyProfile,
                pinnedBundleIDs: prefs.pinnedBundleIDs,
                usageRecords: records,
                identityOverride: { prefs.identityOverride(for: $0) },
                appRef: { bundleID in
                    let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                        .map { ($0.lastPathComponent as NSString).deletingPathExtension } ?? bundleID
                    return AppRef(bundleID: bundleID, name: name)
                },
                extractColor: { bundleID in
                    AppIconResolver.icon(for: bundleID).flatMap { extractor.extract(from: $0) }
                },
                slotSource: prefs.slotSource,
                runningBundleIDs: runningBundleIDs
            )
        }
        return Dictionary(uniqueKeysWithValues: snapshot.slots.map { ($0.index, $0) })
    }

    var body: some View {
        let liveSlots = resolvedSlots
        ZStack {
            wheelBackground
            sectors(liveSlots: liveSlots)
            slotButtons(liveSlots: liveSlots)
            centerHub
        }
        .frame(width: diameter + 60, height: diameter + 60)
        // Reset edit state if the user changes slot count under us.
        .compatOnChange(of: prefs.slotCount) { _ in
            editingSlot = nil
            pickerForSlot = nil
            draggedSlot = nil
            hoverSlot = nil
        }
        // Profile switch wipes drag state so a half-finished drag from
        // the old profile doesn't carry into the new one.
        .compatOnChange(of: prefs.activeProfileID) { _ in
            editingSlot = nil
            draggedSlot = nil
            hoverSlot = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            runningAppsRevision &+= 1
        }
        .sheet(item: pickerSheetBinding) { wrap in
            AppPickerSheet { picked in
                if let bid = picked {
                    prefs.setPinnedBundleID(bid, at: wrap.value)
                }
                pickerForSlot = nil
            }
        }
    }

    // MARK: Layers

    @ViewBuilder
    private var wheelBackground: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        }
        .frame(width: diameter, height: diameter)
        // Same soft-edge fade as the live Halo: opaque to 84 %, then a
        // linear alpha falloff to fully transparent at the geometric rim.
        .mask(
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1.0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: diameter / 2
                    )
                )
        )
        .shadow(color: .black.opacity(0.20), radius: 16, x: 0, y: 6)
    }

    private func sectors(liveSlots: [Int: WheelResolvedSlot]) -> some View {
        ForEach(0..<prefs.slotCount, id: \.self) { slot in
            SectorShape(
                index: slot,
                sectorCount: prefs.slotCount,
                gapDegrees: 1.0
            )
            .fill(sectorFill(for: slot, resolved: liveSlots[slot]))
            .overlay(
                SectorShape(index: slot, sectorCount: prefs.slotCount, gapDegrees: 1.0)
                    .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
            )
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)
        }
    }

    private func slotButtons(liveSlots: [Int: WheelResolvedSlot]) -> some View {
        ForEach(0..<prefs.slotCount, id: \.self) { slot in
            slotButton(slot: slot, resolved: liveSlots[slot])
                .offset(slotOffset(slot: slot))
        }
    }

    @ViewBuilder
    private var centerHub: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            Text("Halo")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.tint)
        }
        .frame(width: hubDiameter, height: hubDiameter)
        .allowsHitTesting(false)
    }

    // MARK: Slot button

    @ViewBuilder
    private func slotButton(slot: Int, resolved: WheelResolvedSlot?) -> some View {
        let pinnedID = prefs.pinnedBundleIDs[safe: slot] ?? nil
        let isPinned = pinnedID != nil
        let autoApp = isPinned ? nil : resolved?.app
        let effectiveBundleID = pinnedID ?? autoApp?.bundleID
        let isDragSource = draggedSlot == slot
        let isDropTarget = hoverSlot == slot && draggedSlot != nil && draggedSlot != slot

        Button {
            if isPinned || autoApp != nil {
                editingSlot = slot
            } else {
                pickerForSlot = slot
            }
        } label: {
            slotIcon(bundleID: effectiveBundleID, isPinned: isPinned)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDragSource ? 0.40 : 1.0)
        .overlay(dropTargetOverlay(isHighlighted: isDropTarget))
        .popover(isPresented: editingBinding(for: slot), arrowEdge: .top) {
            SlotEditorPopover(
                slot: slot,
                autoApp: autoApp,
                prefs: prefs,
                onChangeApp: {
                    editingSlot = nil
                    pickerForSlot = slot
                },
                onClose: { editingSlot = nil }
            )
        }
        .help(helpText(slot: slot, pinnedID: pinnedID, autoApp: autoApp))
        // Only pinned slots can be drag sources — dragging an empty
        // slot would surprise users by clearing an unrelated pin via
        // the swap semantic.
        .modifier(SlotDragSource(slot: slot, enabled: isPinned, draggedSlot: $draggedSlot))
        .onDrop(of: [UTType.plainText], delegate: SlotDropDelegate(
            targetSlot: slot,
            prefs: prefs,
            draggedSlot: $draggedSlot,
            hoverSlot: $hoverSlot
        ))
    }

    /// 2pt accent stroke around the drop-target slot during a drag.
    /// Inset enough to read clearly without clipping the icon glyph.
    @ViewBuilder
    private func dropTargetOverlay(isHighlighted: Bool) -> some View {
        if isHighlighted {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .padding(2)
        }
    }

    @ViewBuilder
    private func slotIcon(bundleID: String?, isPinned: Bool) -> some View {
        if let id = bundleID, let icon = AppIconResolver.icon(for: id) {
            ZStack {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: iconVisualSize, height: iconVisualSize)
                    .opacity(isPinned ? 1.0 : 0.78)
                    .overlay {
                        if !isPinned {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    Color.primary.opacity(0.32),
                                    style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])
                                )
                                .padding(-2)
                        }
                    }
            }
            .overlay(alignment: .topTrailing) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Circle().fill(Color.accentColor))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .offset(x: 4, y: -4)
                }
            }
            .overlay(alignment: .bottom) {
                if !isPinned {
                    Text(prefs.slotSource == .runningDockApps ? "Open" : "Auto")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.88))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(.regularMaterial)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
                                )
                        )
                        .offset(y: 6)
                }
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(0.30),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: iconVisualSize, height: iconVisualSize)
        }
    }

    // MARK: Helpers

    private func sectorFill(for slot: Int, resolved: WheelResolvedSlot?) -> Color {
        if let resolved, resolved.hasChromaticColor {
            return resolved.identityColor.swiftUIColor.opacity(resolved.isPinned ? 0.12 : 0.06)
        }
        guard let id = prefs.pinnedBundleIDs[safe: slot] ?? nil else {
            return Color.primary.opacity(0.03)
        }
        if let override = prefs.identityOverride(for: id) {
            return override.swiftUIColor.opacity(0.12)
        }
        if let icon = AppIconResolver.icon(for: id),
           let extracted = extractor.extract(from: icon) {
            return extracted.swiftUIColor.opacity(0.12)
        }
        return Color.primary.opacity(0.04)
    }

    private func slotOffset(slot: Int) -> CGSize {
        let p = RadialGeometry.center(
            of: slot,
            sectorCount: prefs.slotCount,
            radius: iconRadius
        )
        return CGSize(width: p.x, height: -p.y)
    }

    private func editingBinding(for slot: Int) -> Binding<Bool> {
        Binding(
            get: { editingSlot == slot },
            set: { isOn in
                if !isOn && editingSlot == slot { editingSlot = nil }
            }
        )
    }

    private var pickerSheetBinding: Binding<WheelSlotID?> {
        Binding(
            get: { pickerForSlot.map { WheelSlotID(value: $0) } },
            set: { pickerForSlot = $0?.value }
        )
    }

    private func helpText(slot: Int, pinnedID: String?, autoApp: AppRef?) -> String {
        if let id = pinnedID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            let name = (url.lastPathComponent as NSString).deletingPathExtension
            return String(format: NSLocalizedString("%@ (Pinned) · drag to swap slots",
                                                    comment: "Slot tooltip when pinned"),
                          name)
        }
        if let autoApp {
            let key = prefs.slotSource == .runningDockApps
                ? "%@ (Open in Dock) · click to pin to this slot"
                : "%@ (Auto-filled) · click to pin to this slot"
            return String(format: NSLocalizedString(key,
                                                    comment: "Slot tooltip when auto-filled"),
                          autoApp.name)
        }
        return NSLocalizedString("Empty · click to pin an app",
                                 comment: "Slot tooltip when empty")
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
    let enabled: Bool
    @Binding var draggedSlot: Int?

    func body(content: Content) -> some View {
        if enabled {
            content.onDrag {
                draggedSlot = slot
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
/// `AppPreferences.swapPins(at:and:)` so the active profile is
/// mutated atomically.
private struct SlotDropDelegate: DropDelegate {
    let targetSlot: Int
    let prefs: AppPreferences
    @Binding var draggedSlot: Int?
    @Binding var hoverSlot: Int?

    func dropEntered(info: DropInfo) {
        guard let source = draggedSlot, source != targetSlot else { return }
        hoverSlot = targetSlot
    }

    func dropExited(info: DropInfo) {
        if hoverSlot == targetSlot { hoverSlot = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let source = draggedSlot, source != targetSlot else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggedSlot = nil
            hoverSlot = nil
        }
        guard let source = draggedSlot, source != targetSlot else { return false }
        prefs.swapPins(at: source, and: targetSlot)
        return true
    }
}

/// `Int`s aren't `Identifiable` by themselves; wrap for `.sheet(item:)`.
private struct WheelSlotID: Identifiable {
    let value: Int
    var id: Int { value }
}

// MARK: - Slot editor popover

private struct SlotEditorPopover: View {
    let slot: Int
    let autoApp: AppRef?
    @ObservedObject var prefs: AppPreferences
    let onChangeApp: () -> Void
    let onClose: () -> Void

    @State private var swatch: Color = .gray

    private var pinnedBundleID: String? {
        prefs.pinnedBundleIDs[safe: slot] ?? nil
    }

    private var isPinned: Bool { pinnedBundleID != nil }

    private var bundleID: String? {
        pinnedBundleID ?? autoApp?.bundleID
    }

    private var displayName: String {
        if let id = pinnedBundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return (url.lastPathComponent as NSString).deletingPathExtension
        }
        if let autoApp { return autoApp.name }
        return pinnedBundleID ?? NSLocalizedString("Auto", comment: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header — icon + name + pinned/auto slot badge
            HStack(spacing: 10) {
                if let id = bundleID, let icon = AppIconResolver.icon(for: id) {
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
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(isPinned
                             ? NSLocalizedString("Pinned", comment: "Slot badge")
                             : NSLocalizedString(
                                prefs.slotSource == .runningDockApps ? "Open in Dock" : "Auto-filled",
                                comment: "Slot badge"
                             ))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isPinned ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.08))
                            )
                    }
                    Text(displayName)
                        .font(.headline)
                }
                Spacer(minLength: 0)
            }

            if !isPinned, autoApp != nil {
                Text(
                    prefs.slotSource == .runningDockApps
                    ? "Filled automatically from apps currently open in the Dock. Pin it to keep it locked in this direction."
                    : "Filled automatically from your recent usage. Pin it to keep it locked in this direction."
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
                ColorPicker("", selection: $swatch, supportsOpacity: false)
                    .labelsHidden()
                    .compatOnChange(of: swatch) { new in
                        if let id = bundleID,
                           let identity = IdentityColor.fromSwiftUI(new) {
                            prefs.setIdentityOverride(identity, for: id)
                        }
                    }
                Button("Reset") {
                    if let id = bundleID {
                        prefs.setIdentityOverride(nil, for: id)
                        loadSwatch()
                    }
                }
                .buttonStyle(.borderless)
            }

            Divider()

            // Action row
            HStack {
                if !isPinned, let autoID = autoApp?.bundleID {
                    Button {
                        prefs.setPinnedBundleID(autoID, at: slot)
                        onClose()
                    } label: {
                        Label("Pin to this slot", systemImage: "pin.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Change…") { onChangeApp() }
                } else {
                    Button("Change…") { onChangeApp() }
                    Spacer()
                    Button("Clear pin", role: .destructive) {
                        prefs.setPinnedBundleID(nil, at: slot)
                        onClose()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 296)
        .onAppear(perform: loadSwatch)
    }

    private var slotLabel: String {
        String(format: NSLocalizedString("Slot %d", comment: "Slot index label in editor"), slot + 1)
    }

    private func loadSwatch() {
        guard let id = bundleID else { swatch = .gray; return }
        if let override = prefs.identityOverride(for: id) {
            swatch = override.swiftUIColor
        } else {
            swatch = .gray
        }
    }
}

// MARK: - Small utility

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
