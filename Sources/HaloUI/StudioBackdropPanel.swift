import AppKit
import SwiftUI
import HaloCore

/// Timing and motion policy for `StudioBackdropPanel` enter/exit transitions.
/// Entrance is ease-out (0.22s) with a whisper-subtle bloom settle; exit is
/// shorter ease-in (0.16s) synced with `HaloWindow.dismiss`'s 0.18s collapse.
/// Under Reduce Motion, both collapse to 50ms pure opacity fades with no scale.
internal enum StudioBackdropTransitionPolicy {
    static let normalEnterDuration: TimeInterval = 0.22
    static let normalExitDuration: TimeInterval = 0.16
    static let reduceMotionDuration: TimeInterval = 0.05
    static let normalEnterInitialScale: CGFloat = 1.018

    static func enterDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? reduceMotionDuration : normalEnterDuration
    }

    static func exitDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? reduceMotionDuration : normalExitDuration
    }

    static func enterInitialScale(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 1.0 : normalEnterInitialScale
    }

    /// Never apply a scale transform to `.blur` (`NSVisualEffectView` with
    /// `.behindWindow` blending) or `.dim`: rescaling a live vibrancy backdrop
    /// forces CoreAnimation to rebuild the blur shader mid-fade and flashes.
    static func enterInitialScale(reduceMotion: Bool, backdrop: StudioTheme.Backdrop) -> CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch backdrop {
        case .blur, .dim, .transparent:
            return 1.0
        case .gradient, .pond, .dawn, .night, .image:
            return normalEnterInitialScale
        }
    }

    static var enterTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(name: .easeOut)
    }

    static var exitTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(name: .easeIn)
    }
}

/// Pure placement of the full-screen backdrop relative to the wheel panel:
/// the radial-gradient `center` (unit point, y-down) and the dwell-widget
/// `reserved` / `reservedRects` obstacle rects (visible-frame coordinates,
/// y-down) that widgets avoid.
internal struct StudioBackdropGeometry: Equatable {
    let center: UnitPoint
    let reserved: CGRect
    let reservedRects: [CGRect]
    let frameSize: CGSize
    let visibleSize: CGSize
    let visibleOffset: CGPoint

