import Foundation

/// Pure value-type bounded undo/redo history stack for Studio editing sessions.
///
/// Stores lightweight value snapshots (for example `StudioTheme`, which holds
/// asset UUIDs rather than raw image data) and keeps zero UI dependencies so
/// history mechanics stay deterministic and unit-testable in `HaloCore`.
public struct StudioHistory<Value: Equatable & Sendable>: Equatable, Sendable {
    public static var defaultMaxEntries: Int { 60 }

    public let maxEntries: Int
    private var past: [Value] = []
    private var future: [Value] = []

    public init(maxEntries: Int = Self.defaultMaxEntries) {
        self.maxEntries = max(1, maxEntries)
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var undoCount: Int { past.count }
    public var redoCount: Int { future.count }

    /// Returns `true` when undoing from `current` will produce a real state
    /// transition even if an open continuous gesture has returned to its
    /// starting snapshot (so a lone matching top entry is not an effective undo,
    /// while either a differing top entry or an earlier entry beneath it is).
    public func hasEffectiveUndo(from current: Value) -> Bool {
        guard let last = past.last else { return false }
        return last != current || past.count > 1
    }

    /// All snapshots currently retained across the undo and redo stacks
    /// (in chronological order, excluding the caller-owned current value).
    public var allSnapshots: [Value] {
        past + future.reversed()
    }

    /// Records the snapshot captured before applying a new edit.
    /// Always truncates any redo branch and skips consecutive duplicate snapshots.
    public mutating func record(_ snapshot: Value) {
        future.removeAll()
        guard past.last != snapshot else { return }
        past.append(snapshot)
        if past.count > maxEntries {
            past.removeFirst(past.count - maxEntries)
        }
    }

    /// Pops the most recent undo snapshot and pushes `current` onto the redo stack.
    /// Returns `nil` without mutating either stack when nothing can be undone.
    public mutating func undo(current: Value) -> Value? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        if future.count > maxEntries {
            future.removeFirst(future.count - maxEntries)
        }
        return previous
    }

    /// Pops the most recent redo snapshot and pushes `current` onto the undo stack.
    /// Returns `nil` without mutating either stack when nothing can be redone.
    public mutating func redo(current: Value) -> Value? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        if past.count > maxEntries {
            past.removeFirst(past.count - maxEntries)
        }
        return next
    }

    /// Removes the most recent undo snapshot when it equals `current`,
    /// preventing no-op entries after a continuous gesture returns to its starting state.
    @discardableResult
    public mutating func discardTopIfEqual(to current: Value) -> Bool {
        guard past.last == current else { return false }
        past.removeLast()
        return true
    }

    /// Removes the most recent redo snapshot when it equals `current`,
    /// preventing no-op redo entries after an in-place theme normalization or settle.
    @discardableResult
    public mutating func discardRedoTopIfEqual(to current: Value) -> Bool {
        guard future.last == current else { return false }
        future.removeLast()
        return true
    }

    /// Resets both undo and redo stacks to empty.
    public mutating func clear() {
        past.removeAll()
        future.removeAll()
    }
}
