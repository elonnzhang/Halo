import XCTest
@testable import HaloUI

@MainActor
final class HapticFeedbackTests: XCTestCase {
    // MARK: - HapticTimingGate (pure, deterministic clock)

    func test_gate_defaultsTo25ms() {
        var gate = HapticTimingGate()
        XCTAssertEqual(gate.minInterval, 0.025, accuracy: 0.0001)
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 10.000))
        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 10.010))
        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 10.024))
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 10.025))
    }

    func test_gate_debouncesFast36PetalSweep() {
        var gate = HapticTimingGate()
        var fired = 0
        // 36 petals crossed at 1ms spacing (36ms total): only the 0ms and
        // 25ms ticks survive instead of a 36-tap buzz.
        for step in 0..<36 where gate.shouldFire(on: .alignment, at: Double(step) * 0.001) {
            fired += 1
        }
        XCTAssertEqual(fired, 2)
    }

    func test_gate_isolatesChannels() {
        var gate = HapticTimingGate()
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 5.000))
        XCTAssertTrue(gate.shouldFire(on: .levelChange, at: 5.001),
                      "levelChange must not be throttled by an alignment tick")
        XCTAssertTrue(gate.shouldFire(on: .generic, at: 5.002),
                      "generic must not be throttled by alignment or levelChange")

        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 5.010))
        XCTAssertFalse(gate.shouldFire(on: .levelChange, at: 5.010))
        XCTAssertFalse(gate.shouldFire(on: .generic, at: 5.010))

        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 5.025))
        XCTAssertTrue(gate.shouldFire(on: .levelChange, at: 5.030))
        XCTAssertTrue(gate.shouldFire(on: .generic, at: 5.035))
    }

    func test_gate_resetClearsEveryChannel() {
        var gate = HapticTimingGate()
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 1.0))
        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 1.001))
        gate.reset()
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 1.001))
    }

    func test_gate_allowsAfterClockReset() {
        var gate = HapticTimingGate()
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 100.0))
        // A backwards clock (uptime reset) must not lock the channel.
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 0.5))
        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 0.51))
    }

    func test_gate_sanitizesNonFiniteAndNegativeMinInterval() {
        XCTAssertEqual(HapticTimingGate(minInterval: .nan).minInterval, HapticTimingGate.defaultMinInterval)
        XCTAssertEqual(HapticTimingGate(minInterval: .infinity).minInterval, HapticTimingGate.defaultMinInterval)
        XCTAssertEqual(HapticTimingGate(minInterval: -.infinity).minInterval, HapticTimingGate.defaultMinInterval)

        var clamped = HapticTimingGate(minInterval: -0.5)
        XCTAssertEqual(clamped.minInterval, 0)
        XCTAssertTrue(clamped.shouldFire(on: .alignment, at: 1.0))
        XCTAssertTrue(clamped.shouldFire(on: .alignment, at: 1.0))
    }

    func test_gate_rejectsNonFiniteTimestampsWithoutCorruptingBaseline() {
        var gate = HapticTimingGate()

        // Non-finite timestamps on a cold channel must fail and leave no baseline.
        for bad in [TimeInterval.nan, .infinity, -.infinity] {
            XCTAssertFalse(gate.shouldFire(on: .alignment, at: bad))
        }
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 10.000))

        // Non-finite timestamps on a warm channel must fail without overwriting
        // the recorded 10.000s baseline.
        for bad in [TimeInterval.nan, .infinity, -.infinity] {
            XCTAssertFalse(gate.shouldFire(on: .alignment, at: bad))
        }
        XCTAssertFalse(gate.shouldFire(on: .alignment, at: 10.010),
                       "baseline from 10.000s must still debounce 10.010s")
        XCTAssertTrue(gate.shouldFire(on: .alignment, at: 10.025),
                      "baseline from 10.000s must still allow 10.025s")
    }

    // MARK: - HapticFeedback (injected clock / enable flag / performer)

    func test_feedback_selectionTick_mapsToAlignment_andDebounces() {
        var now: TimeInterval = 100
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { true },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment])

        now += 0.010
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment], "tick inside the 25ms window must be dropped")

        now += 0.015
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment, .alignment])
    }

    func test_feedback_mapsEachCallToItsPattern() {
        var now: TimeInterval = 0
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { true },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()
        now += 0.1
        feedback.arcToggle()
        now += 0.1
        feedback.commit()
        now += 0.1
        feedback.boundaryBump()

        XCTAssertEqual(fired, [.alignment, .levelChange, .generic, .alignment])
    }

    func test_feedback_channelsDoNotThrottleEachOther() {
        var now: TimeInterval = 0
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { true },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()      // alignment @ 0ms
        now = 0.005
        feedback.arcToggle()          // levelChange @ 5ms — allowed
        now = 0.010
        feedback.commit()             // generic @ 10ms — allowed
        now = 0.012
        feedback.boundaryBump()       // alignment @ 12ms — shares alignment channel, dropped
        now = 0.030
        feedback.boundaryBump()       // alignment @ 30ms — allowed

        XCTAssertEqual(fired, [.alignment, .levelChange, .generic, .alignment])
    }

    func test_feedback_commitAndSelectionTick_doNotBlockEachOther() {
        var now: TimeInterval = 50
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { true },
            perform: { fired.append($0) }
        )

        // ALL commit right after a selection tick: commit must still fire.
        feedback.selectionTick()
        now += 0.002
        feedback.commit()
        XCTAssertEqual(fired, [.alignment, .generic])

        // A selection tick right after commit must still fire too.
        now += 0.030
        feedback.commit()
        now += 0.002
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment, .generic, .generic, .alignment])
    }

    func test_feedback_disabledSuppressesEveryChannel() {
        var now: TimeInterval = 0
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { false },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()
        now += 0.1
        feedback.arcToggle()
        now += 0.1
        feedback.commit()
        now += 0.1
        feedback.boundaryBump()

        XCTAssertTrue(fired.isEmpty)
    }

    func test_feedback_disabledCallsDoNotConsumeGateWindow() {
        final class ToggleBox: @unchecked Sendable { var enabled = false }
        let box = ToggleBox()
        var now: TimeInterval = 0
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { box.enabled },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()
        XCTAssertTrue(fired.isEmpty)

        box.enabled = true
        now = 0.005
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment], "the first enabled tick must fire immediately")
    }

    func test_feedback_ignoresNonFiniteClockWithoutPoisoningDebounce() {
        var now: TimeInterval = 20.000
        var fired: [HapticFeedback.Pattern] = []
        let feedback = HapticFeedback(
            clock: { now },
            isEnabled: { true },
            perform: { fired.append($0) }
        )

        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment])

        for bad in [TimeInterval.nan, .infinity, -.infinity] {
            now = bad
            feedback.selectionTick()
        }
        XCTAssertEqual(fired, [.alignment])

        now = 20.010
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment], "non-finite clock readings must not clear debounce baseline")

        now = 20.030
        feedback.selectionTick()
        XCTAssertEqual(fired, [.alignment, .alignment])
    }
}
