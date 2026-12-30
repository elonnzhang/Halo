import AppKit
import CoreGraphics
import HaloCore

/// Detects a double-tap on the configured `DoubleTapTrigger` and emits
/// `onTriggered` on the second press, `onReleased` on the second release.
///
/// Implementation: a 25 Hz `Timer` polls the live keyboard / mouse state
/// through `CGEventSource` (unified across `start()`, `resetState()`,
/// `trigger.didSet`, and `tick()`):
///   - `CGEventSource.flagsState(.combinedSessionState)` for L/R Option
///     (including both the NX_DEVICELALTKEYMASK / NX_DEVICERALTKEYMASK bits
///     that `NSEvent.modifierFlags` strips off), ⌘, ⌃, and the "other
///     modifier joined" conflict check in one atomic snapshot.
///   - `CGEventSource.buttonState(.combinedSessionState, button: .center)`
///     for middle mouse.
///
/// Both APIs are passive state queries — no Accessibility permission
/// needed, no event tap, no entitlement. v1.0's `CommandLongPressMonitor`
/// used the same idiom (just keyboard-only).
@MainActor
public final class DoubleTapMonitor {
    public var onTriggered: (() -> Void)?
    public var onReleased: (() -> Void)?

    internal static let defaultGap: TimeInterval = 0.30
    internal static let validGapRange: ClosedRange<TimeInterval> = 0.05...2.0

    /// Clamps `raw` into `validGapRange` (`0.05...2.0`), falling back to
    /// `defaultGap` (`0.30`) for `NaN` so malformed persisted preferences or
    /// programmatic mutations never disable expiration or arm infinite windows.
    internal static func sanitizedGap(_ raw: TimeInterval) -> TimeInterval {
        guard !raw.isNaN else { return defaultGap }
        return min(max(raw, validGapRange.lowerBound), validGapRange.upperBound)
    }

    /// Max delay between releasing the first tap and pressing the
    /// second. Mutable at runtime so Settings changes take effect
    /// without rebuilding the monitor.
    public var gap: TimeInterval {
        didSet {
            let clean = Self.sanitizedGap(gap)
            if clean != gap {
                gap = clean
            }
        }
    }

    /// Which physical key/button this monitor watches. Changing it
    /// resets the state machine so a half-completed tap on the old
    /// trigger doesn't survive the switch.
    public var trigger: DoubleTapTrigger {
        didSet {
            if oldValue != trigger {
                state = Self.stateAfterReset(currentState: state, triggerDown: isTriggerCurrentlyDown())
            }
        }
    }

    /// Optional gate: when this returns true the monitor swallows the
    /// gesture without firing `onTriggered`. Used by AppDelegate to
    /// enforce the whitelist suppression.
    public var suppressionGate: (() -> Bool)?

    /// Longest the first tap can be held before we stop counting it as
    /// a tap. Real chord presses hold longer than this; pure taps don't.
    private let firstTapMax: TimeInterval = 0.20
    private let pollInterval: TimeInterval = 0.04

    /// Internal access so HaloUITests can drive the state machine
    /// synthetically without spinning the real Timer.
    enum State: Equatable {
        case idle
        case firstDown(since: Date)
        case firstReleased(at: Date)
        case secondDown
        case awaitingRelease
    }
    var state: State = .idle

    /// Whether the double-tap trigger is currently held down after summoning.
    public var isHolding: Bool { state == .secondDown }

    nonisolated(unsafe) private var timer: Timer?

    /// Test seam exposing the active polling timer so teardown tests can verify
    /// invalidation on `deinit` without calling `stop()`.
    internal var activeTimer: Timer? { timer }

    /// Test seam invoked on each polling timer tick so run-loop mode tests
    /// can observe live timer firing without hardware HID events.
    internal var onTickForTesting: (() -> Void)?

    public init(trigger: DoubleTapTrigger, gap: TimeInterval) {
        self.trigger = trigger
        self.gap = Self.sanitizedGap(gap)
    }

    private struct TimerHandle: @unchecked Sendable {
        let timer: Timer
    }

    deinit {
        guard let timer else { return }
        let handle = TimerHandle(timer: timer)
        if Thread.isMainThread {
            handle.timer.invalidate()
        } else {
            DispatchQueue.main.async {
                handle.timer.invalidate()
            }
        }
    }

    /// Pure initial state when starting (or resuming) the monitor. If the
    /// trigger key/button is already physically held down (e.g. resuming right
    /// after hotkey capture or Onboarding while `⌘` is still pressed), begin in
    /// `.awaitingRelease` so releasing the key does not arm `.firstReleased`
    /// and misfire on the next single tap.
    internal static func initialStateForStart(triggerDown: Bool) -> State {
        triggerDown ? .awaitingRelease : .idle
    }