    /// Tight visible bounds of the wheel disc (plus `ProfileTabBar` when
    /// multiple profiles are active) inside `panelFrame` (AppKit y-up screen
    /// coordinates), excluding the transparent outer margin that hosts hover
    /// labels and Action Arcs.
    internal static func visibleReservedFrame(
        forPanelFrame panelFrame: CGRect,
        discDiameter: CGFloat,
        wheelScale: CGFloat,
        hasProfileStrip: Bool,
        edgeAnchor: SummonEdgeAnchor,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> CGRect {
        guard !panelFrame.isNull, !panelFrame.isInfinite,
              panelFrame.origin.x.isFinite, panelFrame.origin.y.isFinite,
              panelFrame.size.width.isFinite, panelFrame.size.height.isFinite,
              panelFrame.size.width > 0, panelFrame.size.height > 0,
              panelFrame.midX.isFinite, panelFrame.midY.isFinite,
              panelFrame.maxX.isFinite, panelFrame.maxY.isFinite,
              discDiameter.isFinite, discDiameter > 0,
              wheelScale.isFinite, wheelScale > 0 else {
            return panelFrame
        }

        let rawScaledDisc = discDiameter * wheelScale
        guard rawScaledDisc.isFinite, rawScaledDisc > 0 else {
            return panelFrame
        }

        let clampedDisc = min(rawScaledDisc, min(panelFrame.width, panelFrame.height))
        let halfDisc = clampedDisc / 2
        let minX = panelFrame.midX - halfDisc
        let maxX = panelFrame.midX + halfDisc
        var minY = panelFrame.midY - halfDisc
        var maxY = panelFrame.midY + halfDisc

        if hasProfileStrip {
            let stripEdgeInset: CGFloat
            if let visibleBounds {
                let effectiveCanvas: CGFloat
                if let canvasDiameter, canvasDiameter.isFinite, canvasDiameter > 0 {
                    effectiveCanvas = canvasDiameter
                } else {
                    effectiveCanvas = panelFrame.height / wheelScale
                }
                if effectiveCanvas.isFinite, effectiveCanvas > 0 {
                    let unscaledInset = RadialGeometry.profileTabStripVerticalPadding(
                        canvasDiameter: effectiveCanvas,
                        placeBelow: edgeAnchor == .top,
                        visibleBounds: visibleBounds
                    )
                    let scaled = unscaledInset * wheelScale
                    stripEdgeInset = (scaled.isFinite && scaled >= 0) ? scaled : (38 * wheelScale)
                } else {
                    stripEdgeInset = 38 * wheelScale
                }
            } else {
                stripEdgeInset = 38 * wheelScale
            }
            if stripEdgeInset.isFinite, stripEdgeInset >= 0 {
                if edgeAnchor == .top {
                    // ProfileTabBar sits at the bottom of panelFrame in Cocoa y-up.
                    minY = min(minY, min(panelFrame.maxY, max(panelFrame.minY, panelFrame.minY + stripEdgeInset)))
                } else {
                    // ProfileTabBar sits at the top of panelFrame in Cocoa y-up.
                    maxY = max(maxY, max(panelFrame.minY, min(panelFrame.maxY, panelFrame.maxY - stripEdgeInset)))
                }
            }
        }

        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Resolves the visible reserved frame from the active profile's `slotCount`
    /// (for the visible disc diameter) and the session's `envelopeSlotCount`
    /// (for the outer canvas hosting `ProfileTabBar`), avoiding over-reserving
    /// an oversized multi-ring envelope disc when a smaller single-ring profile
    /// is currently active.
    @MainActor
    internal static func visibleReservedFrame(
        forPanelFrame panelFrame: CGRect,
        slotCount: Int,
        envelopeSlotCount: Int,
        wheelScale: CGFloat,
        hasProfileStrip: Bool,
        edgeAnchor: SummonEdgeAnchor,
        visibleBounds: CGRect? = nil
    ) -> CGRect {
        let safeSlot = max(1, min(WheelSlotResolver.maxDynamicSlotCount, slotCount))
        let safeEnvelope = max(safeSlot, min(WheelSlotResolver.maxDynamicSlotCount, envelopeSlotCount))
        let discLayout = RadialGeometry.liveRingLayout(slotCount: safeSlot)
        let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: safeEnvelope)
        return visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discLayout.discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: hasProfileStrip,
            edgeAnchor: edgeAnchor,
            canvasDiameter: envelopeLayout.totalDiameter,
            visibleBounds: visibleBounds
        )
    }

    /// Exact screen-space bounds (AppKit y-up) of `ProfileTabBar` inside
    /// `panelFrame`, matching `RadialView`'s horizontal clamping and vertical
    /// padding. Returns `nil` when fewer than 2 profile pills are shown or
    /// geometry inputs are non-finite / non-positive.
    internal static func profileStripReservedFrame(
        forPanelFrame panelFrame: CGRect,
        canvasDiameter: CGFloat,
        wheelScale: CGFloat,
        profilePills: [ProfilePill],
        edgeAnchor: SummonEdgeAnchor,
        visibleBounds: CGRect? = nil
    ) -> CGRect? {
        guard profilePills.count > 1,
              !panelFrame.isNull, !panelFrame.isInfinite,
              panelFrame.origin.x.isFinite, panelFrame.origin.y.isFinite,
              panelFrame.size.width.isFinite, panelFrame.size.height.isFinite,
              panelFrame.size.width > 0, panelFrame.size.height > 0,
              panelFrame.midX.isFinite, panelFrame.midY.isFinite,
              panelFrame.maxX.isFinite, panelFrame.maxY.isFinite,
              canvasDiameter.isFinite, canvasDiameter > 0,
              wheelScale.isFinite, wheelScale > 0 else {
            return nil
        }

        guard let hRange = RadialGeometry.profileStripHorizontalBounds(
            pills: profilePills,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds,
            edgeMargin: 8,
            approachPadding: 0
        ) else {
            return nil
        }

        let minX = panelFrame.midX + hRange.lowerBound * wheelScale
        let maxX = panelFrame.midX + hRange.upperBound * wheelScale
        guard minX.isFinite, maxX.isFinite, maxX > minX else {
            return nil
        }

        let stripHeight: CGFloat = 36
        let placeBelow = (edgeAnchor == .top)
        let unscaledPadding = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: placeBelow,
            visibleBounds: visibleBounds,
            basePadding: 38,
            edgeMargin: 8,
            stripHeight: stripHeight
        )
        let scaledPadding = unscaledPadding * wheelScale
        let scaledStripHeight = stripHeight * wheelScale
        guard scaledPadding.isFinite, scaledPadding >= 0,
              scaledStripHeight.isFinite, scaledStripHeight > 0 else {
            return nil
        }

