import XCTest
@testable import HaloUI

final class SettingsExportGateTests: XCTestCase {
    func test_initialState_isIdle() {
        let gate = SettingsExportGate()
        XCTAssertNil(gate.activeToken)
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isActive(token: UUID()))
    }

    func test_tryBegin_acquiresTokenAndBlocksConcurrentRequests() {
        var gate = SettingsExportGate()
        let firstToken = UUID()
        let secondToken = UUID()

        XCTAssertEqual(gate.tryBegin(token: firstToken), firstToken)
        XCTAssertEqual(gate.activeToken, firstToken)
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: firstToken))
        XCTAssertFalse(gate.isActive(token: secondToken))

        XCTAssertNil(gate.tryBegin(token: secondToken))
        XCTAssertEqual(gate.activeToken, firstToken)
        XCTAssertTrue(gate.isActive(token: firstToken))
    }

    func test_releaseMatchingToken_clearsGateAndAllowsImmediateReacquire() {
        var gate = SettingsExportGate()
        let firstToken = UUID()
        let secondToken = UUID()

        XCTAssertEqual(gate.tryBegin(token: firstToken), firstToken)
        XCTAssertTrue(gate.release(token: firstToken))
        XCTAssertNil(gate.activeToken)
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isActive(token: firstToken))

        XCTAssertEqual(gate.tryBegin(token: secondToken), secondToken)
        XCTAssertEqual(gate.activeToken, secondToken)
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: secondToken))
    }

    func test_staleTokenRelease_doesNotClearNewerActiveSession() {
        var gate = SettingsExportGate()
        let cancelledToken = UUID()
        let reopenedToken = UUID()

        // First export starts, then Settings closes and releases the gate synchronously.
        XCTAssertEqual(gate.tryBegin(token: cancelledToken), cancelledToken)
        XCTAssertTrue(gate.release(token: cancelledToken))

        // User immediately reopens Settings and starts a fresh export while the
        // old detached worker is still finishing.
        XCTAssertEqual(gate.tryBegin(token: reopenedToken), reopenedToken)
        XCTAssertTrue(gate.isActive(token: reopenedToken))
        XCTAssertFalse(gate.isActive(token: cancelledToken))

        // Late-unwinding cancelled worker attempts to release its stale token.
        XCTAssertFalse(gate.release(token: cancelledToken))
        XCTAssertEqual(gate.activeToken, reopenedToken)
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: reopenedToken))

        // New active session still releases cleanly with its own token.
        XCTAssertTrue(gate.release(token: reopenedToken))
        XCTAssertFalse(gate.isBusy)
        XCTAssertNil(gate.activeToken)
    }

    func test_repeatedRelease_isIdempotentAndRejectsUnknownTokens() {
        var gate = SettingsExportGate()
        let token = UUID()
        let unknown = UUID()

        XCTAssertFalse(gate.release(token: unknown))
        XCTAssertEqual(gate.tryBegin(token: token), token)
        XCTAssertFalse(gate.release(token: unknown))
        XCTAssertTrue(gate.isActive(token: token))

        XCTAssertTrue(gate.release(token: token))
        XCTAssertFalse(gate.release(token: token))
        XCTAssertNil(gate.activeToken)
        XCTAssertFalse(gate.isBusy)
    }

    func test_defaultTokenGeneration_andEquatable() {
        var gateA = SettingsExportGate()
        let acquired = gateA.tryBegin()
        XCTAssertNotNil(acquired)
        let gateB = SettingsExportGate(activeToken: acquired)
        XCTAssertEqual(gateA, gateB)
        XCTAssertNotEqual(gateA, SettingsExportGate())
    }
}
