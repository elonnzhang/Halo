import Foundation

/// Pure policy governing when AppKit's main menu routes key equivalents and
/// enables Settings (`⌘,`), Hide Halo (`⌘H`), and Hide Others (`⌥⌘H`), keeping
/// launcher overlays, Welcome Guide, and hotkey capture free from accidental
/// menu-bar interception or deadlocks.
public enum MainMenuPolicy {
    public static func shouldRouteKeyEquivalent(
        isLauncherOverlayActive: Bool,
        isCapturingHotkey: Bool
    ) -> Bool {
        !isLauncherOverlayActive && !isCapturingHotkey
    }

    public static func canOpenSettingsFromMenu(
        isWelcomePresented: Bool,
        isCapturingHotkey: Bool
    ) -> Bool {
        !isWelcomePresented && !isCapturingHotkey
    }

    public static func canHideApplicationFromMenu(
        isWelcomePresented: Bool,
        isCapturingHotkey: Bool
    ) -> Bool {
        !isWelcomePresented && !isCapturingHotkey
    }

    public static func canHideOtherApplicationsFromMenu(
        isWelcomePresented: Bool,
        isCapturingHotkey: Bool
    ) -> Bool {
        !isWelcomePresented && !isCapturingHotkey
    }
}