    /// Pure post-reset transition shared by `resetState()` and `trigger.didSet`.
    /// Active holds (`.firstDown`, `.secondDown`, `.awaitingRelease`) always wait
    /// for release so Esc/commit or a trigger switch never misfires `onReleased`;
    /// otherwise check the live physical trigger state so a held key on wake,
    /// unlock, or trigger switch does not immediately arm `.firstDown`.
    internal static func stateAfterReset(currentState: State, triggerDown: Bool) -> State {
        switch currentState {
        case .idle, .firstReleased:
            return initialStateForStart(triggerDown: triggerDown)
        case .firstDown, .secondDown, .awaitingRelease:
            return .awaitingRelease
        }
    }

    internal static func keyboardSample(
        for trigger: DoubleTapTrigger,
        flags: CGEventFlags
    ) -> (matchedKeyDown: Bool, otherModifiersPresent: Bool) {
        let raw = flags.rawValue
        switch trigger {
        case .leftOption:
            let otherNonOption = !flags.intersection(Self.nonOptionModifiersMask).isEmpty
            return (
                matchedKeyDown: (raw & Self.leftOptionMask) != 0,
                otherModifiersPresent: otherNonOption || (raw & Self.rightOptionMask) != 0
            )
        case .rightOption:
            let otherNonOption = !flags.intersection(Self.nonOptionModifiersMask).isEmpty
            return (
                matchedKeyDown: (raw & Self.rightOptionMask) != 0,
                otherModifiersPresent: otherNonOption || (raw & Self.leftOptionMask) != 0
            )
        case .command:
            return (
                matchedKeyDown: flags.contains(.maskCommand),
                otherModifiersPresent: Self.otherModifiers(in: flags, excluding: .maskCommand)
            )
        case .control:
            return (
                matchedKeyDown: flags.contains(.maskControl),
                otherModifiersPresent: Self.otherModifiers(in: flags, excluding: .maskControl)
            )
        case .middleMouse:
            return (matchedKeyDown: false, otherModifiersPresent: false)
        }
    }

    internal static func isTriggerDown(
        _ trigger: DoubleTapTrigger,
        flags: CGEventFlags,
        middleMouseDown: Bool
    ) -> Bool {
        switch trigger {
        case .leftOption:
            return (flags.rawValue & Self.leftOptionMask) != 0
        case .rightOption:
            return (flags.rawValue & Self.rightOptionMask) != 0
        case .command:
            return flags.contains(.maskCommand)
        case .control:
            return flags.contains(.maskControl)
        case .middleMouse:
            return middleMouseDown
        }
    }

    /// Passive HID state check (zero Accessibility permission) used on `start()`
    /// to avoid arming a half-tap when the trigger is already held down.
    private func isTriggerCurrentlyDown() -> Bool {
        switch trigger {
        case .leftOption, .rightOption, .command, .control:
            let flags = CGEventSource.flagsState(.combinedSessionState)
            return Self.isTriggerDown(trigger, flags: flags, middleMouseDown: false)
        case .middleMouse:
            let pressed = CGEventSource.buttonState(.combinedSessionState, button: .center)
            return Self.isTriggerDown(trigger, flags: [], middleMouseDown: pressed)
        }
    }

    public func start() {
        guard timer == nil else { return }
        state = Self.initialStateForStart(triggerDown: isTriggerCurrentlyDown())
        // Register in `.common` so polling continues during menu/event tracking
        // and modal loops, while letting the system coalesce wake-ups and
        // avoiding a `Task` allocation per tick.
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = pollInterval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        state = .idle
    }

    /// Resets transient double-tap state (e.g. on system sleep/wake or
    /// keyboard cancel/commit while the trigger key is still held) without
    /// stopping or restarting the polling timer.
    public func resetState() {
        state = Self.stateAfterReset(currentState: state, triggerDown: isTriggerCurrentlyDown())
    }