        let minY: CGFloat
        let maxY: CGFloat
        if placeBelow {
            let rawMinY = panelFrame.minY + scaledPadding
            let rawMaxY = rawMinY + scaledStripHeight
            minY = min(panelFrame.maxY, max(panelFrame.minY, rawMinY))
            maxY = min(panelFrame.maxY, max(minY, rawMaxY))
        } else {
            let rawMaxY = panelFrame.maxY - scaledPadding
            let rawMinY = rawMaxY - scaledStripHeight
            maxY = max(panelFrame.minY, min(panelFrame.maxY, rawMaxY))
            minY = max(panelFrame.minY, min(maxY, rawMinY))
        }

        let width = maxX - minX
        let height = maxY - minY
        guard minY.isFinite, maxY.isFinite,
              width.isFinite, height.isFinite,
              width > 0, height > 0 else {
            return nil
        }
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    private static func isValidFiniteRect(_ rect: CGRect) -> Bool {
        !rect.isNull
            && !rect.isInfinite
            && rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
            && rect.size.width > 0
            && rect.size.height > 0
            && rect.minX.isFinite
            && rect.minY.isFinite
            && rect.midX.isFinite
            && rect.midY.isFinite
            && rect.maxX.isFinite
            && rect.maxY.isFinite
    }

    init(
        wheelFrame: CGRect,
        reservedFrame: CGRect? = nil,
        profileStripReservedFrame: CGRect? = nil,
        screenFrame frame: CGRect,
        visibleFrame visible: CGRect
    ) {
        let safeFrame = Self.isValidFiniteRect(frame) ? frame : nil
        let safeVisible = Self.isValidFiniteRect(visible) ? visible : nil

        let reserve = reservedFrame ?? wheelFrame
        var rects: [CGRect] = []
        if let v = safeVisible, Self.isValidFiniteRect(reserve) {
            let converted = CGRect(
                x: reserve.minX - v.minX,
                y: v.maxY - reserve.maxY,
                width: reserve.width,
                height: reserve.height
            )
            if Self.isValidFiniteRect(converted) {
                reserved = converted
                rects.append(converted)
            } else {
                reserved = .zero
            }
        } else {
            reserved = .zero
        }

        if let v = safeVisible,
           let strip = profileStripReservedFrame,
           Self.isValidFiniteRect(strip) {
            let convertedStrip = CGRect(
                x: strip.minX - v.minX,
                y: v.maxY - strip.maxY,
                width: strip.width,
                height: strip.height
            )
            if Self.isValidFiniteRect(convertedStrip) {
                rects.append(convertedStrip)
            }
        }
        reservedRects = rects

        if let f = safeFrame, Self.isValidFiniteRect(wheelFrame) {
            let cx = (wheelFrame.midX - f.minX) / f.width
            let cy = (f.maxY - wheelFrame.midY) / f.height
            center = (cx.isFinite && cy.isFinite) ? UnitPoint(x: cx, y: cy) : .center
        } else {
            center = .center
        }

        frameSize = safeFrame?.size ?? .zero
        visibleSize = safeVisible?.size ?? .zero

        if let f = safeFrame, let v = safeVisible {
            let dx = v.minX - f.minX
            let dy = f.maxY - v.maxY
            visibleOffset = (dx.isFinite && dy.isFinite) ? CGPoint(x: dx, y: dy) : .zero
        } else {
            visibleOffset = .zero
        }
    }
}

/// Persistent view model hosted by `StudioBackdropPanel`'s single `NSHostingView`,
/// allowing smooth backdrop cross-fades and dwell-timer resets without rebuilding
/// the SwiftUI tree on each presentation.
@MainActor
internal final class StudioBackdropModel: ObservableObject {
    @Published var artwork: StudioArtwork = StudioArtwork()
    @Published var state: HaloState?
    @Published var center: UnitPoint = .center
    @Published var reserved: CGRect = .zero
    @Published var reservedRects: [CGRect] = []
    @Published var frameSize: CGSize = .zero
    @Published var visibleSize: CGSize = .zero
    @Published var visibleOffset: CGPoint = .zero
    @Published var dwellToken: UInt = 0
    @Published var enterScale: CGFloat = 1.0
}

