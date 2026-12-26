import AppKit
import HaloCore

/// Pure debounce gate for tactile feedback ticks.
///
/// A fast sweep across a dense 36-petal wheel can cross many slots within a
/// few frames; without throttling, every crossing would queue its own
/// `NSHapticFeedbackManager` tap and turn into a buzz. Each channel keeps its
/// own last-fire timestamp, so a rapid alignment sweep never suppresses a
/// deliberate level-change or commit tick.
struct HapticTimingGate: Equatable, Sendable {
    enum Channel: Hashable, Sendable {
        case alignment
        case levelChange
        case generic
    }

    /// Minimum spacing between two ticks on the same channel. 25ms caps a
    /// burst at 40 taps/s while still reading as an immediate tick when the
    /// user deliberately crosses a slot boundary.
    static let defaultMinInterval: TimeInterval = 0.025

    let minInterval: TimeInterval
    private var lastFire: [Channel: TimeInterval] = [:]

    init(minInterval: TimeInterval = HapticTimingGate.defaultMinInterval) {
        self.minInterval = minInterval.isFinite ? max(0, minInterval) : Self.defaultMinInterval
    }

    /// Returns `true` when a tick on `channel` is allowed at `timestamp`, and
    /// records the fire time. A timestamp earlier than the previous one
    /// (clock reset) is always allowed. Non-finite timestamps are rejected
    /// without altering the channel's baseline.
    mutating func shouldFire(on channel: Channel, at timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite else { return false }
        if let last = lastFire[channel], timestamp >= last, timestamp - last < minInterval {
            return false
        }
        lastFire[channel] = timestamp
        return true
    }

    mutating func reset() {
        lastFire.removeAll(keepingCapacity: true)
    }
}

/// Zero-permission tactile feedback for Halo.
///
/// Backed by `NSHapticFeedbackManager.defaultPerformer`, which needs no
/// permission and silently does nothing on Macs without a Force Touch
/// trackpad. Every tick passes through `HapticTimingGate` and is gated by
/// `AppPreferences.shared.hapticFeedbackEnabled`.
@MainActor
final class HapticFeedback {
    /// Mirrors the three `NSHapticFeedbackManager.FeedbackPattern` cases Halo
    /// uses, kept as a value so tests can observe emitted ticks without
    /// touching the system performer.
    enum Pattern: Equatable, Sendable {
        case alignment
        case levelChange
        case generic

        var channel: HapticTimingGate.Channel {
            switch self {
            case .alignment:   return .alignment
            case .levelChange: return .levelChange
            case .generic:     return .generic
            }
        }

        var systemPattern: NSHapticFeedbackManager.FeedbackPattern {
            switch self {
            case .alignment:   return .alignment
            case .levelChange: return .levelChange
            case .generic:     return .generic
            }
        }
    }

    static let shared = HapticFeedback()

    private var gate: HapticTimingGate
    private let clock: () -> TimeInterval
    private let isEnabled: @MainActor () -> Bool
    private let perform: @MainActor (Pattern) -> Void

    init(
        gate: HapticTimingGate = HapticTimingGate(),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        isEnabled: (@MainActor () -> Bool)? = nil,
        perform: (@MainActor (Pattern) -> Void)? = nil
    ) {
        self.gate = gate
        self.clock = clock
        self.isEnabled = isEnabled ?? { AppPreferences.shared.hapticFeedbackEnabled }
        self.perform = perform ?? { pattern in
            NSHapticFeedbackManager.defaultPerformer.perform(pattern.systemPattern, performanceTime: .now)
        }
    }

    // MARK: - Call-site wrappers

    /// Wheel crossing a petal / ring boundary, Action Arc chip hover change.
    static func selectionTick() { shared.selectionTick() }
    /// Action Arc opened or re-anchored to another slot.
    static func arcToggle() { shared.arcToggle() }
    /// Slot commit (switch app) or Action Arc chip execution.
    static func commit() { shared.commit() }
    /// ALL grid zoom or pan hitting a rubber-band boundary.
    static func boundaryBump() { shared.boundaryBump() }

    // MARK: - Instance (injectable for tests)

    func selectionTick() { fire(.alignment) }
    func arcToggle() { fire(.levelChange) }
    func commit() { fire(.generic) }
    func boundaryBump() { fire(.alignment) }

    private func fire(_ pattern: Pattern) {
        guard isEnabled() else { return }
        guard gate.shouldFire(on: pattern.channel, at: clock()) else { return }
        perform(pattern)
    }
}
