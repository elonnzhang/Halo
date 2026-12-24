import AppKit
import SwiftUI
import HaloCore
import HaloUI

// MARK: - NSWindow controller

/// Hosts `SettingsRootView` inside a `NSHostingController` and manages the
/// activation-policy dance: bumps Halo to `.regular` so the Settings window
/// promotes to the foreground, then reverts to `.accessory` (menu-bar only)
/// when the window closes.
@MainActor
final class SettingsWindowController {
    private let window: NSWindow
    private let prefs: AppPreferences

    init(prefs: AppPreferences) {
        self.prefs = prefs
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingController(rootView: SettingsRootView(prefs: prefs) { [weak w] section in
            w?.title = "\(section.localizedTitle) — Halo"
        })
        w.title = "\(SettingsSection.controls.localizedTitle) — Halo"
        // Keep the native window controls and logical title, while letting
        // the sidebar and detail extend under the transparent title bar.
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isMovableByWindowBackground = true
        // The window owns the minimum. The hosting controller otherwise
        // adds the transparent title bar height to the split's minimum.
        host.sizingOptions = []
        w.contentViewController = host
        w.isReleasedWhenClosed = false
        // Leave room for the fixed sidebar, 340pt preview and profile controls.
        w.contentMinSize = NSSize(width: 900, height: 640)
        w.setContentSize(NSSize(width: 960, height: 760))
        w.isRestorable = false
        self.window = w
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Keep the user's resized dimensions when reopening; only placement
        // follows the cursor's screen, after the hosting view has laid out.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.centerOnCurrentScreen()
        }
        WindowCloseObserver.attach(window: window) { [weak window] in
            let otherWindowVisible = NSApp.windows.contains {
                $0 !== window && ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled)
            }
            if !otherWindowVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    /// Focus the Actions tab and pre-select `bundleID`. Used by AppDelegate
    /// when the user commits an empty action slot — opens Settings already
    /// scrolled to the right app so they can configure on the spot.
    func focusActionsTab(bundleID: String) {
        SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: bundleID)
    }

    /// Centres on the screen the cursor is currently on, not on `NSScreen.main`.
    /// On multi-display setups the user expects Settings to land where they're
    /// looking — usually the same display as the menu-bar item they just
    /// clicked — rather than always on the primary display.
    private func centerOnCurrentScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        ))
    }
}

/// Watches an NSWindow for its close notification so we can flip activation
/// policy back to `.accessory` without subclassing the window.
@MainActor
private final class WindowCloseObserver {
    static var observers: [ObjectIdentifier: WindowCloseObserver] = [:]
    let token: NSObjectProtocol
    let handler: () -> Void

    static func attach(window: NSWindow, handler: @escaping () -> Void) {
        guard observers[ObjectIdentifier(window)] == nil else { return }
        let observer = WindowCloseObserver(window: window, handler: handler)
        observers[ObjectIdentifier(window)] = observer
    }

    private init(window: NSWindow, handler: @escaping () -> Void) {
        self.handler = handler
        let id = ObjectIdentifier(window)
        self.token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            // Hop via `Task { @MainActor in ... }` so the close handler
            // keeps strict-concurrency isolation (mirrors AppDelegate's
            // global event monitor).
            Task { @MainActor in
                let observer = Self.observers[id]
                observer?.handler()
                if let observer { NotificationCenter.default.removeObserver(observer.token) }
                Self.observers.removeValue(forKey: id)
            }
        }
    }
}

// MARK: - SwiftUI root

/// A stable manual split with native source-list navigation and grouped
/// controls. Keeping the split explicit prevents utility-window toolbar
/// overlays from placing content underneath the titlebar.
struct SettingsRootView: View {
    @ObservedObject var prefs: AppPreferences
    @StateObject private var focus = SettingsFocusCoordinator.shared
    @ObservedObject private var toastCenter = SettingsToastCenter.shared
    @State private var selection: SettingsSection = .controls
    let onSectionChange: (SettingsSection) -> Void
    /// BundleID forwarded from `AppDelegate.openActionEditor` when the
    /// user commits an empty action slot. Cleared once consumed by
    /// `ActionsTab`.
    @State private var pendingActionsBundleID: String?

