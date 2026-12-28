/// Bitmask tracking overlapping macOS system-suspend reasons (system sleep,
/// display sleep, screen lock, Fast User Switching session inactivity) so a
/// partial wake signal (such as `screensDidWake` or Power Nap `didWake` while
/// the screen is still locked) never prematurely resumes background work or
/// event monitors.
public struct SystemSuspendState: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let systemAsleep = SystemSuspendState(rawValue: 1 << 0)
    public static let displaysAsleep = SystemSuspendState(rawValue: 1 << 1)
    public static let screenLocked = SystemSuspendState(rawValue: 1 << 2)
    public static let sessionInactive = SystemSuspendState(rawValue: 1 << 3)

    /// True while any suspend reason remains active.
    public var isSuspended: Bool { !isEmpty }

    /// Records `reason` as active. Returns `true` only when `isSuspended`
    /// transitions `false -> true`.
    @discardableResult
    public mutating func suspend(_ reason: SystemSuspendState) -> Bool {
        let wasSuspended = isSuspended
        insert(reason)
        return !wasSuspended && isSuspended
    }

    /// Clears `reason`. Returns `true` only when `isSuspended` transitions
    /// `true -> false` (all active reasons have cleared).
    @discardableResult
    public mutating func resume(_ reason: SystemSuspendState) -> Bool {
        let wasSuspended = isSuspended
        remove(reason)
        return wasSuspended && !isSuspended
    }

    /// Clears all active suspend reasons (for explicit foreground recovery or
    /// window teardown). Returns `true` only when `isSuspended` transitions
    /// `true -> false`.
    @discardableResult
    public mutating func clearAll() -> Bool {
        let wasSuspended = isSuspended
        self = []
        return wasSuspended
    }
}
