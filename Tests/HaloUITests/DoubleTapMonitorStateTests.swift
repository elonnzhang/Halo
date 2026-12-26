import XCTest
import AppKit
@testable import HaloCore
@testable import HaloUI

/// Drives `DoubleTapMonitor`'s state machine directly via the internal
/// `tickKeyboard(matchedKeyDown:otherModifiersPresent:at:)` /
/// `tickMouse(pressed:at:)` entry points. The real Timer polls
/// `CGEventSource.flagsState` + `NSEvent.modifierFlags` /
/// `NSEvent.pressedMouseButtons`; these tests substitute the poll result
/// so transitions can be verified deterministically without hardware
/// events. Coverage spans every state transition + the suppression gate.
@MainActor
final class DoubleTapMonitorStateTests: XCTestCase {

    // MARK: keyboard path

    func test_singleTap_doesNotTrigger() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))

        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(log.value.releases, 0)
    }

    func test_doubleTap_inWindow_firesTriggerThenRelease() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(log.value.releases, 0)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.40))
        XCTAssertEqual(log.value.releases, 1)
    }

    func test_secondPress_beyondGap_doesNotTrigger() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.50))

        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.50)))
    }

    func test_secondPress_beyondGap_startsFreshDoubleTap() {
        let (monitor, log) = makeMonitor(trigger: .leftOption, gap: 0.30)

        // First tap expires after gap.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))
        // Re-pressing just after gap transitions directly into a fresh .firstDown.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.50))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.50)))

        // Completing a quick subsequent tap fires the double-tap without losing the first tap.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.58))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.70))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.85))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_firstTapHeldTooLong_resetsToIdle() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        // Release at 0.25s → exceeds firstTapMax (0.20s).
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.25))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.40))

        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_otherModifierJoined_duringFirstDown_resetsToIdle() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        // ⌘ still down, ⇧ joined → reset.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.05))
        XCTAssertEqual(monitor.state, .idle)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: true,  at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))

        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_otherModifier_duringFirstReleased_cancelsToIdle() {
        let (monitor, log) = makeMonitor(trigger: .leftOption, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.08)))

        // Opposite Option (or any other modifier) pressed between taps cancels cleanly to .idle.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: true,  at: t(0.12))
        XCTAssertEqual(monitor.state, .idle)

        // Pressing Left Option again within original gap starts fresh instead of triggering.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.15))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.20)))
    }

    func test_otherModifierJoined_onSecondPress_duringFirstReleased_cancelsToIdle() {
        let (monitor, log) = makeMonitor(trigger: .leftOption, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))

        // Pressing Left Option + Right Option simultaneously cancels cleanly to .idle.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.16))
        XCTAssertEqual(monitor.state, .idle)
        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_negativeTimeDelta_keyboard_handledSafely() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        // Negative delta during .firstDown while still held resets timestamp to fresh .firstDown.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(1.00))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.50))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.50)))

        // Negative delta on release resets to .idle rather than .firstReleased.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.40))
        XCTAssertEqual(monitor.state, .idle)

        // Negative delta during .firstReleased with key up resets to .idle.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(2.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.08))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.50))
        XCTAssertEqual(monitor.state, .idle)

        // Negative delta during .firstReleased with onlyMatched starts fresh .firstDown without triggering.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(3.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(3.08))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(2.50))
        XCTAssertEqual(monitor.state, .firstDown(since: t(2.50)))
        XCTAssertEqual(log.value.triggers, 0)
    }

    /// Once the second tap has fired (`.secondDown`), the user is
    /// expected to layer on ⇧ to open the Action Arc. Adding the
    /// modifier must NOT drop the state machine back to idle — that
    /// would swallow the `onReleased` and force the user to click to
    /// commit instead of release-to-commit.
    func test_otherModifierJoined_duringSecondDown_stillFiresRelease() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.15))
        XCTAssertEqual(log.value.triggers, 1)
        // Second ⌘ still held; user adds ⇧ (opens Action Arc).
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.20))
        // ⇧ still held when the user releases ⌘ — release must fire.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: true,  at: t(0.30))

        XCTAssertEqual(log.value.releases, 1)
    }

    func test_suppressionGate_blocksTrigger_andResetsState() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)
        monitor.suppressionGate = { true }

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))

        XCTAssertEqual(log.value.triggers, 0, "suppression gate should swallow the trigger")
        XCTAssertEqual(monitor.state, .idle)
    }

    // MARK: middle-mouse path

    func test_middleMouse_doubleTap_triggersThenReleases() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        monitor.tickMouse(pressed: true,  at: t(0.00))
        monitor.tickMouse(pressed: false, at: t(0.10))
        monitor.tickMouse(pressed: true,  at: t(0.20))
        XCTAssertEqual(log.value.triggers, 1)
        monitor.tickMouse(pressed: false, at: t(0.30))
        XCTAssertEqual(log.value.releases, 1)
    }

    func test_middleMouse_secondPress_beyondGap_restartsCount() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        monitor.tickMouse(pressed: true,  at: t(0.00))
        monitor.tickMouse(pressed: false, at: t(0.10))
        monitor.tickMouse(pressed: true,  at: t(0.50))

        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.50)))

        // Completing the fresh tap + second press triggers cleanly.
        monitor.tickMouse(pressed: false, at: t(0.58))
        monitor.tickMouse(pressed: true,  at: t(0.70))
        XCTAssertEqual(log.value.triggers, 1)
    }

    func test_negativeTimeDelta_mouse_handledSafely() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        // Negative delta during .firstDown while still held resets timestamp to fresh .firstDown.
        monitor.tickMouse(pressed: true,  at: t(1.00))
        monitor.tickMouse(pressed: true,  at: t(0.50))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.50)))

        // Negative delta on release resets to .idle.
        monitor.tickMouse(pressed: false, at: t(0.40))
        XCTAssertEqual(monitor.state, .idle)

        // Negative delta during .firstReleased with button up resets to .idle.
        monitor.tickMouse(pressed: true,  at: t(2.00))
        monitor.tickMouse(pressed: false, at: t(2.08))
        monitor.tickMouse(pressed: false, at: t(1.50))
        XCTAssertEqual(monitor.state, .idle)

        // Negative delta during .firstReleased with button pressed starts fresh .firstDown without triggering.
        monitor.tickMouse(pressed: true,  at: t(3.00))
        monitor.tickMouse(pressed: false, at: t(3.08))
        monitor.tickMouse(pressed: true,  at: t(2.50))
        XCTAssertEqual(monitor.state, .firstDown(since: t(2.50)))
        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_resetState_clearsTransientStatesAndSuppressesRelease() {
        let (monitor, log) = makeMonitor(trigger: .leftOption, gap: 0.30)

        // From .firstDown
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.00)))
        monitor.resetState()
        XCTAssertEqual(monitor.state, .idle)

        // From .firstReleased
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(1.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.08))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(1.08)))
        monitor.resetState()
        XCTAssertEqual(monitor.state, .idle)

        // From .secondDown: releasing after resetState must NOT fire onReleased.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.08))
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.16))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.resetState()
        XCTAssertEqual(monitor.state, .idle)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.24))
        XCTAssertEqual(log.value.releases, 0)
    }

    func test_middleMouse_firstHeldTooLong_resetsToIdle() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        monitor.tickMouse(pressed: true,  at: t(0.00))
        // Hold for 0.25s → exceeds firstTapMax (0.20s).
        monitor.tickMouse(pressed: false, at: t(0.25))
        monitor.tickMouse(pressed: true,  at: t(0.35))

        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_deinit_invalidatesRunningTimerWithoutCallingStop() throws {
        var monitor: DoubleTapMonitor? = DoubleTapMonitor(trigger: .command, gap: 0.30)
        monitor?.start()
        let runningTimer = try XCTUnwrap(monitor?.activeTimer)
        defer { runningTimer.invalidate() }
        XCTAssertTrue(runningTimer.isValid, "start() should schedule a valid polling timer")

        // Release without calling stop(); deinit must invalidate the timer.
        monitor = nil
        XCTAssertFalse(runningTimer.isValid, "deinit must invalidate the polling timer even if stop() was not called")
    }

    // MARK: helpers

    private struct CallLog {
        var triggers = 0
        var releases = 0
    }
    private final class Box<T> { var value: T; init(_ v: T) { self.value = v } }

    private func makeMonitor(trigger: DoubleTapTrigger, gap: TimeInterval) -> (DoubleTapMonitor, Box<CallLog>) {
        let monitor = DoubleTapMonitor(trigger: trigger, gap: gap)
        let log = Box(CallLog())
        monitor.onTriggered = { log.value.triggers += 1 }
        monitor.onReleased = { log.value.releases += 1 }
        return (monitor, log)
    }

    private func t(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSinceReferenceDate: seconds)
    }
}
