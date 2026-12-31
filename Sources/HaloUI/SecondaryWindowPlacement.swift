import AppKit

/// Pure, finite-safe multi-display placement and window-lifecycle helpers
/// shared across Halo's secondary windows (Settings, Studio, Practice Arena,
/// Pin Picker, Welcome Guide, and the Onboarding tip overlay).
public enum SecondaryWindowPlacement {
    /// Explicit identifier for borderless secondary windows (such as
    /// `WelcomeOverlayPanel`) so they remain recognized as open secondary
    /// windows even when temporarily lowered to `.normal` (e.g. during
    /// Accessibility permission guidance).
    public static let secondaryWindowIdentifier = NSUserInterfaceItemIdentifier("com.halo.secondaryWindow")

    private static func isValidFiniteRect(_ rect: CGRect) -> Bool {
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

    /// Resolves the screen owning `point` via `RadialPanelFrame.screenIndex`,
    /// handling multi-display outer edges (`maxX` / `maxY`), shared borders,
    /// and nearest-display fallback before falling back to `fallback` or
    /// `screens.first`.
    @MainActor
    public static func screen(
        containing point: CGPoint,
        screens: [NSScreen] = NSScreen.screens,
        fallback: NSScreen? = NSScreen.main
    ) -> NSScreen? {
        if let index = RadialPanelFrame.screenIndex(containing: point, in: screens.map(\.frame)) {
            return screens[index]
        }
        return fallback ?? screens.first
    }

    /// Computes window chrome dimensions (title bar and border) for `styleMask`.
    @MainActor
    public static func chromeSize(for styleMask: NSWindow.StyleMask) -> CGSize {
        let probe = NSRect(x: 0, y: 0, width: 400, height: 400)
        let frame = NSWindow.frameRect(forContentRect: probe, styleMask: styleMask)
        return CGSize(
            width: max(0, frame.width - probe.width),
            height: max(0, frame.height - probe.height)
        )
    }

    /// Computes a centered window frame (content + chrome) that fits cleanly
    /// inside `visibleFrame` with `margin` breathing room on each edge.
    ///
    /// - Guards non-finite or degenerate inputs cleanly.
    /// - Relaxes `margin` gracefully when `visibleFrame` is smaller than
    ///   `2 * margin` or when needed to honor `minContentSize`.
    /// - Never returns a frame larger than `visibleFrame.size` or extending
    ///   past any edge of `visibleFrame`.
    public static func fittedFrame(
        preferredContentSize: CGSize,
        minContentSize: CGSize = .zero,
        chromeSize: CGSize = .zero,
        in visibleFrame: CGRect,
        margin: CGFloat = 16
    ) -> CGRect {
        let prefW = preferredContentSize.width.isFinite ? max(0, preferredContentSize.width) : 0
        let prefH = preferredContentSize.height.isFinite ? max(0, preferredContentSize.height) : 0
        let minW = minContentSize.width.isFinite ? max(0, minContentSize.width) : 0
        let minH = minContentSize.height.isFinite ? max(0, minContentSize.height) : 0
        let chromeW = chromeSize.width.isFinite ? max(0, chromeSize.width) : 0
        let chromeH = chromeSize.height.isFinite ? max(0, chromeSize.height) : 0
        let safeMargin = margin.isFinite ? max(0, margin) : 0

        let desiredContentW = max(prefW, minW)
        let desiredContentH = max(prefH, minH)

        guard isValidFiniteRect(visibleFrame) else {
            return CGRect(
                origin: .zero,
                size: CGSize(width: desiredContentW + chromeW, height: desiredContentH + chromeH)
            )
        }

        let availableW = visibleFrame.width > 2 * safeMargin
            ? visibleFrame.width - 2 * safeMargin
            : visibleFrame.width
        let availableH = visibleFrame.height > 2 * safeMargin
            ? visibleFrame.height - 2 * safeMargin
            : visibleFrame.height

        let marginedContentW = max(0, floor(availableW - chromeW))
        let marginedContentH = max(0, floor(availableH - chromeH))
        let hardMaxContentW = max(0, floor(visibleFrame.width - chromeW))
        let hardMaxContentH = max(0, floor(visibleFrame.height - chromeH))

        let effectiveMinW = min(minW, hardMaxContentW)
        let effectiveMinH = min(minH, hardMaxContentH)

        let maxContentW = max(effectiveMinW, marginedContentW)
        let maxContentH = max(effectiveMinH, marginedContentH)

        let contentW = min(desiredContentW, maxContentW)
        let contentH = min(desiredContentH, maxContentH)

        let frameW = min(visibleFrame.width, contentW + chromeW)
        let frameH = min(visibleFrame.height, contentH + chromeH)

        let rawOriginX = floor(visibleFrame.midX - frameW / 2)
        let rawOriginY = floor(visibleFrame.midY - frameH / 2)
        let originX = max(visibleFrame.minX, min(visibleFrame.maxX - frameW, rawOriginX))
        let originY = max(visibleFrame.minY, min(visibleFrame.maxY - frameH, rawOriginY))

        return CGRect(x: originX, y: originY, width: frameW, height: frameH)
    }

    /// Clamps an existing window `frame` into `visibleFrame`, shrinking its
    /// size only if it exceeds the available bounds and shifting its origin so
    /// titlebar and edges stay on-screen. Leaves already-contained finite
    /// frames untouched.
    public static func clampedFrame(
        _ frame: CGRect,
        in visibleFrame: CGRect,
        margin: CGFloat = 0
    ) -> CGRect {
        let frameHasFiniteOrigin = !frame.isNull
            && !frame.isInfinite
            && frame.origin.x.isFinite
            && frame.origin.y.isFinite
        let frameHasFiniteSize = !frame.isNull
            && !frame.isInfinite
            && frame.size.width.isFinite
            && frame.size.height.isFinite
            && frame.size.width >= 0
            && frame.size.height >= 0

        guard isValidFiniteRect(visibleFrame) else {
            if frameHasFiniteOrigin && frameHasFiniteSize {
                return frame
            }
            return .zero
        }

        let safeMargin = margin.isFinite ? max(0, margin) : 0
        let insetX = visibleFrame.width > 2 * safeMargin ? safeMargin : 0
        let insetY = visibleFrame.height > 2 * safeMargin ? safeMargin : 0
        let bounds = CGRect(
            x: visibleFrame.minX + insetX,
            y: visibleFrame.minY + insetY,
            width: visibleFrame.width - 2 * insetX,
            height: visibleFrame.height - 2 * insetY
        )

        let rawW = frameHasFiniteSize ? frame.size.width : 0
        let rawH = frameHasFiniteSize ? frame.size.height : 0
        let width = min(rawW, bounds.width)
        let height = min(rawH, bounds.height)

        let rawX = frameHasFiniteOrigin ? frame.origin.x : floor(bounds.midX - width / 2)
        let rawY = frameHasFiniteOrigin ? frame.origin.y : floor(bounds.midY - height / 2)
        let originX = max(bounds.minX, min(bounds.maxX - width, rawX))
        let originY = max(bounds.minY, min(bounds.maxY - height, rawY))

        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    /// Computes a safe, finite `contentMinSize` that fits inside
    /// `clampedFrameSize` after subtracting `chromeSize`. Shrinks gracefully on
    /// compact displays so AppKit does not resist `setFrame(_:display:)`, and
    /// restores `defaultMinContentSize` on larger displays.
    public static func clampedContentMinSize(
        defaultMinContentSize: CGSize,
        clampedFrameSize: CGSize,
        chromeSize: CGSize
    ) -> CGSize {
        let defaultW = defaultMinContentSize.width.isFinite ? max(1, defaultMinContentSize.width) : 1
        let defaultH = defaultMinContentSize.height.isFinite ? max(1, defaultMinContentSize.height) : 1
        let frameW = clampedFrameSize.width.isFinite ? max(0, clampedFrameSize.width) : 0
        let frameH = clampedFrameSize.height.isFinite ? max(0, clampedFrameSize.height) : 0
        let chromeW = chromeSize.width.isFinite ? max(0, chromeSize.width) : 0
        let chromeH = chromeSize.height.isFinite ? max(0, chromeSize.height) : 0

        let maxContentW = max(1, frameW - chromeW)
        let maxContentH = max(1, frameH - chromeH)
        return CGSize(
            width: min(defaultW, maxContentW),
            height: min(defaultH, maxContentH)
        )
    }

    /// Clamps a live secondary window into the visible bounds of its current
    /// (or fallback) display, updating `contentMinSize` first when provided so
    /// AppKit permits shrinking on compact screens and cleanly restores
    /// `defaultMinContentSize` when returning to a larger display.
    ///
    /// Defaults to `margin: 0` so edge-snapped, tiled, or zoomed windows that
    /// already fit inside `visibleFrame` are left completely untouched.
    @MainActor
    public static func clampWindowToVisibleScreen(
        _ window: NSWindow,
        defaultMinContentSize: CGSize? = nil,
        margin: CGFloat = 0
    ) {
        guard window.isVisible,
              !window.isMiniaturized,
              !window.styleMask.contains(.fullScreen)
        else { return }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let targetScreen: NSScreen?
        if let owning = window.screen, screens.contains(where: { $0 === owning }) {
            targetScreen = owning
        } else {
            let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
            targetScreen = screen(
                containing: center,
                screens: screens,
                fallback: NSScreen.main ?? screens.first
            )
        }
        guard let visibleFrame = targetScreen?.visibleFrame, isValidFiniteRect(visibleFrame) else { return }

        let safeMargin = margin.isFinite ? max(0, margin) : 0
        let insetX = visibleFrame.width > 2 * safeMargin ? safeMargin : 0
        let insetY = visibleFrame.height > 2 * safeMargin ? safeMargin : 0
        let availableFrameSize = CGSize(
            width: max(1, visibleFrame.width - 2 * insetX),
            height: max(1, visibleFrame.height - 2 * insetY)
        )

        let currentFrame = window.frame
        var clamped = clampedFrame(currentFrame, in: visibleFrame, margin: safeMargin)

        if let defaultMinContentSize {
            let contentSize = window.contentRect(forFrameRect: currentFrame).size
            let chrome = CGSize(
                width: max(0, currentFrame.width - contentSize.width),
                height: max(0, currentFrame.height - contentSize.height)
            )
            let nextMinSize = clampedContentMinSize(
                defaultMinContentSize: defaultMinContentSize,
                clampedFrameSize: availableFrameSize,
                chromeSize: chrome
            )
            let minFrameWidth = min(availableFrameSize.width, nextMinSize.width + chrome.width)
            let minFrameHeight = min(availableFrameSize.height, nextMinSize.height + chrome.height)
            if clamped.width < minFrameWidth || clamped.height < minFrameHeight {
                let expanded = CGRect(
                    x: clamped.origin.x,
                    y: clamped.origin.y,
                    width: max(clamped.width, minFrameWidth),
                    height: max(clamped.height, minFrameHeight)
                )
                clamped = clampedFrame(expanded, in: visibleFrame, margin: safeMargin)
            }
            if abs(window.contentMinSize.width - nextMinSize.width) > 0.5
                || abs(window.contentMinSize.height - nextMinSize.height) > 0.5 {
                window.contentMinSize = nextMinSize
            }
        }

        let liveFrame = window.frame
        let frameChanged = abs(clamped.origin.x - liveFrame.origin.x) > 0.5
            || abs(clamped.origin.y - liveFrame.origin.y) > 0.5
            || abs(clamped.size.width - liveFrame.size.width) > 0.5
            || abs(clamped.size.height - liveFrame.size.height) > 0.5
        if frameChanged {
            window.setFrame(clamped, display: true)
        }
    }

    /// Returns `true` when `window` is `ancestor` itself or attached to
    /// `ancestor` at any nesting depth through `sheetParent` and/or `parent`
    /// relationships. Uses a visited set to remain safe against any cycles.
    @MainActor
    internal static func isAttached(_ window: NSWindow, to ancestor: NSWindow) -> Bool {
        var stack: [NSWindow] = [window]
        var visited: Set<ObjectIdentifier> = [ObjectIdentifier(window)]
        while let current = stack.popLast() {
            if current === ancestor {
                return true
            }
            if let sheetParent = current.sheetParent,
               visited.insert(ObjectIdentifier(sheetParent)).inserted {
                stack.append(sheetParent)
            }
            if let parent = current.parent,
               visited.insert(ObjectIdentifier(parent)).inserted {
                stack.append(parent)
            }
        }
        return false
    }

    /// Returns `true` when any secondary window other than `closing` (and not
    /// attached to `closing` as a sheet or child window at any nesting depth)
    /// is still open (visible or miniaturized in the Dock), including
    /// borderless `.modalPanel` or `secondaryWindowIdentifier` overlays like
    /// `WelcomeOverlayPanel`. Excludes system/utility panels (`NSColorPanel`,
    /// `NSFontPanel`, and `.utilityWindow` `NSPanel`s) so an open color or
    /// font picker never strands Halo in `.regular` Dock activation policy
    /// after Settings or Studio closes. Used on window close to decide whether
    /// `NSApp.activationPolicy` can drop back to `.accessory`.
    @MainActor
    public static func hasVisibleSecondaryWindow(
        excluding closing: NSWindow?,
        in windows: [NSWindow] = NSApp.windows,
        includeMiniaturized: Bool = true
    ) -> Bool {
        windows.contains { window in
            if let closing, isAttached(window, to: closing) {
                return false
            }
            guard window.isVisible || (includeMiniaturized && window.isMiniaturized) else { return false }
            if window is NSColorPanel || window is NSFontPanel {
                return false
            }
            if let panel = window as? NSPanel, panel.styleMask.contains(.utilityWindow) {
                return false
            }
            return window.identifier == secondaryWindowIdentifier
                || window.styleMask.contains(.titled)
                || window.level == .modalPanel
        }
    }
}

/// Pure transition policy governing how `SettingsRootView.applyPendingFocus()`
/// reconciles external tab navigation with the Keyboard Shortcuts sheet and
/// modal-presentation availability.
public enum SettingsFocusTransitionPolicy {
    public struct Decision: Equatable, Sendable {
        public let shouldDismissShortcuts: Bool
        public let shouldPresentShortcuts: Bool

        public init(shouldDismissShortcuts: Bool, shouldPresentShortcuts: Bool) {
            self.shouldDismissShortcuts = shouldDismissShortcuts
            self.shouldPresentShortcuts = shouldPresentShortcuts
        }
    }

    public static func resolve(
        hasPendingSection: Bool,
        hasPendingShowShortcuts: Bool,
        isShowingShortcuts: Bool,
        canPresentModal: Bool
    ) -> Decision {
        if hasPendingSection {
            return Decision(
                shouldDismissShortcuts: isShowingShortcuts,
                shouldPresentShortcuts: false
            )
        }
        if hasPendingShowShortcuts {
            return Decision(
                shouldDismissShortcuts: false,
                shouldPresentShortcuts: !isShowingShortcuts && canPresentModal
            )
        }
        return Decision(shouldDismissShortcuts: false, shouldPresentShortcuts: false)
    }
}

/// Pure transition policy governing how `ActionsTab.applyFocusBundleID(_:)`
/// reconciles an incoming external app focus request (such as Action Arc's
/// `+ Add` chip or an Undo toast) with any active picker/editor sheet,
/// queued picker-to-editor handoff, or in-flight Finder reveal task.
public enum ActionsFocusTransitionPolicy {
    public struct Decision: Equatable, Sendable {
        public let shouldDismissSheet: Bool
        public let shouldClearPendingEditor: Bool
        public let shouldCancelRevealTask: Bool

        public init(
            shouldDismissSheet: Bool,
            shouldClearPendingEditor: Bool,
            shouldCancelRevealTask: Bool
        ) {
            self.shouldDismissSheet = shouldDismissSheet
            self.shouldClearPendingEditor = shouldClearPendingEditor
            self.shouldCancelRevealTask = shouldCancelRevealTask
        }
    }

    public static func resolve(
        hasActiveSheet: Bool,
        hasPendingEditor: Bool,
        hasActiveRevealTask: Bool,
        revealingBundleID: String? = nil,
        targetBundleID: String? = nil
    ) -> Decision {
        let shouldCancelReveal: Bool
        if !hasActiveRevealTask {
            shouldCancelReveal = false
        } else if let revealingBundleID, let targetBundleID {
            shouldCancelReveal = revealingBundleID != targetBundleID
        } else {
            shouldCancelReveal = true
        }
        return Decision(
            shouldDismissSheet: hasActiveSheet,
            shouldClearPendingEditor: hasPendingEditor,
            shouldCancelRevealTask: shouldCancelReveal
        )
    }
}

/// Pure lifecycle policy helpers for Halo Studio's reusable window, fullscreen
/// framing, generation cancellation, modal open/save panels, color panel
/// dismissal, and widget drag gesture isolation.
public enum StudioWindowLifecyclePolicy {
    public static func shouldRepositionOnShow(isFullScreen: Bool) -> Bool {
        !isFullScreen
    }

    public static func canCloseWindow(
        isSaving: Bool = false,
        isPresentingModalPanel: Bool
    ) -> Bool {
        !isSaving && !isPresentingModalPanel
    }

    public static func canSelectProfile(
        isSaving: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool = false,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isSaving
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canNavigatePetal(
        isImmersive: Bool,
        canEditDraft: Bool
    ) -> Bool {
        !isImmersive && canEditDraft
    }

    /// Returns `true` when Halo Studio's window-level `⌘[` / `⌘]` local key
    /// monitor should cycle per-app petals (layout-aware across ISO layouts and
    /// non-Latin IMEs via `KeyboardLayoutResolver.profileCycleDelta`).
    public static func canHandlePetalCycleShortcut(
        isWindowKey: Bool,
        hasAttachedSheet: Bool,
        hasInteractiveChild: Bool,
        isTextEditing: Bool,
        isImmersive: Bool,
        canEditDraft: Bool,
        isPetalTab: Bool,
        hasMultipleApps: Bool
    ) -> Bool {
        isWindowKey
            && !hasAttachedSheet
            && !hasInteractiveChild
            && !isTextEditing
            && !isImmersive
            && canEditDraft
            && isPetalTab
            && hasMultipleApps
    }

    public static func canInteractWithStageWheel(
        isImmersive: Bool,
        canEditDraft: Bool,
        isLoading: Bool,
        isSaving: Bool,
        isPresentingModalPanel: Bool,
        isToolSheetPresented: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        if !isImmersive {
            return canEditDraft
        }
        return !isLoading
            && !isSaving
            && !isPresentingModalPanel
            && !isToolSheetPresented
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
    }

    public static func canInteractWithStageWidgets(
        isImmersive: Bool,
        canEditDraft: Bool
    ) -> Bool {
        !isImmersive && canEditDraft
    }

    public static func canMutateInspectorDraft(
        canEditDraft: Bool
    ) -> Bool {
        canEditDraft
    }

    public static func canEnterContourHandles(
        canEditDraft: Bool,
        hasContour: Bool
    ) -> Bool {
        canEditDraft && hasContour
    }

    public static func canHandleParentEscape(
        isToolSheetPresented: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool = false
    ) -> Bool {
        !isToolSheetPresented && !isPresentingModalPanel && !hasActiveModalWindow
    }

    public static func shouldShowEditedPill(
        isLoading: Bool,
        isDraftModified: Bool
    ) -> Bool {
        !isLoading && isDraftModified
    }

    public static func shouldPreserveDraftThemeArtworkOnClose(
        isLoading: Bool,
        isProfileLoaded: Bool
    ) -> Bool {
        !isLoading && isProfileLoaded
    }

    public static func canCancelGeneration(isGenerating: Bool) -> Bool {
        isGenerating
    }

    public static func canPresentModalPanel(
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isPresentingModalPanel
            && !hasActiveModalWindow
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !isToolSheetPresented
    }

    public static func canDismissToolSheet(
        isGenerating: Bool,
        isPresentingModalPanel: Bool
    ) -> Bool {
        !isGenerating && !isPresentingModalPanel
    }

    public static func canEditToolSheetControls(
        isGenerating: Bool,
        isPresentingModalPanel: Bool
    ) -> Bool {
        !isGenerating && !isPresentingModalPanel
    }

    public static func canHandleToolSheetEscape(
        isGenerating _: Bool,
        isPresentingModalPanel: Bool
    ) -> Bool {
        !isPresentingModalPanel
    }

    public static func canRunToolFilePicker(
        isGenerating: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !isGenerating
            && !isPresentingModalPanel
            && !hasActiveModalWindow
    }

    public static func canExportTheme(
        isLoading: Bool,
        isSaving: Bool,
        isGenerating: Bool,
        isImporting: Bool,
        isExporting: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && !isGenerating
            && !isImporting
            && !isExporting
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canApplyTheme(
        isLoading: Bool,
        isSaving: Bool,
        isGenerating: Bool,
        isImporting: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && !isGenerating
            && !isImporting
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canOpenToolSheet(
        isLoading: Bool,
        isSaving: Bool,
        isGenerating: Bool,
        isImporting: Bool,
        isExporting: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && !isGenerating
            && !isImporting
            && !isExporting
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canEditComposerControls(
        isLoading: Bool,
        isSaving: Bool,
        isGenerating: Bool,
        isImporting: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && !isGenerating
            && !isImporting
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canTriggerGenerateShortcut(
        canStartGeneration: Bool,
        hasNonEmptyPrompt: Bool
    ) -> Bool {
        canStartGeneration && hasNonEmptyPrompt
    }

    public static func canEditDraft(
        isLoading: Bool,
        isSaving: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool = false,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: hasActiveModalWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: isToolSheetPresented
            )
    }

    public static func canStartGeneration(
        isTest: Bool,
        isLoading: Bool,
        isSaving: Bool,
        isGenerating: Bool,
        isImporting: Bool,
        isPresentingModalPanel: Bool,
        hasActiveModalWindow: Bool,
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        isToolSheetPresented: Bool = false
    ) -> Bool {
        !isLoading
            && !isSaving
            && !isGenerating
            && !isImporting
            && !isPresentingModalPanel
            && !hasActiveModalWindow
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && (isTest ? isToolSheetPresented : !isToolSheetPresented)
    }

    public static func shouldApplyToolFilePickerResult(
        isWindowOpen: Bool,
        isToolSheetPresented: Bool,
        isGenerating: Bool
    ) -> Bool {
        isWindowOpen && isToolSheetPresented && !isGenerating
    }

    public static func shouldContinueAfterProfileFilePanel(
        isWindowOpen: Bool,
        isSameProfile: Bool,
        profileExists: Bool,
        isSameEpoch: Bool
    ) -> Bool {
        isWindowOpen && isSameProfile && profileExists && isSameEpoch
    }

    public static func shouldDismissColorPanelOnClose(
        hasOtherVisibleSecondaryWindow _: Bool
    ) -> Bool {
        true
    }

    public static func shouldDismissColorPanelOnImmersiveChange(
        isImmersive: Bool
    ) -> Bool {
        isImmersive
    }

    public static func shouldDismissColorPanelOnGradientEndVisibilityChange(
        usesGradientEndColor: Bool
    ) -> Bool {
        !usesGradientEndColor
    }

    public static func shouldDismissColorPanelOnControlVisibilityChange(
        isOwnerTabActive: Bool,
        isControlVisible: Bool
    ) -> Bool {
        isOwnerTabActive && !isControlVisible
    }

    public static func widgetMoveGestureKey(isClock: Bool) -> String {
        isClock ? "move-widget-clock" : "move-widget-agents"
    }

    public static func shouldRunWidgetClockTimer(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldProcessLiveRefresh(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldReleaseDecodedArtworkOnClose() -> Bool {
        true
    }

    public enum PostApplyDeletedProfileAction: Equatable, Sendable {
        case selectFallback
        case deferRefresh
        case resetClosed
    }

    public static func postApplyDeletedProfileAction(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> PostApplyDeletedProfileAction {
        guard isWindowOpen else { return .resetClosed }
        if isMiniaturized || isSystemSuspended {
            return .deferRefresh
        }
        return .selectFallback
    }

    public static func shouldRetainDecodedArtworkAfterApply(
        isWindowOpen: Bool
    ) -> Bool {
        isWindowOpen
    }

    public static func shouldPublishApplyMessage(
        isWindowOpen: Bool
    ) -> Bool {
        isWindowOpen
    }

    /// Dismisses the shared AppKit color panel only if it already exists and is
    /// currently visible, avoiding lazy instantiation when it was never opened.
    @MainActor
    public static func dismissSharedColorPanelIfVisible() {
        if NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
    }
}

/// Pure drag-invalidation latch and safe gesture-exit policy shared between
/// `StudioHandles` and `StudioModel` for Halo Studio's petal contour handles.
public enum StudioContourHandleDragPolicy {
    /// True when `gestureKey` identifies an active petal contour handle drag.
    nonisolated public static func isContourHandleGestureKey(_ gestureKey: String?) -> Bool {
        gestureKey == "petal-shape-edge" || gestureKey == "petal-shape-shoulder"
    }

    /// Returns `true` when an in-flight contour handle drag has already been
    /// invalidated (for example by mid-drag Undo/Redo, Apply, profile switch,
    /// non-handle edit, or leaving contour handles) so `StudioHandles` drops
    /// trailing `.onChanged` frames from that physical gesture until it ends.
    nonisolated public static func shouldIgnoreDragFrame(
        isInvalidated: Bool,
        sessionToken: UInt64?,
        currentToken: UInt64,
        sessionProfileID: UUID?,
        currentProfileID: UUID
    ) -> Bool {
        if isInvalidated { return true }
        if let sessionToken, sessionToken != currentToken { return true }
        if let sessionProfileID, sessionProfileID != currentProfileID { return true }
        return false
    }

    /// Whether a token bump or profile switch should latch invalidation for the
    /// active physical contour handle drag until it finishes. Preserves an
    /// existing invalidation latch (`wasInvalidated`) across subsequent bumps
    /// or profile switches.
    nonisolated public static func shouldInvalidateActiveDrag(
        isDragging: Bool,
        hasActiveGesture: Bool,
        wasInvalidated: Bool = false
    ) -> Bool {
        isDragging || hasActiveGesture || wasInvalidated
    }

    /// Guards `StudioModel.editContourHandle` against stale session tokens,
    /// cross-profile writes, unloaded profiles, and non-editable states.
    nonisolated public static func shouldAcceptHandleEdit(
        targetProfileID: UUID,
        currentProfileID: UUID,
        isProfileLoaded: Bool,
        canEditDraft: Bool,
        sessionToken: UInt64,
        currentToken: UInt64
    ) -> Bool {
        canEditDraft
            && isProfileLoaded
            && targetProfileID == currentProfileID
            && sessionToken == currentToken
    }

    /// Returns `true` only when a non-invalidated local contour handle drag is
    /// exiting while the model's active continuous gesture is still a contour
    /// handle gesture, preventing handle exit/disappear from prematurely ending
    /// unrelated widget, slider, or color-picker gestures.
    nonisolated public static func shouldEndGestureOnHandleExit(
        hasActiveLocalDrag: Bool,
        isInvalidated: Bool,
        activeGestureKey: String?
    ) -> Bool {
        hasActiveLocalDrag
            && !isInvalidated
            && isContourHandleGestureKey(activeGestureKey)
    }
}

/// Pure modal-panel and error-alert presentation guards shared by secondary
/// sheets (`DiagnosticViewerSheet`, `ProfileCardSheet`) to prevent nested
/// app-modal sessions when an `NSSavePanel` or another `NSApp.modalWindow`
/// is already active.
public enum ModalAlertPresentationPolicy {
    public static func canPresentSavePanel(
        isPresentingSavePanel: Bool,
        hasActiveModalWindow: Bool,
        isSheetVisible: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isSheetVisible
            && !isPresentingSavePanel
            && !hasActiveModalWindow
            && !isMiniaturized
            && !isSystemSuspended
    }

    public static func canPresentDeferredSheet(
        isWindowOpen: Bool,
        isHostVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool
    ) -> Bool {
        isWindowOpen
            && isHostVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
    }

    public static func shouldPresentModalAlert(
        isSheetVisible: Bool = true,
        isPresentingSavePanel: Bool,
        hasActiveModalWindow: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isSheetVisible
            && !isPresentingSavePanel
            && !hasActiveModalWindow
            && !isMiniaturized
            && !isSystemSuspended
    }

    public static func shouldApplyModalPickerResult(
        isSheetVisible: Bool,
        hasFinished: Bool
    ) -> Bool {
        isSheetVisible && !hasFinished
    }

    public static func shouldApplyDeferredInitialFocus(
        isSheetVisible: Bool,
        hasFinished: Bool,
        isPresentingModalPanel: Bool,
        hasCurrentFocus: Bool
    ) -> Bool {
        isSheetVisible && !hasFinished && !isPresentingModalPanel && !hasCurrentFocus
    }

    public static func canRunSheetAction(
        hasFinished: Bool,
        isBusy: Bool,
        isPresentingModalPanel: Bool
    ) -> Bool {
        !hasFinished && !isBusy && !isPresentingModalPanel
    }

    public static func canPresentSettingsModal(
        hasActiveModalWindow: Bool,
        isWindowVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasAttachedSheet: Bool
    ) -> Bool {
        !hasActiveModalWindow
            && isWindowVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasAttachedSheet
    }
}

/// Pure presentation guards shared by Settings subviews (`ProfileBar`,
/// `BindingWheelView`) to keep local sheets, popovers, alerts, and
/// popover-to-sheet handoffs mutually exclusive with any other sheet or
/// app-modal window on Settings.
public enum SettingsModalPresentationPolicy {
    public static func canPresentLocalModal(
        hasLocalModal: Bool,
        isBusy: Bool = false,
        canPresentSettingsModal: Bool
    ) -> Bool {
        !hasLocalModal && !isBusy && canPresentSettingsModal
    }

    public static func canPresentSlotPicker(
        hasActivePicker: Bool,
        canPinSlot: Bool,
        canPresentSettingsModal: Bool
    ) -> Bool {
        !hasActivePicker && canPinSlot && canPresentSettingsModal
    }

    public static func canCompletePopoverToSheetHandoff(
        hasActiveEditing: Bool,
        hasActivePicker: Bool,
        isSameProfile: Bool,
        isSlotInBounds: Bool,
        canPinSlot: Bool,
        canPresentSettingsModal: Bool
    ) -> Bool {
        !hasActiveEditing
            && !hasActivePicker
            && isSameProfile
            && isSlotInBounds
            && canPinSlot
            && canPresentSettingsModal
    }

    /// One-shot submission guard for Settings confirmation sheets so rapid
    /// double-clicks or Return key-repeat bursts cannot fire the sheet's
    /// mutation twice while the sheet is dismissing.
    public static func canSubmitSheet(
        isMatchingSheetActive: Bool,
        hasSubmitted: Bool,
        isValid: Bool
    ) -> Bool {
        isMatchingSheetActive && !hasSubmitted && isValid
    }

    /// One-shot completion/dismissal guard for Settings sheets and pickers so
    /// rapid double-clicks, key-repeat bursts, or overlapping submit/cancel
    /// actions cannot fire the sheet's callback more than once while dismissing.
    public static func canFinishSheet(
        isMatchingSheetActive: Bool,
        hasFinished: Bool
    ) -> Bool {
        isMatchingSheetActive && !hasFinished
    }
}

/// Pure lifecycle policy governing when Settings → Controls may start or must
/// cancel global summon-hotkey capture so closing, minimizing, or suspending
/// macOS never leaves `AppDelegate`'s hotkey triggers paused.
public enum SettingsHotkeyCapturePolicy {
    public static func canStartCapture(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldCancelCapture(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !canStartCapture(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }
}

/// Pure shortcut-gating policy for `SettingsWindowController.handleKeyDown(_:)`
/// so window-level shortcuts (`⌘1`–`⌘7`, `⌘/` / `⌘?`) never fire while
/// Settings is unfocused, closed, minimized, system-suspended, obscured by a
/// sheet, child window, or app-modal session, capturing a hotkey, or editing text.
public enum SettingsWindowShortcutPolicy {
    public static func shouldHandleWindowShortcut(
        isTargetWindow: Bool,
        isKeyWindow: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasAttachedSheet: Bool,
        hasBlockingChildWindow: Bool,
        hasModalWindow: Bool,
        isCapturingHotkey: Bool,
        isEditingText: Bool
    ) -> Bool {
        isTargetWindow
            && isKeyWindow
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !hasAttachedSheet
            && !hasBlockingChildWindow
            && !hasModalWindow
            && !isCapturingHotkey
            && !isEditingText
    }
}

/// Pure visibility and idle-pause policy helpers for Halo's reusable Settings
/// window (`isReleasedWhenClosed = false`).
public enum SettingsWindowVisibilityPolicy {
    public static func shouldProcessBackgroundRefresh(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldProcessBackgroundRefresh(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        matchesSlotSource: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended && matchesSlotSource
    }

    public static func shouldRunWarmup(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldCommitOverflowMetadataWarmup(
        isTaskCancelled: Bool,
        isMatchingKey: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isTaskCancelled
            && isMatchingKey
            && shouldRunWarmup(
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended
            )
    }

    public static func shouldRunDoctorScan(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func canInitiateDoctorCleanup(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isApplyingCleanup: Bool,
        isScanning: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended && !isApplyingCleanup && !isScanning
    }

    public static func shouldRunImportPreviewMetadataWarmup(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasHydratedCurrentImport: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended && !hasHydratedCurrentImport
    }

    public static func shouldRunActionEditorMetadataWarmup(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasHydratedCurrentTarget: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended && !hasHydratedCurrentTarget
    }

    public static func canRunActionEditorTest(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldDeliverReassignmentToast(
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        isHostInteractive: Bool,
        isHostVisible: Bool,
        isMatchingActiveProfile: Bool
    ) -> Bool {
        !isTaskCancelled && isMatchingTaskID && isHostInteractive && isHostVisible && isMatchingActiveProfile
    }

    public static func shouldLoadDiagnosticLogs(
        isSheetVisible: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isSheetVisible && shouldProcessBackgroundRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    public static func shouldRunDiagnosticInsights(
        isSheetVisible: Bool,
        isInsightsTabSelected: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isSheetVisible
            && isInsightsTabSelected
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
    }

    public static func shouldDeliverInteractiveTabTaskResult(
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldTeardownTransientState(
        wasWindowOpen: Bool,
        isWindowOpen: Bool
    ) -> Bool {
        wasWindowOpen && !isWindowOpen
    }

    public static func shouldRefreshOnOpen(
        wasWindowOpen: Bool,
        isWindowOpen: Bool
    ) -> Bool {
        !wasWindowOpen && isWindowOpen
    }

    public static func shouldTeardownForCloseRevision(
        previousCloseRevision: UInt64,
        currentCloseRevision: UInt64
    ) -> Bool {
        currentCloseRevision != previousCloseRevision
    }

    public static func shouldSyncToastHostHidden(isWindowOpen: Bool) -> Bool {
        !isWindowOpen
    }

    public static func shouldPresentToast(isWindowOpen: Bool) -> Bool {
        isWindowOpen
    }

    public static func shouldDeliverExportFeedback(
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        isWindowOpen: Bool
    ) -> Bool {
        !isTaskCancelled && isMatchingTaskID && isWindowOpen
    }

    public static func shouldDeliverExportFeedback(
        isWindowOpen: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        isWindowOpen && startEpoch == currentEpoch
    }

    public static func shouldDeliverExportFeedback(
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        isWindowOpen: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        !isTaskCancelled && isMatchingTaskID && isWindowOpen && startEpoch == currentEpoch
    }

    public static func shouldRevealExportInFinder(
        isWindowOpen: Bool,
        isSheetVisible: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        isWindowOpen && isSheetVisible && !isMiniaturized && !isSystemSuspended
    }

    public static func canInitiateDiagnosticLogExport(
        isWindowOpen: Bool,
        isSheetVisible: Bool = true,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool = false,
        isExportBusy: Bool = false,
        isConfirmingReset: Bool = false
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
            && !isPresentingSavePanel
            && !isExportBusy
            && !isConfirmingReset
    }

    public static func canPerformDiagnosticForegroundSideEffect(
        isWindowOpen: Bool,
        isSheetVisible: Bool = true,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool = false
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
            && !isPresentingSavePanel
    }

    public static func shouldApplyWindowScopedSideEffect(
        isWindowOpen: Bool,
        isTaskCancelled: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        isWindowOpen && !isTaskCancelled && startEpoch == currentEpoch
    }

    public static func shouldApplyWindowScopedSideEffect(
        isWindowOpen: Bool,
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        isMatchingTaskID && shouldApplyWindowScopedSideEffect(
            isWindowOpen: isWindowOpen,
            isTaskCancelled: isTaskCancelled,
            startEpoch: startEpoch,
            currentEpoch: currentEpoch
        )
    }

    public static func shouldPresentImportPreview(
        isWindowOpen: Bool,
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        canPresentLocalModal: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        canPresentLocalModal && shouldApplyWindowScopedSideEffect(
            isWindowOpen: isWindowOpen,
            isTaskCancelled: isTaskCancelled,
            isMatchingTaskID: isMatchingTaskID,
            startEpoch: startEpoch,
            currentEpoch: currentEpoch
        )
    }

    public static func shouldApplyDoctorCleanup(
        isWindowOpen: Bool,
        isTaskCancelled: Bool,
        isMatchingGeneration: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        !isMiniaturized
            && !isSystemSuspended
            && shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowOpen,
                isTaskCancelled: isTaskCancelled,
                isMatchingTaskID: isMatchingGeneration,
                startEpoch: startEpoch,
                currentEpoch: currentEpoch
            )
    }

    public static func shouldCancelImportScanOnLifecycleChange(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isWindowOpen || isMiniaturized || isSystemSuspended
    }

    public static func shouldDeliverImportScanOutcome(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isTaskCancelled: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !isTaskCancelled
            && startEpoch == currentEpoch
    }

    public static func canInitiateSceneLaunch(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isLaunching: Bool,
        hasLaunchableApps: Bool
    ) -> Bool {
        isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !isLaunching
            && hasLaunchableApps
    }

    public static func shouldDeliverSceneLaunchSummary(
        isWindowOpen: Bool,
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        startEpoch: UInt64,
        currentEpoch: UInt64
    ) -> Bool {
        shouldApplyWindowScopedSideEffect(
            isWindowOpen: isWindowOpen,
            isTaskCancelled: isTaskCancelled,
            isMatchingTaskID: isMatchingTaskID,
            startEpoch: startEpoch,
            currentEpoch: currentEpoch
        )
    }

    public static func shouldCancelExportOnSheetDisappear(isWindowOpen: Bool) -> Bool {
        !isWindowOpen
    }

    public static func shouldCancelWindowScopedTaskOnTabDisappear(
        isWindowOpen: Bool,
        isHostToastVisible: Bool
    ) -> Bool {
        !(isWindowOpen && isHostToastVisible)
    }
}
