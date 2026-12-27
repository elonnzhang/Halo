import Foundation

/// What a user-bound custom Action Arc chip does when triggered. Every
/// kind is a local mechanism; chips live inside the per-app context the
/// arc establishes. Only `.keyboardShortcut` needs Accessibility.
public enum HaloActionKind: String, Codable, Sendable, CaseIterable {
    /// Send a key combo (e.g. ⌘N) to the target app. Halo activates the
    /// app first, then posts the keystroke via `CGEvent`. Requires
    /// Accessibility permission.
    case keyboardShortcut
    /// Run a named macOS Shortcut via `shortcuts://run-shortcut?name=…`.
    /// The Shortcuts app handles permission prompts; Halo just fires the
    /// URL.
    case runShortcut
    /// Run an AppleScript snippet via `NSAppleScript`. Halo executes the
    /// script as-is; if the script controls other apps the user will see
    /// each app's Apple Events permission prompt on first use.
    case appleScript
    /// Open a local folder or file path (`~` expanded) via `NSWorkspace`.
    case openFolder
    /// Open a URL or app deep link (`https://`, `vscode://`, `obsidian://`…)
    /// via `NSWorkspace`.
    case openURL

    /// Default SF Symbol drawn on the chip when the user hasn't picked one.
    public var defaultSFSymbol: String {
        switch self {
        case .keyboardShortcut: return "keyboard"
        case .runShortcut:      return "wand.and.stars"
        case .appleScript:      return "applescript"
        case .openFolder:       return "folder"
        case .openURL:          return "link"
        }
    }

    /// True when executing this kind needs Accessibility permission. Only
    /// synthesized keystrokes do; every other kind runs AX-free.
    public var requiresAX: Bool {
        switch self {
        case .keyboardShortcut:
            return true
        case .runShortcut, .appleScript, .openFolder, .openURL:
            return false
        }
    }
}

/// One bound action displayed on Halo's Action Arc as a per-app custom
/// chip. `id` is stable across edits so the renderer can animate slot
/// reordering without flicker.
public struct HaloAction: Identifiable, Codable, Equatable, Sendable {
    /// Custom chips the Action Arc shows per app, after the three built-ins.
    public static let maxCustomChipsPerApp = 3

    public var id: UUID
    public var label: String
    public var kind: HaloActionKind
    public var payload: String
    /// Optional user override; nil falls back to `kind.defaultSFSymbol`.
    public var sfSymbol: String?

    public init(
        id: UUID = UUID(),
        label: String,
        kind: HaloActionKind,
        payload: String,
        sfSymbol: String? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.payload = payload
        self.sfSymbol = sfSymbol
    }

    /// The symbol the renderer should draw — user override if set, otherwise kind default.
    public var effectiveSFSymbol: String {
        if let trimmed = sfSymbol?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return kind.defaultSFSymbol
    }
}
