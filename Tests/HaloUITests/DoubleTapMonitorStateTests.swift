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

    func test_otherModifierJoined_duringFirstDown_waitsForRelease() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        // ⌘ still down, ⇧ joined → must wait for physical release before re-arming.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.05))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: true,  at: t(0.10))
        XCTAssertEqual(monitor.state, .idle)
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))

        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_forwardChordTailRelease_doesNotArmOrTriggerSingleTap() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        // ⌘ down → ⌘⇧ chord → release ⇧ while still holding ⌘ → release ⌘.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.04))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing ⇧ while ⌘ is still physically down must stay in .awaitingRelease.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing ⌘ returns to .idle (NOT .firstReleased).
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.12))
        XCTAssertEqual(monitor.state, .idle)

        // Immediate single tap of ⌘ within gap must NOT trigger.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.16))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.16)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.20)))
        XCTAssertEqual(log.value.triggers, 0)
    }

    func test_reverseChordTailRelease_doesNotArmOrTriggerSingleTap() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        // ⇧ down → ⇧⌘ chord → release ⇧ while still holding ⌘ → release ⌘.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: true,  at: t(0.00))
        XCTAssertEqual(monitor.state, .idle)
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.04))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing ⇧ before ⌘ must stay suppressed in .awaitingRelease.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing ⌘ returns cleanly to .idle.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.12))
        XCTAssertEqual(monitor.state, .idle)

        // Immediate single tap of ⌘ must NOT trigger.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.16))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.16)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.20)))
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

    func test_otherModifierJoined_onSecondPress_duringFirstReleased_waitsForRelease() {
        let (monitor, log) = makeMonitor(trigger: .leftOption, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))

        // Pressing Left Option + Right Option simultaneously enters .awaitingRelease while matched key is down.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: true,  at: t(0.16))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        XCTAssertEqual(log.value.triggers, 0)
        // Releasing Right Option while still holding Left Option stays suppressed.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing Left Option clears to .idle.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.24))
        XCTAssertEqual(monitor.state, .idle)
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

    func test_suppressionGate_keyboard_waitsForReleaseAndDoesNotDoubleCountOrTrigger() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)
        var suppressed = true
        var gateCalls = 0
        monitor.suppressionGate = {
            gateCalls += 1
            return suppressed
        }

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.16))

        XCTAssertEqual(log.value.triggers, 0, "suppression gate should swallow the trigger")
        XCTAssertEqual(gateCalls, 1)
        XCTAssertEqual(monitor.state, .awaitingRelease)

        // Continuing to hold ⌘ on subsequent poll ticks must stay in .awaitingRelease (never re-arm .firstDown).
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        XCTAssertEqual(gateCalls, 1)

        // Releasing ⌘ returns to .idle (not .firstReleased).
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.24))
        XCTAssertEqual(monitor.state, .idle)

        // A single tap immediately after release must NOT trigger or invoke suppressionGate again.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.30))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.30)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.36))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.36)))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(gateCalls, 1)

        // Once unsuppressed, completing a clean double-tap works normally.
        suppressed = false
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.44))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(gateCalls, 2)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.52))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_longHoldInFirstDown_keyboard_waitsForReleaseAndDoesNotTriggerOnSingleTap() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        // Still held past firstTapMax (0.20s) → transitions to .awaitingRelease instead of re-entering .firstDown.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.25))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.30))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing moves cleanly to .idle.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.35))
        XCTAssertEqual(monitor.state, .idle)

        // Single tap immediately after release must NOT trigger.
        monitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.40))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.40)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.46))
        XCTAssertEqual(log.value.triggers, 0)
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

        // From .firstDown: waits for physical release before re-arming.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.00)))
        monitor.resetState()
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.05))
        XCTAssertEqual(monitor.state, .idle)

        // From .firstReleased: key is already up, so returns immediately to .idle.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(1.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.08))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(1.08)))
        monitor.resetState()
        XCTAssertEqual(monitor.state, .idle)

        // From .secondDown (e.g. Esc or digit commit while 2nd tap is still held):
        // releasing after resetState must NOT fire onReleased, and a single subsequent
        // tap must NOT re-trigger.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.00))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.08))
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.16))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.resetState()
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Still held on next poll tick → stays in .awaitingRelease.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.20))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        // Releasing clears to .idle without firing onReleased.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.24))
        XCTAssertEqual(monitor.state, .idle)
        XCTAssertEqual(log.value.releases, 0)

        // Single tap immediately after release does NOT trigger.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.30))
        XCTAssertEqual(monitor.state, .firstDown(since: t(2.30)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.36))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(2.36)))
        XCTAssertEqual(log.value.triggers, 1)

        // Subsequent true double-tap DOES trigger and release normally.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(2.44))
        XCTAssertEqual(log.value.triggers, 2)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(2.52))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_triggerChange_whileHeld_waitsForRelease_whileReleased_returnsIdle() {
        let (monitor, _) = makeMonitor(trigger: .command, gap: 0.30)

        // Switching trigger while in .firstDown waits for release.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        monitor.trigger = .control
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.04))
        XCTAssertEqual(monitor.state, .idle)

        // Switching trigger while in .firstReleased clears directly to .idle.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.10))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.14))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.14)))
        monitor.trigger = .leftOption
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_reentrantResetState_insideOnReleased_keepsIdle() {
        // Keyboard path: commitFromHold() -> resetState() inside onReleased must see .idle, not .secondDown.
        let kbMonitor = DoubleTapMonitor(trigger: .command, gap: 0.30)
        var kbObservedState: DoubleTapMonitor.State?
        kbMonitor.onReleased = {
            kbObservedState = kbMonitor.state
            kbMonitor.resetState()
        }
        kbMonitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.00))
        kbMonitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        kbMonitor.tickKeyboard(matchedKeyDown: true,  otherModifiersPresent: false, at: t(0.16))
        kbMonitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.24))
        XCTAssertEqual(kbObservedState, .idle)
        XCTAssertEqual(kbMonitor.state, .idle)

        // Middle-mouse path: same reentrant guarantee.
        let mouseMonitor = DoubleTapMonitor(trigger: .middleMouse, gap: 0.30)
        var mouseObservedState: DoubleTapMonitor.State?
        mouseMonitor.onReleased = {
            mouseObservedState = mouseMonitor.state
            mouseMonitor.resetState()
        }
        mouseMonitor.tickMouse(pressed: true,  at: t(0.00))
        mouseMonitor.tickMouse(pressed: false, at: t(0.08))
        mouseMonitor.tickMouse(pressed: true,  at: t(0.16))
        mouseMonitor.tickMouse(pressed: false, at: t(0.24))
        XCTAssertEqual(mouseObservedState, .idle)
        XCTAssertEqual(mouseMonitor.state, .idle)
    }

    func test_middleMouse_suppressionGate_waitsForReleaseAndDoesNotDoubleCount() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)
        var suppressed = true
        var gateCalls = 0
        monitor.suppressionGate = {
            gateCalls += 1
            return suppressed
        }

        monitor.tickMouse(pressed: true,  at: t(0.00))
        monitor.tickMouse(pressed: false, at: t(0.08))
        monitor.tickMouse(pressed: true,  at: t(0.16))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(gateCalls, 1)
        XCTAssertEqual(monitor.state, .awaitingRelease)

        // Staying pressed does not re-enter .firstDown or re-run suppressionGate.
        monitor.tickMouse(pressed: true,  at: t(0.20))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        XCTAssertEqual(gateCalls, 1)

        // Releasing returns to .idle.
        monitor.tickMouse(pressed: false, at: t(0.24))
        XCTAssertEqual(monitor.state, .idle)

        // Single press immediately after release does not trigger or double-count suppression.
        monitor.tickMouse(pressed: true,  at: t(0.30))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.30)))
        monitor.tickMouse(pressed: false, at: t(0.36))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.36)))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(gateCalls, 1)

        // Once unsuppressed, a clean double-tap triggers normally.
        suppressed = false
        monitor.tickMouse(pressed: true,  at: t(0.44))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(gateCalls, 2)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickMouse(pressed: false, at: t(0.52))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_middleMouse_firstHeldTooLong_waitsForRelease() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        monitor.tickMouse(pressed: true,  at: t(0.00))
        // Still held past firstTapMax (0.20s) → transitions to .awaitingRelease.
        monitor.tickMouse(pressed: true,  at: t(0.25))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickMouse(pressed: false, at: t(0.30))
        XCTAssertEqual(monitor.state, .idle)

        // Immediate single tap does NOT trigger.
        monitor.tickMouse(pressed: true,  at: t(0.35))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.35)))
        monitor.tickMouse(pressed: false, at: t(0.40))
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

    func test_start_timerFiresDuringEventTrackingRunLoopMode() throws {
        // Ensure AppKit has registered `.eventTracking` in the main run loop's
        // `.common` modes set, matching the running app environment.
        _ = NSApplication.shared

        let monitor = DoubleTapMonitor(trigger: .command, gap: 0.30)
        defer { monitor.stop() }

        var tickCount = 0
        monitor.onTickForTesting = {
            tickCount += 1
        }

        monitor.start()
        let runningTimer = try XCTUnwrap(monitor.activeTimer)
        XCTAssertTrue(runningTimer.isValid)

        let deadline = Date().addingTimeInterval(1.0)
        while tickCount == 0 && Date() < deadline {
            _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.02))
        }

        XCTAssertGreaterThan(
            tickCount,
            0,
            "Polling timer must be registered in RunLoop.Mode.common so it fires during .eventTracking"
        )

        monitor.stop()
        XCTAssertFalse(runningTimer.isValid)
        XCTAssertNil(monitor.activeTimer)
    }

    func test_startArmedReleaseGuard_initialStateAndTriggerDownDecoding() {
        XCTAssertEqual(DoubleTapMonitor.initialStateForStart(triggerDown: false), .idle)
        XCTAssertEqual(DoubleTapMonitor.initialStateForStart(triggerDown: true), .awaitingRelease)

        let leftOptFlags = CGEventFlags(rawValue: 0x20)
        let rightOptFlags = CGEventFlags(rawValue: 0x40)

        XCTAssertTrue(DoubleTapMonitor.isTriggerDown(.leftOption, flags: leftOptFlags, middleMouseDown: false))
        XCTAssertFalse(DoubleTapMonitor.isTriggerDown(.leftOption, flags: rightOptFlags, middleMouseDown: false))
        XCTAssertTrue(DoubleTapMonitor.isTriggerDown(.rightOption, flags: rightOptFlags, middleMouseDown: false))
        XCTAssertFalse(DoubleTapMonitor.isTriggerDown(.rightOption, flags: leftOptFlags, middleMouseDown: false))
        XCTAssertTrue(DoubleTapMonitor.isTriggerDown(.command, flags: .maskCommand, middleMouseDown: false))
        XCTAssertFalse(DoubleTapMonitor.isTriggerDown(.command, flags: .maskControl, middleMouseDown: false))
        XCTAssertTrue(DoubleTapMonitor.isTriggerDown(.control, flags: .maskControl, middleMouseDown: false))
        XCTAssertFalse(DoubleTapMonitor.isTriggerDown(.control, flags: .maskCommand, middleMouseDown: false))
        XCTAssertTrue(DoubleTapMonitor.isTriggerDown(.middleMouse, flags: [], middleMouseDown: true))
        XCTAssertFalse(DoubleTapMonitor.isTriggerDown(.middleMouse, flags: .maskCommand, middleMouseDown: false))
    }

    func test_startWithTriggerAlreadyDown_keyboard_ignoresReleaseAndSingleTapThenTriggersOnTrueDoubleTap() {
        let (monitor, log) = makeMonitor(trigger: .command, gap: 0.30)

        // Monitor resumes while user's finger is still holding ⌘ (e.g. after ⌘K hotkey capture).
        monitor.state = DoubleTapMonitor.initialStateForStart(triggerDown: true)
        XCTAssertEqual(monitor.state, .awaitingRelease)

        // Continued hold ticks must stay in .awaitingRelease and never arm .firstDown.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.04))
        XCTAssertEqual(monitor.state, .awaitingRelease)

        // Lifting the held key returns cleanly to .idle (NOT .firstReleased).
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(monitor.state, .idle)
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(log.value.releases, 0)

        // An immediate single tap within the gap must NOT misfire.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.14))
        XCTAssertEqual(monitor.state, .firstDown(since: t(0.14)))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.20)))
        XCTAssertEqual(log.value.triggers, 0)

        // A true double-tap after idle triggers and releases cleanly.
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.70))
        XCTAssertEqual(monitor.state, .idle)
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.80))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.88))
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.96))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.10))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_startWithTriggerAlreadyDown_middleMouse_ignoresReleaseAndSingleTapThenTriggersOnTrueDoubleTap() {
        let (monitor, log) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        monitor.state = DoubleTapMonitor.initialStateForStart(triggerDown: true)
        XCTAssertEqual(monitor.state, .awaitingRelease)

        monitor.tickMouse(pressed: true, at: t(0.00))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickMouse(pressed: false, at: t(0.06))
        XCTAssertEqual(monitor.state, .idle)

        // Single click right after release must not trigger.
        monitor.tickMouse(pressed: true, at: t(0.12))
        monitor.tickMouse(pressed: false, at: t(0.18))
        XCTAssertEqual(log.value.triggers, 0)

        // Second click within gap completes a true double-tap.
        monitor.tickMouse(pressed: true, at: t(0.26))
        XCTAssertEqual(log.value.triggers, 1)
        XCTAssertEqual(monitor.state, .secondDown)
        monitor.tickMouse(pressed: false, at: t(0.34))
        XCTAssertEqual(log.value.releases, 1)
        XCTAssertEqual(monitor.state, .idle)
    }

    func test_stateAfterReset_coversAllStatesAndLiveTriggerHold() {
        let allStates: [DoubleTapMonitor.State] = [
            .idle,
            .firstDown(since: t(1.0)),
            .firstReleased(at: t(1.1)),
            .secondDown,
            .awaitingRelease,
        ]

        // When the trigger is physically held down, EVERY state resets to .awaitingRelease.
        for current in allStates {
            XCTAssertEqual(
                DoubleTapMonitor.stateAfterReset(currentState: current, triggerDown: true),
                .awaitingRelease,
                "state=\(current) triggerDown=true"
            )
        }

        // When the trigger is physically released:
        // .idle and .firstReleased go directly to .idle;
        // active hold states remain in .awaitingRelease until the next tick observes release.
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .idle, triggerDown: false),
            .idle
        )
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .firstReleased(at: t(1.1)), triggerDown: false),
            .idle
        )
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .firstDown(since: t(1.0)), triggerDown: false),
            .awaitingRelease
        )
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .secondDown, triggerDown: false),
            .awaitingRelease
        )
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .awaitingRelease, triggerDown: false),
            .awaitingRelease
        )
    }

    func test_triggerSwitchWithNewTriggerHeld_doesNotFalseArmFirstDown() {
        let (monitor, log) = makeMonitor(trigger: .control, gap: 0.30)

        // Switching from .idle while the newly selected trigger is physically held
        // must enter .awaitingRelease instead of .idle.
        monitor.state = DoubleTapMonitor.stateAfterReset(currentState: .idle, triggerDown: true)
        XCTAssertEqual(monitor.state, .awaitingRelease)

        // Holding the key on subsequent ticks stays in .awaitingRelease, and releasing returns to .idle.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        XCTAssertEqual(monitor.state, .awaitingRelease)
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(monitor.state, .idle)

        // A single tap after lifting must NOT trigger.
        monitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.14))
        monitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.20))
        XCTAssertEqual(log.value.triggers, 0)
        XCTAssertEqual(monitor.state, .firstReleased(at: t(0.20)))

        // Switching while the newly selected trigger is released goes straight to .idle.
        XCTAssertEqual(
            DoubleTapMonitor.stateAfterReset(currentState: .idle, triggerDown: false),
            .idle
        )
    }

    func test_keyboardSample_unifiedCGEventFlagsMasksAndOtherModifierConflicts() {
        let leftOpt = CGEventFlags(rawValue: 0x20)
        let rightOpt = CGEventFlags(rawValue: 0x40)

        // .command
        let cmdOnly = DoubleTapMonitor.keyboardSample(for: .command, flags: .maskCommand)
        XCTAssertTrue(cmdOnly.matchedKeyDown)
        XCTAssertFalse(cmdOnly.otherModifiersPresent)

        for other in [CGEventFlags.maskAlternate, .maskControl, .maskShift] {
            let chord = DoubleTapMonitor.keyboardSample(for: .command, flags: [.maskCommand, other])
            XCTAssertTrue(chord.matchedKeyDown)
            XCTAssertTrue(chord.otherModifiersPresent, "command + \(other) should flag otherModifiersPresent")
        }

        // .control
        let ctrlOnly = DoubleTapMonitor.keyboardSample(for: .control, flags: .maskControl)
        XCTAssertTrue(ctrlOnly.matchedKeyDown)
        XCTAssertFalse(ctrlOnly.otherModifiersPresent)

        for other in [CGEventFlags.maskCommand, .maskAlternate, .maskShift] {
            let chord = DoubleTapMonitor.keyboardSample(for: .control, flags: [.maskControl, other])
            XCTAssertTrue(chord.matchedKeyDown)
            XCTAssertTrue(chord.otherModifiersPresent, "control + \(other) should flag otherModifiersPresent")
        }

        // .leftOption / .rightOption
        let leftOnly = DoubleTapMonitor.keyboardSample(for: .leftOption, flags: leftOpt)
        XCTAssertTrue(leftOnly.matchedKeyDown)
        XCTAssertFalse(leftOnly.otherModifiersPresent)

        let bothOpt = DoubleTapMonitor.keyboardSample(for: .leftOption, flags: CGEventFlags(rawValue: 0x20 | 0x40))
        XCTAssertTrue(bothOpt.matchedKeyDown)
        XCTAssertTrue(bothOpt.otherModifiersPresent)

        let rightPlusShift = DoubleTapMonitor.keyboardSample(
            for: .rightOption,
            flags: CGEventFlags(rawValue: rightOpt.rawValue | CGEventFlags.maskShift.rawValue)
        )
        XCTAssertTrue(rightPlusShift.matchedKeyDown)
        XCTAssertTrue(rightPlusShift.otherModifiersPresent)

        // .middleMouse does not report keyboard flags
        let mouseSample = DoubleTapMonitor.keyboardSample(for: .middleMouse, flags: .maskCommand)
        XCTAssertFalse(mouseSample.matchedKeyDown)
        XCTAssertFalse(mouseSample.otherModifiersPresent)
    }

    func test_gapSanitization_clampsInvalidAndNonFiniteValuesOnInitAndMutation() {
        let cases: [(raw: TimeInterval, expected: TimeInterval, label: String)] = [
            (.nan, 0.30, "nan"),
            (.infinity, 2.0, "+infinity"),
            (-.infinity, 0.05, "-infinity"),
            (0.0, 0.05, "zero"),
            (-0.5, 0.05, "negative"),
            (0.01, 0.05, "below lowerBound"),
            (5.0, 2.0, "above upperBound"),
            (0.05, 0.05, "lowerBound"),
            (0.15, 0.15, "valid 0.15"),
            (0.30, 0.30, "valid 0.30"),
            (0.50, 0.50, "valid 0.50"),
            (2.0, 2.0, "upperBound"),
        ]

        let mutableMonitor = DoubleTapMonitor(trigger: .command, gap: 0.30)
        for c in cases {
            XCTAssertEqual(DoubleTapMonitor.sanitizedGap(c.raw), c.expected, accuracy: 1e-12, "sanitizedGap(\(c.label))")

            let initialized = DoubleTapMonitor(trigger: .command, gap: c.raw)
            XCTAssertEqual(initialized.gap, c.expected, accuracy: 1e-12, "init(gap: \(c.label))")

            mutableMonitor.gap = c.raw
            XCTAssertEqual(mutableMonitor.gap, c.expected, accuracy: 1e-12, "didSet(gap = \(c.label))")
        }

        // Behavioral check: `.nan` gap falls back to `defaultGap` (0.30s) rather than
        // disabling `elapsed > gap` and firing minutes later.
        let (nanMonitor, nanLog) = makeMonitor(trigger: .command, gap: .nan)
        XCTAssertEqual(nanMonitor.gap, DoubleTapMonitor.defaultGap, accuracy: 1e-12)
        nanMonitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(0.00))
        nanMonitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(0.08))
        XCTAssertEqual(nanMonitor.state, .firstReleased(at: t(0.08)))
        // Pressing 5 minutes later must expire `.firstReleased` and start a fresh `.firstDown`.
        nanMonitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(300.00))
        XCTAssertEqual(nanLog.value.triggers, 0)
        XCTAssertEqual(nanMonitor.state, .firstDown(since: t(300.00)))
        // Mutating `gap` to `.nan` at runtime also resets to 0.30s.
        nanMonitor.gap = .nan
        XCTAssertEqual(nanMonitor.gap, DoubleTapMonitor.defaultGap, accuracy: 1e-12)
        nanMonitor.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(300.08))
        nanMonitor.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(300.28))
        XCTAssertEqual(nanLog.value.triggers, 1)
        XCTAssertEqual(nanMonitor.state, .secondDown)

        // Behavioral check: `+.infinity` gap clamps to 2.0s so a press minutes later never fires.
        let (infMonitor, infLog) = makeMonitor(trigger: .middleMouse, gap: .infinity)
        XCTAssertEqual(infMonitor.gap, DoubleTapMonitor.validGapRange.upperBound, accuracy: 1e-12)
        infMonitor.tickMouse(pressed: true, at: t(0.00))
        infMonitor.tickMouse(pressed: false, at: t(0.08))
        XCTAssertEqual(infMonitor.state, .firstReleased(at: t(0.08)))
        // 5 minutes later (> 2.0s) must NOT fire `onTriggered`.
        infMonitor.tickMouse(pressed: true, at: t(300.00))
        XCTAssertEqual(infLog.value.triggers, 0)
        XCTAssertEqual(infMonitor.state, .firstDown(since: t(300.00)))
        // Mutating `gap = .infinity` and pressing within 2.0s triggers; pressing > 2.0s expires.
        infMonitor.gap = .infinity
        XCTAssertEqual(infMonitor.gap, 2.0, accuracy: 1e-12)
        infMonitor.tickMouse(pressed: false, at: t(300.08))
        infMonitor.tickMouse(pressed: true, at: t(301.90))
        XCTAssertEqual(infLog.value.triggers, 1)
        XCTAssertEqual(infMonitor.state, .secondDown)
    }

    func test_tickKeyboardAndMouse_rejectNonFiniteTimestampsWithoutPoisoningState() {
        let badDates: [Date] = [
            Date(timeIntervalSinceReferenceDate: .nan),
            Date(timeIntervalSinceReferenceDate: .infinity),
            Date(timeIntervalSinceReferenceDate: -.infinity),
        ]

        // Keyboard path across .idle, .firstDown, .firstReleased.
        let (kb, kbLog) = makeMonitor(trigger: .command, gap: 0.30)

        for bad in badDates {
            kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: bad)
            XCTAssertEqual(kb.state, .idle)
            XCTAssertEqual(kbLog.value.triggers, 0)
        }

        kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(1.00))
        XCTAssertEqual(kb.state, .firstDown(since: t(1.00)))
        for bad in badDates {
            kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: bad)
            XCTAssertEqual(kb.state, .firstDown(since: t(1.00)))
            kb.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: bad)
            XCTAssertEqual(kb.state, .firstDown(since: t(1.00)))
            XCTAssertEqual(kbLog.value.triggers, 0)
        }

        kb.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.08))
        XCTAssertEqual(kb.state, .firstReleased(at: t(1.08)))
        for bad in badDates {
            kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: bad)
            XCTAssertEqual(kb.state, .firstReleased(at: t(1.08)))
            kb.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: bad)
            XCTAssertEqual(kb.state, .firstReleased(at: t(1.08)))
            XCTAssertEqual(kbLog.value.triggers, 0)
        }

        // Subsequent finite second press completes cleanly.
        kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: t(1.20))
        XCTAssertEqual(kbLog.value.triggers, 1)
        XCTAssertEqual(kb.state, .secondDown)
        kb.tickKeyboard(matchedKeyDown: false, otherModifiersPresent: false, at: t(1.30))
        XCTAssertEqual(kbLog.value.releases, 1)
        XCTAssertEqual(kb.state, .idle)

        // Mouse path across .idle, .firstDown, .firstReleased.
        let (mouse, mouseLog) = makeMonitor(trigger: .middleMouse, gap: 0.30)

        for bad in badDates {
            mouse.tickMouse(pressed: true, at: bad)
            XCTAssertEqual(mouse.state, .idle)
            XCTAssertEqual(mouseLog.value.triggers, 0)
        }

        mouse.tickMouse(pressed: true, at: t(2.00))
        XCTAssertEqual(mouse.state, .firstDown(since: t(2.00)))
        for bad in badDates {
            mouse.tickMouse(pressed: true, at: bad)
            XCTAssertEqual(mouse.state, .firstDown(since: t(2.00)))
            mouse.tickMouse(pressed: false, at: bad)
            XCTAssertEqual(mouse.state, .firstDown(since: t(2.00)))
            XCTAssertEqual(mouseLog.value.triggers, 0)
        }

        mouse.tickMouse(pressed: false, at: t(2.08))
        XCTAssertEqual(mouse.state, .firstReleased(at: t(2.08)))
        for bad in badDates {
            mouse.tickMouse(pressed: true, at: bad)
            XCTAssertEqual(mouse.state, .firstReleased(at: t(2.08)))
            mouse.tickMouse(pressed: false, at: bad)
            XCTAssertEqual(mouse.state, .firstReleased(at: t(2.08)))
            XCTAssertEqual(mouseLog.value.triggers, 0)
        }

        // Subsequent finite second press completes cleanly.
        mouse.tickMouse(pressed: true, at: t(2.20))
        XCTAssertEqual(mouseLog.value.triggers, 1)
        XCTAssertEqual(mouse.state, .secondDown)
        mouse.tickMouse(pressed: false, at: t(2.30))
        XCTAssertEqual(mouseLog.value.releases, 1)
        XCTAssertEqual(mouse.state, .idle)

        // Defense-in-depth: even if internal state holds a non-finite delta
        // (e.g. overflow from extreme finite timestamps), finite ticks recover
        // safely without firing a spurious trigger.
        kb.state = .firstReleased(at: Date(timeIntervalSinceReferenceDate: -.greatestFiniteMagnitude))
        kb.tickKeyboard(matchedKeyDown: true, otherModifiersPresent: false, at: Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude))
        XCTAssertEqual(kbLog.value.triggers, 1)
        XCTAssertEqual(kb.state, .firstDown(since: Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)))

        mouse.state = .firstReleased(at: Date(timeIntervalSinceReferenceDate: -.greatestFiniteMagnitude))
        mouse.tickMouse(pressed: true, at: Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude))
        XCTAssertEqual(mouseLog.value.triggers, 1)
        XCTAssertEqual(mouse.state, .firstDown(since: Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)))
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
