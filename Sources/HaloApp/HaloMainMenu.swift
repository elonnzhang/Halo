import AppKit
import HaloCore

/// `NSMenu` subclass that gates key-equivalent routing through `MainMenuPolicy`
/// so active launcher overlays (Wheel / ALL) and `KeyCaptureView` hotkey
/// recording never lose chords to standard menu items.
@MainActor
final class HaloShortcutMenu: NSMenu {
    private nonisolated let shouldRouteKeyEquivalent: @MainActor @Sendable () -> Bool

    init(title: String = "", shouldRouteKeyEquivalent: @escaping @MainActor @Sendable () -> Bool) {
        self.shouldRouteKeyEquivalent = shouldRouteKeyEquivalent
        super.init(title: title)
    }

    required init(coder: NSCoder) {
        self.shouldRouteKeyEquivalent = { true }
        super.init(coder: coder)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let gate = shouldRouteKeyEquivalent
        guard MainActor.assumeIsolated(gate) else { return false }
        return super.performKeyEquivalent(with: event)
    }
}

/// Menu target and validator retained by `AppDelegate` for `Settings… (⌘,)`,
/// `Hide Halo (⌘H)`, and `Hide Others (⌥⌘H)`.
@MainActor
final class HaloMainMenuCoordinator: NSObject, NSMenuItemValidation {
    private let canOpenSettings: @MainActor () -> Bool
    private let onOpenSettings: @MainActor () -> Void
    private let canHideApplication: @MainActor () -> Bool
    private let onHideApplication: @MainActor (Any?) -> Void
    private let canHideOtherApplications: @MainActor () -> Bool
    private let onHideOtherApplications: @MainActor (Any?) -> Void

    init(
        canOpenSettings: @escaping @MainActor () -> Bool,
        onOpenSettings: @escaping @MainActor () -> Void,
        canHideApplication: @escaping @MainActor () -> Bool,
        onHideApplication: @escaping @MainActor (Any?) -> Void,
        canHideOtherApplications: @escaping @MainActor () -> Bool,
        onHideOtherApplications: @escaping @MainActor (Any?) -> Void
    ) {
        self.canOpenSettings = canOpenSettings
        self.onOpenSettings = onOpenSettings
        self.canHideApplication = canHideApplication
        self.onHideApplication = onHideApplication
        self.canHideOtherApplications = canHideOtherApplications
        self.onHideOtherApplications = onHideOtherApplications
        super.init()
    }

    @objc func openSettingsFromMenu(_ sender: Any?) {
        guard canOpenSettings() else { return }
        onOpenSettings()
    }

    @objc func hideApplicationFromMenu(_ sender: Any?) {
        guard canHideApplication() else { return }
        onHideApplication(sender)
    }

    @objc func hideOtherApplicationsFromMenu(_ sender: Any?) {
        guard canHideOtherApplications() else { return }
        onHideOtherApplications(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(openSettingsFromMenu(_:)):
            return canOpenSettings()
        case #selector(hideApplicationFromMenu(_:)):
            return canHideApplication()
        case #selector(hideOtherApplicationsFromMenu(_:)):
            return canHideOtherApplications()
        default:
            return true
        }
    }
}

