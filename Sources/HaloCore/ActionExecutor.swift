import Foundation

/// Platform contract for executing a HaloAction. Lives in HaloCore so unit
/// tests can substitute a fake runtime; the AppKit-backed `live` impl lives
/// in HaloUI alongside `NSWorkspaceRuntime`.
public protocol ActionRuntime: Sendable {
    /// Open any URL via `NSWorkspace.open`. Used by the shortcuts:// scheme
    /// that drives `runShortcut`, plus `openFolder` file URLs and
    /// `openURL` links. Returns false when `NSWorkspace.open` reports
    /// failure.
    func openURL(_ url: URL) -> Bool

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

public enum ActionOutcome: Equatable, Sendable {
    case executed
    case failed
}

public enum ActionValidationResult: Equatable, Sendable {
    case valid
    case emptyPayload
    case invalidURL
    case invalidShortcut

    public var isValid: Bool { self == .valid }
}

public struct ActionExecutor: Sendable {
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
            // "not found" toast that's its surface, not ours. URLComponents
            // takes care of percent-encoding the query value, including
            // reserved characters that bare `.urlQueryAllowed` lets through.
            let trimmed = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                HaloLog.switcher.info("action runShortcut → FAILED (empty)")
                return .failed
            }
            var components = URLComponents()
            components.scheme = "shortcuts"
            components.host = "run-shortcut"
            components.queryItems = [URLQueryItem(name: "name", value: trimmed)]
            guard let url = components.url else {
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
            let trimmed = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = (trimmed as NSString).expandingTildeInPath
            guard !path.isEmpty else {
                HaloLog.switcher.info("action openFolder empty payload → FAILED")
                return .failed
            }
            let ok = runtime.openURL(URL(fileURLWithPath: path))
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
        case .openFolder, .runShortcut, .appleScript:
            return .valid
        case .openURL:
            return Self.linkURL(from: trimmed) == nil ? .invalidURL : .valid
        case .keyboardShortcut:
            return KeyboardShortcut.parse(trimmed) == nil ? .invalidShortcut : .valid
        }
    }

    /// Parses an `openURL` payload. Requires an explicit scheme and a
    /// non-empty remainder, so bare hosts (`example.com`) and `https://`
    /// alone are rejected instead of being guessed at.
    public static func linkURL(from payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme, !scheme.isEmpty
        else { return nil }
        let remainder = trimmed.dropFirst(scheme.count + 1).drop { $0 == "/" }
        return remainder.isEmpty ? nil : url
    }
}
