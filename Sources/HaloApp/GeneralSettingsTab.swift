import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// A page made of grouped `Form` sections under the shared page header.
/// The header is a scroll-edge bar: the sections scroll beneath it.
struct SettingsForm<Content: View>: View {
    let section: SettingsSection
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form { content() }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .compatScrollEdgeBar { SettingsPageHeader(section) }
            .frame(maxWidth: SettingsLayout.pageMaxWidth)
    }
}

struct ControlsSettings: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @ObservedObject private var hotkeyStatus = HotkeyRegistrationStatus.shared
    @Environment(\.controlActiveState) private var controlState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var capturing = false

    private var canStartCapture: Bool {
        SettingsHotkeyCapturePolicy.canStartCapture(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var shouldCancelCapture: Bool {
        SettingsHotkeyCapturePolicy.shouldCancelCapture(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private func cancelCapture() {
        if capturing {
            capturing = false
        }
        (NSApp.delegate as? AppDelegate)?.resumeTriggersAfterHotkeyCapture()
    }

    var body: some View {
        SettingsForm(section: .controls) {
            Section("Summon & triggers") {
                hotkeyRow
                LabeledContent("Summon position") {
                    Picker("Summon position", selection: $prefs.summonPosition) {
                        Text("At cursor").tag(SummonPosition.mouse)
                        Text("Screen center").tag(SummonPosition.center)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }

            Section {
                Picker("Double-tap trigger", selection: $prefs.doubleTapTrigger) {
                    ForEach(DoubleTapTrigger.allCases, id: \.self) { trigger in
                        Text(trigger.displayLabel).tag(trigger)
                    }
                }
                sliderRow("Double-tap gap", value: $prefs.cmdDoubleTapGap,
                          range: 0.15...0.50, step: 0.05,
                          display: String(format: "%.2f s", prefs.cmdDoubleTapGap))
            } header: {
                Text("Double-tap")
            } footer: {
                Text("Hold the second press to choose an app, then release to switch.")
            }

            Section("Navigation") {
                Toggle("Scroll to switch slots", isOn: $prefs.scrollToSwitch)
                Toggle(isOn: $prefs.numberKeyCommit) {
                    Text("Digit-key commit")
                    Text("1 2 3 … 9 0 - = jump directly to the matching slot.")
                }
                Toggle(isOn: $prefs.highlightFrontmostOnSummon) {
                    Text("Highlight frontmost on summon")
                    Text("Falls back to 12 o'clock when the frontmost app isn't pinned.")
                }
                Button {
                    SettingsFocusCoordinator.shared.requestFocus(.apps)
                } label: {
                    HStack {
                        Text("Slots, tint and ranking")
                        Spacer()
                        Text(prefs.activeProfile.name)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Switch to the Apps tab")
                .accessibilityHint(Text("Switch to the Apps tab"))
            }
        }
        .background {
            if capturing {
                HotkeyCaptureView(prefs: prefs) { cancelCapture() }
                    .frame(width: 1, height: 1)
            }
        }
        .compatOnChange(of: capturing) { isCapturing in
            guard let delegate = NSApp.delegate as? AppDelegate else { return }
            if isCapturing {
                guard canStartCapture else {
                    capturing = false
                    delegate.resumeTriggersAfterHotkeyCapture()
                    return
                }
                delegate.pauseTriggersForHotkeyCapture()
            } else {
                delegate.resumeTriggersAfterHotkeyCapture()
            }
        }
        .compatOnChange(of: shouldCancelCapture) { shouldCancel in
            if shouldCancel {
                cancelCapture()
            }
        }
        .compatOnChange(of: controlState) { state in
            if state == .inactive {
                cancelCapture()
            }
        }
        .onDisappear {
            cancelCapture()
        }
    }

    private var hotkeyRow: some View {
        let summonHotkey = prefs.summonHotkey
        let chordLabel = summonHotkey.modifiers.symbols + " " + KeyName.label(for: summonHotkey.keyCode)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Summon hotkey")
                    Text("Hold to show Halo. Release to switch apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 10) {
                    Group {
                        if capturing {
                            Text("Press chord…")
                        } else {
                            Text(verbatim: chordLabel)
                        }
                    }
                    .font(.system(.body, design: .monospaced, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minWidth: 140, alignment: .center)
                    .modifier(KeyCapChip(active: capturing))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Summon hotkey"))
                    .accessibilityValue(capturing ? Text("Press chord…") : Text(verbatim: chordLabel))
                    if capturing {
                        Button {
                            cancelCapture()
                        } label: {
                            Text("Cancel")
                                .lineLimit(1)
                                .frame(minWidth: 60)
                        }
                        .compatGlassButtonStyle()
                    } else {
                        Button {
                            guard canStartCapture else { return }
                            capturing = true
                        } label: {
                            Text("Rebind")
                                .lineLimit(1)
                                .frame(minWidth: 60)
                        }
                        .compatGlassButtonStyle()
                        .disabled(!canStartCapture)
                    }
                }
                .compatGlassEffectContainer(spacing: 10)
                Button("Reset") {
                    for step in SettingsSecondaryChromePolicy.hotkeyResetSteps(isCapturing: capturing) {
                        switch step {
                        case .writeDefaultHotkey:
                            prefs.setSummonHotkey(keyCode: 49, modifiers: [.command, .option])
                        case .cancelCaptureAndResumeTriggers:
                            cancelCapture()
                        case .retryRegistrationIfFailed:
                            (NSApp.delegate as? AppDelegate)?.retryHotkeyRegistrationIfFailed()
                        }
                    }
                }
                .buttonStyle(.borderless)
                .help("Reset to ⌘⌥Space")
            }

            if !capturing {
                if hotkeyStatus.failed {
                    hotkeyRegistrationFailedBanner
                } else if let keyCode = UInt16(exactly: summonHotkey.keyCode),
                          let conflict = KeyboardShortcut.summonConflict(
                              keyCode: keyCode,
                              modifiers: summonHotkey.modifiers
                          ) {
                    summonConflictAdvisory(conflict)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var hotkeyRegistrationFailedBanner: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let banner = SettingsSecondaryChromePolicy.resolve(
            isDark: colorScheme == .dark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        ).doctorBanner
        let bannerShape = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(SettingsLayout.warningInk)
                .accessibilityHidden(true)
            Text("This shortcut couldn't be registered — it's already in use by another app or macOS. Choose a different combination.")
                .font(.caption)
                .foregroundStyle(SettingsLayout.warningInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if banner.usesOpaqueBase {
                ZStack {
                    bannerShape
                        .fill(Color(.sRGB, white: banner.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                    bannerShape
                        .fill(SettingsLayout.warningInk.opacity(banner.tintFillOpacity))
                        .allowsHitTesting(false)
                }
            } else {
                bannerShape
                    .fill(SettingsLayout.warningInk.opacity(banner.tintFillOpacity))
                    .allowsHitTesting(false)
            }
        }
        .overlay(
            bannerShape
                .strokeBorder(
                    SettingsLayout.warningInk.opacity(
                        banner.usesOpaqueBase || isIncreasedContrast
                            ? banner.warningBorderOpacity
                            : 0.28
                    ),
                    lineWidth: banner.borderWidth
                )
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
    }

    private func summonConflictAdvisory(_ conflict: SummonHotkeyConflict) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(SettingsLayout.warningInk)
                .accessibilityHidden(true)
            Text(summonConflictMessage(for: conflict))
                .font(.caption)
                .foregroundStyle(SettingsLayout.warningInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func summonConflictMessage(for conflict: SummonHotkeyConflict) -> LocalizedStringKey {
        switch conflict {
        case .spotlight:
            return "⌘Space is usually reserved by Spotlight — macOS may intercept it."
        case .inputSource:
            return "⌃Space is usually reserved for switching input sources — macOS may intercept it."
        case .appSwitcher:
            return "⌘Tab is reserved by the macOS App Switcher and may conflict."
        case .systemShortcut:
            return "This shortcut is commonly used by macOS apps and may conflict."
        }
    }
}

struct AppearanceSettings: View {
    @ObservedObject var prefs: AppPreferences

    var body: some View {
        SettingsForm(section: .appearance) {
            Section {
                LabeledContent {
                    Button("Open Halo Studio…") { (NSApp.delegate as? AppDelegate)?.openStudio() }
                        .compatGlassButtonStyle()
                } label: {
                    Text("Halo Studio")
                    Text("Customize this profile’s wheel, background and widgets.")
                }
                LabeledContent("Theme") {
                    Picker("Theme", selection: $prefs.appearanceMode) {
                        Text("System").tag(AppearanceMode.system)
                        Text("Light").tag(AppearanceMode.light)
                        Text("Dark").tag(AppearanceMode.dark)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                sliderRow("Backdrop opacity", value: $prefs.backdropOpacity,
                          range: AppPreferences.backdropOpacityRange, step: 0.05,
                          display: "\(Int((prefs.backdropOpacity * 100).rounded()))%")
                Toggle(isOn: $prefs.soundEffectsEnabled) {
                    Text("Enable sound effects")
                    Text("Plays on summon, slot slide, and commit. Uses system sounds.")
                }
                Toggle(isOn: $prefs.hapticFeedbackEnabled) {
                    Text("Haptic feedback")
                    Text("Subtle trackpad ticks when sliding across slots, toggling the Action Arc, and committing. Needs a Force Touch trackpad.")
                }
                presenterOverridableToggle(
                    "Directional light beam",
                    subtitle: "Projects a soft identity-colour beam from the hub toward the hovered slot.",
                    isOn: $prefs.directionalBeamEnabled
                )
            }

            Section("Readability") {
                presenterOverridableToggle(
                    "Always show app names",
                    subtitle: "Display compact app labels around the wheel without hovering.",
                    isOn: $prefs.alwaysShowSlotLabels
                )
                presenterOverridableToggle(
                    "Large slot numbers",
                    subtitle: "Enlarge 1–9 shortcut numbers on the rim for faster scanning.",
                    isOn: $prefs.largeSlotNumbers
                )
                Toggle(isOn: $prefs.highContrastWheel) {
                    Text("High contrast mode")
                    Text("Stronger disc contrast, borders, and labels. Automatically enabled with macOS Increase Contrast.")
                }
                Toggle(isOn: $prefs.presenterModeEnabled) {
                    Text("Presenter mode")
                    Text("Temporarily always show app names, enlarge slot numbers, and boost the directional beam for screen recordings or demos. Turning off restores your previous settings.")
                }
            }

            Section {
                sliderRow("Panel size", value: $prefs.panelScale, range: 0.80...1.50,
                          step: 0.05, display: String(format: "%.2f×", prefs.panelScale))
                sliderRow("Halo diameter", value: $prefs.haloDiameter, range: 280...440,
                          step: 10, display: "\(Int(prefs.haloDiameter)) pt")
                sliderRow("Icon size", value: $prefs.iconSize, range: 36...64,
                          step: 2, display: "\(Int(prefs.iconSize)) pt")
                let bounds = prefs.iconRadiusBounds
                let isIconRadiusLocked = bounds.max <= bounds.min
                sliderRow(
                    "Icon distance",
                    value: $prefs.iconRadius,
                    range: isIconRadiusLocked ? bounds.min...(bounds.min + 1) : bounds.min...bounds.max,
                    step: isIconRadiusLocked ? 1 : min(2, bounds.max - bounds.min),
                    display: "\(Int(prefs.iconRadius)) pt",
                    disabled: isIconRadiusLocked
                )
            } header: {
                HStack {
                    Text("Wheel layout")
                    Spacer()
                    Button("Reset wheel layout") { prefs.resetLayout() }
                        .buttonStyle(.borderless)
                }
            } footer: {
                Text("Summon Halo to see size changes take effect.")
            }

            Section {
                sliderRow("Edge curve", value: $prefs.lensTilt, range: AppPreferences.lensTiltRange,
                          step: 1, display: "\(Int(prefs.lensTilt))°")
                Toggle("Match screen proportions", isOn: $prefs.lensEllipseAuto)
                if !prefs.lensEllipseAuto {
                    sliderRow("Ellipse ratio", value: $prefs.lensEllipseRatio,
                              range: AppPreferences.lensEllipseRange, step: 0.05,
                              display: String(format: "%.2f : 1", prefs.lensEllipseRatio))
                }
                sliderRow("Edge fade", value: $prefs.lensRimFade, range: AppPreferences.lensRimFadeRange,
                          step: 0.02, display: "\(Int((prefs.lensRimFade * 100).rounded()))%")
            } header: {
                HStack {
                    Text("ALL grid")
                    Spacer()
                    Button("Reset ALL grid") { prefs.resetLens() }
                        .buttonStyle(.borderless)
                }
            } footer: {
                Text("Edge curve controls how strongly icons shrink and tuck along the curved bezel; 0° is a flat grid. The ellipse ratio sets the viewport proportions (1 : 1 is a circular watch face). Edge fade dims icons near the horizon.")
            }
        }
    }

    private func presenterOverridableToggle(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .opacity(prefs.presenterModeEnabled ? 0.65 : 1.0)
            Text(subtitle)
                .opacity(prefs.presenterModeEnabled ? 0.65 : 1.0)
            if prefs.presenterModeEnabled {
                Text("Temporarily overridden by Presenter mode.")
                    .font(.caption)
                    .foregroundStyle(SettingsLayout.warningInk)
            }
        }
    }
}

@MainActor
private func sliderRow<Value: BinaryFloatingPoint>(
    _ title: LocalizedStringKey,
    value: Binding<Value>,
    range: ClosedRange<Value>,
    step: Value.Stride,
    display: String,
    disabled: Bool = false
) -> some View where Value.Stride: BinaryFloatingPoint {
    LabeledContent(title) {
        HStack(spacing: 12) {
            Slider(value: value, in: range, step: step)
                .disabled(disabled)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(display))
                .frame(width: 220)
            Text(display)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}

struct SystemSettings: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @ObservedObject private var diagnosticsState = SettingsDiagnosticsState.shared
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var loginItemState: LoginItemState = .disabled
    @State private var showingConfigDoctor = false
    @State private var exportLogHandle: SettingsDiagnostics.ExportHandle?
    @State private var exportLogTaskID = UUID()
    @AppStorage(OnboardingOverlay.defaultsKey) private var onboardingShown = false

    private var canExportDiagnosticLog: Bool {
        SettingsExportGate.canInitiateExportButton(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isExporting: diagnosticsState.isExporting
        )
    }

    var body: some View {
        SettingsForm(section: .system) {
            Section("Startup") {
                Toggle("Launch Halo at login", isOn: Binding(
                    get: { prefs.autostart },
                    set: { newValue in
                        let outcome = LoginItemManager.apply(enabled: newValue)
                        switch outcome {
                        case .applied(let enabled):
                            loginItemState = enabled ? .enabled : .disabled
                            prefs.autostart = enabled
                        case .requiresApproval:
                            loginItemState = .requiresApproval
                            prefs.autostart = true
                        case .failed:
                            let current = LoginItemManager.currentState()
                            loginItemState = current
                            prefs.autostart = (current != .disabled)
                            SettingsToastCenter.shared.show(
                                NSLocalizedString(
                                    "Couldn't update Launch at Login. Move Halo to Applications and try again.",
                                    comment: "Toast warning when updating the login item fails"
                                ),
                                systemImage: "exclamationmark.triangle.fill",
                                tone: .warning,
                                duration: 5.0
                            )
                        }
                    }
                ))

                if loginItemState == .requiresApproval {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(SettingsLayout.warningInk)
                            .accessibilityHidden(true)
                        Text("Approval needed in System Settings → General → Login Items.")
                            .font(.caption)
                            .foregroundStyle(SettingsLayout.warningInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Open Login Items…") {
                            LoginItemManager.openSystemLoginItems()
                        }
                        .compatGlassButtonStyle()
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }

            Section {
                Picker("Display language", selection: Binding(
                    get: { prefs.appLanguageOverride ?? "system" },
                    set: { prefs.appLanguageOverride = ($0 == "system" ? nil : $0) }
                )) {
                    Text("System").tag("system")
                    Text("English").tag("en")
                    Text("简体中文").tag("zh-Hans")
                }
            } header: {
                Text("Language")
            } footer: {
                Text("Restart Halo for the language change to take effect.")
            }

            Section("Getting Started") {
                LabeledContent("Welcome guide") {
                    Button("Replay") { (NSApp.delegate as? AppDelegate)?.replayWelcome() }
                        .compatGlassButtonStyle()
                }
                LabeledContent("Onboarding overlay") {
                    Button("Reset") {
                        prefs.resetOnboarding()
                        onboardingShown = false
                        SettingsToastCenter.shared.show(
                            NSLocalizedString(
                                "Onboarding hint will show on your next summon.",
                                comment: "Toast after resetting the first-summon onboarding overlay"
                            ),
                            systemImage: "checkmark.circle.fill",
                            tone: .success,
                            duration: 3.5
                        )
                    }
                    .compatGlassButtonStyle()
                    .disabled(!onboardingShown)
                }
                LabeledContent("Gesture practice") {
                    Button("Open Practice…") { (NSApp.delegate as? AppDelegate)?.openPractice() }
                        .compatGlassButtonStyle()
                }
            }

            Section("Diagnostics") {
                LabeledContent("Config health") {
                    Button("Config Doctor…") {
                        guard !showingConfigDoctor,
                              ProfileTransferUI.canPresentSettingsModal else { return }
                        showingConfigDoctor = true
                    }
                    .compatGlassButtonStyle()
                }
                LabeledContent("Diagnostic log") {
                    Button("Export…") {
                        guard canExportDiagnosticLog else { return }
                        let currentID = UUID()
                        if let handle = SettingsDiagnostics.export(onCleanup: {
                            if exportLogTaskID == currentID {
                                exportLogHandle = nil
                            }
                        }) {
                            exportLogTaskID = currentID
                            exportLogHandle = handle
                        }
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canExportDiagnosticLog)
                }
            }
        }
        .onAppear {
            syncLoginItemState()
        }
        .onDisappear {
            teardownTransientState(
                cancelWindowScopedTasks: SettingsWindowVisibilityPolicy.shouldCancelWindowScopedTaskOnTabDisappear(
                    isWindowOpen: isWindowOpen,
                    isHostToastVisible: SettingsToastCenter.shared.isHostVisible
                )
            )
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                teardownTransientState(cancelWindowScopedTasks: true)
            } else if SettingsWindowVisibilityPolicy.shouldRefreshOnOpen(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                syncLoginItemState()
            }
        }
        .compatOnChange(of: controlActiveState) { state in
            if state == .key && isWindowOpen {
                syncLoginItemState()
            }
        }
        .sheet(isPresented: $showingConfigDoctor) {
            ConfigDoctorSheet(
                prefs: prefs,
                isWindowOpen: isWindowOpen,
                isWindowMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            )
        }
    }

    private func teardownTransientState(cancelWindowScopedTasks: Bool) {
        showingConfigDoctor = false
        if cancelWindowScopedTasks {
            exportLogHandle?.cancel()
            exportLogHandle = nil
            exportLogTaskID = UUID()
        }
    }

    private func syncLoginItemState() {
        let state = LoginItemManager.currentState()
        loginItemState = state
        let effectiveEnabled = (state == .enabled || state == .requiresApproval)
        if prefs.autostart != effectiveEnabled {
            prefs.autostart = effectiveEnabled
        }
    }
}

// MARK: - Hotkey capture

struct HotkeyCaptureView: NSViewRepresentable {
    let prefs: AppPreferences
    let onCapture: () -> Void

    func makeNSView(context: Context) -> KeyCaptureView {
        let v = KeyCaptureView()
        v.onCancel = onCapture
        v.onCapture = { code, mods in
            prefs.setSummonHotkey(keyCode: code, modifiers: mods)
            onCapture()
        }
        return v
    }

    func updateNSView(_ nsView: KeyCaptureView, context: Context) {}
}

final class KeyCaptureView: NSView {
    var onCapture: ((UInt32, HotkeyModifiers) -> Void)?

    var onCancel: (() -> Void)?

    private var didFinish = false
    nonisolated(unsafe) private var windowCloseObserver: NSObjectProtocol?

    override var acceptsFirstResponder: Bool { true }

    deinit {
        if let observer = windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer = windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
            windowCloseObserver = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            windowCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.didFinish else { return }
                    self.didFinish = true
                    self.onCancel?()
                    (NSApp.delegate as? AppDelegate)?.resumeTriggersAfterHotkeyCapture()
                }
            }
            // Claim focus only when recording starts. Repeated SwiftUI updates
            // must not take focus back from the sidebar or another control.
            if !didFinish, !window.makeFirstResponder(self) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.didFinish, let window = self.window else { return }
                    guard window.makeFirstResponder(self) else {
                        self.didFinish = true
                        self.onCancel?()
                        return
                    }
                }
            }
        }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        guard resigned else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  !self.didFinish,
                  self.window != nil,
                  self.window?.firstResponder !== self else { return }
            self.didFinish = true
            self.onCancel?()
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Intercept ⌘-chords (including ⌘1–⌘7) before AppKit's menu/beep path
        // swallows them, forwarding directly into `keyDown(with:)` while active.
        guard event.type == .keyDown, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard !didFinish, !event.isARepeat else { return }
        let modifiers = HotkeyModifiers(nsEventFlags: event.modifierFlags)
        if event.keyCode == 53 && modifiers.isEmpty {
            didFinish = true
            onCancel?()
            return
        }
        guard KeyboardShortcut.isAcceptableSummonHotkey(
            keyCode: event.keyCode,
            modifiers: modifiers
        ) else {
            NSSound.beep()
            return
        }
        didFinish = true
        onCapture?(UInt32(event.keyCode), modifiers)
    }
}

extension HotkeyModifiers {
    init(nsEventFlags flags: NSEvent.ModifierFlags) {
        var s: HotkeyModifiers = []
        if flags.contains(.command) { s.insert(.command) }
        if flags.contains(.option)  { s.insert(.option) }
        if flags.contains(.control) { s.insert(.control) }
        if flags.contains(.shift)   { s.insert(.shift) }
        self = s
    }
}

// MARK: - Glass chip

/// Compact "key cap" surface for the hotkey display. macOS 26+ uses Liquid
/// Glass; tinting the active state with the system accent color signals
/// "press a chord now". Older systems fall back to a gray fill.
struct KeyCapChip: ViewModifier {
    let active: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        let backingColor: Color = isDark ? .black : .white
        let borderColor: Color = {
            if active {
                return isIncreasedContrast ? Color.accentColor : Color.accentColor.opacity(0.45)
            }
            if isIncreasedContrast {
                return isDark ? Color.white.opacity(0.60) : Color.black.opacity(0.48)
            }
            return SettingsLayout.groupStroke
        }()
        let borderWidth: CGFloat = isIncreasedContrast ? 1.5 : (active ? 1 : 0.75)

        if !surfaceStyle.usesTranslucentGlass {
            let opaqueBase: Color = isDark
                ? (isIncreasedContrast ? Color(white: 0.12) : Color(white: 0.18))
                : Color.white
            let rtBorderColor: Color = active
                ? Color.accentColor
                : (isIncreasedContrast
                    ? (isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.55))
                    : (isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.20)))
            content
                .foregroundStyle(.primary)
                .background {
                    ZStack {
                        shape
                            .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                            .allowsHitTesting(false)
                        if active {
                            shape
                                .fill(Color.accentColor.opacity(isDark ? 0.30 : 0.18))
                                .allowsHitTesting(false)
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(rtBorderColor, lineWidth: max(borderWidth, surfaceStyle.borderWidth))
                        .allowsHitTesting(false)
                )
        } else if #available(macOS 26.0, *) {
            if isIncreasedContrast {
                content
                    .foregroundStyle(.primary)
                    .background {
                        ZStack {
                            shape
                                .fill(backingColor.opacity(isDark ? 0.76 : 0.88))
                                .allowsHitTesting(false)
                            if active {
                                shape
                                    .fill(Color.accentColor.opacity(isDark ? 0.30 : 0.18))
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .glassEffect(.regular, in: shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                            .allowsHitTesting(false)
                    )
            } else {
                // Keep `.glassEffect` tint-free inside `GlassEffectContainer`
                // (`.regular.tint(...)` breaks macOS 26 AppKit off-screen `cacheDisplay`);
                // layer the active accent fill between `content` and `.glassEffect`.
                content
                    .foregroundStyle(.primary)
                    .background {
                        if active {
                            shape
                                .fill(Color.accentColor.opacity(0.28))
                                .allowsHitTesting(false)
                        }
                    }
                    .glassEffect(.regular, in: shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                            .allowsHitTesting(false)
                    )
            }
        } else {
            legacyCap(
                content,
                shape: shape,
                isIncreasedContrast: isIncreasedContrast,
                isDark: isDark,
                backingColor: backingColor,
                borderColor: borderColor,
                borderWidth: borderWidth
            )
        }
    }

    @ViewBuilder
    private func legacyCap(
        _ content: Content,
        shape: RoundedRectangle,
        isIncreasedContrast: Bool,
        isDark: Bool,
        backingColor: Color,
        borderColor: Color,
        borderWidth: CGFloat
    ) -> some View {
        content
            .foregroundStyle(.primary)
            .background {
                ZStack {
                    shape.fill(active ? Color.accentColor.opacity(0.18) : SettingsLayout.controlFill)
                        .allowsHitTesting(false)
                    if isIncreasedContrast {
                        shape
                            .fill(backingColor.opacity(isDark ? 0.78 : 0.90))
                            .allowsHitTesting(false)
                        if active {
                            shape
                                .fill(Color.accentColor.opacity(isDark ? 0.30 : 0.18))
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: borderWidth)
                    .allowsHitTesting(false)
            )
    }
}

// MARK: - Key code label

enum KeyName {
    static func label(for code: UInt32) -> String {
        KeyboardShortcut.displayKeyName(for: code)
    }
}
