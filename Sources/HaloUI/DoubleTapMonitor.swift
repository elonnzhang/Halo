import AppKit
import CoreGraphics
import HaloCore

/// Detects a double-tap on the configured `DoubleTapTrigger` and emits
/// `onTriggered` on the second press, `onReleased` on the second release.
///
/// Implementation: a 25 Hz `Timer` polls the live keyboard / mouse state.
///   - `CGEventSource.flagsState(.combinedSessionState)` for L/R Option
///     (including both the NX_DEVICELALTKEYMASK / NX_DEVICERALTKEYMASK bits
///     that `NSEvent.modifierFlags` strips off and the "other modifier joined"
///     conflict check in one atomic snapshot).
///   - `NSEvent.modifierFlags` (one snapshot per tick) for ⌘ and ⌃ and their
///     "other modifier joined" check that rejects ⌘+key chords as taps.
///   - `NSEvent.pressedMouseButtons` bitmask for middle mouse.
///
/// All three APIs are passive state queries — no Accessibility permission
/// needed, no event tap, no entitlement. v1.0's `CommandLongPressMonitor`
/// used the same idiom (just keyboard-only).
@MainActor
public final class DoubleTapMonitor {
    public var onTriggered: (() -> Void)?
    public var onReleased: (() -> Void)?

    /// Max delay between releasing the first tap and pressing the
    /// second. Mutable at runtime so Settings changes take effect
    /// without rebuilding the monitor.
    public var gap: TimeInterval

    /// Which physical key/button this monitor watches. Changing it
    /// resets the state machine so a half-completed tap on the old
    /// trigger doesn't survive the switch.
    public var trigger: DoubleTapTrigger {
        didSet {
            if oldValue != trigger {
                switch state {
                case .idle, .firstReleased:
                    state = .idle
                case .firstDown, .secondDown, .awaitingRelease:
                    state = .awaitingRelease
                }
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

    nonisolated(unsafe) private var timer: Timer?

    /// Test seam exposing the active polling timer so teardown tests can verify
    /// invalidation on `deinit` without calling `stop()`.
    internal var activeTimer: Timer? { timer }

    /// `NSEvent.pressedMouseButtons` bit position for the middle button
    /// (Mouse 3). Bit 0 = left, 1 = right, 2 = middle.
    private static let middleMouseMask: Int = 1 << 2

    public init(trigger: DoubleTapTrigger, gap: TimeInterval) {
        self.trigger = trigger
        self.gap = gap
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
        // This timer runs for the whole session, so it lets the system
        // coalesce its wake-ups and avoids a `Task` allocation per tick.
        let timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = pollInterval * 0.1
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
        switch state {
        case .idle, .firstReleased:
            state = .idle
        case .firstDown, .secondDown, .awaitingRelease:
            state = .awaitingRelease
        }
    }

    private func tick() {
        let now = Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime)
        switch trigger {
        case .leftOption:
            let deviceFlags = CGEventSource.flagsState(.combinedSessionState).rawValue
            let otherNonOption = !CGEventFlags(rawValue: deviceFlags)
                .intersection(Self.nonOptionModifiersMask).isEmpty
            tickKeyboard(matchedKeyDown: (deviceFlags & Self.leftOptionMask) != 0,
                         otherModifiersPresent: otherNonOption || (deviceFlags & Self.rightOptionMask) != 0,
                         at: now)
        case .rightOption:
            let deviceFlags = CGEventSource.flagsState(.combinedSessionState).rawValue
            let otherNonOption = !CGEventFlags(rawValue: deviceFlags)
                .intersection(Self.nonOptionModifiersMask).isEmpty
            tickKeyboard(matchedKeyDown: (deviceFlags & Self.rightOptionMask) != 0,
                         otherModifiersPresent: otherNonOption || (deviceFlags & Self.leftOptionMask) != 0,
                         at: now)
        case .command:
            // Accept either side of the Command key.
            let flags = NSEvent.modifierFlags
            tickKeyboard(matchedKeyDown: flags.contains(.command),
                         otherModifiersPresent: otherModifiers(in: flags, excluding: .command),
                         at: now)
        case .control:
            let flags = NSEvent.modifierFlags
            tickKeyboard(matchedKeyDown: flags.contains(.control),
                         otherModifiersPresent: otherModifiers(in: flags, excluding: .control),
                         at: now)
        case .middleMouse:
            let pressed = (NSEvent.pressedMouseButtons & Self.middleMouseMask) != 0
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

    private func otherModifiers(in flags: NSEvent.ModifierFlags, excluding match: NSEvent.ModifierFlags) -> Bool {
        var others: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        others.remove(match)
        return !flags.intersection(others).isEmpty
    }

    // MARK: - Keyboard state machine

    /// Visible internally so HaloUITests can drive transitions with
    /// synthetic (matchedDown, otherPresent) inputs + clock stamps.
    func tickKeyboard(matchedKeyDown: Bool, otherModifiersPresent: Bool, at now: Date) {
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
            if held < 0 {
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
            if elapsed < 0 || elapsed > gap {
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
    /// `NSEvent.pressedMouseButtons` bit mask result.
    func tickMouse(pressed: Bool, at now: Date) {
        switch state {
        case .idle:
            if pressed { state = .firstDown(since: now) }
        case .awaitingRelease:
            if !pressed { state = .idle }
        case .firstDown(let since):
            let held = now.timeIntervalSince(since)
            if held < 0 {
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
            if elapsed < 0 || elapsed > gap {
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