/// Builds and installs Halo's `NSApp.mainMenu` (Application, Edit, Window) so
/// standard macOS editing (`⌘X`/`⌘C`/`⌘V`/`⌘A`/`⌘Z`/`⇧⌘Z`) and window/app
/// shortcuts (`⌘W`/`⌘M`/`⌘H`/`⌥⌘H`/`⌘Q`/`⌘,`) work across all Halo windows.
@MainActor
enum HaloMainMenu {
    static func install(
        app: NSApplication = .shared,
        isLauncherOverlayActive: @escaping @MainActor () -> Bool,
        isCapturingHotkey: @escaping @MainActor () -> Bool,
        isWelcomePresented: @escaping @MainActor () -> Bool,
        onOpenSettings: @escaping @MainActor () -> Void
    ) -> HaloMainMenuCoordinator {
        let shouldRoute: @MainActor () -> Bool = {
            MainMenuPolicy.shouldRouteKeyEquivalent(
                isLauncherOverlayActive: isLauncherOverlayActive(),
                isCapturingHotkey: isCapturingHotkey()
            )
        }
        let canOpenSettings: @MainActor () -> Bool = { [weak app] in
            guard app?.modalWindow == nil else { return false }
            return MainMenuPolicy.canOpenSettingsFromMenu(
                isWelcomePresented: isWelcomePresented(),
                isCapturingHotkey: isCapturingHotkey()
            )
        }
        let canHideApplication: @MainActor () -> Bool = { [weak app] in
            guard app?.modalWindow == nil else { return false }
            return MainMenuPolicy.canHideApplicationFromMenu(
                isWelcomePresented: isWelcomePresented(),
                isCapturingHotkey: isCapturingHotkey()
            )
        }
        let canHideOtherApplications: @MainActor () -> Bool = { [weak app] in
            guard app?.modalWindow == nil else { return false }
            return MainMenuPolicy.canHideOtherApplicationsFromMenu(
                isWelcomePresented: isWelcomePresented(),
                isCapturingHotkey: isCapturingHotkey()
            )
        }

        let coordinator = HaloMainMenuCoordinator(
            canOpenSettings: canOpenSettings,
            onOpenSettings: onOpenSettings,
            canHideApplication: canHideApplication,
            onHideApplication: { [weak app] sender in
                app?.hide(sender)
            },
            canHideOtherApplications: canHideOtherApplications,
            onHideOtherApplications: { [weak app] sender in
                app?.hideOtherApplications(sender)
            }
        )

        let mainMenu = HaloShortcutMenu(title: "", shouldRouteKeyEquivalent: shouldRoute)

        // Application menu
        let appTitle = NSLocalizedString("Halo", comment: "Main menu: Application menu title")
        let appMenu = HaloShortcutMenu(title: appTitle, shouldRouteKeyEquivalent: shouldRoute)
        let settingsItem = NSMenuItem(
            title: NSLocalizedString("Settings…", comment: "Main menu: Open Settings"),
            action: #selector(HaloMainMenuCoordinator.openSettingsFromMenu(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = coordinator
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())

        let hideItem = NSMenuItem(
            title: NSLocalizedString("Hide Halo", comment: "Main menu: Hide application"),
            action: #selector(HaloMainMenuCoordinator.hideApplicationFromMenu(_:)),
            keyEquivalent: "h"
        )
        hideItem.target = coordinator
        appMenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(
            title: NSLocalizedString("Hide Others", comment: "Main menu: Hide other applications"),
            action: #selector(HaloMainMenuCoordinator.hideOtherApplicationsFromMenu(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersItem.target = coordinator
        appMenu.addItem(hideOthersItem)

        let showAllItem = NSMenuItem(
            title: NSLocalizedString("Show All", comment: "Main menu: Show all hidden applications"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        showAllItem.target = app
        appMenu.addItem(showAllItem)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: NSLocalizedString("Quit Halo", comment: "Main menu: Quit application"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = app
        appMenu.addItem(quitItem)

        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu — all items use `target: nil` so AppKit routes through the
        // responder chain and auto-disables them outside text editing views.
        let editTitle = NSLocalizedString("Edit", comment: "Main menu: Edit menu title")
        let editMenu = HaloShortcutMenu(title: editTitle, shouldRouteKeyEquivalent: shouldRoute)

        let undoItem = NSMenuItem(
            title: NSLocalizedString("Undo", comment: "Main menu: Undo"),
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(
            title: NSLocalizedString("Redo", comment: "Main menu: Redo"),
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())

        editMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Cut", comment: "Main menu: Cut"),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        ))
        editMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Copy", comment: "Main menu: Copy"),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        ))
        editMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Paste", comment: "Main menu: Paste"),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        ))
        editMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Select All", comment: "Main menu: Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        ))

        let editMenuItem = NSMenuItem()
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu — `target: nil` honors `windowShouldClose` and
        // auto-disables Close/Minimize for borderless/non-closable panels.
        let windowTitle = NSLocalizedString("Window", comment: "Main menu: Window menu title")
        let windowMenu = HaloShortcutMenu(title: windowTitle, shouldRouteKeyEquivalent: shouldRoute)
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Close", comment: "Main menu: Close window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("Minimize", comment: "Main menu: Minimize window"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))

        let windowMenuItem = NSMenuItem()
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        app.mainMenu = mainMenu
        app.windowsMenu = windowMenu
        return coordinator
    }
}
