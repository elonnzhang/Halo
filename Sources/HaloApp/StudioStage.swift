import SwiftUI
import HaloCore
import HaloUI

struct StudioStage: View {
    @ObservedObject var model: StudioModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(model: StudioModel) {
        self.model = model
        self._prefs = ObservedObject(wrappedValue: model.prefs)
    }

    private var mover: ((StudioWidgets.MoveEvent) -> Void)? {
        guard StudioWindowLifecyclePolicy.canInteractWithStageWidgets(
            isImmersive: model.immersive,
            canEditDraft: model.canEditDraft
        ), StudioWidgetDragPolicy.isInteractiveMoveEnabled(
            isImmersive: model.immersive,
            isWindowOpen: model.isWindowOpen,
            isMiniaturized: model.isMiniaturized,
            isSystemSuspended: model.isSystemSuspended
        ) else { return nil }
        let targetProfileID = model.profileID
        return { event in
            moveWidget(event, for: targetProfileID)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let layout = RadialGeometry.liveRingLayout(slotCount: model.wheel.slotCount)
            let targetDisc = min(layout.discDiameter, max(160, side * 0.68))
            let scale = targetDisc / layout.discDiameter
            let fitDiameter = layout.totalDiameter * scale
            let editingID = model.tab == .petal && !model.immersive ? model.selectedID : nil
            let editedProfile = prefs.profiles.first(where: { $0.id == model.profileID })
            let suppressCompactLabels = (editedProfile?.isSpatialMemoryActive ?? false) && !prefs.presenterModeEnabled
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
                StudioBackground(artwork: model.artwork, prefs: prefs)
                if let pulse = model.pulse,
                   RippleView.shouldRender(
                       rippleEnabled: model.theme.ripple,
                       reduceMotion: reduceMotion,
                       reduceTransparency: reduceTransparency
                   ) {
                    RippleView(color: pulse.color)
                        .id(model.pulseID)
                        .allowsHitTesting(false)
                }

                let wheelInteractive = StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                    isImmersive: model.immersive,
                    canEditDraft: model.canEditDraft,
                    isLoading: model.loading,
                    isSaving: model.saving,
                    isPresentingModalPanel: model.isPresentingModalPanel,
                    isToolSheetPresented: model.toolSheet,
                    isWindowOpen: model.isWindowOpen,
                    isMiniaturized: model.isMiniaturized,
                    isSystemSuspended: model.isSystemSuspended
                )
                let isWheelAnimationPaused = !StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                    isWindowOpen: model.isWindowOpen,
                    isMiniaturized: model.isMiniaturized,
                    isSystemSuspended: model.isSystemSuspended
                )
                // Studio's buttons describe selection, while the live wheel announces launches.
                if wheelInteractive && !model.immersive {
                    appButtons(layout: layout, scale: scale, editingID: editingID)
                }
                RadialView(
                    state: model.wheel,
                    practice: RadialPracticeOverlay(
                        fitDiameter: fitDiameter,
                        interactive: wheelInteractive,
                        suppressCompactLabels: suppressCompactLabels,
                        slotSource: editedProfile?.slotSource,
                        isAnimationPaused: isWheelAnimationPaused
                    )
                )
                    .contentShape(Circle().inset(by: max(0, (fitDiameter - targetDisc) / 2 - 10)))
                    .accessibilityHidden(true)
                    .overlay {
                        if let editingID {
                            selectionOutline(for: editingID, layout: layout, scale: scale)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)

                // Widgets render above the wheel's outer padding rectangle so they remain directly
                // clickable and draggable even in compact windows.
                StudioWidgets(
                    theme: model.theme,
                    activity: model.activity,
                    profileID: model.profileID,
                    avoiding: safeArea,
                    unit: model.immersive ? 1 : min(0.88, max(0.58, proxy.size.width / 1020)),
                    focusReset: model.stageFocusReset,
                    dragInvalidationToken: model.widgetDragInvalidationToken,
                    clockActive: StudioWindowLifecyclePolicy.shouldRunWidgetClockTimer(
                        isWindowOpen: model.isWindowOpen,
                        isMiniaturized: model.isMiniaturized,
                        isSystemSuspended: model.isSystemSuspended
                    ),
                    onMove: mover
                )
                .allowsHitTesting(mover != nil)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .compatOnChange(of: model.immersive) { isImmersive in
            if isImmersive {
                model.endNonWidgetGesture()
            }
        }
        .compatOnChange(of: model.profileID) { _ in
            model.endNonWidgetGesture()
        }
    }