    var body: some View {
        // A standalone utility window should own its split layout. Using
        // NavigationSplitView here adds a toolbar/sidebar toggle and can
        // place detail content under the titlebar on macOS, which creates
        // the clipped header and the large blank band seen in Settings.
        split
            .ignoresSafeArea(.container, edges: .top)
            .onAppear {
                applyPendingFocus()
                onSectionChange(selection)
            }
            .compatOnChange(of: focus.tick) { _ in applyPendingFocus() }
            .compatOnChange(of: selection, perform: onSectionChange)
    }

    private func applyPendingFocus() {
        if let section = focus.pendingSection {
            selection = section
            focus.pendingSection = nil
        }
        if let bid = focus.pendingActionsBundleID {
            pendingActionsBundleID = bid
            focus.pendingActionsBundleID = nil
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            // Keep the source list readable beside the fixed-size binding wheel.
            SettingsSidebar(selection: $selection)
                .frame(width: 200)
                .layoutPriority(1)
            Divider()
            content
                .frame(maxWidth: 820, maxHeight: .infinity, alignment: .top)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    SettingsToastOverlay(center: toastCenter)
                        .padding(.trailing, 24)
                        .padding(.bottom, 20)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch selection {
        case .controls:   ControlsSettings(prefs: prefs)
        case .appearance: AppearanceSettings(prefs: prefs)
        case .apps:       AppsTab(prefs: prefs)
        case .actions:    ActionsTab(prefs: prefs, focusBundleID: $pendingActionsBundleID)
        case .whitelist:  WhitelistTab(prefs: prefs)
        case .system:     SystemSettings(prefs: prefs)
        case .about:      AboutTab(prefs: prefs)
        }
    }
}

/// Cross-component pipe so `AppDelegate.openActionEditor` can request the
/// Settings window switch to a specific tab + pre-select a bundleID
/// without us having to refactor SettingsRootView's state ownership.
/// The tick counter exists because SwiftUI's `onChange` doesn't fire on
/// repeated identical values — we want a re-trigger if the user commits
/// the same empty slot twice in a row.
@MainActor
final class SettingsFocusCoordinator: ObservableObject {
    static let shared = SettingsFocusCoordinator()
    @Published var pendingSection: SettingsSection?
    @Published var pendingActionsBundleID: String?
    @Published var tick: Int = 0
    private init() {}

    func requestFocus(_ section: SettingsSection, bundleID: String? = nil) {
        pendingSection = section
        pendingActionsBundleID = bundleID
        tick &+= 1
    }
}

// MARK: - Apps tab

struct AppsTab: View {
    @ObservedObject var prefs: AppPreferences

    @State private var confirmingClear = false
    @State private var runningAppsRevision = 0

