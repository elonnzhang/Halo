import AppKit

/// The most recent non-Halo frontmost app, as the menu bar sees it.
/// `isSuppressed` mirrors whether its bundle ID is in the whitelist.
public struct MenuBarFocusState: Equatable, Sendable {
    public let bundleID: String
    public let appName: String
    public let isSuppressed: Bool

    public init(bundleID: String, appName: String, isSuppressed: Bool) {
        self.bundleID = bundleID
        self.appName = appName
        self.isSuppressed = isSuppressed
    }
}

/// Pure presentation rules for the focus-app item and the status icon.
/// Kept separate from `MenuBarController` so tests don't need a live
/// status item.
public enum MenuBarFocusPresentation {
    public static let suppressedIconAlpha: CGFloat = 0.45
    public static let normalIconAlpha: CGFloat = 1.0

    public static func isToggleHidden(for state: MenuBarFocusState?) -> Bool {
        state == nil
    }

    public static func toggleTitle(for state: MenuBarFocusState) -> String {
        let format = state.isSuppressed
            ? NSLocalizedString("Resume Halo in %@", bundle: .main,
                                comment: "Menu bar: remove the frontmost app from the whitelist")
            : NSLocalizedString("Suppress Halo in %@", bundle: .main,
                                comment: "Menu bar: add the frontmost app to the whitelist")
        return String(format: format, state.appName)
    }

    public static func toolTip(for state: MenuBarFocusState?, presenterModeEnabled: Bool = false) -> String {
        let isSuppressed = state?.isSuppressed == true
        if presenterModeEnabled {
            if let state, isSuppressed {
                let format = NSLocalizedString("Halo — Presenter mode · Suppressed in %@", bundle: .main,
                                               comment: "Menu bar icon tooltip while presenter mode is active and the frontmost app is whitelisted")
                return String(format: format, state.appName)
            }
            return NSLocalizedString("Halo — Presenter mode", bundle: .main,
                                     comment: "Menu bar icon tooltip while presenter mode is active")
        }
        guard let state, isSuppressed else {
            return NSLocalizedString("Halo", bundle: .main, comment: "Menu bar icon tooltip")
        }
        let format = NSLocalizedString("Halo — Suppressed in %@", bundle: .main,
                                       comment: "Menu bar icon tooltip while the frontmost app is whitelisted")
        return String(format: format, state.appName)
    }

    public static func iconAlpha(for state: MenuBarFocusState?) -> CGFloat {
        state?.isSuppressed == true ? suppressedIconAlpha : normalIconAlpha
    }

    public static func profileMenuTitle(activeProfileName: String?) -> String {
        let trimmed = activeProfileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return NSLocalizedString("Profile", bundle: .main, comment: "Menu bar profile submenu")
        }
        let format = NSLocalizedString("Profile · %@", bundle: .main,
                                       comment: "Menu bar profile submenu title showing the active profile")
        return String(format: format, trimmed)
    }

    public static func summonItemTitle(shortcutLabel: String?) -> String {
        let trimmed = shortcutLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return NSLocalizedString("Summon Halo", bundle: .main, comment: "Menu bar item")
        }
        let format = NSLocalizedString("Summon Halo (%@)", bundle: .main,
                                       comment: "Menu bar summon item with active shortcut hint")
        return String(format: format, trimmed)
    }

    public static func launchSceneTitle(profileName: String) -> String {
        let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return NSLocalizedString("Launch Scene", bundle: .main,
                                     comment: "Menu bar item: launch all pinned apps in the active profile")
        }
        let format = NSLocalizedString("Launch “%@”", bundle: .main,
                                       comment: "Menu bar item: launch all pinned apps in the active profile")
        return String(format: format, trimmed)
    }
}

