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
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
}

extension ArcExecutor {
    /// Factory for the production macOS runtime.
    public static func live() -> ArcExecutor {
        ArcExecutor(runtime: NSWorkspaceArcRuntime())
    }
}
