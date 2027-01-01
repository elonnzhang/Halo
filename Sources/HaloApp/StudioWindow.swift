import AppKit
import SwiftUI
import HaloCore
import HaloUI

@MainActor
final class StudioWindowController: NSObject, NSWindowDelegate {
    private static let preferredContentSize = NSSize(width: 1140, height: 760)
    private static let minContentSize = NSSize(width: 900, height: 600)

    private let window: NSWindow
    private let model: StudioModel
    private var systemSuspendState = SystemSuspendState()
    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceSystemObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var distributedSystemObservers: [NSObjectProtocol] = []

    private struct SystemObserverTeardownHandles: @unchecked Sendable {
        let workspace: [NSObjectProtocol]
        let distributed: [NSObjectProtocol]
        let keyMonitor: Any?
    }

    init(prefs: AppPreferences, storage: StudioStorage, activity: StudioActivity,
         snapshot: @escaping (BindingProfile, [String]?) -> WheelSlotSnapshot,
         applied: @escaping (UUID, StudioArtwork) -> Void) {
        model = StudioModel(prefs: prefs, storage: storage, activity: activity, snapshot: snapshot, applied: applied)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.preferredContentSize),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = NSLocalizedString("Halo Studio", comment: "Theme editor title")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = .fullScreenPrimary
        window.delegate = self
        let win = window
        let host = NSHostingController(rootView: StudioEditor(
            model: model,
            prefs: prefs,
            isWindowOpen: { [weak win] in win?.isVisible == true || win?.isMiniaturized == true }
        ) { [weak self] in
            self?.window.toggleFullScreen(nil)
        })
        host.sizingOptions = []
        window.contentViewController = host
        window.contentMinSize = Self.minContentSize
        window.setContentSize(Self.preferredContentSize)
        window.center()
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        let handles = SystemObserverTeardownHandles(
            workspace: workspaceSystemObservers,
            distributed: distributedSystemObservers,
            keyMonitor: keyMonitor
        )
        if !handles.workspace.isEmpty || !handles.distributed.isEmpty || handles.keyMonitor != nil {
            let cleanup: @MainActor () -> Void = {
                let workspaceCenter = NSWorkspace.shared.notificationCenter
                for observer in handles.workspace {
                    workspaceCenter.removeObserver(observer)
                }
                let distributedCenter = DistributedNotificationCenter.default()
                for observer in handles.distributed {
                    distributedCenter.removeObserver(observer)
                }
                if let monitor = handles.keyMonitor {
                    NSEvent.removeMonitor(monitor)
                }
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(cleanup)
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated(cleanup)
                }
            }
        }
    }

    func show() {
        let wasOpen = window.isVisible || window.isMiniaturized
        if !wasOpen {
            _ = systemSuspendState.clearAll()
            model.open(activeProfileID: model.prefs.activeProfileID)
            positionOnCurrentScreen()
        }
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized {
            window.deminiaturize(nil)
            model.setMiniaturized(false)
        }
        clearSystemSuspendIfNeeded()
        window.makeKeyAndOrderFront(nil)
        if wasOpen {
            clampToScreenIfNeeded()
        }
        installKeyMonitor()
        installScreenObserver()
        installSystemLifecycleObservers()
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }
        let mods = HotkeyModifiers(nsEventFlags: event.modifierFlags)
        guard mods == .command,
              let delta = KeyboardLayoutResolver.profileCycleDelta(
                  characters: event.characters,
                  charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                  keyCode: Int(event.keyCode)
              )
        else {
            return event
        }
        let hasAttachedSheet = window.attachedSheet != nil || !window.sheets.isEmpty
        let hasInteractiveChild = (window.childWindows ?? []).contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.canBecomeKey
        }
        let isTextEditing = window.firstResponder is NSTextView
        guard StudioWindowLifecyclePolicy.canHandlePetalCycleShortcut(
            isWindowKey: window.isKeyWindow,
            hasAttachedSheet: hasAttachedSheet,
            hasInteractiveChild: hasInteractiveChild,
            isTextEditing: isTextEditing,
            isImmersive: model.immersive,
            canEditDraft: model.canEditDraft && NSApp?.modalWindow == nil,
            isPetalTab: model.tab == .petal,
            hasMultipleApps: model.profileUniqueApps.count > 1
        ) else {
            return event
        }
        if !event.isARepeat {
            model.stepPetal(forward: delta > 0)
        }
        return nil
    }

    private func positionOnCurrentScreen() {
        guard StudioWindowLifecyclePolicy.shouldRepositionOnShow(
            isFullScreen: window.styleMask.contains(.fullScreen)
        ) else { return }
        let screen = SecondaryWindowPlacement.screen(containing: NSEvent.mouseLocation)
        guard let visible = screen?.visibleFrame else { return }
        let chrome = SecondaryWindowPlacement.chromeSize(for: window.styleMask)
        let fitted = SecondaryWindowPlacement.fittedFrame(
            preferredContentSize: Self.preferredContentSize,
            minContentSize: Self.minContentSize,
            chromeSize: chrome,
            in: visible,
            margin: 16
        )
        window.contentMinSize = SecondaryWindowPlacement.clampedContentMinSize(
            defaultMinContentSize: Self.minContentSize,
            clampedFrameSize: fitted.size,
            chromeSize: chrome
        )
        window.setFrame(fitted, display: true)
    }

    private func installScreenObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clampToScreenIfNeeded()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func handleSystemSuspend(reason: SystemSuspendState) {
        guard model.isWindowOpen else { return }
        guard systemSuspendState.suspend(reason) else { return }
        model.setSystemSuspended(true)
    }

    private func handleSystemResume(reason: SystemSuspendState) {
        guard systemSuspendState.resume(reason) else { return }
        model.setSystemSuspended(false)
    }

    private func clearSystemSuspendIfNeeded() {
        let didResume = systemSuspendState.clearAll()
        if didResume || model.isSystemSuspended {
            model.setSystemSuspended(false)
        }
    }

    private func installSystemLifecycleObservers() {
        removeSystemLifecycleObservers()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let suspendNotifications: [(Notification.Name, SystemSuspendState)] = [
            (NSWorkspace.willSleepNotification, .systemAsleep),
            (NSWorkspace.screensDidSleepNotification, .displaysAsleep),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive),
        ]
        for (name, reason) in suspendNotifications {
            let token = workspaceCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemSuspend(reason: reason)
                }
            }
            workspaceSystemObservers.append(token)
        }
        let resumeNotifications: [(Notification.Name, SystemSuspendState)] = [
            (NSWorkspace.didWakeNotification, .systemAsleep),
            (NSWorkspace.screensDidWakeNotification, .displaysAsleep),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive),
        ]
        for (name, reason) in resumeNotifications {
            let token = workspaceCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemResume(reason: reason)
                }
            }
            workspaceSystemObservers.append(token)
        }

        let distributedCenter = DistributedNotificationCenter.default()
        let screenLockedToken = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspend(reason: .screenLocked)
            }
        }
        distributedSystemObservers.append(screenLockedToken)

        let screenUnlockedToken = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemResume(reason: .screenLocked)
            }
        }
        distributedSystemObservers.append(screenUnlockedToken)
    }

    private func removeSystemLifecycleObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceSystemObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceSystemObservers.removeAll()
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedSystemObservers {
            distributedCenter.removeObserver(observer)
        }
        distributedSystemObservers.removeAll()
    }

    private func clampToScreenIfNeeded() {
        SecondaryWindowPlacement.clampWindowToVisibleScreen(
            window,
            defaultMinContentSize: Self.minContentSize
        )
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        model.immersive = true
        if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnImmersiveChange(isImmersive: true) {
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
    }
    func windowWillExitFullScreen(_ notification: Notification) { model.immersive = false }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { model.immersive = false }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        model.immersive = true
        if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnImmersiveChange(isImmersive: true) {
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
    }
    func windowDidMiniaturize(_ notification: Notification) {
        model.endNonWidgetGesture()
        model.setMiniaturized(true)
        StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let target = notification.object as? NSWindow, target === window else { return }
        clearSystemSuspendIfNeeded()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        model.setMiniaturized(false)
        clearSystemSuspendIfNeeded()
        clampToScreenIfNeeded()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        StudioWindowLifecyclePolicy.canCloseWindow(
            isSaving: model.saving,
            isPresentingModalPanel: model.isPresentingModalPanel
        )
    }

    func windowWillClose(_ notification: Notification) {
        _ = systemSuspendState.clearAll()
        removeKeyMonitor()
        removeScreenObserver()
        removeSystemLifecycleObservers()
        model.prepareForClose()
        let hasOtherVisible = SecondaryWindowPlacement.hasVisibleSecondaryWindow(excluding: window)
        if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnClose(
            hasOtherVisibleSecondaryWindow: hasOtherVisible
        ) {
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
        if !hasOtherVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

private struct StudioEditor: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var prefs: AppPreferences
    let isWindowOpen: @MainActor () -> Bool
    let togglePreview: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var composerExpanded = false
    @FocusState private var composerFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            if !model.immersive { toolbar }
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 12) {
                    StudioStage(model: model)
                        .frame(minHeight: 300)
                        .layoutPriority(1)
                        .clipShape(RoundedRectangle(cornerRadius: model.immersive ? 0 : SettingsRadius.outerCard, style: .continuous))
                        .overlay {
                            if !model.immersive {
                                RoundedRectangle(cornerRadius: SettingsRadius.outerCard, style: .continuous)
                                    .strokeBorder(SettingsLayout.groupStroke, lineWidth: 0.75)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            fullscreenButton.padding(14)
                        }
                    if !model.immersive {
                        if composerExpanded || model.generating {
                            StudioComposer(model: model, tools: model.tools, isPromptFocused: $composerFocused)
                        }
                        if !model.message.isEmpty {
                            Text(model.message)
                                .font(HaloFont.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        previewControls
                    }
                }
                if !model.immersive {
                    StudioInspector(
                        model: model,
                        escapeEnabled: !composerFocused && !composerExpanded && model.canEditDraft && !model.generating
                    )
                    .frame(width: 324)
                    .disabled(!model.canEditDraft)
                }
            }
            .disabled(model.loading || model.saving)
            .overlay { if model.loading { ProgressView() } }
        }
        .padding(model.immersive ? 0 : 20)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $model.toolSheet) { StudioToolSettings(tools: model.tools, model: model) }
        .onExitCommand(perform: handleEscape)
        .background {
            if StudioWindowLifecyclePolicy.canHandleParentEscape(
                isToolSheetPresented: model.toolSheet,
                isPresentingModalPanel: model.isPresentingModalPanel,
                hasActiveModalWindow: false
            ) && !composerFocused && (model.immersive || model.generating || composerExpanded) {
                Button(action: handleEscape) {
                    Color.clear.frame(width: 1, height: 1)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .compatOnChange(of: prefs.profiles) { profiles in
            model.syncProfiles(
                profiles,
                isWindowOpen: isWindowOpen(),
                isMiniaturized: model.isMiniaturized,
                isSystemSuspended: model.isSystemSuspended
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            guard StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                isWindowOpen: model.isWindowOpen,
                isMiniaturized: model.isMiniaturized,
                isSystemSuspended: model.isSystemSuspended
            ) else {
                if model.isWindowOpen && (model.isMiniaturized || model.isSystemSuspended) {
                    model.noteDeferredSlotRefresh()
                }
                return
            }
            guard let profile = prefs.profiles.first(where: { $0.id == model.profileID }) else { return }
            switch StudioSlotRunStatePolicy.runningNotificationAction(for: profile.slotSource) {
            case .refreshSlotsAndDock:
                model.refreshSlots(profile)
            case .refreshRunningStatesOnly:
                model.refreshRunningStatesForCurrentSlots()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.usageHistoryDidResetNotification)) { _ in
            guard StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                isWindowOpen: model.isWindowOpen,
                isMiniaturized: model.isMiniaturized,
                isSystemSuspended: model.isSystemSuspended
            ) else {
                if model.isWindowOpen && (model.isMiniaturized || model.isSystemSuspended) {
                    let profile = prefs.profiles.first(where: { $0.id == model.profileID })
                    if profile == nil || profile?.slotSource == .usageAndPins {
                        model.noteDeferredSlotRefresh()
                    }
                }
                return
            }
            if let profile = prefs.profiles.first(where: { $0.id == model.profileID }),
               profile.slotSource == .usageAndPins {
                model.refreshSlots(profile)
            }
        }
        .compatOnChange(of: model.isWindowOpen) { open in
            if !open {
                composerExpanded = false
                composerFocused = false
            }
        }
        .compatOnChange(of: composerExpanded) { expanded in
            if !expanded { composerFocused = false }
        }
        .compatOnChange(of: model.immersive) { immersive in
            if immersive { composerFocused = false }
            if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnImmersiveChange(isImmersive: immersive) {
                StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
            }
        }
        .compatOnChange(of: model.generating) { generating in
            if generating { composerFocused = false }
        }
    }

    private func handleEscape() {
        guard StudioWindowLifecyclePolicy.canHandleParentEscape(
            isToolSheetPresented: model.toolSheet,
            isPresentingModalPanel: model.isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return }
        if model.immersive { togglePreview() }
        else if model.generating { model.cancel() }
        else if composerFocused { composerFocused = false }
        else if composerExpanded { composerExpanded = false }
    }

    private var previewControls: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                slotPicker.pickerStyle(.segmented).fixedSize()
                slotPicker.pickerStyle(.menu)
            }
            .help("Preview different slot counts without changing your profile.")
            Spacer(minLength: 0)
            Toggle(
                isOn: Binding(
                    get: { composerExpanded },
                    set: { next in
                        guard model.canEditComposer && NSApp?.modalWindow == nil else { return }
                        composerExpanded = next
                    }
                )
            ) {
                Label("Design with an agent", systemImage: "sparkles")
            }
            .toggleStyle(.button)
            .fixedSize()
            .disabled(!model.canEditComposer)
        }
        .controlSize(.small)
    }

    private var slotPicker: some View {
        let countFormat = NSLocalizedString("Actual (%d)", comment: "Profile slot count")
        return Picker(
            "Preview slots",
            selection: Binding(
                get: { model.previewCount },
                set: { next in
                    guard model.canEditDraft && NSApp?.modalWindow == nil else { return }
                    model.resizePreview(next)
                }
            )
        ) {
            Text(String(format: countFormat, model.actualSlotCount)).tag(0)
            ForEach([4, 6, 8, 10, 12, 18, 36], id: \.self) { count in
                Text(String(count)).tag(count)
            }
        }
        .disabled(!model.canEditDraft)
    }

    @ViewBuilder
    private var fullscreenButton: some View {
        let isHighContrast = prefs.highContrastWheel || colorSchemeContrast == .increased
        let style = StudioWidgets.fullscreenButtonChromeStyle(
            highContrast: isHighContrast,
            reduceTransparency: reduceTransparency
        )
        let icon = model.immersive
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
        let button = Button(action: togglePreview) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(model.immersive ? Text("Exit Fullscreen") : Text("Full-screen preview"))
        .accessibilityLabel(model.immersive ? Text("Exit Fullscreen") : Text("Full-screen preview"))

        if !style.usesTranslucentMaterial {
            let opaqueButton = button
                .background(
                    Circle()
                        .fill(Color(white: style.opaqueFillWhite))
                        .allowsHitTesting(false)
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            .white.opacity(style.borderOpacity),
                            lineWidth: style.borderWidth
                        )
                        .allowsHitTesting(false)
                )
            if style.shadowOpacity > 0 {
                opaqueButton
                    .shadow(color: .black.opacity(style.shadowOpacity), radius: 8, y: 3)
            } else {
                opaqueButton
            }
        } else if #available(macOS 26.0, *) {
            // Keep `.glassEffect` tint-free so AppKit off-screen `cacheDisplay`
            // stays clean, and retain `.interactive()` in High Contrast mode too.
            // Layer the smoked / High Contrast fill plate between button content
            // and the interactive glass surface.
            let glassButton = button
                .background {
                    Circle()
                        .fill(.black.opacity(style.glassFillOpacity))
                        .allowsHitTesting(false)
                }
                .glassEffect(
                    style.isInteractiveGlass ? .regular.interactive() : .regular,
                    in: Circle()
                )
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(style.borderOpacity), lineWidth: style.borderWidth)
                        .allowsHitTesting(false)
                )
            if style.shadowOpacity > 0 {
                glassButton
                    .shadow(color: .black.opacity(style.shadowOpacity), radius: 8, y: 3)
            } else {
                glassButton
            }
        } else {
            let fallbackButton = button
                .background(
                    Circle()
                        .fill(.black.opacity(style.fallbackFillOpacity))
                        .allowsHitTesting(false)
                )
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(style.borderOpacity), lineWidth: style.borderWidth)
                        .allowsHitTesting(false)
                )
            if style.shadowOpacity > 0 {
                fallbackButton
                    .shadow(color: .black.opacity(style.shadowOpacity), radius: 8, y: 3)
            } else {
                fallbackButton
            }
        }
    }

    private var toolbar: some View {
        let showEditedPill = StudioWindowLifecyclePolicy.shouldShowEditedPill(
            isLoading: model.loading,
            isDraftModified: model.draft.modified
        )
        let canExportTheme = StudioWindowLifecyclePolicy.canExportTheme(
            isLoading: model.loading,
            isSaving: model.saving,
            isGenerating: model.generating,
            isImporting: model.importing,
            isExporting: model.exporting,
            isPresentingModalPanel: model.isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: model.isWindowOpen,
            isMiniaturized: model.isMiniaturized,
            isSystemSuspended: model.isSystemSuspended,
            isToolSheetPresented: model.toolSheet
        )
        return HStack(spacing: 12) {
            Picker("Profile", selection: Binding(get: { model.profileID }, set: { model.selectProfile($0) })) {
                ForEach(prefs.profiles) { profile in Text(profile.name).tag(profile.id) }
            }
            .frame(maxWidth: 230, alignment: .leading).disabled(!model.canSelectProfile)
            // Keep reserved capsule space in the toolbar so toggling modified
            // state never shifts adjacent controls.
            editedPill
                .fixedSize()
                .opacity(showEditedPill ? 1 : 0)
                .scaleEffect(showEditedPill || reduceMotion ? 1 : 0.94)
                .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.16), value: showEditedPill)
                .accessibilityHidden(!showEditedPill)
            Spacer(minLength: 0)
            // One explicit row: the glass container lays out loose children
            // itself instead of leaving them to the enclosing HStack.
            HStack(spacing: 8) {
                Menu {
                    Button("Import theme…") { model.importFile(.theme) }
                        .disabled(!model.canImport)
                    Button("Export style only…") { model.exportTheme(includeImages: false) }
                        .disabled(!canExportTheme)
                    Button("Export with images…") { model.exportTheme(includeImages: true) }
                        .disabled(!canExportTheme)
                } label: { Label("Theme files", systemImage: "square.and.arrow.up").labelStyle(.iconOnly) }
                    .fixedSize()
                    .disabled(!model.canImport && !canExportTheme)
                    .help("Theme files")
                Button { model.history(redo: false) } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                }
                .disabled(!model.draft.canUndo || !model.canEditDraft)
                .help("Undo")
                .keyboardShortcut((composerFocused || !model.canEditDraft) ? nil : KeyboardShortcut("z", modifiers: .command))
                Button { model.history(redo: true) } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward").labelStyle(.iconOnly)
                }
                .disabled(!model.draft.canRedo || !model.canEditDraft)
                .help("Redo")
                .keyboardShortcut((composerFocused || !model.canEditDraft) ? nil : KeyboardShortcut("z", modifiers: [.command, .shift]))
                Button("Revert") { model.set(model.draft.applied) }
                    .disabled(!model.draft.modified || !model.canEditDraft)
                Button("Apply to profile") { model.apply() }
                    .compatGlassProminentButtonStyle()
                    .keyboardShortcut((!composerFocused && model.canApplyTheme) ? KeyboardShortcut("s") : nil)
                    .disabled(!model.draft.modified || !model.canApplyTheme)
            }
            .compatGlassButtonStyle()
            .disabled(model.saving || model.loading)
            .compatGlassEffectContainer(spacing: 8)
        }
    }

    @ViewBuilder
    private var editedPill: some View {
        let shape = Capsule(style: .circular)
        let isHighContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isHighContrast,
            reduceTransparency: reduceTransparency
        )
        let label = Text("Edited")
            .font(HaloFont.microSemibold)
            .foregroundStyle(isHighContrast ? .primary : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)

        if !surfaceStyle.usesTranslucentGlass {
            let opaqueBase: Color = isDark
                ? (isHighContrast ? Color(white: 0.10) : Color(white: 0.16))
                : Color.white
            let borderColor: Color = isHighContrast
                ? (isDark ? .white.opacity(0.65) : .black.opacity(0.55))
                : (isDark ? .white.opacity(0.24) : .black.opacity(0.20))
            label
                .background(
                    shape
                        .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                        .allowsHitTesting(false)
                )
                .overlay(
                    shape
                        .strokeBorder(borderColor, lineWidth: surfaceStyle.borderWidth)
                        .allowsHitTesting(false)
                )
        } else if isHighContrast {
            let backingColor: Color = isDark ? .black : .white
            let borderColor: Color = isDark ? .white.opacity(0.60) : .black.opacity(0.48)
            if #available(macOS 26.0, *) {
                label
                    .background {
                        shape
                            .fill(backingColor.opacity(isDark ? 0.76 : 0.88))
                            .allowsHitTesting(false)
                    }
                    .glassEffect(.regular, in: shape)
                    .overlay(
                        shape
                            .strokeBorder(borderColor, lineWidth: 1.25)
                            .allowsHitTesting(false)
                    )
            } else {
                label
                    .background(
                        shape
                            .fill(backingColor.opacity(isDark ? 0.78 : 0.90))
                            .allowsHitTesting(false)
                    )
                    .overlay(
                        shape
                            .strokeBorder(borderColor, lineWidth: 1.25)
                            .allowsHitTesting(false)
                    )
            }
        } else {
            label
                .compatGlassBackground(SettingsLayout.controlFill, in: shape)
                .overlay(
                    shape
                        .strokeBorder(SettingsLayout.groupStroke, lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
        }
    }
}

