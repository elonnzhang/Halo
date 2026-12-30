import Foundation

/// One switchable window of a running app, as listed by a `WindowRuntime`.
///
/// `title` is transient display text only: it must never be persisted or
/// written to `HaloLog` / `DiagnosticLog`, because window titles routinely
/// carry document names, URLs, and message subjects.
public struct AppWindowSummary: Identifiable, Equatable, Sendable {
    /// Index of the window in the target app's Accessibility window list.
    public let id: Int
    public let title: String
    public let isMinimized: Bool

    public init(id: Int, title: String, isMinimized: Bool) {
        self.id = id
        self.title = title
        self.isMinimized = isMinimized
    }
}

/// Platform surface for listing and raising one app's windows. The real
/// implementation (`AXWindowRuntime`) lives in HaloUI and needs
/// Accessibility trust; it returns `[]` / `false` when untrusted, so the
/// core switching loop never depends on AX.
public protocol WindowRuntime: Sendable {
    func listWindows(bundleID: String, limit: Int) async -> [AppWindowSummary]
    func raiseWindow(id: Int, bundleID: String) async -> Bool
    func raiseWindow(id: Int, title: String?, bundleID: String) async -> Bool
}

public extension WindowRuntime {
    func raiseWindow(id: Int, title: String?, bundleID: String) async -> Bool {
        await raiseWindow(id: id, bundleID: bundleID)
    }
}

/// Decides which windows the Action Arc offers for same-app switching.
public struct WindowSwitcher: Sendable {
    /// Upper bound on window capsules shown next to the arc.
    public static let maxDisplayedWindows = 5

    private let runtime: any WindowRuntime

    public init(runtime: any WindowRuntime) {
        self.runtime = runtime
    }

    /// Titled windows worth offering, capped at `maxDisplayedWindows`.
    /// Returns `[]` unless at least two titled windows exist: a single
    /// window gives the user nothing to switch between.
    public func switchableWindows(forBundleID bundleID: String) async -> [AppWindowSummary] {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else { return [] }
        let listed = await runtime.listWindows(
            bundleID: trimmedBundleID,
            limit: Self.maxDisplayedWindows
        )
        var seenIDs: Set<Int> = []
        let filtered = listed.filter { window in
            guard window.id >= 0,
                  !window.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return false }
            return seenIDs.insert(window.id).inserted
        }
        guard filtered.count >= 2 else { return [] }
        return Array(filtered.prefix(Self.maxDisplayedWindows))
    }

    public func raise(windowID: Int, bundleID: String) async -> Bool {
        await raise(windowID: windowID, title: nil, bundleID: bundleID)
    }

    public func raise(windowID: Int, title: String?, bundleID: String) async -> Bool {
        guard windowID >= 0 else { return false }
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else { return false }
        let normalizedTitle: String? = title.flatMap { rawTitle in
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return await runtime.raiseWindow(
            id: windowID,
            title: normalizedTitle,
            bundleID: trimmedBundleID
        )
    }
}