/// Whitelist edit applied by the menu bar's focus-app toggle.
public enum MenuBarWhitelist {
    /// Trims `bundleID`, ignoring blank/whitespace-only inputs. Removes every
    /// entry matching the trimmed value case-insensitively (even if padded in
    /// `list`), otherwise appends the trimmed value. Applying it twice restores
    /// the original list (modulo duplicates of `bundleID`, which storage dedupes
    /// anyway).
    public static func toggling(_ bundleID: String,
                                in list: [String]) -> (list: [String], isSuppressed: Bool)
    {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (list, false)
        }
        let matches: (String) -> Bool = {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if list.contains(where: matches) {
            return (list.filter { !matches($0) }, false)
        }
        return (list + [trimmed], true)
    }
}

/// Pure policy governing when status-bar menu items remain interactive.
/// App-modal panels (`NSOpenPanel`, `NSSavePanel`, `NSAlert`) and active
/// hotkey-capture sessions in Settings → Controls leave `NSStatusItem` menus
/// clickable, so non-Quit actions stay disabled until the modal or capture
/// session ends.
public enum MenuBarActionPolicy {
    public static func isActionEnabled(
        isQuit: Bool,
        hasModalWindow: Bool,
        isCapturingHotkey: Bool = false
    ) -> Bool {
        isQuit || (!hasModalWindow && !isCapturingHotkey)
    }
}

@MainActor
public final class MenuBarController {
    private struct StatusItemHandle: @unchecked Sendable {
        let item: NSStatusItem
        let onDidRemove: (@MainActor (NSStatusItem) -> Void)?
    }

    public let statusItem: NSStatusItem
    nonisolated(unsafe) private var statusItemForCleanup: NSStatusItem?
    nonisolated(unsafe) internal var onDidRemoveStatusItemForTesting: (@MainActor (NSStatusItem) -> Void)?
    internal var hasModalWindowOverride: (() -> Bool)?
    public var isCapturingHotkey: (() -> Bool)?
    let menu = NSMenu()
    let profileMenu = NSMenu()
    let summonItem: NSMenuItem
    let profileItem: NSMenuItem
    let launchSceneItem: NSMenuItem
    let presenterModeItem: NSMenuItem
    let studioItem: NSMenuItem
    let practiceItem: NSMenuItem
    let focusToggleItem: NSMenuItem
    let settingsItem: NSMenuItem
    let quitItem: NSMenuItem
    private struct ProfileEntry: Equatable {
        let id: UUID
        let name: String
        let isActive: Bool
    }

    private enum LaunchSceneState: Equatable {
        case hidden
        case visible(profileName: String)
    }

    private let menuBox: MenuBox
    private var presenterModeEnabled = false
    private var lastProfileEntries: [ProfileEntry]?
    private var lastSummonShortcutLabel: String?
    private var lastLaunchSceneState: LaunchSceneState = .hidden
    public private(set) var focusState: MenuBarFocusState?