private struct StudioComposer: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var tools: StudioTools
    var isPromptFocused: FocusState<Bool>.Binding

    private var canRunSelectedTarget: Bool {
        model.target == .theme ? tools.canGenerate : tools.hasImageTool
    }

    private var targetPicker: some View {
        Picker(
            "Generate",
            selection: Binding(
                get: { model.target },
                set: { next in
                    guard model.canEditComposer && NSApp?.modalWindow == nil else { return }
                    model.target = next
                }
            )
        ) {
            Text("Theme").tag(StudioModel.Target.theme)
            Text("Background").tag(StudioModel.Target.picture)
            Text("Texture").tag(StudioModel.Target.texture)
        }
        .labelsHidden()
        .disabled(!model.canEditComposer)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Describe the changes you want…", text: $model.prompt, axis: .vertical)
                .lineLimit(2...3)
                .textFieldStyle(.plain)
                .focused(isPromptFocused)
                .disabled(!model.canEditComposer)
            if !canRunSelectedTarget, let reason = tools.unavailableReason(for: model.target) {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                ViewThatFits(in: .horizontal) {
                    targetPicker.pickerStyle(.segmented).fixedSize()
                    targetPicker.pickerStyle(.menu)
                }
                Spacer(minLength: 0)
                toolButtons.fixedSize()
            }
            .controlSize(.small)
        }
        .padding(14)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
        .onAppear {
            tools.detectIfNeeded(
                tools.provider,
                allowLiveProbe: StudioToolProbePolicy.shouldRunToolProbe(
                    isWindowOpen: model.isWindowOpen,
                    isMiniaturized: model.isMiniaturized,
                    isSystemSuspended: model.isSystemSuspended
                )
            )
        }
    }

    private var toolButtons: some View {
        let canGenerateNow = StudioWindowLifecyclePolicy.canTriggerGenerateShortcut(
            canStartGeneration: model.canStartGeneration(isTest: false),
            hasNonEmptyPrompt: !model.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        return HStack(spacing: 8) {
            if model.generating {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 8) {
                Button { model.openToolSheet() } label: {
                    Label(model.target == .theme ? tools.provider.title : "sd-cli", systemImage: "terminal")
                    Image(systemName: "chevron.down").font(.caption)
                }
                .compatGlassButtonStyle()
                .disabled(!model.canOpenToolSheet)
                .help("Local generation tools")
                if model.generating {
                    Button("Cancel") { model.cancel() }
                        .compatGlassButtonStyle()
                } else if canRunSelectedTarget {
                    Button("Generate preview") { model.generate() }
                        .disabled(!canGenerateNow)
                        .keyboardShortcut(canGenerateNow ? KeyboardShortcut(.return, modifiers: .command) : nil)
                        .compatGlassProminentButtonStyle()
                } else {
                    Button("Set up local tools…") { model.openToolSheet() }
                        .disabled(!model.canOpenToolSheet)
                        .compatGlassProminentButtonStyle()
                }
            }
            .compatGlassEffectContainer(spacing: 8)
        }
    }
}
