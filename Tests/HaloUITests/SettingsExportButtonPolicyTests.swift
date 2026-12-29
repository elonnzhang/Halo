import XCTest
@testable import HaloUI

final class SettingsExportButtonPolicyTests: XCTestCase {
    // MARK: - Exhaustive 16-case truth table

    func test_canInitiateExportButton_exhaustive16CaseTruthTable() {
        var evaluatedCases = 0
        var enabledCases = 0

        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for isExporting in [false, true] {
                        evaluatedCases += 1
                        let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended && !isExporting
                        let actual = SettingsExportGate.canInitiateExportButton(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended,
                            isExporting: isExporting
                        )
                        if actual {
                            enabledCases += 1
                        }
                        XCTAssertEqual(
                            actual,
                            expected,
                            "Mismatch for (open=\(isWindowOpen), min=\(isMiniaturized), suspended=\(isSystemSuspended), exporting=\(isExporting))"
                        )
                    }
                }
            }
        }

        XCTAssertEqual(evaluatedCases, 16)
        XCTAssertEqual(enabledCases, 1, "Only open + non-miniaturized + non-suspended + non-exporting may enable export")
    }

    // MARK: - Token-scoped concurrency & cancellation re-entrancy

    func test_tokenScopedCancelReleaseAndReacquire_staleReleaseDoesNotClearNewToken() {
        var gate = SettingsExportGate()
        let oldToken = UUID()
        let newToken = UUID()

        // 1. Start oldToken: gate becomes busy and export button must disable.
        XCTAssertEqual(gate.tryBegin(token: oldToken), oldToken)
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: oldToken))
        XCTAssertFalse(
            SettingsExportGate.canInitiateExportButton(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                isExporting: gate.isBusy
            )
        )

        // 2. Synchronous cancel/release of oldToken frees the gate and re-enables button.
        XCTAssertTrue(gate.release(token: oldToken))
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isActive(token: oldToken))
        XCTAssertTrue(
            SettingsExportGate.canInitiateExportButton(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                isExporting: gate.isBusy
            )
        )

        // 3. Start newToken immediately while old worker may still be unwinding.
        XCTAssertEqual(gate.tryBegin(token: newToken), newToken)
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: newToken))
        XCTAssertFalse(
            SettingsExportGate.canInitiateExportButton(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                isExporting: gate.isBusy
            )
        )

        // 4. Stale release(token: oldToken) must NOT clear newToken or re-enable the button.
        XCTAssertFalse(gate.release(token: oldToken))
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.isActive(token: newToken))
        XCTAssertFalse(gate.isActive(token: oldToken))
        XCTAssertFalse(
            SettingsExportGate.canInitiateExportButton(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                isExporting: gate.isBusy
            )
        )

        // 5. Releasing newToken clears the gate and re-enables the button.
        XCTAssertTrue(gate.release(token: newToken))
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isActive(token: newToken))
        XCTAssertTrue(
            SettingsExportGate.canInitiateExportButton(
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                isExporting: gate.isBusy
            )
        )
    }
}
