import Foundation

/// Platform contract for executing a HaloAction. Lives in HaloCore so unit
/// tests can substitute a fake runtime; the AppKit-backed `live` impl lives
/// in HaloUI alongside `NSWorkspaceRuntime`.
public protocol ActionRuntime: Sendable {
    /// Open any URL via `NSWorkspace.open`. Used by the shortcuts:// scheme
    /// that drives `runShortcut` and `openURL` links. Returns false when
    /// `NSWorkspace.open` reports failure.
    func openURL(_ url: URL) -> Bool

    /// Open a plain directory URL in Finder. Live runtimes verify the resolved
    /// destination is a non-package directory before opening so `.app` bundles
    /// and executable files cannot be launched via `.openFolder`.
    func openFolder(_ url: URL) -> Bool

    /// Activate `bundleID` and then post a `CGEvent` keystroke at the
    /// system HID tap. Requires Accessibility permission for the keystroke
    /// half; the caller is responsible for gating on permission. Returns
    /// true after the keystroke is scheduled; activation completion is
    /// best-effort.
    func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool

    /// Compile + execute an AppleScript snippet via NSAppleScript. Returns
    /// false on compile error / runtime error / Apple Events permission
    /// denied; the AppleScript itself may surface its own UI (e.g. a
    /// "Halo wants to control X" Apple Events prompt) on first run.
    func runAppleScript(_ source: String) -> Bool
}

public extension ActionRuntime {
    func openFolder(_ url: URL) -> Bool {
        openURL(url)
    }
}

public enum ActionOutcome: Equatable, Sendable {
    case executed
    case failed
}

public enum ActionValidationResult: Equatable, Sendable {
    case valid
    case emptyPayload
    case invalidURL
    case invalidFolder
    case invalidShortcut

    public var isValid: Bool { self == .valid }
}

public struct ActionExecutor: Sendable {
    private static let blockedURLSchemes: Set<String> = [
        "file",
        "javascript",
        "data",
        "vbscript",
        "blob",
        "about",
        "applescript",
    ]

    private let runtime: ActionRuntime

    public init(runtime: ActionRuntime) {
        self.runtime = runtime
    }