/// A non-key panel behind the launcher, never a hit target. Hosts a persistent
/// `NSHostingView` driven by `StudioBackdropModel` so transitions between plain
/// and themed states, and between two themes, animate smoothly without races.
@MainActor
final class StudioBackdropPanel {
    nonisolated(unsafe) private var panel: NSPanel?
    private var host: NSHostingView<StudioBackdropRootView>?
    nonisolated(unsafe) private var hideDeadlineTask: Task<Void, Never>?
    internal let model = StudioBackdropModel()
    internal private(set) var transitionGeneration: UInt = 0
    internal private(set) var isHiding = false
    /// Test hook to exercise Reduce Motion branches deterministically without
    /// mutating system accessibility settings.
    internal var reduceMotionOverride: Bool?
    /// Test seam recording whether the most recent non-trivial `enterScale`
    /// settle ran with a SwiftUI scale animation (`true`) or snapped
    /// synchronously with animations disabled (`false`).
    internal private(set) var lastEnterScaleSettleWasAnimated: Bool?

    private struct PanelHandle: @unchecked Sendable {
        let panel: NSPanel
    }

    deinit {
        hideDeadlineTask?.cancel()
        guard let panel else { return }
        let handle = PanelHandle(panel: panel)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handle.panel.orderOut(nil)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    handle.panel.orderOut(nil)
                }
            }
        }
    }

    internal var hasActiveHideDeadlineTask: Bool {
        hideDeadlineTask != nil
    }

    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    internal var isWindowVisible: Bool {
        panel?.isVisible ?? false
    }

    internal var currentAlphaValue: CGFloat {
        panel?.alphaValue ?? 0
    }

    internal var panelObjectID: ObjectIdentifier? {
        panel.map(ObjectIdentifier.init)
    }

    internal var panelCanHide: Bool? {
        panel?.canHide
    }

    internal var panelLevel: NSWindow.Level? {
        panel?.level
    }

    internal var panelFrame: NSRect? {
        panel?.frame
    }

    internal func _setPanelFrameForTests(_ frame: NSRect) {
        panel?.setFrame(frame, display: false)
    }

    internal var hostingViewObjectID: ObjectIdentifier? {
        host.map(ObjectIdentifier.init)
    }

    func present(behind wheel: NSPanel, on screen: NSScreen, state: HaloState) {
        guard state.artwork.theme.needsBackdrop else {
            hide(animated: true)
            return
        }

        let window = ensurePanel(behind: wheel, on: screen)
        let wasVisible = window.isVisible
        let wasHiding = isHiding

        cancelHideDeadline()
        transitionGeneration &+= 1
        let generation = transitionGeneration
        isHiding = false

        model.artwork = state.artwork
        model.state = state
        applyGeometry(wheelFrame: wheel.frame, screen: screen, to: window)
        model.dwellToken &+= 1

        window.level = NSWindow.Level(rawValue: wheel.level.rawValue - 1)

        let rm = reduceMotion
        let enterDuration = StudioBackdropTransitionPolicy.enterDuration(reduceMotion: rm)
        let initialScale = StudioBackdropTransitionPolicy.enterInitialScale(
            reduceMotion: rm,
            backdrop: state.artwork.theme.backdrop
        )

        if !wasVisible {
            model.enterScale = initialScale
            window.alphaValue = 0
            host?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            window.order(.below, relativeTo: wheel.windowNumber)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = enterDuration
                ctx.timingFunction = StudioBackdropTransitionPolicy.enterTimingFunction
                window.animator().alphaValue = 1
            }

            if initialScale != 1.0 {
                Task { @MainActor [weak self] in
                    guard let self, self.transitionGeneration == generation else { return }
                    let rm = self.reduceMotion
                    let allowsScale = StudioBackdropTransitionPolicy.enterInitialScale(
                        reduceMotion: rm,
                        backdrop: self.model.artwork.theme.backdrop
                    ) != 1.0
                    self.settleEnterScaleIfNeeded(animated: !rm && allowsScale, duration: enterDuration)
                }
            }
        } else if wasHiding {
            // Interrupting an in-flight hide: preserve current mid-fade alpha
            // rather than snapping to 0, and glide smoothly back to full opacity.
            window.order(.below, relativeTo: wheel.windowNumber)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = enterDuration
                ctx.timingFunction = StudioBackdropTransitionPolicy.enterTimingFunction
                window.animator().alphaValue = 1
            }

            if initialScale != 1.0 && model.enterScale == 1.0 {
                model.enterScale = initialScale
                host?.layoutSubtreeIfNeeded()
                Task { @MainActor [weak self] in
                    guard let self, self.transitionGeneration == generation else { return }
                    let rm = self.reduceMotion
                    let allowsScale = StudioBackdropTransitionPolicy.enterInitialScale(
                        reduceMotion: rm,
                        backdrop: self.model.artwork.theme.backdrop
                    ) != 1.0
                    self.settleEnterScaleIfNeeded(animated: !rm && allowsScale, duration: enterDuration)
                }
            } else {
                settleEnterScaleIfNeeded(animated: !rm && initialScale != 1.0, duration: enterDuration)
            }
        } else {
            // Already visible (Backdrop A -> Backdrop B): keep the window steady
            // so StudioBackground cross-fades cleanly between themes.
            window.order(.below, relativeTo: wheel.windowNumber)
            if window.alphaValue < 1 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = enterDuration
                    ctx.timingFunction = StudioBackdropTransitionPolicy.enterTimingFunction
                    window.animator().alphaValue = 1
                }
            } else {
                window.alphaValue = 1
            }
            settleEnterScaleIfNeeded(animated: !rm && initialScale != 1.0, duration: enterDuration)
        }
    }

    private func settleEnterScaleIfNeeded(animated: Bool, duration: TimeInterval) {
        guard model.enterScale != 1.0 else { return }
        if !animated {
            lastEnterScaleSettleWasAnimated = false
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                model.enterScale = 1.0
            }
        } else {
            lastEnterScaleSettleWasAnimated = true
            withAnimation(.easeOut(duration: duration)) {
                model.enterScale = 1.0
            }
        }
    }

    /// Re-aligns the backdrop with a wheel panel whose frame, display, or
    /// window level changed during a visible session (for example the slot
    /// envelope crossing a ring boundary or a display topology change).
    /// Updates only geometry, window level, and Z-order behind the wheel: no
    /// entrance animation, alpha, generation, or dwell-timer change. No-op
    /// while hidden or fading out.
    func syncGeometry(behind wheel: NSPanel, on screen: NSScreen) {
        guard let window = panel, window.isVisible, !isHiding, model.state != nil else { return }
        let targetLevel = NSWindow.Level(rawValue: wheel.level.rawValue - 1)
        if window.level != targetLevel {
            window.level = targetLevel
        }
        applyGeometry(wheelFrame: wheel.frame, screen: screen, to: window)
        if wheel.isVisible && wheel.windowNumber > 0 {
            window.order(.below, relativeTo: wheel.windowNumber)
        }
    }

    private func applyGeometry(wheelFrame: CGRect, screen: NSScreen, to window: NSPanel) {
        let reservedFrame: CGRect
        let profileStripFrame: CGRect?
        if let state = model.state {
            let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: state.effectiveEnvelopeSlotCount)
            reservedFrame = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: wheelFrame,
                slotCount: state.slotCount,
                envelopeSlotCount: state.effectiveEnvelopeSlotCount,
                wheelScale: state.wheelScale,
                hasProfileStrip: state.profilePills.count > 1,
                edgeAnchor: state.edgeAnchor,
                visibleBounds: state.visibleCanvasBounds
            )
            profileStripFrame = StudioBackdropGeometry.profileStripReservedFrame(
                forPanelFrame: wheelFrame,
                canvasDiameter: envelopeLayout.totalDiameter,
                wheelScale: state.wheelScale,
                profilePills: state.profilePills,
                edgeAnchor: state.edgeAnchor,
                visibleBounds: state.visibleCanvasBounds
            )
        } else {
            reservedFrame = wheelFrame
            profileStripFrame = nil
        }
        let geometry = StudioBackdropGeometry(
            wheelFrame: wheelFrame,
            reservedFrame: reservedFrame,
            profileStripReservedFrame: profileStripFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        if model.center != geometry.center { model.center = geometry.center }
        if model.reserved != geometry.reserved { model.reserved = geometry.reserved }
        if model.reservedRects != geometry.reservedRects { model.reservedRects = geometry.reservedRects }
        if model.frameSize != geometry.frameSize { model.frameSize = geometry.frameSize }
        if model.visibleSize != geometry.visibleSize { model.visibleSize = geometry.visibleSize }
        if model.visibleOffset != geometry.visibleOffset { model.visibleOffset = geometry.visibleOffset }
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: window.isVisible)
        }
    }

    func hide(animated: Bool = true) {
        guard let window = panel else {
            cancelHideDeadline()
            clearModelContent()
            return
        }

        if !animated {
            cancelHideDeadline()
            transitionGeneration &+= 1
            isHiding = false
            window.orderOut(nil)
            resetWindowAlphaImmediately(window)
            clearModelContent()
            return
        }

        // If already hidden and not animating in, no-op cleanly.
        guard window.isVisible else {
            cancelHideDeadline()
            isHiding = false
            if model.state != nil {
                clearModelContent()
            }
            return
        }

        // Already fading out — let the in-flight exit animation complete.
        guard !isHiding else { return }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        isHiding = true

        let exitDuration = StudioBackdropTransitionPolicy.exitDuration(reduceMotion: reduceMotion)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = exitDuration
            ctx.timingFunction = StudioBackdropTransitionPolicy.exitTimingFunction
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.finishHide(generation: generation)
            }
        })
        // AppKit can drop the group's completion handler (observed when the
        // window server never commits the fade), which would leave the panel
        // stuck in `isHiding`. A deadline shortly after the fade guarantees the
        // hide completes; whichever fires first wins via the generation guard.
        cancelHideDeadline()
        hideDeadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((exitDuration + 0.06) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishHide(generation: generation)
        }
    }

    private func finishHide(generation: UInt) {
        guard isHiding, transitionGeneration == generation else { return }
        cancelHideDeadline()
        isHiding = false
        if let window = panel {
            window.orderOut(nil)
            resetWindowAlphaImmediately(window)
        }
        clearModelContent()
    }

    private func cancelHideDeadline() {
        hideDeadlineTask?.cancel()
        hideDeadlineTask = nil
    }

    private func resetWindowAlphaImmediately(_ window: NSPanel) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            window.animator().alphaValue = 1
        }
        window.alphaValue = 1
    }

    private func ensurePanel(behind wheel: NSPanel, on screen: NSScreen) -> NSPanel {
        if let existing = panel {
            return existing
        }
        let window = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = NSWindow.Level(rawValue: wheel.level.rawValue - 1)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.canHide = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let hostingView = NSHostingView(rootView: StudioBackdropRootView(model: model))
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView

        panel = window
        host = hostingView
        return window
    }

    private func clearModelContent() {
        model.state = nil
        model.artwork = StudioArtwork()
        model.enterScale = 1.0
        lastEnterScaleSettleWasAnimated = nil
    }
}

