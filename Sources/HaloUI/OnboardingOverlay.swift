import AppKit
import SwiftUI
import HaloCore

/// Snapshot of live wheel geometry inputs that influence `OnboardingOverlay`'s
/// anchor rectangle even when the host `HaloWindow` panel frame stays fixed
/// (e.g. cross-ring `slotCount` switches within the same session envelope, or
/// profile strip visibility / edge anchor changes).
public struct OnboardingAnchorSnapshot: Equatable, Sendable {
    public let slotCount: Int
    public let effectiveEnvelopeSlotCount: Int
    public let hasProfileStrip: Bool
    public let edgeAnchor: SummonEdgeAnchor

    public init(
        slotCount: Int,
        effectiveEnvelopeSlotCount: Int,
        hasProfileStrip: Bool,
        edgeAnchor: SummonEdgeAnchor
    ) {
        self.slotCount = slotCount
        self.effectiveEnvelopeSlotCount = effectiveEnvelopeSlotCount
        self.hasProfileStrip = hasProfileStrip
        self.edgeAnchor = edgeAnchor
    }
}

/// Pure policy deciding whether `OnboardingOverlay` needs an explicit
/// `refitToAnchor()` call after a live wheel state change.
public enum OnboardingAnchorSyncPolicy {
    public static func shouldRefit(
        previous: OnboardingAnchorSnapshot?,
        next: OnboardingAnchorSnapshot,
        isWheelVisible: Bool,
        isGridMode: Bool
    ) -> Bool {
        isWheelVisible && !isGridMode && previous != nil && previous != next
    }
}

/// One-shot tip shown the first time the user summons Halo. Renders as
/// a **small floating chip positioned next to Halo**, not as a
/// full-screen overlay — Halo is already at the cursor, so the tip
/// should be there too rather than fixed at screen centre. The chip ignores
/// pointer events so the user can drive Halo without the tip getting
/// in the way; it auto-dismisses after `displaySeconds` or when Halo
/// itself closes (caller invokes `dismiss()` on commit / cancel).
@MainActor
public final class OnboardingOverlay {
    public static let defaultsKey = "halo.onboarding.shown"
    public static let displaySeconds: TimeInterval = 8

    internal static let chipSize = NSSize(width: 368, height: 86)
    private static let panelMargin: CGFloat = 50
    internal static let panelSize = NSSize(
        width: chipSize.width + 2 * panelMargin,
        height: chipSize.height + 2 * panelMargin
    )

    private nonisolated(unsafe) var window: NSPanel?
    private weak var anchorWindow: NSWindow?
    private var anchorRectProvider: (@MainActor (NSWindow) -> NSRect)?
    private nonisolated(unsafe) var geometryObservers: [NSObjectProtocol] = []
    private var presentationGeneration: UInt64 = 0
    private var isDismissing: Bool = false
    private nonisolated(unsafe) var autoDismissWorkItem: DispatchWorkItem?
    private nonisolated(unsafe) var dismissDeadlineTask: Task<Void, Never>?
    /// Test hook to exercise Reduce Motion branches deterministically without
    /// mutating system accessibility settings.
    internal var reduceMotionOverride: Bool?

    internal var hasWindow: Bool { window != nil }
    internal var isWindowVisible: Bool { window?.isVisible ?? false }
    internal var windowFrame: NSRect? { window?.frame }
    internal var windowLevel: NSWindow.Level? { window?.level }
    internal var windowCollectionBehavior: NSWindow.CollectionBehavior? { window?.collectionBehavior }
    internal var windowHidesOnDeactivate: Bool? { window?.hidesOnDeactivate }
    internal var windowCanHide: Bool? { window?.canHide }
    internal var isDismissingState: Bool { isDismissing }
    internal var hasActiveDismissDeadlineTask: Bool { dismissDeadlineTask != nil }
    internal var currentGeneration: UInt64 { presentationGeneration }
    internal var geometryObserverCount: Int { geometryObservers.count }
    internal var hasAnchorWindow: Bool { anchorWindow != nil }
    internal private(set) var refitCount: Int = 0

    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public init() {}

    private struct TeardownHandles: @unchecked Sendable {
        let panel: NSPanel?
        let observers: [NSObjectProtocol]
    }

