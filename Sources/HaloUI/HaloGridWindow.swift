import AppKit
import SwiftUI
import HaloCore

/// Pure appearance-name resolver honoring both Halo's user-chosen
/// `AppearanceMode` and macOS Increase Contrast (`accessibilityDisplayShouldIncreaseContrast`).
public enum HaloAppearancePolicy {
    public static func appearanceName(
        for mode: AppearanceMode,
        highContrast: Bool
    ) -> NSAppearance.Name? {
        switch mode {
        case .system:
            return nil
        case .light:
            return highContrast ? .accessibilityHighContrastAqua : .aqua
        case .dark:
            return highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua
        }
    }

    /// Resolves an `NSAppearance` for `mode` and `highContrast`.
    /// Falls back to `.aqua` / `.darkAqua` when `NSAppearance(named:)` returns
    /// `nil` for high-contrast names (macOS 13–14 per `NSAppearance.h`), so
    /// explicit Light/Dark modes never silently drop to `nil` (`.system`).
    public static func appearance(
        for mode: AppearanceMode,
        highContrast: Bool
    ) -> NSAppearance? {
        guard let preferred = appearanceName(for: mode, highContrast: highContrast) else {
            return nil
        }
        if let resolved = NSAppearance(named: preferred) {
            return resolved
        }
        switch mode {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }
}

/// Full-screen translucent NSPanel that hosts `HoneycombGridView`.
///
/// Sized to the screen's full `frame` (not `visibleFrame`) so the grid
/// covers the menu bar and Dock — watchOS Launchpad style. Activates
/// the app on summon so the AppDelegate's local key + scroll monitors
/// pick up ESC / Tab / arrow / scroll while the grid is on screen, and
/// hands focus back to the wheel panel (and ultimately to the launched
/// app) on dismiss.
///
/// Mirrors the lifecycle of `HaloWindow` — separate panel, but the same
/// summon / dismiss / order-out semantics so the AppDelegate can swap
/// between the two without reasoning about platform-specific window
/// mechanics in two places.
@MainActor
public final class HaloGridWindow {
    public let panel: NSPanel
    private let state: HaloState
    /// Halo windows other than the grid panel that were visible at
    /// summon time — same trick `HaloWindow` uses on macOS 12 / 13 so
    /// `NSApp.activate(ignoringOtherApps:)` doesn't haul Settings up
    /// with the overlay.
    internal private(set) var hiddenForSummon: [NSWindow] = []
    /// Bumped on every summon and dismiss. A fade-out that finishes after the
    /// grid was summoned again or dismissed immediately must not order out
    /// the new presentation.
    private var presentation: UInt = 0
    private var pendingDismissPresentation: UInt?
    nonisolated(unsafe) private var dismissDeadlineTask: Task<Void, Never>?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?
    internal private(set) var appliedDarkAppearanceName: NSAppearance.Name = .darkAqua
    internal var hasActiveDismissDeadlineTask: Bool {
        dismissDeadlineTask != nil
    }

    private var isDismissing: Bool { pendingDismissPresentation != nil }
    /// Test hook mirroring `HaloWindow.reduceMotionOverride` so unit tests can
    /// exercise both normal and Reduce Motion paths deterministically.
    internal var reduceMotionOverride: Bool?

    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// 60 fps cursor poll that drives the hovered-app selection while the
    /// grid is up. SwiftUI `.onHover` inside the borderless panel is
    /// shadowed by the full-frame pan gesture, so we resolve hover the same
    /// way the wheel does — poll `NSEvent.mouseLocation` and hit-test.
    nonisolated(unsafe) private var hoverTimer: Timer?
    internal private(set) var lastHoverLocation: CGPoint?

    public init(state: HaloState) {
        self.state = state
        let initialFrame = NSScreen.main?.frame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // `HaloOverlayPanel` forces `canBecomeKey = true` so a borderless
        // `.nonactivatingPanel` can still take key focus — the grid needs it
        // for ESC / Tab delivery.
        let panel = HaloOverlayPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        // Required for SwiftUI `.onHover` inside a borderless nonactivating
        // panel to fire as the cursor moves between cells. Without this the
        // panel never delivers mouseMoved, so `selectedBundleID` only
        // updates on click and the bottom name badge appears "stuck".
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = false
        // Lock the ALL Launchpad overlay to dark appearance (honoring macOS
        // Increase Contrast) so the `.hudWindow` backdrop, macOS 26 Liquid
        // Glass capsules, and `ProfileTabBar` stay coherent even when macOS or
        // Halo Settings uses Light Mode.
        let rootView = HoneycombGridView(state: state)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
        let host = NSHostingView(rootView: rootView)
        host.frame = initialFrame
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        self.panel = panel
        applyDarkAppearance(
            highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )

        self.screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refitToCurrentScreen()
            }
        }