    var body: some View {
        // The scene switcher scrolls with the page: its chips wrap onto as
        // many rows as the profiles need, so nothing is hidden behind a
        // horizontal scroll and no strip has to stay pinned above the hero.
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ProfileBar(prefs: prefs)
                heroCard
                    .padding(.horizontal, 24)
                AutoSwitchRulesCard(prefs: prefs)
                    .padding(.horizontal, 24)
                if !prefs.overflowPinnedBundleIDs.isEmpty {
                    hiddenPinsCard
                        .padding(.horizontal, 24)
                }
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            runningAppsRevision &+= 1
        }
        .alert("Clear all pinned apps?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                prefs.clearAllBindings()
            }
        } message: {
            Text("All slot pins and identity-colour overrides will be reset. This cannot be undone.")
        }
    }

    // MARK: - Hero card (Design C)

    /// The active profile presented as a single tinted hero: controls on
    /// the left, the live wheel on the right. The card background is a soft
    /// wash of the profile's ambient tint, so changing the scene or its
    /// colour recolours the whole preview — the switcher above and the
    /// knobs here read as one unit instead of stacked, disconnected rows.
    private var heroCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                profileHeading
                Spacer(minLength: 12)
                Button("Clear all", role: .destructive) { confirmingClear = true }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)

            HStack(spacing: 16) {
                heroControls
                    .frame(maxWidth: .infinity, alignment: .leading)
                heroWheel
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)

            HStack(spacing: 14) {
                Label("Pinned (locked)", systemImage: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if prefs.slotSource == .runningDockApps {
                    Label("Open in Dock (click to pin)", systemImage: "dock.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Auto-filled (click to pin)", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.bottom, 16)
        }
        .background {
            SoftMistWashView(
                identityColor: prefs.activeProfile.tint,
                fallbackColor: Color.accentColor,
                cornerRadius: SettingsRadius.outerCard
            )
        }
        .settingsCardSurface(cornerRadius: SettingsRadius.outerCard)
        .overlay(
            RoundedRectangle(cornerRadius: SettingsRadius.outerCard, style: .continuous)
                .strokeBorder(profileColor.opacity(0.22), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    /// Left column of the hero: scene identity + the three per-profile
    /// knobs, each under its own uppercase caption, and how to switch
    /// scenes while Halo is up. Each picker keeps its caption as its
    /// accessible name while `labelsHidden` hides the duplicate label.
    private var heroControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            controlGroup("Slot count") {
                if prefs.slotSource == .runningDockApps {
                    dynamicSlotCountBadge
                } else {
                    Picker("Slot count", selection: Binding(
                        get: { prefs.slotCount },
                        set: { prefs.slotCount = $0 }
                    )) {
                        ForEach([4, 6, 8, 10, 12], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }

            controlGroup("Tint") {
                tintSwatchRow
            }

            controlGroup("Fill source") {
                Picker("Fill source", selection: Binding(
                    get: { prefs.slotSource },
                    set: { prefs.slotSource = $0 }
                )) {
                    Text("Usage").tag(ProfileSlotSource.usageAndPins)
                    Text("Open apps").tag(ProfileSlotSource.runningDockApps)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            if prefs.slotSource == .usageAndPins {
                controlGroup("Ranking") {
                    Picker("Ranking", selection: Binding(
                        get: { prefs.frequencyProfile },
                        set: { prefs.frequencyProfile = $0 }
                    )) {
                        Text("MFU").tag(FrequencyProfile.mfuOnly)
                        Text("Balanced").tag(FrequencyProfile.balanced)
                        Text("MRU").tag(FrequencyProfile.mruOnly)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            } else {
                Text("Unpinned slots mirror apps currently open in the Dock in a stable order so positions don't jump.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Each profile remembers its own slot count, tint, and ranking. Tab / ⇧Tab during summon switches profiles.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var profileHeading: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.dashed.inset.filled")
                .font(.system(size: 18))
                .foregroundStyle(profileColor)
                .frame(width: 34, height: 34)
                .background(Circle().fill(profileColor.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(prefs.activeProfile.name)
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(1)
                Text(bindingSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Preview stays independent of profile-wide destructive actions.
    private var heroWheel: some View {
        BindingWheelView(prefs: prefs)
    }

    /// A labelled control block used across the hero's left column: an
    /// uppercase caption stacked over its control.
    @ViewBuilder
    private func controlGroup<Content: View>(
        _ titleKey: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(titleKey)
                .font(.system(size: 11, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// Hidden-pin overflow, shown as its own card below the hero when the
    /// slot count is too low to surface every pin.
    private var hiddenPinsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hidden pins (slot count too low)")
                .font(.system(size: 11, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            ForEach(prefs.overflowPinnedBundleIDs, id: \.self) { id in
                HStack {
                    if let icon = AppIconResolver.icon(for: id) {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(displayName(for: id))
                    Spacer()
                    Text(id)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardSurface()
    }

    /// The active profile's ambient tint, or the accent colour when none is
    /// set — mirrors the pill-dot logic in `ProfileBar` so the card and the
    /// selected pill share one colour.
    private var profileColor: Color {
        prefs.activeProfile.tint?.swiftUIColor ?? Color.accentColor
    }

    // MARK: - Tint picker

    /// Eight OKLCH-tuned swatches + a "no tint" cell. Selecting a
    /// swatch writes it as the active profile's ambient `tint`; the "no
    /// tint" cell clears it. Selection is ring-outlined; matching is by
    /// hue within a small tolerance so the picker stays visually stable
    /// even if a swatch was previously round-tripped through sRGB.
    private var tintSwatchRow: some View {
        // Swatches only — the enclosing controlGroup supplies the "Tint"
        // caption, so this row is left-aligned with no leading label.
        HStack(spacing: 5) {
            ForEach(Array(Self.tintSwatches.enumerated()), id: \.offset) { _, swatch in
                swatchButton(swatch.color, name: swatch.name)
            }
            Button {
                prefs.setTint(nil, for: prefs.activeProfileID)
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1)
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 18, height: 18)
                .overlay(selectionRing(isSelected: prefs.activeProfile.tint == nil))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("No tint")
            .accessibilityLabel(Text("No tint"))
            .accessibilityAddTraits(prefs.activeProfile.tint == nil ? .isSelected : [])
        }
    }

    private func swatchButton(_ color: IdentityColor, name: LocalizedStringKey) -> some View {
        let selected = matchesActiveTint(color)
        return Button {
            prefs.setTint(color, for: prefs.activeProfileID)
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 18, height: 18)
                .overlay(selectionRing(isSelected: selected))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectionRing(isSelected: Bool) -> some View {
        Circle()
            .strokeBorder(
                isSelected ? Color.accentColor : Color.clear,
                lineWidth: 2
            )
            .padding(-3)
    }

    private func matchesActiveTint(_ color: IdentityColor) -> Bool {
        guard let active = prefs.activeProfile.tint else { return false }
        return abs(active.lightness - color.lightness) < 0.01
            && abs(active.chroma - color.chroma) < 0.01
            && IdentityColor.hueDistance(active.hue, color.hue) < 1.0
    }

    /// Eight swatches at perceptually-matched lightness/chroma, sweeping
    /// hue. Wide enough to give the user a recognisable "scene colour"
    /// without offering the full OKLCH gamut here (the wheel's per-app
    /// override popover is where finer control lives).
    private static let tintSwatches: [(name: LocalizedStringKey, color: IdentityColor)] = [
        ("Red tint", IdentityColor(lightness: 0.65, chroma: 0.18, hue: 25)),
        ("Orange tint", IdentityColor(lightness: 0.72, chroma: 0.17, hue: 55)),
        ("Amber tint", IdentityColor(lightness: 0.78, chroma: 0.16, hue: 90)),
        ("Green tint", IdentityColor(lightness: 0.72, chroma: 0.17, hue: 140)),
        ("Teal tint", IdentityColor(lightness: 0.68, chroma: 0.14, hue: 190)),
        ("Blue tint", IdentityColor(lightness: 0.62, chroma: 0.18, hue: 230)),
        ("Violet tint", IdentityColor(lightness: 0.60, chroma: 0.20, hue: 285)),
        ("Magenta tint", IdentityColor(lightness: 0.65, chroma: 0.18, hue: 325)),
    ]

    private var liveWheelSnapshot: WheelSlotSnapshot {
        _ = runningAppsRevision
        if let delegate = NSApp.delegate as? AppDelegate {
            return delegate.wheelSnapshot()
        }
        let records = UsageStore().allRecords()
        let runningBundleIDs = prefs.slotSource == .runningDockApps
            ? AppDelegate.orderedRunningDockBundleIDs()
            : []
        return WheelSlotResolver.resolve(
            slotCount: prefs.slotCount,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            usageRecords: records,
            identityOverride: { prefs.identityOverride(for: $0) },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            slotSource: prefs.slotSource,
            runningBundleIDs: runningBundleIDs
        )
    }

    private var dynamicSlotCountBadge: some View {
        let snapshot = liveWheelSnapshot
        let appCount = snapshot.appCount
        let ringCount = RadialGeometry.ringCounts(for: snapshot.displaySlotCount).count
        let label: String
        if ringCount > 1 {
            label = String(
                format: NSLocalizedString("Auto · %d apps (%d rings)", comment: "Dynamic multi-ring slot count badge"),
                appCount,
                ringCount
            )
        } else if appCount == 1 {
            label = String(
                format: NSLocalizedString("Auto · %d app", comment: "Dynamic single-app slot count badge"),
                appCount
            )
        } else {
            label = String(
                format: NSLocalizedString("Auto · %d apps", comment: "Dynamic single-ring slot count badge"),
                appCount
            )
        }
        return HStack(spacing: 6) {
            Image(systemName: ringCount > 1 ? "circle.hexagongrid" : "circle.dashed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(profileColor)
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(profileColor.opacity(0.28), lineWidth: 0.8)
                )
        )
    }

    private var bindingSummary: String {
        let snapshot = liveWheelSnapshot
        let slots = prefs.slotCount
        let pinned = snapshot.slots.filter(\.isPinned).count
        let autoCount = snapshot.slots.filter { !$0.isPinned && $0.app != nil }.count
        if prefs.slotSource == .runningDockApps {
            let ringCount = RadialGeometry.ringCounts(for: snapshot.displaySlotCount).count
            if pinned > 0 {
                if ringCount > 1 {
                    return String(
                        format: NSLocalizedString("%d pinned · %d open · %d rings", comment: "Apps tab binding summary with pins and multi-ring open Dock apps"),
                        pinned,
                        autoCount,
                        ringCount
                    )
                }
                return String(
                    format: NSLocalizedString("%d pinned · %d open · dynamic", comment: "Apps tab binding summary with pins and dynamic open Dock apps"),
                    pinned,
                    autoCount
                )
            }
            if ringCount > 1 {
                return String(
                    format: NSLocalizedString("%d open apps · %d rings", comment: "Apps tab binding summary with multi-ring open Dock apps"),
                    autoCount,
                    ringCount
                )
            }
            return String(
                format: NSLocalizedString("%d open apps · dynamic", comment: "Apps tab binding summary with dynamic open Dock apps"),
                autoCount
            )
        }
        if autoCount > 0 {
            return String(
                format: NSLocalizedString("%d pinned · %d auto · %d slots", comment: "Apps tab binding summary with auto-fill count"),
                pinned,
                autoCount,
                slots
            )
        }
        return String(
            format: NSLocalizedString("%d pinned · %d slots", comment: "Apps tab binding summary"),
            pinned,
            slots
        )
    }

    private func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return bundleID }
        return (url.lastPathComponent as NSString).deletingPathExtension
    }
}

// MARK: - App picker sheet

// Internal visibility (no `private`) so `BindingWheelView` in a sibling
// file can host this sheet for the per-slot Pin… action.
/// Settings → Apps empty-slot picker. Thin host around the shared
/// `AppListPicker`; keeps its `onPick` contract so `BindingWheelView`'s
/// `.sheet { AppPickerSheet { … } }` is unchanged.
struct AppPickerSheet: View {
    let onPick: (String?) -> Void

    var body: some View {
        AppListPicker(onPick: onPick)
            .frame(width: 560, height: 560)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
