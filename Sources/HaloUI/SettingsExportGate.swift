import Foundation

/// Token-scoped re-entrancy gate for diagnostic log exports.
///
/// Ensures only one foreground export session owns the active slot at a time,
/// while allowing a cancelled session to release the gate immediately without
/// a late-unwinding detached worker later clearing a newer session's token.
public struct SettingsExportGate: Sendable, Equatable {
    public private(set) var activeToken: UUID?

    public init(activeToken: UUID? = nil) {
        self.activeToken = activeToken
    }

    public var isBusy: Bool {
        activeToken != nil
    }

    public mutating func tryBegin(token: UUID = UUID()) -> UUID? {
        guard activeToken == nil else { return nil }
        activeToken = token
        return token
    }

    @discardableResult
    public mutating func release(token: UUID) -> Bool {
        guard activeToken == token else { return false }
        activeToken = nil
        return true
    }

    public func isActive(token: UUID) -> Bool {
        activeToken == token
    }

    public static func canInitiateExportButton(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isExporting: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended && !isExporting
    }

    /// Runs `operation` synchronously on `@MainActor` when already executing on
    /// the main thread, otherwise schedules it asynchronously on `@MainActor`.
    /// Intended for nonisolated `withTaskCancellationHandler` `onCancel` hooks
    /// so main-thread cancellation releases the gate before returning.
    public static func performOnMainActor(_ operation: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                operation()
            }
        } else {
            Task { @MainActor in
                operation()
            }
        }
    }
}
