import Foundation

/// Pure policy governing when AppKit's main menu routes key equivalents and
/// enables Settings (`⌘,`), keeping launcher overlays and hotkey capture free
/// from accidental menu-bar interception.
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
}
