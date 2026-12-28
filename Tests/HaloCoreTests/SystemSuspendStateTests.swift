import XCTest
@testable import HaloCore

final class SystemSuspendStateTests: XCTestCase {
    func test_singleReasonSuspendAndResume_flipsStateOnBoundaries() {
        let reasons: [SystemSuspendState] = [
            .systemAsleep,
            .displaysAsleep,
            .screenLocked,
            .sessionInactive,
        ]
        for reason in reasons {
            var state = SystemSuspendState()
            XCTAssertFalse(state.isSuspended)
            XCTAssertTrue(state.suspend(reason))
            XCTAssertTrue(state.isSuspended)
            XCTAssertTrue(state.contains(reason))

            XCTAssertTrue(state.resume(reason))
            XCTAssertFalse(state.isSuspended)
            XCTAssertTrue(state.isEmpty)
        }
    }

    func test_nestedLockAndDisplaySleep_staysSuspendedUntilUnlock() {
        var state = SystemSuspendState()

        // Screen locks first (`false -> true`), then displays sleep (already suspended).
        XCTAssertTrue(state.suspend(.screenLocked))
        XCTAssertFalse(state.suspend(.displaysAsleep))
        XCTAssertEqual(state, [.screenLocked, .displaysAsleep])
        XCTAssertTrue(state.isSuspended)

        // Display wakes on notification/mouse bump while screen is still locked.
        XCTAssertFalse(state.resume(.displaysAsleep))
        XCTAssertTrue(state.isSuspended)
        XCTAssertEqual(state, [.screenLocked])

        // User unlocks the screen -> last reason clears (`true -> false`).
        XCTAssertTrue(state.resume(.screenLocked))
        XCTAssertFalse(state.isSuspended)
        XCTAssertTrue(state.isEmpty)
    }

    func test_powerNapWakeWhileLocked_staysSuspendedUntilUnlock() {
        var state = SystemSuspendState()

        XCTAssertTrue(state.suspend(.screenLocked))
        XCTAssertFalse(state.suspend(.systemAsleep))

        // Power Nap delivers `didWake` while the screen remains locked.
        XCTAssertFalse(state.resume(.systemAsleep))
        XCTAssertTrue(state.isSuspended)
        XCTAssertEqual(state, [.screenLocked])

        // Only unlocking clears the final bit and resumes.
        XCTAssertTrue(state.resume(.screenLocked))
        XCTAssertFalse(state.isSuspended)
    }

    func test_fastUserSwitchingWithDisplaySleep_staysSuspendedUntilSessionActive() {
        var state = SystemSuspendState()

        XCTAssertTrue(state.suspend(.sessionInactive))
        XCTAssertFalse(state.suspend(.displaysAsleep))

        // Another user wakes the displays; this user's session is still inactive.
        XCTAssertFalse(state.resume(.displaysAsleep))
        XCTAssertTrue(state.isSuspended)
        XCTAssertEqual(state, [.sessionInactive])

        // Switching back to this session resumes cleanly.
        XCTAssertTrue(state.resume(.sessionInactive))
        XCTAssertFalse(state.isSuspended)
    }

    func test_duplicateSuspendAndResumeCallsAreIdempotent() {
        var state = SystemSuspendState()

        XCTAssertFalse(state.suspend([]))
        XCTAssertFalse(state.isSuspended)
        XCTAssertFalse(state.resume(.screenLocked))
        XCTAssertFalse(state.resume([]))

        XCTAssertTrue(state.suspend(.screenLocked))
        XCTAssertFalse(state.suspend(.screenLocked))
        XCTAssertFalse(state.resume(.displaysAsleep))
        XCTAssertTrue(state.isSuspended)

        XCTAssertTrue(state.resume(.screenLocked))
        XCTAssertFalse(state.resume(.screenLocked))
        XCTAssertFalse(state.isSuspended)
    }

    func test_clearAll_recoversFromSingleOrMultipleReasonsAndIsIdempotentWhenEmpty() {
        var state = SystemSuspendState()
        XCTAssertFalse(state.clearAll())
        XCTAssertFalse(state.isSuspended)

        // Single reason
        XCTAssertTrue(state.suspend(.screenLocked))
        XCTAssertTrue(state.clearAll())
        XCTAssertFalse(state.isSuspended)
        XCTAssertFalse(state.clearAll())

        // Multiple overlapping reasons
        XCTAssertTrue(state.suspend(.screenLocked))
        XCTAssertFalse(state.suspend(.displaysAsleep))
        XCTAssertFalse(state.suspend(.systemAsleep))
        XCTAssertFalse(state.suspend(.sessionInactive))
        XCTAssertTrue(state.clearAll())
        XCTAssertFalse(state.isSuspended)
        XCTAssertTrue(state.isEmpty)
        XCTAssertFalse(state.clearAll())
    }
}