    deinit {
        autoDismissWorkItem?.cancel()
        dismissDeadlineTask?.cancel()
        let handles = TeardownHandles(
            panel: window,
            observers: geometryObservers
        )
        guard handles.panel != nil || !handles.observers.isEmpty else { return }
        let cleanup: @MainActor () -> Void = {
            for observer in handles.observers {
                NotificationCenter.default.removeObserver(observer)
            }
            handles.panel?.orderOut(nil)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(cleanup)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(cleanup)
            }
        }
    }

    public static var hasBeenShown: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    static func entranceDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.18
    }

    /// Exit is intentionally shorter than entrance (0.11s ease-in vs 0.18s
    /// ease-out; 0.04s under Reduce Motion) so dismissal feels crisp.
    static func dismissDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.04 : 0.11
    }

    /// Fallback deadline mirrors `StudioBackdropPanel.hide` so a dropped
    /// `NSAnimationContext` completion handler never leaves the transparent
    /// panel stuck in window space.
    static func dismissFallbackDelay(reduceMotion: Bool) -> TimeInterval {
        dismissDuration(reduceMotion: reduceMotion) + 0.06
    }

    private static let profileStripCanvasEdgeInset: CGFloat = 38

    /// Computes the visible wheel disc (+ `ProfileTabBar` when present) anchor
    /// rectangle in Cocoa screen coordinates (y-up) inside `panelFrame`, so
    /// the onboarding chip anchors directly to the visible wheel rather than
    /// the oversized transparent `NSPanel` padding.
    ///
    /// When `hasProfileStrip` is true, `RadialView.profileTabStrip` is padded
    /// `38pt` (unscaled) inward from the canvas top edge (`.none`/`.bottom`)
    /// or bottom edge (`.top`), or further inward via
    /// `RadialGeometry.profileTabStripVerticalPadding` when `visibleBounds`
    /// indicates vertical panel overhang.
    public static func visibleAnchorFrame(
        forPanelFrame panelFrame: NSRect,
        discDiameter: CGFloat,
        wheelScale: CGFloat,
        hasProfileStrip: Bool,
        edgeAnchor: SummonEdgeAnchor,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> NSRect {
        guard !panelFrame.isNull,
              !panelFrame.isInfinite,
              panelFrame.origin.x.isFinite,
              panelFrame.origin.y.isFinite,
              panelFrame.size.width.isFinite,
              panelFrame.size.height.isFinite,
              panelFrame.size.width > 0,
              panelFrame.size.height > 0,
              panelFrame.midX.isFinite,
              panelFrame.midY.isFinite,
              panelFrame.maxX.isFinite,
              panelFrame.maxY.isFinite,
              discDiameter.isFinite,
              discDiameter > 0,
              wheelScale.isFinite,
              wheelScale > 0
        else { return panelFrame }

        let maxDiscRadius = min(panelFrame.width, panelFrame.height) / 2
        let rawScaledRadius = (discDiameter * wheelScale) / 2
        let scaledDiscRadius = rawScaledRadius.isFinite
            ? min(maxDiscRadius, rawScaledRadius)
            : maxDiscRadius

        var topExtent = scaledDiscRadius
        var bottomExtent = scaledDiscRadius

        if hasProfileStrip {
            let scaledInset: CGFloat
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
                        visibleBounds: visibleBounds,
                        basePadding: Self.profileStripCanvasEdgeInset
                    )
                    let scaled = unscaledInset * wheelScale
                    scaledInset = (scaled.isFinite && scaled >= 0)
                        ? scaled
                        : (Self.profileStripCanvasEdgeInset * wheelScale)
                } else {
                    scaledInset = Self.profileStripCanvasEdgeInset * wheelScale
                }
            } else {
                scaledInset = Self.profileStripCanvasEdgeInset * wheelScale
            }
            let rawStripExtent = (scaledInset.isFinite && scaledInset >= 0)
                ? panelFrame.height / 2 - scaledInset
                : scaledDiscRadius
            let stripExtent = rawStripExtent.isFinite
                ? max(scaledDiscRadius, min(panelFrame.height / 2, rawStripExtent))
                : panelFrame.height / 2
            if edgeAnchor == .top {
                bottomExtent = stripExtent
            } else {
                topExtent = stripExtent
            }
        }

        let originX = panelFrame.midX - scaledDiscRadius
        let originY = panelFrame.midY - bottomExtent
        let width = scaledDiscRadius * 2
        let height = bottomExtent + topExtent
        guard originX.isFinite, originY.isFinite, width.isFinite, height.isFinite else {
            return panelFrame
        }
        return NSRect(x: originX, y: originY, width: width, height: height)
    }

    /// Show the tip beside the Halo panel. Auto-dismisses after
    /// `displaySeconds`. Records a UserDefaults flag so it only ever
    /// appears once.
    public func showIfNeeded(
        over panel: NSWindow,
        trigger: DoubleTapTrigger = AppPreferences.shared.doubleTapTrigger,
        anchorRectProvider: (@MainActor (NSWindow) -> NSRect)? = nil
    ) {
        guard !Self.hasBeenShown else { return }
        present(over: panel, trigger: trigger, anchorRectProvider: anchorRectProvider)
        UserDefaults.standard.set(true, forKey: Self.defaultsKey)
    }

    public func dismiss() {
        guard let panel = window, !isDismissing else { return }
        isDismissing = true
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        removeGeometryObservers()
        anchorWindow = nil
        anchorRectProvider = nil

        let generation = presentationGeneration
        let rm = reduceMotion
        let duration = Self.dismissDuration(reduceMotion: rm)
        let fallbackDelay = Self.dismissFallbackDelay(reduceMotion: rm)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self else {
                    panel?.orderOut(nil)
                    return
                }
                self.finishDismiss(panel: panel, generation: generation)
            }
        })

        // AppKit can drop `NSAnimationContext` completion handlers if the
        // window server never commits the fade; schedule a generation-guarded
        // fallback matching `StudioBackdropPanel.hide`.
        cancelDismissDeadline()
        dismissDeadlineTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(nanoseconds: UInt64(fallbackDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard let self else {
                panel?.orderOut(nil)
                return
            }
            self.finishDismiss(panel: panel, generation: generation)
        }
    }

    private func finishDismiss(panel: NSPanel?, generation: UInt64) {
        guard presentationGeneration == generation else { return }
        cancelDismissDeadline()
        removeGeometryObservers()
        anchorWindow = nil
        anchorRectProvider = nil
        panel?.orderOut(nil)
        if window === panel || window == nil {
            window = nil
            isDismissing = false
        }
    }

    private func cancelDismissDeadline() {
        dismissDeadlineTask?.cancel()
        dismissDeadlineTask = nil
    }

    private func installGeometryObservers(for anchor: NSWindow) {
        removeGeometryObservers()
        let generation = presentationGeneration
        let center = NotificationCenter.default
        let screenObserver = center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.refitToAnchor()
            }
        }
        let moveObserver = center.addObserver(
            forName: NSWindow.didMoveNotification,
            object: anchor,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.refitToAnchor()
            }
        }
        let resizeObserver = center.addObserver(
            forName: NSWindow.didResizeNotification,
            object: anchor,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.refitToAnchor()
            }
        }
        geometryObservers = [screenObserver, moveObserver, resizeObserver]
    }

    private func removeGeometryObservers() {
        guard !geometryObservers.isEmpty else { return }
        let observers = geometryObservers
        geometryObservers.removeAll()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private static func framesMatch(_ lhs: NSRect, _ rhs: NSRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= tolerance
            && abs(lhs.origin.y - rhs.origin.y) <= tolerance
            && abs(lhs.size.width - rhs.size.width) <= tolerance
            && abs(lhs.size.height - rhs.size.height) <= tolerance
    }

    private func placementFrame(for halo: NSWindow) -> NSRect {
        let resolvedAnchor = anchorRectProvider?(halo)
        let anchorFrame: NSRect
        if let resolvedAnchor,
           !resolvedAnchor.isNull,
           !resolvedAnchor.isInfinite,
           resolvedAnchor.origin.x.isFinite,
           resolvedAnchor.origin.y.isFinite,
           resolvedAnchor.size.width.isFinite,
           resolvedAnchor.size.height.isFinite,
           resolvedAnchor.size.width > 0,
           resolvedAnchor.size.height > 0,
           resolvedAnchor.midX.isFinite,
           resolvedAnchor.midY.isFinite,
           resolvedAnchor.maxX.isFinite,
           resolvedAnchor.maxY.isFinite {
            anchorFrame = resolvedAnchor
        } else {
            anchorFrame = halo.frame
        }
        let screens = NSScreen.screens
        let haloCenter = CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
        let targetScreen: NSScreen?
        if let containingIndex = RadialPanelFrame.screenIndex(
            containing: haloCenter,
            in: screens.map(\.frame)
        ) {
            targetScreen = screens[containingIndex]
        } else if let owning = halo.screen, screens.contains(where: { $0 === owning }) {
            targetScreen = owning
        } else {
            targetScreen = NSScreen.main ?? screens.first
        }
        return Self.chipFrame(
            forHalo: anchorFrame,
            in: targetScreen?.visibleFrame ?? .zero,
            chipSize: Self.chipSize,
            panelSize: Self.panelSize
        )
    }

    public func refitToAnchor() {
        guard let panel = window,
              panel.isVisible,
              !isDismissing,
              let anchor = anchorWindow
        else { return }
        refitCount &+= 1
        let targetFrame = placementFrame(for: anchor)
        if !Self.framesMatch(panel.frame, targetFrame) {
            panel.setFrame(targetFrame, display: true)
        }
        let targetLevel = Self.panelLevel(over: anchor.level)
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
    }

    /// Keep the click-through first-summon tip strictly above the Halo wheel
    /// (`.popUpMenu`, 101) and Studio backdrop (100), while never dropping
    /// below `.floating + 1` when anchored over a lower-level window.
    internal static func panelLevel(over haloLevel: NSWindow.Level) -> NSWindow.Level {
        let aboveHalo = haloLevel.rawValue < .max ? haloLevel.rawValue + 1 : .max
        return NSWindow.Level(rawValue: max(NSWindow.Level.floating.rawValue + 1, aboveHalo))
    }

    func present(
        over halo: NSWindow,
        trigger: DoubleTapTrigger,
        anchorRectProvider: (@MainActor (NSWindow) -> NSRect)? = nil
    ) {
        // Tear down any prior or mid-dismiss panel before bumping the
        // generation so an in-flight fade completion or deadline fallback
        // cannot race with the new presentation.
        cancelDismissDeadline()
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        removeGeometryObservers()
        anchorWindow = nil
        self.anchorRectProvider = nil
        if let prior = window {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                prior.animator().alphaValue = 0
            }
            prior.orderOut(nil)
        }
        window = nil
        isDismissing = false
        presentationGeneration &+= 1
        let generation = presentationGeneration

        self.anchorRectProvider = anchorRectProvider
        let frame = placementFrame(for: halo)

        let w = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        w.level = Self.panelLevel(over: halo.level)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.canHide = false
        // Pass clicks through to Halo underneath — the tip is purely
        // informational, not interactive.
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: OnboardingChip(gestureFlow: trigger.gestureFlowHint))
        w.alphaValue = 0
        w.orderFrontRegardless()
        window = w
        anchorWindow = halo
        installGeometryObservers(for: halo)

        let rm = reduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.entranceDuration(reduceMotion: rm)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().alphaValue = 1
        }

        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.presentationGeneration == generation else { return }
                self.dismiss()
            }
        }
        autoDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.displaySeconds, execute: workItem)
    }

    private static func isFiniteRect(_ rect: NSRect) -> Bool {
        !rect.isNull
            && !rect.isInfinite
            && rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
            && rect.minX.isFinite
            && rect.minY.isFinite
            && rect.midX.isFinite
            && rect.midY.isFinite
            && rect.maxX.isFinite
            && rect.maxY.isFinite
    }

    /// Position the chip `18pt` below Halo by default, centered horizontally on
    /// `haloFrame.midX`; flip `18pt` above only when there isn't enough room
    /// below AND there is strictly more vertical space above `haloFrame` than
    /// below it (ties stay at the default below position so clamping does not
    /// push the chip on top of the wheel). Clamps both axes into `screenFrame`
    /// (with `8pt` inset) so the chip never overflows horizontally or
    /// vertically. Math is done in *chip* coordinates and converted to panel
    /// coordinates at the end so the chip's visible centre sits at the same
    /// place regardless of how much padding the panel carries for its shadow.
    /// Non-finite inputs are sanitized so the returned `NSRect` is always
    /// finite. When `screenFrame` is empty (`screen == nil`) or non-finite,
    /// screen clamping is skipped so coordinates stay anchored cleanly below
    /// `haloFrame`.
    internal static func chipFrame(
        forHalo haloFrame: NSRect,
        in screenFrame: NSRect,
        chipSize: NSSize,
        panelSize: NSSize
    ) -> NSRect {
        let gap: CGFloat = 18
        let edgeInset: CGFloat = 8

        let safeChipSize = NSSize(
            width: (chipSize.width.isFinite && chipSize.width >= 0) ? chipSize.width : Self.chipSize.width,
            height: (chipSize.height.isFinite && chipSize.height >= 0) ? chipSize.height : Self.chipSize.height
        )
        let safePanelSize = NSSize(
            width: (panelSize.width.isFinite && panelSize.width >= 0) ? panelSize.width : Self.panelSize.width,
            height: (panelSize.height.isFinite && panelSize.height >= 0) ? panelSize.height : Self.panelSize.height
        )

        let hasValidScreen = isFiniteRect(screenFrame) && screenFrame.size.width > 0 && screenFrame.size.height > 0
        let hasValidHalo = isFiniteRect(haloFrame)

        // Where the chip's centre should land.
        var chipCenterX: CGFloat
        var chipCenterY: CGFloat

        if hasValidHalo {
            chipCenterX = haloFrame.midX
            let rawBelowY = haloFrame.minY - safeChipSize.height / 2 - gap
            chipCenterY = rawBelowY.isFinite ? rawBelowY : (hasValidScreen ? screenFrame.midY : 0)
        } else if hasValidScreen {
            chipCenterX = screenFrame.midX
            chipCenterY = screenFrame.midY
        } else {
            chipCenterX = 0
            chipCenterY = 0
        }

        if hasValidScreen {
            if hasValidHalo {
                let belowSpace = haloFrame.minY - (screenFrame.minY + edgeInset)
                let aboveSpace = (screenFrame.maxY - edgeInset) - haloFrame.maxY
                let needed = safeChipSize.height + gap
                // Flip above only when below cannot fit chip + gap AND there is
                // strictly more room above than below; ties stay below.
                if belowSpace < needed && aboveSpace > belowSpace {
                    let rawAboveY = haloFrame.maxY + safeChipSize.height / 2 + gap
                    if rawAboveY.isFinite {
                        chipCenterY = rawAboveY
                    }
                }
            }
            // Clamp the chip horizontally to the visible screen.
            let minCenterX = screenFrame.minX + safeChipSize.width / 2 + edgeInset
            let maxCenterX = screenFrame.maxX - safeChipSize.width / 2 - edgeInset
            if minCenterX.isFinite && maxCenterX.isFinite && minCenterX <= maxCenterX {
                chipCenterX = max(minCenterX, min(maxCenterX, chipCenterX))
            } else {
                chipCenterX = screenFrame.midX
            }
            // Clamp vertically too so neither below nor above placement
            // overflows past the visible screen edges.
            let minCenterY = screenFrame.minY + safeChipSize.height / 2 + edgeInset
            let maxCenterY = screenFrame.maxY - safeChipSize.height / 2 - edgeInset
            if minCenterY.isFinite && maxCenterY.isFinite && minCenterY <= maxCenterY {
                chipCenterY = max(minCenterY, min(maxCenterY, chipCenterY))
            } else {
                chipCenterY = screenFrame.midY
            }
        }

        // Convert centre to panel origin (chip is centred inside the panel).
        let rawOriginX = chipCenterX - safePanelSize.width / 2
        let rawOriginY = chipCenterY - safePanelSize.height / 2
        let panelOrigin = NSPoint(
            x: rawOriginX.isFinite ? rawOriginX : 0,
            y: rawOriginY.isFinite ? rawOriginY : 0
        )
        return NSRect(origin: panelOrigin, size: safePanelSize)
    }
}

