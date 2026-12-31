import AppKit
import HaloCore

/// AppKit-backed `AppRuntime`. Lives in HaloUI because HaloCore is
/// intentionally AppKit-free — keeping NSWorkspace details in this
/// module preserves HaloCore's pure-Swift surface so it stays testable
/// without dragging the macOS UI layer into the test process.
public struct NSWorkspaceRuntime: AppRuntime {
    public init() {}

    public func isRunning(bundleID: String) -> Bool {
        NSRunningApplication.haloLiveInstance(forBundleID: bundleID) != nil
    }

    public func activate(bundleID: String) -> Bool {
        guard let url = bundleURL(for: bundleID) else { return false }
        return openOptimistic(url: url)
    }

    public func launch(bundleID: String) -> Bool {
        guard let url = Self.launchBundleURL(for: bundleID)
        else { return false }
        return openOptimistic(url: url)
    }

    public func activateAsync(bundleID: String) async -> Bool {
        guard let url = bundleURL(for: bundleID) else { return false }
        return await openAndAwait(url: url)
    }

    public func launchAsync(bundleID: String) async -> Bool {
        guard let url = Self.launchBundleURL(for: bundleID)
        else { return false }
        return await openAndAwait(url: url)
    }

    internal static func launchBundleURL(
        for bundleID: String,
        workspaceURL: (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    ) -> URL? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return workspaceURL(trimmed)
    }

    /// Pure helper delegating to `AppIconResolver.resolvedApplicationURL` so
    /// bundle URL resolution keeps a single source of truth across runtime and
    /// icon paths. Prefers an on-disk running instance's bundle URL and falls
    /// back to LaunchServices when the running URL is missing, non-file, or
    /// stale on disk (e.g., after an in-place app update).
    internal static func resolvedBundleURL(
        runningURL: URL?,
        workspaceURL: () -> URL?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        AppIconResolver.resolvedApplicationURL(
            runningURL: runningURL,
            workspaceURL: workspaceURL,
            fileExists: fileExists
        )
    }

    /// macOS 14+ cooperative activation silently drops
    /// `NSRunningApplication.activate(options:)` when the caller is an
    /// LSUIElement menu-bar app that isn't frontmost. Routing through
    /// `NSWorkspace.openApplication` handles the cooperative hint for
    /// both running and not-yet-running targets. We prefer the running
    /// instance's bundle URL when it still exists on disk so we don't
    /// relaunch a relocated binary, while falling back to LaunchServices if
    /// an in-place update replaced or removed the running bundle path.
    private func bundleURL(for bundleID: String) -> URL? {
        AppIconResolver.liveApplicationURL(for: bundleID)
    }

    /// Fire-and-forget — kicks off `openApplication`, returns true.
    /// Used by the synchronous `switchTo` path that doesn't care about
    /// the real outcome and just needs to not block the main thread.
    private func openOptimistic(url: URL) -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
        return true
    }

    /// Hard wall-clock deadline for `openApplication` completion callbacks so a
    /// hung LaunchServices call cannot permanently lock launcher state.
    internal static let openTimeout: TimeInterval = 15.0

    /// Wraps `openApplication`'s completion handler in a continuation so
    /// the caller (`switchToAsync`) can await the real result. The Halo
    /// fade-out can run concurrently because the awaiter is a Task; the
    /// main thread isn't blocked while suspended.
    private func openAndAwait(url: URL) async -> Bool {
        await Self.openAndAwait(timeout: Self.openTimeout) { finish in
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
                if let error = error {
                    let nsError = error as NSError
                    HaloLog.switcher.error("openApplication failed (domain=\(nsError.domain) code=\(nsError.code))")
                    finish(false)
                } else {
                    finish(app != nil)
                }
            }
        }
    }

    /// Awaits a callback-based app open operation with cooperative task
    /// cancellation and a hard wall-clock `timeout`. Returns `false`
    /// immediately without invoking `open` when already cancelled or when
    /// `timeout` is non-positive or non-finite. Late completions after timeout
    /// or cancellation are safely ignored.
    internal static func openAndAwait(
        timeout: TimeInterval = openTimeout,
        open: @escaping @Sendable (@escaping @Sendable (Bool) -> Void) -> Void
    ) async -> Bool {
        guard !Task.isCancelled, timeout.isFinite, timeout > 0 else { return false }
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
                guard !gate.isResolved else { return }
                open { succeeded in
                    gate.resume(returning: succeeded)
                }
            }
        } onCancel: {
            gate.resume(returning: false)
        }
    }
}

extension Switcher {
    /// Factory for the macOS production runtime. Lives in HaloUI because
    /// it references `NSWorkspaceRuntime`; HaloCore exposes only the
    /// `Switcher` initialiser that takes an `AppRuntime`.
    public static func live() -> Switcher { Switcher(runtime: NSWorkspaceRuntime()) }
}
