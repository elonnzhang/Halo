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

    /// Resolves symlinks once and returns the canonical URL only when `url` is
    /// a file URL whose target exists on disk as a plain directory and is
    /// definitively not a macOS package bundle (`isPackage == false`, failing
    /// closed when `isPackage` is unavailable).
    private static func resolvedPlainDirectoryURL(at url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        guard let values = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              values.isDirectory == true,
              values.isPackage == false
        else { return nil }
        return resolved
    }

    public static func isPlainDirectory(at url: URL) -> Bool {
        resolvedPlainDirectoryURL(at: url) != nil
    }

    /// Returns true when `path` is an absolute path without ASCII control
    /// characters that resolves on disk to a plain directory (excluding
    /// regular files, macOS package bundles such as `.app`, dangling symlinks,
    /// and missing paths).
    public static func isPlainDirectory(atPath path: String) -> Bool {
        guard path.hasPrefix("/"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { return false }
        return isPlainDirectory(at: URL(fileURLWithPath: path, isDirectory: true))
    }

    public func openFolder(_ url: URL) -> Bool {
        guard let resolved = Self.resolvedPlainDirectoryURL(at: url) else {
            HaloLog.switcher.info("action openFolder blocked: target is not a plain directory")
            return false
        }
        return NSWorkspace.shared.open(resolved)
    }

    internal static let keystrokeInitialDelay: TimeInterval = 0.08
    internal static let keystrokeRetryDelay: TimeInterval = 0.08
    /// Isolated private event source so synthetic shortcut events carry only
    /// `shortcut.modifierMask` without leaking physically held summon keys.
    internal static let keystrokeEventSourceStateID: CGEventSourceStateID = .privateState

    private static let keystrokeGenerationLock = NSLock()
    nonisolated(unsafe) private static var keystrokeGeneration: UInt64 = 0

    internal static func nextKeystrokeGeneration() -> UInt64 {
        keystrokeGenerationLock.lock()
        defer { keystrokeGenerationLock.unlock() }
        keystrokeGeneration &+= 1
        return keystrokeGeneration
    }

    internal static func isCurrentKeystrokeGeneration(_ generation: UInt64) -> Bool {
        keystrokeGenerationLock.lock()
        defer { keystrokeGenerationLock.unlock() }
        return keystrokeGeneration == generation
    }

    /// Invalidates any in-flight `postKeystroke(_:toBundleID:)` activation or
    /// delayed keystroke timer so a superseded, cancelled, suspended, or
    /// re-summoned session never fires synthetic keystrokes into a background
    /// app or yields Halo activation unexpectedly.
    public static func cancelPendingKeystrokes() {
        _ = nextKeystrokeGeneration()
    }

    internal static func isAllowedKeystrokeTarget(
        bundleID: String,
        selfBundleID: String? = Bundle.main.bundleIdentifier,
        targetPID: pid_t? = nil,
        selfPID: pid_t? = nil
    ) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let targetPID, let selfPID, targetPID > 0, selfPID > 0, targetPID == selfPID {
            return false
        }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selfID.isEmpty,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return false
        }
        return true
    }

    internal static func isMatchingExternalFrontmostTarget(
        frontmostBundleID: String?,
        frontmostPID: pid_t?,
        targetBundleID: String,
        selfBundleID: String? = Bundle.main.bundleIdentifier,
        selfPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        let normalizedTarget = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAllowedKeystrokeTarget(
            bundleID: normalizedTarget,
            selfBundleID: selfBundleID,
            targetPID: frontmostPID,
            selfPID: selfPID
        ) else {
            return false
        }
        guard let actual = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !actual.isEmpty else {
            return false
        }
        guard isAllowedKeystrokeTarget(
            bundleID: actual,
            selfBundleID: selfBundleID,
            targetPID: frontmostPID,
            selfPID: selfPID
        ) else {
            return false
        }
        return actual.caseInsensitiveCompare(normalizedTarget) == .orderedSame
    }

    internal static func shouldYieldHaloActivationOnKeystrokeAbort(
        haloIsActive: Bool,
        hasVisibleSecondaryWindow: Bool,
        hasVisibleLauncherWindow: Bool = false
    ) -> Bool {
        haloIsActive && !hasVisibleSecondaryWindow && !hasVisibleLauncherWindow
    }

    /// Returns `true` when an interactive launcher overlay (Wheel or ALL grid)
    /// is currently presented on screen. Fading-out overlays set
    /// `ignoresMouseEvents = true` immediately on dismiss (while `isVisible`
    /// remains `true` for the 180 ms fade), so checking `!ignoresMouseEvents`
    /// ensures a just-dismissed Wheel does not block yielding Halo activation
    /// when a keystroke aborts at 80–160 ms, while a freshly re-summoned Wheel
    /// or ALL grid is preserved. Non-launcher windows (`NSStatusBarWindow`,
    /// ripple/backdrop panels) are not `HaloOverlayPanel` and are excluded.
    @MainActor
    internal static func hasVisibleLauncherWindow(
        in windows: [NSWindow] = NSApp?.windows ?? []
    ) -> Bool {
        windows.contains { window in
            window is HaloOverlayPanel && window.isVisible && !window.ignoresMouseEvents
        }
    }

    @MainActor
    private static func yieldHaloActivationIfWindowless() {
        let windows = NSApp?.windows ?? []
        let haloIsActive = NSApp?.isActive == true
        let hasSecondary = SecondaryWindowPlacement.hasVisibleSecondaryWindow(
            excluding: nil,
            in: windows,
            includeMiniaturized: false
        )
        let hasLauncher = hasVisibleLauncherWindow(in: windows)
        guard shouldYieldHaloActivationOnKeystrokeAbort(
            haloIsActive: haloIsActive,
            hasVisibleSecondaryWindow: hasSecondary,
            hasVisibleLauncherWindow: hasLauncher
        ) else { return }
        NSApp?.hide(nil)
    }

    /// Activate the target app, then schedule a guarded key-down + key-up at
    /// the HID tap only when Accessibility is trusted and `bundleID` is
    /// verified frontmost. The 80 ms initial delay (with one +80 ms retry for
    /// slow Space/activation transitions) prevents misfiring into the
    /// previously frontmost app.
    public func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let selfBundleID = Bundle.main.bundleIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard Self.isAllowedKeystrokeTarget(
            bundleID: trimmedBundleID,
            selfBundleID: selfBundleID
        ) else { return false }
        let liveTargetPID = NSRunningApplication.haloLiveInstance(forBundleID: trimmedBundleID)?.processIdentifier
        guard Self.isAllowedKeystrokeTarget(
            bundleID: trimmedBundleID,
            selfBundleID: selfBundleID,
            targetPID: liveTargetPID,
            selfPID: selfPID
        ) else { return false }
        guard AXPermissionGate.isTrusted else {
            HaloLog.switcher.info(
                "action shortcut aborted before activation: Accessibility untrusted bundleID=\(trimmedBundleID)"
            )
            return false
        }
        // Activation step: NSWorkspace.openApplication is the post-macOS-14
        // path that cooperatively activates the target; `NSRunningApplication
        // .activate(options:)` silently drops the call when the caller is
        // an LSUIElement that isn't frontmost. Use `liveApplicationURL(for:)`
        // (matching `NSWorkspaceRuntime.bundleURL(for:)`) so relocated running
        // binaries are preferred when still on disk, stale paths after in-place
        // updates fall back to LaunchServices, and freshly installed apps are
        // never blocked by the icon resolver's negative cache.
        guard let url = AppIconResolver.liveApplicationURL(for: trimmedBundleID) else {
            return false
        }
        let generation = Self.nextKeystrokeGeneration()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
            guard Self.isCurrentKeystrokeGeneration(generation) else {
                HaloLog.switcher.info(
                    "action shortcut cancelled before activation completed bundleID=\(trimmedBundleID)"
                )
                return
            }
            if let error {
                let nsError = error as NSError
                HaloLog.switcher.info(
                    "action shortcut activation failed bundleID=\(trimmedBundleID) domain=\(nsError.domain) code=\(nsError.code)"
                )
                Task { @MainActor in
                    guard Self.isCurrentKeystrokeGeneration(generation) else { return }
                    Self.yieldHaloActivationIfWindowless()
                }
                return
            }
            guard let app else {
                HaloLog.switcher.info("action shortcut activation returned nil app bundleID=\(trimmedBundleID)")
                Task { @MainActor in
                    guard Self.isCurrentKeystrokeGeneration(generation) else { return }
                    Self.yieldHaloActivationIfWindowless()
                }
                return
            }
            let expectedBundleID = app.bundleIdentifier ?? trimmedBundleID
            guard Self.isAllowedKeystrokeTarget(
                bundleID: expectedBundleID,
                selfBundleID: selfBundleID,
                targetPID: app.processIdentifier,
                selfPID: selfPID
            ) else {
                HaloLog.switcher.info(
                    "action shortcut aborted: target resolved to self bundleID=\(expectedBundleID) pid=\(app.processIdentifier)"
                )
                Task { @MainActor in
                    guard Self.isCurrentKeystrokeGeneration(generation) else { return }
                    Self.yieldHaloActivationIfWindowless()
                }
                return
            }
            Task { @MainActor in
                guard Self.isCurrentKeystrokeGeneration(generation) else { return }
                if Self.hasVisibleLauncherWindow() {
                    HaloLog.switcher.info(
                        "action shortcut skipped: launcher overlay visible bundleID=\(expectedBundleID)"
                    )
                    return
                }
                Self.scheduleKeystrokeIfFrontmost(
                    shortcut,
                    targetBundleID: expectedBundleID,
                    selfBundleID: selfBundleID,
                    selfPID: selfPID,
                    isCancelled: { !Self.isCurrentKeystrokeGeneration(generation) },
                    isLauncherVisible: {
                        if Thread.isMainThread {
                            return MainActor.assumeIsolated { Self.hasVisibleLauncherWindow() }
                        }
                        return DispatchQueue.main.sync {
                            MainActor.assumeIsolated { Self.hasVisibleLauncherWindow() }
                        }
                    },
                    onAbort: {
                        Task { @MainActor in
                            guard Self.isCurrentKeystrokeGeneration(generation) else { return }
                            Self.yieldHaloActivationIfWindowless()
                        }
                    }
                )
            }
        }
        return true   // optimistic — the activate completion is async
    }

    /// Schedules a guarded keystroke post for `targetBundleID`.
    ///
    /// - Returns silently without firing or calling `onAbort` if `isCancelled()`
    ///   or `isLauncherVisible()` becomes true before posting.
    /// - Aborts immediately (calling `onAbort`) if `targetBundleID` is blank,
    ///   matches `selfBundleID`, or Accessibility is not trusted.
    /// - After `initialDelay`, checks cancellation, launcher visibility,
    ///   `isAXTrusted()`, and external frontmost match (excluding `selfPID` and
    ///   `selfBundleID` and requiring case-insensitive `targetBundleID` match);
    ///   posts immediately on match.
    /// - If not yet frontmost, waits one `retryDelay` for slow Space/activation
    ///   transitions and re-checks all conditions; aborts without posting if
    ///   still mismatched, self-owned, or untrusted.
    /// - Invokes `onAbort` once on every non-cancelled, non-launcher-visible
    ///   abort path and never when `post` runs.
    internal static func scheduleKeystrokeIfFrontmost(
        _ shortcut: KeyboardShortcut,
        targetBundleID: String,
        initialDelay: TimeInterval = keystrokeInitialDelay,
        retryDelay: TimeInterval = keystrokeRetryDelay,
        scheduleAfter: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        isAXTrusted: @escaping @Sendable () -> Bool = { AXPermissionGate.isTrusted },
        frontmostBundleID: (@Sendable () -> String?)? = nil,
        frontmostPID: (@Sendable () -> pid_t?)? = nil,
        selfBundleID: String? = Bundle.main.bundleIdentifier,
        selfPID: pid_t? = ProcessInfo.processInfo.processIdentifier,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        isLauncherVisible: @escaping @Sendable () -> Bool = {
            if Thread.isMainThread {
                return MainActor.assumeIsolated { Self.hasVisibleLauncherWindow() }
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated { Self.hasVisibleLauncherWindow() }
            }
        },
        post: @escaping @Sendable (KeyboardShortcut) -> Void = {
            postKeystrokeNow($0)
        },
        onAbort: (@Sendable () -> Void)? = nil
    ) {
        guard !isCancelled() else { return }
        let normalizedTarget = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isLauncherVisible() else {
            HaloLog.switcher.info(
                "action shortcut skipped: launcher overlay visible bundleID=\(normalizedTarget)"
            )
            return
        }
        guard Self.isAllowedKeystrokeTarget(
            bundleID: normalizedTarget,
            selfBundleID: selfBundleID
        ) else {
            onAbort?()
            return
        }
        guard isAXTrusted() else {
            HaloLog.switcher.info(
                "action shortcut aborted: Accessibility untrusted bundleID=\(normalizedTarget)"
            )
            onAbort?()
            return
        }
        let resolveFrontmost: @Sendable () -> (bundleID: String?, pid: pid_t?) = {
            if let frontmostBundleID, let frontmostPID {
                return (frontmostBundleID(), frontmostPID())
            }
            if let frontmostBundleID {
                return (frontmostBundleID(), nil)
            }
            if let frontmostPID {
                guard let front = NSWorkspace.shared.frontmostApplication, !front.isTerminated else {
                    return (nil, frontmostPID())
                }
                return (front.bundleIdentifier, frontmostPID())
            }
            guard let front = NSWorkspace.shared.frontmostApplication, !front.isTerminated else {
                return (nil, nil)
            }
            return (front.bundleIdentifier, front.processIdentifier)
        }
        scheduleAfter(initialDelay) {
            guard !isCancelled() else { return }
            guard !isLauncherVisible() else {
                HaloLog.switcher.info(
                    "action shortcut skipped on initial check: launcher overlay visible bundleID=\(normalizedTarget)"
                )
                return
            }
            guard isAXTrusted() else {
                HaloLog.switcher.info(
                    "action shortcut aborted on initial check: Accessibility untrusted bundleID=\(normalizedTarget)"
                )
                onAbort?()
                return
            }
            let initialFrontmost = resolveFrontmost()
            if Self.isMatchingExternalFrontmostTarget(
                frontmostBundleID: initialFrontmost.bundleID,
                frontmostPID: initialFrontmost.pid,
                targetBundleID: normalizedTarget,
                selfBundleID: selfBundleID,
                selfPID: selfPID
            ) {
                post(shortcut)
                return
            }
            scheduleAfter(retryDelay) {
                guard !isCancelled() else { return }
                guard !isLauncherVisible() else {
                    HaloLog.switcher.info(
                        "action shortcut skipped on retry: launcher overlay visible bundleID=\(normalizedTarget)"
                    )
                    return
                }
                guard isAXTrusted() else {
                    HaloLog.switcher.info(
                        "action shortcut aborted on retry: Accessibility untrusted bundleID=\(normalizedTarget)"
                    )
                    onAbort?()
                    return
                }
                let retryFrontmost = resolveFrontmost()
                guard Self.isMatchingExternalFrontmostTarget(
                    frontmostBundleID: retryFrontmost.bundleID,
                    frontmostPID: retryFrontmost.pid,
                    targetBundleID: normalizedTarget,
                    selfBundleID: selfBundleID,
                    selfPID: selfPID
                ) else {
                    HaloLog.switcher.info(
                        "action shortcut aborted: frontmost app mismatch expected=\(normalizedTarget) actual=\(retryFrontmost.bundleID ?? "nil") pid=\(retryFrontmost.pid.map(String.init) ?? "nil")"
                    )
                    onAbort?()
                    return
                }
                post(shortcut)
            }
        }
    }

    private static func postKeystrokeNow(_ shortcut: KeyboardShortcut) {
        let source = CGEventSource(stateID: Self.keystrokeEventSourceStateID)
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

    /// Hard wall-clock deadline for `executeAppleScriptAsync` so a blocking
    /// script (e.g. `delay 60` or a hung target app) cannot leave callers
    /// suspended indefinitely.
    internal static let appleScriptTimeout: TimeInterval = 15.0

    /// Compiles and executes `source` asynchronously on `appleScriptQueue`,
    /// reporting whether both compile and execution succeeded.
    ///
    /// Keeps Apple's non-thread-safe OSA component manager serialized with
    /// `runAppleScript(_:)` without blocking Swift's cooperative thread pool.
    /// Returns `false` immediately for empty/whitespace source or cancelled
    /// tasks; if cancelled or timed out while queued or running, resumes
    /// immediately with `false` and skips execution if not yet started.
    public static func executeAppleScriptAsync(_ source: String) async -> Bool {
        await executeAppleScriptAsync(source, timeout: appleScriptTimeout)
    }

    internal static func executeAppleScriptAsync(
        _ source: String,
        timeout: TimeInterval = appleScriptTimeout,
        execute: @escaping @Sendable (String) -> Bool = compileAndExecuteAppleScriptOnQueue
    ) async -> Bool {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Task.isCancelled, timeout.isFinite, timeout > 0 else { return false }
        let gate = ContinuationTimeoutGate<Bool>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard gate.install(continuation) else { return }
                let timeoutItem = DispatchWorkItem {
                    gate.resume(returning: false)
                }
                guard gate.setTimeoutItem(timeoutItem) else { return }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + timeout,
                    execute: timeoutItem
                )
                Self.appleScriptQueue.async {
                    guard !gate.isResolved else { return }
                    let succeeded = execute(source)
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
