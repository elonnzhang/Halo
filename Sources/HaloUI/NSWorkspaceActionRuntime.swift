import AppKit
@preconcurrency import Carbon
import HaloCore

/// AppKit-backed `ActionRuntime`. HaloCore stays AppKit-free so unit tests
/// don't drag the UI layer; the live impl lives here next to
/// `NSWorkspaceRuntime`.
public struct NSWorkspaceActionRuntime: ActionRuntime {
    /// Dedicated serial queue for all `NSAppleScript` compile/execute work so
    /// concurrent AppleScript actions never race inside Apple's non-thread-safe
    /// OSA component manager and never block the main thread.
    private static let appleScriptQueue = DispatchQueue(
        label: "com.halo.applescript",
        qos: .userInitiated
    )

    public init() {}

    public func openURL(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    /// Activate the target app, then schedule a key-down + key-up at the
    /// HID tap so the keystroke lands in the app's frontmost window. The
    /// 80 ms gap between activation and post is enough for cooperative
    /// activation to settle on macOS 14+; tighter than that and the
    /// keystroke occasionally hits the previously frontmost app.
    public func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool {
        // Activation step: NSWorkspace.openApplication is the post-macOS-14
        // path that cooperatively activates the target; `NSRunningApplication
        // .activate(options:)` silently drops the call when the caller is
        // an LSUIElement that isn't frontmost. Prefer the running instance's
        // bundle URL so we don't relaunch a relocated binary (matching
        // `NSWorkspaceRuntime.bundleURL(for:)`).
        guard let url = NSRunningApplication.haloLiveInstance(forBundleID: bundleID)?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else {
            return false
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
            if let error {
                let nsError = error as NSError
                HaloLog.switcher.info(
                    "action shortcut activation failed bundleID=\(bundleID) domain=\(nsError.domain) code=\(nsError.code)"
                )
                return
            }
            guard app != nil else {
                HaloLog.switcher.info("action shortcut activation returned nil app bundleID=\(bundleID)")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                Self.postKeystrokeNow(shortcut)
            }
        }
        return true   // optimistic — the activate completion is async
    }

    private static func postKeystrokeNow(_ shortcut: KeyboardShortcut) {
        let source = CGEventSource(stateID: .hidSystemState)
        let flags = CGEventFlags(rawValue: shortcut.modifierMask)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    /// NSAppleScript executes synchronously and pops its own permission
    /// prompts (Apple Events) the first time the script touches another
    /// app. Long scripts (`delay 5`, slow `tell application "X"` round
    /// trips, etc.) would freeze Halo's main thread, so we dispatch to a
    /// background queue and return optimistically. The trade-off: failure
    /// no longer surfaces as a shake-and-fail; the AppleScript runtime's
    /// own error dialogs (or the lack of effect) are the user feedback.
    public func runAppleScript(_ source: String) -> Bool {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // `NSAppleScript` isn't `Sendable` and the underlying OSA component
        // manager is not thread-safe. Construct, compile, and execute on our
        // private serial queue so concurrent scripts never race and main-thread
        // UI never stalls.
        Self.appleScriptQueue.async {
            _ = Self.compileAndExecuteAppleScriptOnQueue(source)
        }
        return true
    }

    /// Compiles and executes `source` asynchronously on `appleScriptQueue`,
    /// reporting whether both compile and execution succeeded.
    ///
    /// Keeps Apple's non-thread-safe OSA component manager serialized with
    /// `runAppleScript(_:)` without blocking Swift's cooperative thread pool.
    /// Returns `false` immediately for empty/whitespace source or cancelled
    /// tasks; if cancelled while queued or running, resumes immediately with
    /// `false` and skips execution if not yet started.
    public static func executeAppleScriptAsync(_ source: String) async -> Bool {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Task.isCancelled else { return false }
        let gate = ContinuationTimeoutGate<Bool>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard gate.install(continuation) else { return }
                Self.appleScriptQueue.async {
                    guard !gate.isResolved else { return }
                    let succeeded = Self.compileAndExecuteAppleScriptOnQueue(source)
                    gate.resume(returning: succeeded)
                }
            }
        } onCancel: {
            gate.resume(returning: false)
        }
    }

    /// Compiles and executes `source` synchronously. Must ONLY be called on
    /// `Self.appleScriptQueue` because Apple's OSA component manager is not
    /// thread-safe.
    private static func compileAndExecuteAppleScriptOnQueue(_ source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else {
            HaloLog.switcher.info("AppleScript failed to initialize")
            return false
        }
        var compileError: NSDictionary?
        guard script.compileAndReturnError(&compileError) else {
            let code = (compileError?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            HaloLog.switcher.info("AppleScript compile failed code=\(code.map(String.init) ?? "unknown")")
            return false
        }
        var executeError: NSDictionary?
        _ = script.executeAndReturnError(&executeError)
        if let executeError {
            let code = (executeError[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            HaloLog.switcher.info("AppleScript failed code=\(code.map(String.init) ?? "unknown")")
            return false
        }
        return true
    }
}

extension ActionExecutor {
    /// Factory for the production macOS runtime.
    public static func live() -> ActionExecutor {
        ActionExecutor(runtime: NSWorkspaceActionRuntime())
    }
}
