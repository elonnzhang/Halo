import XCTest
@testable import HaloUI

final class DiagnosticExportConcurrencyTests: XCTestCase {
    func test_isAnyExportBusy_exhaustive4TruthTable() {
        var seenMasks = Set<Int>()
        for isLogExporting in [false, true] {
            for isSnapshotExporting in [false, true] {
                let mask = (isLogExporting ? 2 : 0) | (isSnapshotExporting ? 1 : 0)
                seenMasks.insert(mask)
                let expected = isLogExporting || isSnapshotExporting
                XCTAssertEqual(
                    DiagnosticExportConcurrencyPolicy.isAnyExportBusy(
                        isLogExporting: isLogExporting,
                        isSnapshotExporting: isSnapshotExporting
                    ),
                    expected,
                    "Mismatch for log=\(isLogExporting) snapshot=\(isSnapshotExporting)"
                )
            }
        }
        XCTAssertEqual(seenMasks.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_canInitiateFullLogExport_singleFlagRejectionsAndAllClear() {
        // All-clear foreground state succeeds.
        XCTAssertTrue(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )

        // Each blocking flag independently rejects initiation.
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: false,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: true,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: true,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: true,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: true,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: true,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: true,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: true
            )
        )
    }

    func test_canInitiateSnapshotExport_singleFlagRejectionsAndAllClear() {
        // All-clear foreground state succeeds.
        XCTAssertTrue(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )

        // Each blocking flag independently rejects initiation.
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: false,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: false,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: true,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: true,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: true,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: true,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: true,
                isSnapshotExporting: false,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: true,
                isConfirmingClearUsage: false
            )
        )
        XCTAssertFalse(
            DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false,
                isPresentingSavePanel: false,
                isLogExporting: false,
                isSnapshotExporting: false,
                isConfirmingClearUsage: true
            )
        )
    }

    func test_canInitiateFullLogAndSnapshotExport_exhaustive512TruthTable() {
        var seenMasks = Set<Int>()
        var allowedCount = 0

        for isWindowOpen in [false, true] {
            for isSheetVisible in [false, true] {
                for isMiniaturized in [false, true] {
                    for isSystemSuspended in [false, true] {
                        for hasActiveModalWindow in [false, true] {
                            for isPresentingSavePanel in [false, true] {
                                for isLogExporting in [false, true] {
                                    for isSnapshotExporting in [false, true] {
                                        for isConfirmingClearUsage in [false, true] {
                                            let mask = (isWindowOpen ? 256 : 0)
                                                | (isSheetVisible ? 128 : 0)
                                                | (isMiniaturized ? 64 : 0)
                                                | (isSystemSuspended ? 32 : 0)
                                                | (hasActiveModalWindow ? 16 : 0)
                                                | (isPresentingSavePanel ? 8 : 0)
                                                | (isLogExporting ? 4 : 0)
                                                | (isSnapshotExporting ? 2 : 0)
                                                | (isConfirmingClearUsage ? 1 : 0)
                                            seenMasks.insert(mask)

                                            let expected = isWindowOpen
                                                && isSheetVisible
                                                && !isMiniaturized
                                                && !isSystemSuspended
                                                && !hasActiveModalWindow
                                                && !isPresentingSavePanel
                                                && !isLogExporting
                                                && !isSnapshotExporting
                                                && !isConfirmingClearUsage
                                            if expected { allowedCount += 1 }

                                            let fullLog = DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
                                                isWindowOpen: isWindowOpen,
                                                isSheetVisible: isSheetVisible,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended,
                                                hasActiveModalWindow: hasActiveModalWindow,
                                                isPresentingSavePanel: isPresentingSavePanel,
                                                isLogExporting: isLogExporting,
                                                isSnapshotExporting: isSnapshotExporting,
                                                isConfirmingClearUsage: isConfirmingClearUsage
                                            )
                                            let snapshot = DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
                                                isWindowOpen: isWindowOpen,
                                                isSheetVisible: isSheetVisible,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended,
                                                hasActiveModalWindow: hasActiveModalWindow,
                                                isPresentingSavePanel: isPresentingSavePanel,
                                                isLogExporting: isLogExporting,
                                                isSnapshotExporting: isSnapshotExporting,
                                                isConfirmingClearUsage: isConfirmingClearUsage
                                            )

                                            XCTAssertEqual(
                                                fullLog,
                                                expected,
                                                "FullLog mismatch for mask=\(mask)"
                                            )
                                            XCTAssertEqual(
                                                snapshot,
                                                expected,
                                                "Snapshot mismatch for mask=\(mask)"
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        XCTAssertEqual(seenMasks.count, 512, "Truth table must cover all 512 combinations")
        XCTAssertEqual(allowedCount, 1, "Only the single all-clear foreground state may allow initiation")
    }
}