private struct StudioBackdropRootView: View {
    @ObservedObject var model: StudioBackdropModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let state = model.state {
                StudioBackground(artwork: model.artwork, center: model.center, live: true)
                    .scaleEffect(model.enterScale)
                if model.artwork.theme.clock.visible || model.artwork.theme.agents.visible {
                    DwellWidgets(
                        state: state,
                        reservedRects: model.reservedRects.isEmpty ? [model.reserved] : model.reservedRects,
                        dwellToken: model.dwellToken
                    )
                        .frame(width: model.visibleSize.width, height: model.visibleSize.height)
                        .offset(x: model.visibleOffset.x, y: model.visibleOffset.y)
                }
            }
        }
        .frame(width: model.frameSize.width, height: model.frameSize.height)
        .clipped()
    }
}

private struct DwellTaskKey: Equatable {
    let idle: Bool
    let token: UInt
}

internal struct DwellWidgets: View {
    @ObservedObject var state: HaloState
    let reservedRects: [CGRect]
    let dwellToken: UInt
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false

    nonisolated internal static func shouldMarkReady(isCancelled: Bool, isIdle: Bool) -> Bool {
        !isCancelled && isIdle
    }

    private var isIdle: Bool {
        state.phase == .idle && state.activeArc == nil && !state.isGridMode
    }

    var body: some View {
        let idle = isIdle
        return ZStack {
            if ready && idle {
                StudioWidgets(
                    theme: state.artwork.theme,
                    activity: state.studioActivity,
                    profileID: state.activeProfileID,
                    avoidingObstacles: reservedRects,
                    live: true
                )
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: ready && idle)
        .task(id: DwellTaskKey(idle: idle, token: dwellToken)) {
            ready = false
            guard isIdle else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard Self.shouldMarkReady(isCancelled: Task.isCancelled, isIdle: isIdle) else { return }
            ready = true
        }
    }
}