    public init(onSummon: @escaping () -> Void,
                onSettings: @escaping () -> Void,
                onProfileSelect: @escaping (UUID) -> Void,
                onToggleSuppressFocusApp: @escaping (String) -> Void,
                onLaunchActiveScene: (() -> Void)? = nil,
                onTogglePresenterMode: (() -> Void)? = nil,
                onOpenStudio: (() -> Void)? = nil,
                onOpenPractice: (() -> Void)? = nil,
                onQuit: @escaping () -> Void)
    {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItemForCleanup = statusItem
        if let button = statusItem.button {
            // Glyph: ring-with-dot, the Halo mark.
            button.image = NSImage(systemSymbolName: "circle.dashed.inset.filled",
                                   accessibilityDescription: "Halo")
            button.image?.isTemplate = true
        }

        let box = MenuBox(
            onSummon: onSummon,
            onSettings: onSettings,
            onProfileSelect: onProfileSelect,
            onToggleSuppressFocusApp: onToggleSuppressFocusApp,
            onLaunchActiveScene: onLaunchActiveScene,
            onTogglePresenterMode: onTogglePresenterMode,
            onOpenStudio: onOpenStudio,
            onOpenPractice: onOpenPractice,
            onQuit: onQuit
        )
        menuBox = box

        summonItem = NSMenuItem(
            title: MenuBarFocusPresentation.summonItemTitle(shortcutLabel: nil),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ""
        )
        summonItem.target = box
        summonItem.representedObject = HaloMenuAction.summon

        focusToggleItem = NSMenuItem(title: "",
                                     action: #selector(MenuBox.fireFocusToggle(_:)),
                                     keyEquivalent: "")
        focusToggleItem.target = box
        focusToggleItem.isHidden = true

        profileItem = NSMenuItem(
            title: NSLocalizedString("Profile", bundle: .main, comment: "Menu bar profile submenu"),
            action: nil,
            keyEquivalent: ""
        )
        profileItem.submenu = profileMenu

        launchSceneItem = NSMenuItem(
            title: NSLocalizedString("Launch Scene", bundle: .main, comment: "Menu bar item: launch pinned apps in active scene"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ""
        )
        launchSceneItem.target = box
        launchSceneItem.representedObject = HaloMenuAction.launchScene
        launchSceneItem.isHidden = true

        presenterModeItem = NSMenuItem(
            title: NSLocalizedString("Presenter mode", bundle: .main, comment: "Presenter mode"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ""
        )
        presenterModeItem.target = box
        presenterModeItem.representedObject = HaloMenuAction.presenterMode
        presenterModeItem.state = .off
        presenterModeItem.isHidden = onTogglePresenterMode == nil

        studioItem = NSMenuItem(
            title: NSLocalizedString("Halo Studio…", bundle: .main, comment: "Menu bar item: open Halo Studio"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ""
        )
        studioItem.target = box
        studioItem.representedObject = HaloMenuAction.openStudio
        studioItem.isHidden = onOpenStudio == nil

        practiceItem = NSMenuItem(
            title: NSLocalizedString("Practice Mode…", bundle: .main, comment: "Menu bar item: open Practice Arena"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ""
        )
        practiceItem.target = box
        practiceItem.representedObject = HaloMenuAction.openPractice
        practiceItem.isHidden = onOpenPractice == nil

        settingsItem = NSMenuItem(
            title: NSLocalizedString("Settings…", bundle: .main, comment: "Menu bar item"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = box
        settingsItem.representedObject = HaloMenuAction.settings

        quitItem = NSMenuItem(
            title: NSLocalizedString("Quit Halo", bundle: .main, comment: "Menu bar item"),
            action: #selector(MenuBox.fire(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = box
        quitItem.representedObject = HaloMenuAction.quit

        menu.addItem(summonItem)
        menu.addItem(focusToggleItem)
        menu.addItem(.separator())
        menu.addItem(profileItem)
        menu.addItem(launchSceneItem)
        menu.addItem(presenterModeItem)
        menu.addItem(.separator())
        menu.addItem(studioItem)
        menu.addItem(practiceItem)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu

        box.hasModalWindow = { [weak self] in
            self?.hasModalWindow ?? (NSApp?.modalWindow != nil)
        }
        box.isCapturingHotkey = { [weak self] in
            self?.isCapturingHotkey?() ?? false
        }

        applyFocusState(nil)
    }

    private var hasModalWindow: Bool {
        hasModalWindowOverride?() ?? (NSApp?.modalWindow != nil)
    }

    deinit {
        guard let item = statusItemForCleanup else { return }
        statusItemForCleanup = nil
        let handle = StatusItemHandle(item: item, onDidRemove: onDidRemoveStatusItemForTesting)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                Self.removeStatusItem(handle.item, onDidRemove: handle.onDidRemove)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Self.removeStatusItem(handle.item, onDidRemove: handle.onDidRemove)
                }
            }
        }
    }

    /// Removes the status item from the system menu bar. Idempotent; safe to
    /// call explicitly before release or allow `deinit` to handle cleanup.
    public func teardown() {
        guard let item = statusItemForCleanup else { return }
        statusItemForCleanup = nil
        Self.removeStatusItem(item, onDidRemove: onDidRemoveStatusItemForTesting)
    }

    private static func removeStatusItem(
        _ item: NSStatusItem,
        onDidRemove: (@MainActor (NSStatusItem) -> Void)?
    ) {
        NSStatusBar.system.removeStatusItem(item)
        onDidRemove?(item)
    }

    /// Rebuild the Profile submenu. Caller (AppDelegate) invokes from
    /// `applyPreferences()` so the list stays fresh on every prefs change
    /// (add / rename / delete / switch). Avoids NSMenuDelegate's
    /// non-isolated callback path.
    ///
    /// If there's only one profile, the parent item is hidden — the
    /// submenu has nothing useful to switch to.
    public func setProfiles(_ entries: [(id: UUID, name: String, isActive: Bool)]) {
        let next = entries.map { ProfileEntry(id: $0.id, name: $0.name, isActive: $0.isActive) }
        guard next != lastProfileEntries else { return }
        lastProfileEntries = next

        profileMenu.removeAllItems()
        for entry in entries {
            let item = NSMenuItem(title: entry.name,
                                  action: #selector(MenuBox.fireProfile(_:)),
                                  keyEquivalent: "")
            item.target = menuBox
            item.representedObject = entry.id
            item.state = entry.isActive ? .on : .off
            profileMenu.addItem(item)
        }
        profileItem.title = MenuBarFocusPresentation.profileMenuTitle(
            activeProfileName: entries.first(where: \.isActive)?.name
        )
        profileItem.isHidden = entries.count <= 1
    }

    /// Sync the "Summon Halo" menu item title with the active summon shortcut hint.
    public func setSummonShortcut(_ label: String?) {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        guard normalized != lastSummonShortcutLabel else { return }
        lastSummonShortcutLabel = normalized
        summonItem.title = MenuBarFocusPresentation.summonItemTitle(shortcutLabel: normalized)
    }

    /// Show or hide the menu-bar "Launch Scene" action for the active profile.
    public func setLaunchScene(profileName: String, hasPinnedApps: Bool) {
        let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let canShow = hasPinnedApps && menuBox.onLaunchActiveScene != nil
        let next: LaunchSceneState = canShow ? .visible(profileName: trimmed) : .hidden
        guard next != lastLaunchSceneState else { return }
        lastLaunchSceneState = next

        launchSceneItem.isHidden = !canShow
        if canShow {
            launchSceneItem.title = MenuBarFocusPresentation.launchSceneTitle(profileName: trimmed)
        }
    }

    /// Sync the Presenter Mode item's check mark, tooltip, and VoiceOver label with preferences.
    public func setPresenterMode(_ enabled: Bool) {
        guard enabled != presenterModeEnabled else { return }
        presenterModeEnabled = enabled
        presenterModeItem.state = enabled ? .on : .off
        syncButtonDescription()
    }

    /// Sync the focus-app toggle and the status icon's suppressed look.
    /// `nil` means there's no frontmost app worth offering (hides the item).
    public func setFocusApp(_ state: MenuBarFocusState?) {
        guard state != focusState else { return }
        applyFocusState(state)
    }

    private func applyFocusState(_ state: MenuBarFocusState?) {
        focusState = state
        focusToggleItem.isHidden = MenuBarFocusPresentation.isToggleHidden(for: state)
        if let state {
            focusToggleItem.title = MenuBarFocusPresentation.toggleTitle(for: state)
            focusToggleItem.state = .off
            focusToggleItem.representedObject = state.bundleID
        } else {
            focusToggleItem.title = ""
            focusToggleItem.state = .off
            focusToggleItem.representedObject = nil
        }
        statusItem.button?.alphaValue = MenuBarFocusPresentation.iconAlpha(for: state)
        syncButtonDescription()
    }

    private func syncButtonDescription() {
        let tooltip = MenuBarFocusPresentation.toolTip(
            for: focusState,
            presenterModeEnabled: presenterModeEnabled
        )
        statusItem.button?.toolTip = tooltip
        statusItem.button?.setAccessibilityLabel(tooltip)
    }
}

private enum HaloMenuAction {
    case summon, launchScene, presenterMode, openStudio, openPractice, settings, quit
}

@MainActor
private final class MenuBox: NSObject, NSMenuItemValidation {
    let onSummon: () -> Void
    let onSettings: () -> Void
    let onProfileSelect: (UUID) -> Void
    let onToggleSuppressFocusApp: (String) -> Void
    let onLaunchActiveScene: (() -> Void)?
    let onTogglePresenterMode: (() -> Void)?
    let onOpenStudio: (() -> Void)?
    let onOpenPractice: (() -> Void)?
    let onQuit: () -> Void
    var hasModalWindow: () -> Bool = { NSApp?.modalWindow != nil }
    var isCapturingHotkey: () -> Bool = { false }

    init(onSummon: @escaping () -> Void,
         onSettings: @escaping () -> Void,
         onProfileSelect: @escaping (UUID) -> Void,
         onToggleSuppressFocusApp: @escaping (String) -> Void,
         onLaunchActiveScene: (() -> Void)?,
         onTogglePresenterMode: (() -> Void)?,
         onOpenStudio: (() -> Void)?,
         onOpenPractice: (() -> Void)?,
         onQuit: @escaping () -> Void)
    {
        self.onSummon = onSummon
        self.onSettings = onSettings
        self.onProfileSelect = onProfileSelect
        self.onToggleSuppressFocusApp = onToggleSuppressFocusApp
        self.onLaunchActiveScene = onLaunchActiveScene
        self.onTogglePresenterMode = onTogglePresenterMode
        self.onOpenStudio = onOpenStudio
        self.onOpenPractice = onOpenPractice
        self.onQuit = onQuit
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let modalActive = hasModalWindow()
        let capturingHotkey = isCapturingHotkey()
        switch menuItem.action {
        case #selector(fire(_:)):
            guard let action = menuItem.representedObject as? HaloMenuAction else {
                return false
            }
            guard MenuBarActionPolicy.isActionEnabled(
                isQuit: action == .quit,
                hasModalWindow: modalActive,
                isCapturingHotkey: capturingHotkey
            ) else {
                return false
            }
            switch action {
            case .summon, .settings, .quit:
                return true
            case .launchScene:
                return onLaunchActiveScene != nil
            case .presenterMode:
                return onTogglePresenterMode != nil
            case .openStudio:
                return onOpenStudio != nil
            case .openPractice:
                return onOpenPractice != nil
            }
        case #selector(fireProfile(_:)):
            guard menuItem.representedObject is UUID else { return false }
            return MenuBarActionPolicy.isActionEnabled(
                isQuit: false,
                hasModalWindow: modalActive,
                isCapturingHotkey: capturingHotkey
            )
        case #selector(fireFocusToggle(_:)):
            guard menuItem.representedObject is String else { return false }
            return MenuBarActionPolicy.isActionEnabled(
                isQuit: false,
                hasModalWindow: modalActive,
                isCapturingHotkey: capturingHotkey
            )
        default:
            return false
        }
    }

    @objc func fire(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? HaloMenuAction else { return }
        guard MenuBarActionPolicy.isActionEnabled(
            isQuit: action == .quit,
            hasModalWindow: hasModalWindow(),
            isCapturingHotkey: isCapturingHotkey()
        ) else { return }
        switch action {
        case .summon: onSummon()
        case .launchScene: onLaunchActiveScene?()
        case .presenterMode: onTogglePresenterMode?()
        case .openStudio: onOpenStudio?()
        case .openPractice: onOpenPractice?()
        case .settings: onSettings()
        case .quit: onQuit()
        }
    }

    @objc func fireProfile(_ sender: NSMenuItem) {
        guard MenuBarActionPolicy.isActionEnabled(
            isQuit: false,
            hasModalWindow: hasModalWindow(),
            isCapturingHotkey: isCapturingHotkey()
        ) else { return }
        guard let id = sender.representedObject as? UUID else { return }
        onProfileSelect(id)
    }

    @objc func fireFocusToggle(_ sender: NSMenuItem) {
        guard MenuBarActionPolicy.isActionEnabled(
            isQuit: false,
            hasModalWindow: hasModalWindow(),
            isCapturingHotkey: isCapturingHotkey()
        ) else { return }
        guard let bundleID = sender.representedObject as? String else { return }
        onToggleSuppressFocusApp(bundleID)
    }
}