        self.accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyDarkAppearance(
                    highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                )
            }
        }
    }

    nonisolated public static func resolvedDarkAppearanceName(
        highContrast: Bool
    ) -> NSAppearance.Name {
        highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua
    }

    internal func applyDarkAppearance(highContrast: Bool) {
        let preferredName = Self.resolvedDarkAppearanceName(highContrast: highContrast)
        appliedDarkAppearanceName = preferredName
        let appearance = NSAppearance(named: preferredName) ?? NSAppearance(named: .darkAqua)
        panel.appearance = appearance
        panel.contentView?.appearance = appearance
    }

    private struct TeardownHandles: @unchecked Sendable {
        let timer: Timer?
        let screenObserver: NSObjectProtocol?
        let accessibilityObserver: NSObjectProtocol?
    }

    deinit {
        dismissDeadlineTask?.cancel()
        let handles = TeardownHandles(
            timer: hoverTimer,
            screenObserver: screenObserver,
            accessibilityObserver: accessibilityObserver
        )
        guard handles.timer != nil
            || handles.screenObserver != nil
            || handles.accessibilityObserver != nil
        else { return }
        let cleanup: @MainActor () -> Void = {
            if let observer = handles.screenObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            if let observer = handles.accessibilityObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            handles.timer?.invalidate()
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(cleanup)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(cleanup)
            }
        }
    }

    internal func refitToCurrentScreen() {
        guard panel.isVisible, !isDismissing else { return }
        let screens = NSScreen.screens
        let fallbackScreen = NSScreen.main ?? screens.first
        let currentScreen: NSScreen?
        if let owning = panel.screen, screens.contains(where: { $0 === owning }) {
            currentScreen = owning
        } else {
            let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            currentScreen = SecondaryWindowPlacement.screen(
                containing: center,
                screens: screens,
                fallback: fallbackScreen
            ) ?? fallbackScreen
        }
        guard let screen = currentScreen else { return }
        let frame = screen.frame
        let visible = screen.visibleFrame
        let menuBarInset = max(0, frame.maxY - visible.maxY)
        if state.gridState.menuBarInset != menuBarInset {
            state.gridState.menuBarInset = menuBarInset
        }
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: - Summon / dismiss

    nonisolated private static func isValidFiniteRect(_ rect: CGRect) -> Bool {
        !rect.isNull
            && !rect.isInfinite
            && !rect.isEmpty
            && rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
            && rect.size.width > 0
            && rect.size.height > 0
            && rect.minX.isFinite
            && rect.minY.isFinite
            && rect.maxX.isFinite
            && rect.maxY.isFinite
    }

    nonisolated private static func matchingScreenIndex(
        for target: CGRect,
        in screenFrames: [CGRect]
    ) -> Int? {
        guard isValidFiniteRect(target) else { return nil }
        if let exact = screenFrames.firstIndex(where: { isValidFiniteRect($0) && $0 == target }) {
            return exact
        }
        let tolerance: CGFloat = 0.5
        return screenFrames.firstIndex { rect in
            isValidFiniteRect(rect)
                && abs(rect.origin.x - target.origin.x) <= tolerance
                && abs(rect.origin.y - target.origin.y) <= tolerance
                && abs(rect.size.width - target.size.width) <= tolerance
                && abs(rect.size.height - target.size.height) <= tolerance
        }
    }

    /// Pure target-display resolver for summoning the ALL grid.
    ///
    /// Resolution order:
    /// 1. `preferredScreenFrame` when non-nil, valid/finite, and present in `screenFrames`
    ///    (preserves multi-display parity when transitioning from Wheel → ALL).
    /// 2. Display containing `cursor` via `RadialPanelFrame.screenIndex` (preserving
    ///    shared-border half-open ownership and inclusive outer edges).
    /// 3. Display matching `mainScreenFrame` when `cursor` is off-screen or non-finite.
    /// 4. First valid finite screen frame, or nil when none is valid.
    nonisolated public static func resolveTargetScreenIndex(
        preferredScreenFrame: CGRect?,
        cursor: CGPoint,
        screenFrames: [CGRect],
        mainScreenFrame: CGRect?
    ) -> Int? {
        guard !screenFrames.isEmpty else { return nil }
        if let preferred = preferredScreenFrame,
           let preferredIndex = matchingScreenIndex(for: preferred, in: screenFrames) {
            return preferredIndex
        }
        if cursor.x.isFinite, cursor.y.isFinite,
           screenFrames.contains(where: { RadialPanelFrame.containsInclusive($0, point: cursor) }),
           let cursorIndex = RadialPanelFrame.screenIndex(containing: cursor, in: screenFrames) {
            return cursorIndex
        }
        if let main = mainScreenFrame,
           let mainIndex = matchingScreenIndex(for: main, in: screenFrames) {
            return mainIndex
        }
        return screenFrames.firstIndex(where: isValidFiniteRect)
    }

    /// Show the grid on `preferredScreen` when live (preserving multi-display
    /// parity on Wheel → ALL transitions) or otherwise whichever screen the
    /// cursor lives on, covering the full display (`screen.frame`, including
    /// the menu bar and Dock) to match `StudioBackdropPanel`. Activates Halo
    /// so local NSEvent monitors fire (ESC / Tab / scroll). The fade-in mirrors
    /// `HaloWindow.summon`'s 0.16s alpha so the cross-fade between wheel and
    /// grid reads as one motion.
    public func summon(preferredScreen: NSScreen? = nil) {
        let cursor = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screen = Self.resolveTargetScreenIndex(
            preferredScreenFrame: preferredScreen?.frame,
            cursor: cursor,
            screenFrames: screens.map(\.frame),
            mainScreenFrame: NSScreen.main?.frame
        ).map { screens[$0] }
        let frame: NSRect
        if let screen {
            frame = screen.frame
            let visible = screen.visibleFrame
            state.gridState.menuBarInset = max(0, frame.maxY - visible.maxY)
        } else {
            let current = panel.frame
            frame = (current.width > 0 && current.height > 0)
                ? current
                : NSRect(x: 0, y: 0, width: 1440, height: 900)
            state.gridState.menuBarInset = 0
        }
        panel.setFrame(frame, display: true)

        cancelDismissDeadline()
        pendingDismissPresentation = nil
        presentation &+= 1
        panel.ignoresMouseEvents = false
        panel.alphaValue = 0
        if NSApp?.isHidden == true {
            NSApp?.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            // Only visible top-level standard windows (Settings, Studio,
            // Practice) need hiding; panels, NSStatusBarWindow, sheets, and
            // child windows stay put.
            let toHide = HaloWindow.windowsToHideForSummon(from: NSApp.windows)
            mergeHiddenForSummon(toHide)
            for win in toHide { win.orderOut(nil) }
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.makeKey()

        startHoverTimer()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.05 : 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func startHoverTimer() {
        hoverTimer?.invalidate()
        lastHoverLocation = NSEvent.mouseLocation
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func stopHoverTimer() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        lastHoverLocation = nil
    }

    /// Pure policy deciding whether a 60 Hz hover poll tick should record
    /// `lastHoverLocation` and run hit-testing.
    ///
    /// Checking `!isPointerSelectionPaused` before overwriting
    /// `lastHoverLocation` prevents pointer motion during bloom, lens glide,
    /// or an open context menu from being swallowed while selection is paused.
    internal static func shouldProcessHoverPoll(
        isPanelVisible: Bool,
        isGridMode: Bool,
        isPointerSelectionPaused: Bool,
        mouse: CGPoint,
        lastHoverLocation: CGPoint?
    ) -> Bool {
        isPanelVisible
            && isGridMode
            && !isPointerSelectionPaused
            && mouse != lastHoverLocation
    }

    /// Convert the global cursor to the hosting view's coordinates (top-left
    /// origin, y-down to match SwiftUI) and let `GridState` resolve which
    /// app is under it. `HoneycombGridView` writes its projected cell frames
    /// into `gridState.cellFrames` in the same coordinate space.
    private func updateHover() {
        pollHover(mouse: NSEvent.mouseLocation)           // screen, y-up
    }

    internal func pollHover(mouse: CGPoint) {
        // Gate on `isPointerSelectionPaused` BEFORE updating `lastHoverLocation`
        // so pointer motion during bloom, lens glide, or an open context menu
        // is processed on the first tick after the pause clears, while a
        // stationary cursor still never hijacks keyboard/search selection.
        guard Self.shouldProcessHoverPoll(
            isPanelVisible: panel.isVisible,
            isGridMode: state.isGridMode,
            isPointerSelectionPaused: state.gridState.isPointerSelectionPaused,
            mouse: mouse,
            lastHoverLocation: lastHoverLocation
        ) else { return }
        lastHoverLocation = mouse
        let f = panel.frame
        guard RadialPanelFrame.containsInclusive(f, point: mouse) else {
            state.gridState.clearHoverFromOutsidePanel()
            return
        }
        // Panel origin is bottom-left (y-up). SwiftUI view space is
        // top-left (y-down): flip y within the panel height.
        let localX = mouse.x - f.minX
        let localY = f.maxY - mouse.y
        let topSafeInset = GridState.viewportTopSafeInset(
            profilePillCount: state.profilePills.count,
            menuBarInset: state.gridState.menuBarInset,
            panelScale: HaloUI.Geometry.panelScale
        )
        state.gridState.hoverSelect(
            at: CGPoint(x: localX, y: localY),
            viewSize: f.size,
            topSafeInset: topSafeInset
        )
    }

    /// Hide the grid, optionally with a fade-out. The fade matches the
    /// wheel's dismiss timing (0.18s ease-in) so a Tab off-and-on of
    /// the ALL profile feels like a single coherent transition.
    public func dismiss(animated: Bool = true, restoreHiddenWindows: Bool = false) {
        stopHoverTimer()
        panel.ignoresMouseEvents = true
        if animated {
            presentation &+= 1
            let presentation = self.presentation
            pendingDismissPresentation = presentation
            let duration: TimeInterval = reduceMotion ? 0.05 : 0.16
            let fadingPanel = self.panel
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                fadingPanel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak fadingPanel] in
                Task { @MainActor in
                    guard let self else {
                        fadingPanel?.orderOut(nil)
                        return
                    }
                    self.finishDismiss(presentation: presentation)
                }
            })
            cancelDismissDeadline()
            dismissDeadlineTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((duration + 0.06) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.finishDismiss(presentation: presentation)
            }
        } else {
            // Bump presentation first so any in-flight animated dismiss
            // completion handler is invalidated before cancelling its fade.
            cancelDismissDeadline()
            pendingDismissPresentation = nil
            presentation &+= 1
            panel.orderOut(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                panel.animator().alphaValue = 1
            }
            panel.alphaValue = 1
            if !state.isGridMode {
                state.gridState.endVisit()
            }
        }
        // Restore any Halo windows we hid on summon (macOS 12 / 13 path).
        // On cancel, bring them back with `orderFront(nil)`; on commit or
        // external actions, return them with `orderBack(nil)` so they stay
        // reachable in Mission Control / `⌘\`` without stealing focus or
        // popping over the Wheel.
        let hidden = takeHiddenForSummon()
        HaloWindow.restoreHiddenWindows(hidden, restoreToFront: restoreHiddenWindows)
    }

    private func finishDismiss(presentation: UInt) {
        // Tab out of ALL and straight back in: the new summon
        // owns the panel now.
        guard pendingDismissPresentation == presentation, self.presentation == presentation else { return }
        pendingDismissPresentation = nil
        cancelDismissDeadline()
        panel.orderOut(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        if !state.isGridMode {
            state.gridState.endVisit()
        }
    }

    private func cancelDismissDeadline() {
        dismissDeadlineTask?.cancel()
        dismissDeadlineTask = nil
    }

    /// Atomically drains the macOS 13 `hiddenForSummon` list and clears storage
    /// so `GridModeController` can transfer ownership across Wheel ↔ ALL
    /// transitions without restoring any window twice.
    public func takeHiddenForSummon() -> [NSWindow] {
        let taken = hiddenForSummon
        hiddenForSummon.removeAll()
        return taken
    }

    /// Merges windows into the macOS 13 `hiddenForSummon` list without wiping
    /// existing entries or duplicating windows by object identity (`===`). Used
    /// both on summon and during Wheel ↔ ALL handoffs in `GridModeController`.
    public func mergeHiddenForSummon(_ windows: [NSWindow]) {
        hiddenForSummon = Self.mergeHiddenWindows(
            existing: hiddenForSummon,
            newlyVisible: windows
        )
    }

    /// Merge newly visible windows into an existing `hiddenForSummon` list
    /// without wiping previously hidden windows or duplicating entries by
    /// object identity (`===`).
    internal static func mergeHiddenWindows(
        existing: [NSWindow],
        newlyVisible: [NSWindow]
    ) -> [NSWindow] {
        var merged = existing
        for win in newlyVisible where !merged.contains(where: { $0 === win }) {
            merged.append(win)
        }
        return merged
    }
}
