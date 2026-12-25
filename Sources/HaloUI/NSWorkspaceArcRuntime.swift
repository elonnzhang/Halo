import AppKit
import HaloCore

/// macOS-backed `ArcRuntime`. Bundles three sources: `NSRunningApplication`
/// for quit/hide, `FullScreenToggler` (AX) for fullscreen, and the existing
/// `ActionExecutor` for the user's per-app custom chip.
public struct NSWorkspaceArcRuntime: ArcRuntime {
    private let actionExecutor: ActionExecutor

    public init(actionExecutor: ActionExecutor = .live()) {
        self.actionExecutor = actionExecutor
    }

    public func quit(bundleID: String) -> Bool {
        guard let app = runningApp(bundleID: bundleID) else { return false }
        return app.terminate()
    }

    public func hide(bundleID: String) -> Bool {
        guard let app = runningApp(bundleID: bundleID) else { return false }
        return app.hide()
    }

    /// Dispatches the AX toggle off the calling thread and reports success
    /// optimistically: `true` once dispatched, `false` when AX is untrusted
    /// or the app isn't running. Never blocks the main thread on AX IPC.
    public func toggleFullscreen(bundleID: String) -> Bool {
        guard AXPermissionGate.isTrusted,
              let app = runningApp(bundleID: bundleID)
        else { return false }
        FullScreenToggler.toggleAsync(forPID: app.processIdentifier)
        return true
    }

    public func executeCustom(_ action: HaloAction, forBundleID bundleID: String) -> ActionOutcome {
        actionExecutor.execute(action, forBundleID: bundleID)
    }

    private func runningApp(bundleID: String) -> NSRunningApplication? {
        NSRunningApplication.haloLiveInstance(forBundleID: bundleID)
    }
}

extension NSRunningApplication {
    /// Picks the live `.regular` process with a valid BSD PID for `bundleID`
    /// when available, falling back to any non-terminated process with a valid
    /// PID so background helper processes or exiting instances never hijack
    /// Action Arc fullscreen queries, toggles, or window lists.
    public static func haloLiveInstance(forBundleID bundleID: String) -> NSRunningApplication? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return running.first(where: { !$0.isTerminated && $0.processIdentifier > 0 && $0.activationPolicy == .regular })
            ?? running.first(where: { !$0.isTerminated && $0.processIdentifier > 0 })
    }
}

extension ArcExecutor {
    /// Factory for the production macOS runtime.
    public static func live() -> ArcExecutor {
        ArcExecutor(runtime: NSWorkspaceArcRuntime())
    }
}