    /// Run `action` in the context of `bundleID`. Every action kind requires a
    /// non-blank `bundleID` (trimmed of surrounding whitespace); keystrokes
    /// target that app directly, while Shortcut/URL/folder/AppleScript actions
    /// ignore the bundleID once validated.
    @discardableResult
    public func execute(_ action: HaloAction, forBundleID bundleID: String) -> ActionOutcome {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else {
            HaloLog.switcher.info("action \(action.kind.rawValue) → FAILED (empty bundleID)")
            return .failed
        }
        switch action.kind {
        case .keyboardShortcut:
            guard let combo = KeyboardShortcut.parse(action.payload) else {
                HaloLog.switcher.info("action keystroke → \(trimmedBundleID) → FAILED (parse)")
                return .failed
            }
            let ok = runtime.postKeystroke(combo, toBundleID: trimmedBundleID)
            HaloLog.switcher.info("action keystroke → \(trimmedBundleID) → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .runShortcut:
            // `shortcuts://run-shortcut?name=<name>` — system handles
            // permission prompt and "shortcut not found" UI. We treat
            // URL-open success as success; if the Shortcuts app pops a
            // "not found" toast that's its surface, not ours.
            let trimmed = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                HaloLog.switcher.info("action runShortcut → FAILED (empty)")
                return .failed
            }
            guard let url = Self.shortcutURL(forName: trimmed) else {
                HaloLog.switcher.info("action runShortcut → FAILED (encode)")
                return .failed
            }
            let ok = runtime.openURL(url)
            HaloLog.switcher.info("action runShortcut → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .appleScript:
            let trimmed = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                HaloLog.switcher.info("action appleScript empty payload → FAILED")
                return .failed
            }
            let ok = runtime.runAppleScript(trimmed)
            HaloLog.switcher.info("action appleScript → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .openFolder:
            guard let url = Self.folderURL(from: action.payload) else {
                HaloLog.switcher.info("action openFolder → FAILED (invalid)")
                return .failed
            }
            let ok = runtime.openFolder(url)
            HaloLog.switcher.info("action openFolder → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed

        case .openURL:
            guard let url = Self.linkURL(from: action.payload) else {
                HaloLog.switcher.info("action openURL → FAILED (invalid)")
                return .failed
            }
            let ok = runtime.openURL(url)
            HaloLog.switcher.info("action openURL \(url.scheme ?? "") → \(ok ? "ok" : "FAILED")")
            return ok ? .executed : .failed
        }
    }

    /// Pure pre-flight validation of an action's payload before saving or
    /// testing. Does not touch the filesystem, network, or Accessibility APIs
    /// (callers gate Accessibility separately via `action.kind.requiresAX`).
    public static func validate(_ action: HaloAction) -> ActionValidationResult {
        validate(kind: action.kind, payload: action.payload)
    }

    public static func validate(kind: HaloActionKind, payload: String) -> ActionValidationResult {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .emptyPayload }

        switch kind {
        case .openFolder:
            return Self.folderURL(from: trimmed) == nil ? .invalidFolder : .valid
        case .runShortcut, .appleScript:
            return .valid
        case .openURL:
            return Self.linkURL(from: trimmed) == nil ? .invalidURL : .valid
        case .keyboardShortcut:
            return KeyboardShortcut.parse(trimmed) == nil ? .invalidShortcut : .valid
        }
    }

    /// Builds a `shortcuts://run-shortcut?name=…` URL for a macOS Shortcut
    /// name, trimming surrounding whitespace/newlines and returning `nil` when
    /// blank. Literal `+` characters in the encoded query are explicitly
    /// percent-encoded as `%2B` so Shortcuts' form-urlencoded parser preserves
    /// `+` instead of decoding it as a space.
    public static func shortcutURL(forName rawName: String) -> URL? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [URLQueryItem(name: "name", value: trimmed)]
        if let encodedQuery = components.percentEncodedQuery {
            components.percentEncodedQuery = encodedQuery.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    /// Parses and validates an `.openFolder` payload. Trims surrounding
    /// whitespace/newlines, rejects empty strings, embedded ASCII control
    /// characters, relative paths, and `~otheruser` home lookups before
    /// expanding `~`, and requires an absolute path starting with `"/"`.
    public static func folderURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !containsASCIIControlCharacters(trimmed),
              trimmed == "~" || trimmed.hasPrefix("~/") || trimmed.hasPrefix("/")
        else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard !expanded.isEmpty,
              expanded.hasPrefix("/"),
              !containsASCIIControlCharacters(expanded)
        else { return nil }
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    /// Parses an `openURL` payload. Requires an explicit, non-blocked scheme
    /// and a non-empty remainder, rejects embedded ASCII control characters,
    /// and blocks dangerous schemes (`file`, `javascript`, `data`, `vbscript`,
    /// `blob`, `about`, `applescript`) so bare hosts (`example.com`), `https://`
    /// alone, and unsafe schemes are rejected while web links and app deep links
    /// remain allowed. For `http` and `https` URLs, strictly requires an
    /// authority (`//`), a non-empty whitespace-free host, and an optional port
    /// within `1...65535`.
    public static func linkURL(from payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !containsASCIIControlCharacters(trimmed),
              let url = URL(string: trimmed),
              let scheme = url.scheme, !scheme.isEmpty
        else { return nil }
        let lowerScheme = scheme.lowercased()
        guard !Self.blockedURLSchemes.contains(lowerScheme) else { return nil }
        let afterScheme = trimmed.dropFirst(scheme.count + 1)
        if lowerScheme == "http" || lowerScheme == "https" {
            guard afterScheme.hasPrefix("//"),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let host = components.host,
                  !host.isEmpty,
                  !host.contains(where: \.isWhitespace)
            else { return nil }
            if let port = components.port {
                guard (1...65535).contains(port) else { return nil }
            } else if components.rangeOfPort != nil {
                return nil
            } else {
                let afterAuthorityPrefix = afterScheme.dropFirst(2)
                let authorityEnd = afterAuthorityPrefix.firstIndex {
                    $0 == "/" || $0 == "?" || $0 == "#"
                } ?? afterAuthorityPrefix.endIndex
                let authority = afterAuthorityPrefix[..<authorityEnd]
                let hostPort: Substring
                if let atIndex = authority.lastIndex(of: "@") {
                    hostPort = authority[authority.index(after: atIndex)...]
                } else {
                    hostPort = authority
                }
                if hostPort.hasPrefix("[") {
                    guard let closeBracket = hostPort.firstIndex(of: "]") else { return nil }
                    let afterBracket = hostPort[hostPort.index(after: closeBracket)...]
                    guard afterBracket.isEmpty else { return nil }
                } else if hostPort.contains(":") {
                    return nil
                }
            }
            return url
        }
        let remainder = afterScheme.drop { $0 == "/" }
        return remainder.isEmpty ? nil : url
    }

    /// Returns `true` when `raw` begins with one of `blockedURLSchemes`
    /// (`file`, `javascript`, `data`, `vbscript`, `blob`, `about`, `applescript`),
    /// case-insensitively, even if the remainder after `:` contains unescaped
    /// spaces, newlines, or other characters. Empty strings and strings with
    /// non-scheme characters before `:` return `false`.
    public static func hasBlockedURLScheme(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let colon = trimmed.firstIndex(of: ":")
        else { return false }
        let scheme = trimmed[..<colon]
        guard !scheme.isEmpty else { return false }
        return Self.blockedURLSchemes.contains(scheme.lowercased())
    }

    private static func containsASCIIControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }
}

/// Pure interaction policy for `ActionEditorSheet`, keeping dismiss, submit,
/// folder-picker, Accessibility-grant, and draft-editing controls strictly
/// aligned while an async AppleScript test (`isTesting`) or `NSOpenPanel`
/// (`isChoosingFolder`) is active, or when the host window is closed,
/// miniaturized, or system-suspended.
public enum ActionEditorInteractionPolicy {
    public static func canDismissSheet(
        hasFinished: Bool,
        isTesting: Bool,
        isChoosingFolder: Bool
    ) -> Bool {
        !hasFinished && !isTesting && !isChoosingFolder
    }

    public static func canSubmitSheet(
        hasFinished: Bool,
        isValid: Bool,
        isTesting: Bool,
        isChoosingFolder: Bool
    ) -> Bool {
        !hasFinished && isValid && !isTesting && !isChoosingFolder
    }

    public static func canChooseFolder(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasFinished: Bool,
        isTesting: Bool,
        isChoosingFolder: Bool
    ) -> Bool {
        isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !hasFinished
            && !isTesting
            && !isChoosingFolder
    }

    public static func canGrantAccessibility(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasFinished: Bool,
        isTesting: Bool,
        isChoosingFolder: Bool
    ) -> Bool {
        isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
            && !hasFinished
            && !isTesting
            && !isChoosingFolder
    }

    public static func canEditDraftControls(
        hasFinished: Bool,
        isTesting: Bool,
        isChoosingFolder: Bool
    ) -> Bool {
        !hasFinished && !isTesting && !isChoosingFolder
    }
}