    /// Mark every occurrence of the edited app independently of pointer hover.
    private func selectionOutline(for id: String, layout: RadialRingLayout, scale: CGFloat) -> some View {
        ZStack {
            ForEach(model.wheel.slots.filter { $0.app?.bundleID == id }) { slot in
                if let ring = layout.ring(forSlot: slot.id) {
                    let center = layout.iconCenter(forSlot: slot.id)
                    let size = ring.iconSize * scale * (model.theme.petal(for: id)?.iconScale ?? 1)
                    let outline = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    outline.stroke(.black.opacity(0.55), lineWidth: 3)
                        .overlay(outline.stroke(.white, lineWidth: 1.75))
                        .frame(width: size, height: size)
                        .offset(x: center.x * scale, y: -center.y * scale)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func appButtons(layout: RadialRingLayout, scale: CGFloat, editingID: String?) -> some View {
        ZStack {
            ForEach(model.wheel.slots) { slot in
                if let app = slot.app, let ring = layout.ring(forSlot: slot.id) {
                    let center = layout.iconCenter(forSlot: slot.id)
                    let size = ring.iconSize * scale
                    Button {
                        model.wheel.phase = .previewing(slot.id)
                        model.wheel.onCommit?()
                    } label: {
                        Color.clear.frame(width: size, height: size).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(app.name))
                    .accessibilityAddTraits(app.bundleID == editingID ? .isSelected : [])
                    .offset(x: center.x * scale, y: -center.y * scale)
                }
            }
        }
    }

    private func moveWidget(
        _ event: StudioWidgets.MoveEvent,
        for targetProfileID: UUID
    ) {
        switch event.phase {
        case .dragging:
            model.moveWidget(
                event.kind,
                to: event.value,
                settled: event.settled,
                finished: false,
                for: targetProfileID,
                sessionToken: event.sessionToken
            )
        case .finished:
            model.moveWidget(
                event.kind,
                to: event.value,
                settled: event.settled,
                finished: true,
                for: targetProfileID,
                sessionToken: event.sessionToken
            )
        case .interrupted:
            model.settleInterruptedWidgetMove(
                event.kind,
                to: event.settled,
                for: targetProfileID,
                sessionToken: event.sessionToken
            )
        }
    }
}

struct StudioHandles: View {
    @ObservedObject var model: StudioModel
    var escapeEnabled: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @GestureState private var activeHandle: StudioHandleGeometry.Handle? = nil
    @State private var draggingHandle: StudioHandleGeometry.Handle? = nil
    @State private var dragSessionToken: UInt64? = nil
    @State private var dragSessionProfileID: UUID? = nil
    @State private var dragInvalidated = false

    var body: some View {
        let isDark = colorScheme == .dark
        let canvasChrome = StudioInspectorChromePolicy.resolve(
            isDark: isDark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        ).contourCanvas
        let canvasShape = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)

        VStack(spacing: 8) {
            HStack {
                Text("Shape one petal").font(.headline)
                Spacer()
                StudioPetalDoneButton(model: model, escapeEnabled: escapeEnabled)
            }
            GeometryReader { proxy in
                let size = proxy.size
                let geometry = StudioHandleGeometry(size: size)
                if geometry.diameter > 0 {
                    let shape = StudioSector(index: 0, count: 5, theme: model.theme)
                    let edgePoint = geometry.point(.edge, theme: model.theme)
                    let shoulderPoint = geometry.point(.shoulder, theme: model.theme)
                    shape.fill(Color(studioHex: model.theme.color).gradient)
                        .frame(width: geometry.diameter, height: geometry.diameter)
                        .position(geometry.center)
                        .allowsHitTesting(false)
                    Path { path in
                        path.move(to: geometry.center)
                        path.addLine(to: edgePoint)
                        path.move(to: geometry.center)
                        path.addLine(to: shoulderPoint)
                    }
                    .stroke(
                        Color.secondary.opacity(canvasChrome.guideLineOpacity),
                        style: StrokeStyle(lineWidth: canvasChrome.guideLineWidth, dash: [3, 3])
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    handle(.edge, geometry: geometry)
                    handle(.shoulder, geometry: geometry)
                }
            }
            .coordinateSpace(name: "petal-drawing")
            .frame(height: 152)
            .background {
                if canvasChrome.usesOpaqueBase {
                    canvasShape
                        .fill(Color(.sRGB, white: canvasChrome.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                } else {
                    canvasShape
                        .fill(Color.black.opacity(canvasChrome.translucentFillOpacity))
                        .allowsHitTesting(false)
                }
            }
            .clipShape(canvasShape)
            .overlay {
                if canvasChrome.borderWidth > 0 {
                    canvasShape
                        .strokeBorder(
                            (isDark ? Color.white : Color.black).opacity(canvasChrome.borderOpacity),
                            lineWidth: canvasChrome.borderWidth
                        )
                        .allowsHitTesting(false)
                }
            }
            Text("Drag the rim and shoulder to reshape all petals.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .compatOnChange(of: model.contourDragInvalidationToken) { _ in
            invalidateActiveDragSession()
        }
        .compatOnChange(of: model.profileID) { _ in
            invalidateActiveDragSession()
        }
        .compatOnChange(of: activeHandle) { current in
            guard current == nil else { return }
            endHandleDragSession()
        }
        .onDisappear {
            endHandleDragSession()
        }
    }

    private func invalidateActiveDragSession() {
        dragInvalidated = StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(
            isDragging: draggingHandle != nil,
            hasActiveGesture: activeHandle != nil,
            wasInvalidated: dragInvalidated
        )
        draggingHandle = nil
        dragSessionToken = nil
        dragSessionProfileID = nil
    }

    private func endHandleDragSession() {
        let shouldEnd = StudioContourHandleDragPolicy.shouldEndGestureOnHandleExit(
            hasActiveLocalDrag: draggingHandle != nil,
            isInvalidated: dragInvalidated,
            activeGestureKey: model.draft.continuousKey
        )
        draggingHandle = nil
        dragSessionToken = nil
        dragSessionProfileID = nil
        dragInvalidated = false
        if shouldEnd {
            model.endNonWidgetGesture()
        }
    }

    private func handle(_ kind: StudioHandleGeometry.Handle, geometry: StudioHandleGeometry) -> some View {
        let value = kind == .edge ? model.theme.curve : model.theme.shoulder
        let gestureKey = kind == .edge ? "petal-shape-edge" : "petal-shape-shoulder"
        let isIncreasedContrast = colorSchemeContrast == .increased
        return Circle()
            .fill(.white)
            .overlay(
                Circle()
                    .strokeBorder(
                        isIncreasedContrast ? Color.black.opacity(0.85) : Color.black.opacity(0.4),
                        lineWidth: isIncreasedContrast ? 1.5 : 2
                    )
                    .allowsHitTesting(false)
            )
            .overlay {
                if isIncreasedContrast {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: 1)
                        .padding(-1)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 16, height: 16)
            .padding(5)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("petal-drawing"))
                    .updating($activeHandle) { _, state, _ in
                        state = kind
                    }
                    .onChanged { drag in
                        guard !StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                            isInvalidated: dragInvalidated,
                            sessionToken: dragSessionToken,
                            currentToken: model.contourDragInvalidationToken,
                            sessionProfileID: dragSessionProfileID,
                            currentProfileID: model.profileID
                        ) else { return }
                        let sessionToken: UInt64
                        if let existingToken = dragSessionToken {
                            sessionToken = existingToken
                        } else {
                            sessionToken = model.contourDragInvalidationToken
                            dragSessionToken = sessionToken
                        }
                        let sessionProfileID: UUID
                        if let existingProfileID = dragSessionProfileID {
                            sessionProfileID = existingProfileID
                        } else {
                            sessionProfileID = model.profileID
                            dragSessionProfileID = sessionProfileID
                        }
                        let accepted = model.editContourHandle(
                            gesture: gestureKey,
                            for: sessionProfileID,
                            sessionToken: sessionToken
                        ) { current in
                            current = geometry.update(kind, location: drag.location, theme: current)
                        }
                        if accepted {
                            draggingHandle = kind
                        }
                    }
                    .onEnded { _ in
                        endHandleDragSession()
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind == .edge ? Text("Curvature") : Text("Shoulder"))
            .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                let delta: Double
                switch direction {
                case .increment: delta = 0.05
                case .decrement: delta = -0.05
                @unknown default: return
                }
                model.edit {
                    if kind == .edge {
                        $0.curve = min(1, max(0, (($0.curve + delta) * 20).rounded() / 20))
                    } else {
                        $0.shoulder = min(1, max(0, (($0.shoulder + delta) * 20).rounded() / 20))
                    }
                }
            }
            .position(geometry.point(kind, theme: model.theme))
    }
}