    private func tick() {
        onTickForTesting?()
        let now = Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime)
        switch trigger {
        case .leftOption, .rightOption, .command, .control:
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let sample = Self.keyboardSample(for: trigger, flags: flags)
            tickKeyboard(
                matchedKeyDown: sample.matchedKeyDown,
                otherModifiersPresent: sample.otherModifiersPresent,
                at: now
            )
        case .middleMouse:
            let pressed = CGEventSource.buttonState(.combinedSessionState, button: .center)
            tickMouse(pressed: pressed, at: now)
        }
    }

    // L/R modifier discrimination via the device-dependent NX bits.
    // We *must* read these from `CGEventSource.flagsState`, not from
    // `NSEvent.modifierFlags`: NSEvent's class snapshot is documented
    // to expose only `deviceIndependentFlagsMask = 0xFFFF0000`, so the
    // low-byte NX_DEVICELALTKEYMASK / NX_DEVICERALTKEYMASK never appear
    // there. `CGEventSource.flagsState(.combinedSessionState)` does
    // carry them and is a passive HID query — same trust level as
    // `NSEvent.modifierFlags`, no Accessibility required. Constants
    // come from IOKit's `IOLLEvent.h` and have been stable since 10.x.
    private static let leftOptionMask:  UInt64 = 0x20  // NX_DEVICELALTKEYMASK
    private static let rightOptionMask: UInt64 = 0x40  // NX_DEVICERALTKEYMASK
    private static let nonOptionModifiersMask: CGEventFlags = [.maskCommand, .maskControl, .maskShift]
    private static let trackedModifiersMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

    private static func otherModifiers(in flags: CGEventFlags, excluding match: CGEventFlags) -> Bool {
        let others = Self.trackedModifiersMask.subtracting(match)
        return !flags.intersection(others).isEmpty
    }

    // MARK: - Keyboard state machine

    /// Visible internally so HaloUITests can drive transitions with
    /// synthetic (matchedDown, otherPresent) inputs + clock stamps.
    func tickKeyboard(matchedKeyDown: Bool, otherModifiersPresent: Bool, at now: Date) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        let onlyMatched = matchedKeyDown && !otherModifiersPresent

        switch state {
        case .idle:
            if onlyMatched {
                state = .firstDown(since: now)
            } else if matchedKeyDown {
                state = .awaitingRelease
            }
        case .awaitingRelease:
            if !matchedKeyDown {
                state = .idle
            }
        case .firstDown(let since):
            if otherModifiersPresent {
                state = matchedKeyDown ? .awaitingRelease : .idle
                return
            }
            let held = now.timeIntervalSince(since)
            if !held.isFinite || held < 0 {
                state = onlyMatched ? .firstDown(since: now) : .idle
                return
            }
            if !matchedKeyDown {
                state = (held <= firstTapMax) ? .firstReleased(at: now) : .idle
            } else if held > firstTapMax {
                state = .awaitingRelease
            }
        case .firstReleased(let at):
            let elapsed = now.timeIntervalSince(at)
            if !elapsed.isFinite || elapsed < 0 || elapsed > gap {
                if onlyMatched {
                    state = .firstDown(since: now)
                } else if matchedKeyDown {
                    state = .awaitingRelease
                } else {
                    state = .idle
                }
                return
            }
            if otherModifiersPresent {
                state = matchedKeyDown ? .awaitingRelease : .idle
                return
            }
            if onlyMatched {
                if suppressionGate?() == true {
                    state = .awaitingRelease
                    return
                }
                state = .secondDown
                onTriggered?()
            }
        case .secondDown:
            // NOTE: we deliberately do NOT bail on `otherModifiersPresent`
            // here. Summon has already fired; the user is allowed (in fact
            // expected) to layer ⇧ on top of the held trigger key to open
            // the Action Arc. Bailing on chord here used to drop the state
            // back to .idle, swallowing the subsequent `onReleased` and
            // forcing the user to click instead of release-to-commit.
            if !matchedKeyDown {
                state = .idle
                onReleased?()
            }
        }
    }

    // MARK: - Mouse state machine

    /// Internal entry for tests; the real Timer feeds the polled
    /// `CGEventSource.buttonState(.combinedSessionState, button: .center)` result.
    func tickMouse(pressed: Bool, at now: Date) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        switch state {
        case .idle:
            if pressed { state = .firstDown(since: now) }
        case .awaitingRelease:
            if !pressed { state = .idle }
        case .firstDown(let since):
            let held = now.timeIntervalSince(since)
            if !held.isFinite || held < 0 {
                state = pressed ? .firstDown(since: now) : .idle
                return
            }
            if !pressed {
                state = (held <= firstTapMax) ? .firstReleased(at: now) : .idle
            } else if held > firstTapMax {
                state = .awaitingRelease
            }
        case .firstReleased(let at):
            let elapsed = now.timeIntervalSince(at)
            if !elapsed.isFinite || elapsed < 0 || elapsed > gap {
                state = pressed ? .firstDown(since: now) : .idle
                return
            }
            if pressed {
                if suppressionGate?() == true {
                    state = .awaitingRelease
                    return
                }
                state = .secondDown
                onTriggered?()
            }
        case .secondDown:
            if !pressed {
                state = .idle
                onReleased?()
            }
        }
    }
}