// MARK: - SwiftUI chip

struct OnboardingChip: View {
    internal struct ChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let opaqueFillOpacity: Double
        let glassBackingOpacity: Double
        let legacyBackingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let borderUsesPrimaryInk: Bool
    }

    internal struct KeycapBadgeStyle: Equatable, Sendable {
        let usesOpaqueBase: Bool
        let fillWhite: Double
        let fillOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let borderUsesLightInk: Bool
        let borderUsesPrimaryInk: Bool
    }

    let gestureFlow: String
    private let isHighContrastOverride: Bool?
    private let isReduceTransparencyOverride: Bool?

    @ObservedObject private var prefs: AppPreferences = .shared
    @State private var appear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat = 12

    init(
        gestureFlow: String,
        isHighContrast: Bool? = nil,
        isReduceTransparency: Bool? = nil
    ) {
        self.gestureFlow = gestureFlow
        self.isHighContrastOverride = isHighContrast
        self.isReduceTransparencyOverride = isReduceTransparency
    }

    private var effectiveHighContrast: Bool {
        Self.resolvedHighContrast(
            override: isHighContrastOverride,
            prefsHighContrast: prefs.highContrastWheel,
            systemContrast: colorSchemeContrast
        )
    }

    private var effectiveReduceTransparency: Bool {
        Self.resolvedReduceTransparency(
            override: isReduceTransparencyOverride,
            systemReduceTransparency: systemReduceTransparency
        )
    }

    internal static func resolvedHighContrast(
        override: Bool?,
        prefsHighContrast: Bool,
        systemContrast: ColorSchemeContrast
    ) -> Bool {
        override ?? (prefsHighContrast || systemContrast == .increased)
    }

    internal static func resolvedReduceTransparency(
        override: Bool?,
        systemReduceTransparency: Bool
    ) -> Bool {
        override ?? systemReduceTransparency
    }

    internal static func chromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false,
        isDark: Bool
    ) -> ChromeStyle {
        if reduceTransparency {
            let opaqueOpacity: Double = isDark ? 0.96 : 0.98
            return ChromeStyle(
                usesTranslucentMaterial: false,
                opaqueFillOpacity: opaqueOpacity,
                glassBackingOpacity: opaqueOpacity,
                legacyBackingOpacity: opaqueOpacity,
                borderOpacity: highContrast ? (isDark ? 0.60 : 0.48) : (isDark ? 0.28 : 0.22),
                borderWidth: highContrast ? 1.25 : 1.0,
                borderUsesPrimaryInk: false
            )
        }
        return ChromeStyle(
            usesTranslucentMaterial: true,
            opaqueFillOpacity: 0.0,
            glassBackingOpacity: highContrast ? (isDark ? 0.72 : 0.86) : 0.0,
            legacyBackingOpacity: highContrast ? (isDark ? 0.78 : 0.90) : (isDark ? 0.38 : 0.46),
            borderOpacity: highContrast ? (isDark ? 0.60 : 0.48) : 0.10,
            borderWidth: highContrast ? 1.25 : 0.6,
            borderUsesPrimaryInk: !highContrast
        )
    }

    internal static func keycapBadgeStyle(
        highContrast: Bool,
        reduceTransparency: Bool,
        isDark: Bool
    ) -> KeycapBadgeStyle {
        if reduceTransparency {
            let fillWhite: Double = isDark
                ? (highContrast ? 0.14 : 0.20)
                : (highContrast ? 0.96 : 0.90)
            return KeycapBadgeStyle(
                usesOpaqueBase: true,
                fillWhite: fillWhite,
                fillOpacity: 1.0,
                borderOpacity: highContrast ? (isDark ? 0.62 : 0.52) : (isDark ? 0.30 : 0.24),
                borderWidth: highContrast ? 1.0 : 0.75,
                borderUsesLightInk: isDark,
                borderUsesPrimaryInk: false
            )
        }
        return KeycapBadgeStyle(
            usesOpaqueBase: false,
            fillWhite: 0.0,
            fillOpacity: highContrast ? 0.16 : 0.10,
            borderOpacity: highContrast ? 0.35 : 0.0,
            borderWidth: highContrast ? 0.7 : 0.0,
            borderUsesLightInk: isDark,
            borderUsesPrimaryInk: true
        )
    }

    static func entryDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.22
    }

    static func initialOffsetY(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : -4
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let style = Self.chromeStyle(
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: isDark
        )
        let rimColor: Color = style.borderUsesPrimaryInk
            ? Color.primary.opacity(style.borderOpacity)
            : (isDark ? Color.white.opacity(style.borderOpacity) : Color.black.opacity(style.borderOpacity))

        chipSurface(isDark: isDark, style: style, rimColor: rimColor, rimWidth: style.borderWidth)
            .frame(width: 368, height: 86)
            // Two-layer shadow: a tight contact shadow + a much softer halo
            // that fades to transparent over 30+ points. The host panel has
            // 50pt of margin around the chip so the halo has room to die out
            // before it hits the panel's rectangular edge.
            .shadow(color: .black.opacity(effectiveHighContrast ? 0.26 : 0.16), radius: 4, x: 0, y: 2)
            .shadow(color: .black.opacity(effectiveHighContrast ? 0.20 : 0.12), radius: 22, x: 0, y: 10)
            // Outer container — centred in the larger panel.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(appear ? 1 : 0)
            .offset(y: appear ? 0 : Self.initialOffsetY(reduceMotion: reduceMotion))
            .onAppear {
                withAnimation(.easeOut(duration: Self.entryDuration(reduceMotion: reduceMotion))) {
                    appear = true
                }
            }
    }

    private var chipShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// Dual-branch glass surface per Halo's Liquid Glass rules, plus opaque
    /// Reduce Transparency branch:
    /// - Reduce Transparency: crisp opaque adaptive rounded rectangle + border
    ///   without `.glassEffect` or `VisualEffectBackground`.
    /// - macOS 26+: native `.glassEffect(.regular, in: chipShape)` applied
    ///   directly on `chipContent` (tint-free so AppKit off-screen
    ///   `cacheDisplay` stays clean), with High Contrast layering a crisp
    ///   backing plate in `.background` between content and glass, and the
    ///   rim stroke in `.overlay` outside the glass surface.
    /// - macOS 13–25: AppKit `VisualEffectBackground(.hudWindow, .behindWindow, .active)`
    ///   clipped to `chipShape` plus a theme tint fill so the non-activating
    ///   panel never flattens its blur.
    @ViewBuilder
    private func chipSurface(
        isDark: Bool,
        style: ChromeStyle,
        rimColor: Color,
        rimWidth: CGFloat
    ) -> some View {
        let backingColor: Color = isDark ? .black : .white
        if !style.usesTranslucentMaterial {
            let opaqueFill = isDark
                ? Color(.sRGB, red: 0.12, green: 0.13, blue: 0.16, opacity: style.opaqueFillOpacity)
                : Color(.sRGB, red: 0.95, green: 0.96, blue: 0.98, opacity: style.opaqueFillOpacity)
            chipContent
                .background {
                    chipShape
                        .fill(opaqueFill)
                        .allowsHitTesting(false)
                }
                .overlay(
                    chipShape
                        .strokeBorder(rimColor, lineWidth: rimWidth)
                        .allowsHitTesting(false)
                )
        } else if #available(macOS 26.0, *) {
            chipContent
                .background {
                    if style.glassBackingOpacity > 0 {
                        chipShape
                            .fill(backingColor.opacity(style.glassBackingOpacity))
                            .allowsHitTesting(false)
                    }
                }
                .glassEffect(.regular, in: chipShape)
                .overlay(
                    chipShape
                        .strokeBorder(rimColor, lineWidth: rimWidth)
                        .allowsHitTesting(false)
                )
        } else {
            chipContent
                .background {
                    ZStack {
                        VisualEffectBackground(
                            material: .hudWindow,
                            blendingMode: .behindWindow,
                            state: .active
                        )
                        .clipShape(chipShape)
                        .allowsHitTesting(false)
                        chipShape
                            .fill(backingColor.opacity(style.legacyBackingOpacity))
                            .allowsHitTesting(false)
                    }
                }
                .overlay(
                    chipShape
                        .strokeBorder(rimColor, lineWidth: rimWidth)
                        .allowsHitTesting(false)
                )
        }
    }

    private var chipContent: some View {
        let isDark = colorScheme == .dark
        let badgeStyle = Self.keycapBadgeStyle(
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency,
            isDark: isDark
        )
        let badgeFill: Color = badgeStyle.usesOpaqueBase
            ? Color(.sRGB, white: badgeStyle.fillWhite, opacity: badgeStyle.fillOpacity)
            : Color.primary.opacity(badgeStyle.fillOpacity)
        let badgeBorderColor: Color = badgeStyle.borderUsesPrimaryInk
            ? Color.primary.opacity(badgeStyle.borderOpacity)
            : (badgeStyle.borderUsesLightInk
                ? Color.white.opacity(badgeStyle.borderOpacity)
                : Color.black.opacity(badgeStyle.borderOpacity))
        let secondaryStyle: Color = effectiveHighContrast
            ? Color.primary.opacity(0.85)
            : Color.secondary

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(gestureFlow)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            HStack(spacing: 6) {
                Text("Center / ESC")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(badgeFill)
                            .allowsHitTesting(false)
                    )
                    .overlay {
                        if badgeStyle.borderWidth > 0 {
                            Capsule(style: .continuous)
                                .strokeBorder(badgeBorderColor, lineWidth: badgeStyle.borderWidth)
                                .allowsHitTesting(false)
                        }
                    }
                    .foregroundStyle(secondaryStyle)
                Text("cancel · digit keys jump · hold 2nd press")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryStyle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 368, height: 86, alignment: .leading)
    }
}
