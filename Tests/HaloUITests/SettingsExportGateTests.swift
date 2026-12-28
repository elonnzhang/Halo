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

    @MainActor
    func test_performOnMainActor_onMainThread_releasesGateSynchronouslyInsideOnCancelAndAllowsImmediateReacquire() async {
        @MainActor
        final class Holder {
            var gate = SettingsExportGate()
            var cleanupCount = 0

            func release(token: UUID) {
                if gate.release(token: token) {
                    cleanupCount += 1
                }
            }
        }

        let holder = Holder()
        let firstToken = UUID()
        let secondToken = UUID()
        XCTAssertEqual(holder.gate.tryBegin(token: firstToken), firstToken)

        var exportTask: Task<Void, Never>!
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            exportTask = Task { @MainActor in
                defer {
                    holder.release(token: firstToken)
                }
                await withTaskCancellationHandler {
                    entered.resume()
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                } onCancel: {
                    SettingsExportGate.performOnMainActor {
                        holder.release(token: firstToken)
                    }
                }
            }
        }

        XCTAssertTrue(holder.gate.isActive(token: firstToken))

        // Cancelling on the main thread must release the gate synchronously
        // BEFORE `cancel()` returns, so an immediate re-acquire succeeds
        // without yielding to the run loop.
        exportTask.cancel()
        XCTAssertFalse(holder.gate.isBusy)
        XCTAssertNil(holder.gate.activeToken)
        XCTAssertEqual(holder.cleanupCount, 1)

        XCTAssertEqual(holder.gate.tryBegin(token: secondToken), secondToken)
        XCTAssertTrue(holder.gate.isActive(token: secondToken))

        // Let the cancelled task unwind its `defer`; stale token must not clear `secondToken`.
        await exportTask.value
        XCTAssertTrue(holder.gate.isBusy)
        XCTAssertTrue(holder.gate.isActive(token: secondToken))
        XCTAssertEqual(holder.cleanupCount, 1)

        // New session releases cleanly.
        holder.release(token: secondToken)
        XCTAssertFalse(holder.gate.isBusy)
        XCTAssertEqual(holder.cleanupCount, 2)
    }

    @MainActor
    func test_performOnMainActor_offMainThread_dispatchesReleaseToMainActor() async {
        @MainActor
        final class Holder {
            var gate = SettingsExportGate()
            var ranOnMainThread = false
        }

        let holder = Holder()
        let token = UUID()
        XCTAssertEqual(holder.gate.tryBegin(token: token), token)

        let expectation = expectation(description: "off-main release executes on MainActor")
        await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            SettingsExportGate.performOnMainActor {
                holder.ranOnMainThread = Thread.isMainThread
                holder.gate.release(token: token)
                expectation.fulfill()
            }
        }.value

        await fulfillment(of: [expectation], timeout: 2.0)
        XCTAssertTrue(holder.ranOnMainThread)
        XCTAssertFalse(holder.gate.isBusy)
        XCTAssertNil(holder.gate.activeToken)
    }

    @MainActor
    func test_synchronousCancelBeforeTaskBodyRuns_releasesGateImmediatelyAndDeferPreservesReacquiredSession() async {
        @MainActor
        final class Holder {
            var gate = SettingsExportGate()
        }

        let holder = Holder()
        let firstToken = UUID()
        let secondToken = UUID()
        XCTAssertEqual(holder.gate.tryBegin(token: firstToken), firstToken)

        let pendingTask = Task { @MainActor in
            defer {
                holder.gate.release(token: firstToken)
            }
            guard !Task.isCancelled else { return }
        }

        // Mirrors ExportHandle.cancel() invoked before `pendingTask` even begins running.
        pendingTask.cancel()
        XCTAssertTrue(holder.gate.release(token: firstToken))
        XCTAssertFalse(holder.gate.isBusy)

        // Immediate re-acquire succeeds synchronously.
        XCTAssertEqual(holder.gate.tryBegin(token: secondToken), secondToken)
        XCTAssertTrue(holder.gate.isActive(token: secondToken))

        // When the cancelled task later runs its defer, it must not clobber `secondToken`.
        await pendingTask.value
        XCTAssertTrue(holder.gate.isBusy)
        XCTAssertTrue(holder.gate.isActive(token: secondToken))
    }
}
