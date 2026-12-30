import XCTest
@testable import HaloCore

final class ProfileCardExportLifecycleTests: XCTestCase {

    // MARK: - canStartExport (3 × 2^6 = 192 combinations)

    func test_canStartExport_exhaustive192CaseTruthTable() {
        let activeKinds: [ProfileCardExportKind?] = [nil, .clipboardCopy, .savePNG]
        var combinationsChecked = 0
        var allowedCount = 0

        for activeKind in activeKinds {
            for isPresentingSavePanel in [false, true] {
                for isWindowOpen in [false, true] {
                    for isSheetVisible in [false, true] {
                        for isMiniaturized in [false, true] {
                            for isSystemSuspended in [false, true] {
                                for hasActiveModalWindow in [false, true] {
                                    combinationsChecked += 1
                                    let expected = activeKind == nil
                                        && !isPresentingSavePanel
                                        && isWindowOpen
                                        && isSheetVisible
                                        && !isMiniaturized
                                        && !isSystemSuspended
                                        && !hasActiveModalWindow
                                    let actual = ProfileCardExportLifecyclePolicy.canStartExport(
                                        activeKind: activeKind,
                                        isPresentingSavePanel: isPresentingSavePanel,
                                        isWindowOpen: isWindowOpen,
                                        isSheetVisible: isSheetVisible,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        hasActiveModalWindow: hasActiveModalWindow
                                    )
                                    if actual { allowedCount += 1 }
                                    XCTAssertEqual(
                                        actual,
                                        expected,
                                        "Mismatch for activeKind=\(String(describing: activeKind)) savePanel=\(isPresentingSavePanel) open=\(isWindowOpen) sheet=\(isSheetVisible) mini=\(isMiniaturized) suspended=\(isSystemSuspended) modal=\(hasActiveModalWindow)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        XCTAssertEqual(combinationsChecked, 192)
        XCTAssertEqual(allowedCount, 1, "Only the single all-clear foreground idle state may start a new export")
    }

    // MARK: - shouldCancelActiveExportOnPause (3 × 4 = 12 combinations)

    func test_shouldCancelActiveExportOnPause_exhaustive12CaseTruthTable() {
        let activeKinds: [ProfileCardExportKind?] = [nil, .clipboardCopy, .savePNG]
        var combinationsChecked = 0
        var cancelledCount = 0

        for activeKind in activeKinds {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    combinationsChecked += 1
                    let expected = activeKind == .clipboardCopy && (isMiniaturized || isSystemSuspended)
                    let actual = ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                        activeKind: activeKind,
                        isMiniaturized: isMiniaturized,
                        isSystemSuspended: isSystemSuspended
                    )
                    if actual { cancelledCount += 1 }
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for activeKind=\(String(describing: activeKind)) mini=\(isMiniaturized) suspended=\(isSystemSuspended)"
                    )
                }
            }
        }

        XCTAssertEqual(combinationsChecked, 12)
        XCTAssertEqual(
            cancelledCount,
            3,
            "Only active .clipboardCopy exports cancel when miniaturized, suspended, or both"
        )
    }

    // MARK: - feedbackDelivery (2^8 = 256 combinations)

    func test_feedbackDelivery_exhaustive256CaseTruthTable() {
        var combinationsChecked = 0

        for isError in [false, true] {
            for isOriginSheetStillMounted in [false, true] {
                for isAnySheetVisible in [false, true] {
                    for isWindowOpen in [false, true] {
                        for isPresentingSavePanel in [false, true] {
                            for hasActiveModalWindow in [false, true] {
                                for isMiniaturized in [false, true] {
                                    for isSystemSuspended in [false, true] {
                                        combinationsChecked += 1
                                        let expected: ProfileCardExportFeedbackRoute = {
                                            guard isWindowOpen else { return .drop }
                                            if isError {
                                                if isAnySheetVisible
                                                    && !isPresentingSavePanel
                                                    && !hasActiveModalWindow
                                                    && !isMiniaturized
                                                    && !isSystemSuspended {
                                                    return .modalAlert
                                                }
                                                return .settingsToast
                                            }
                                            if isOriginSheetStillMounted
                                                && isAnySheetVisible
                                                && !isMiniaturized
                                                && !isSystemSuspended {
                                                return .inSheetConfirmation
                                            }
                                            return .settingsToast
                                        }()

                                        let actual = ProfileCardExportLifecyclePolicy.feedbackDelivery(
                                            isError: isError,
                                            isOriginSheetStillMounted: isOriginSheetStillMounted,
                                            isAnySheetVisible: isAnySheetVisible,
                                            isWindowOpen: isWindowOpen,
                                            isPresentingSavePanel: isPresentingSavePanel,
                                            hasActiveModalWindow: hasActiveModalWindow,
                                            isMiniaturized: isMiniaturized,
                                            isSystemSuspended: isSystemSuspended
                                        )
                                        XCTAssertEqual(
                                            actual,
                                            expected,
                                            "Mismatch for error=\(isError) originMounted=\(isOriginSheetStillMounted) anySheet=\(isAnySheetVisible) open=\(isWindowOpen) savePanel=\(isPresentingSavePanel) modal=\(hasActiveModalWindow) mini=\(isMiniaturized) suspended=\(isSystemSuspended)"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        XCTAssertEqual(combinationsChecked, 256)
    }

    // MARK: - Targeted Lifecycle Scenarios

    func test_reopenedSheetWhileExportInFlight_blocksOverlapAndRoutesCompletionToToast() {
        // Sheet A starts a PNG save, closes, and Sheet B immediately opens while
        // the save is still in flight. Coordinator reports activeKind == .savePNG.
        XCTAssertFalse(
            ProfileCardExportLifecyclePolicy.canStartExport(
                activeKind: .savePNG,
                isPresentingSavePanel: false,
                isWindowOpen: true,
                isSheetVisible: true,
                isMiniaturized: false,
                isSystemSuspended: false,
                hasActiveModalWindow: false
            ),
            "Reopened sheet must not start an overlapping PNG write or clipboard copy"
        )

        // When Sheet A's export finishes while Sheet B is visible, Sheet A is no
        // longer mounted (isOriginSheetStillMounted == false) so confirmation
        // routes to a Settings toast rather than flashing Sheet B's badge.
        XCTAssertEqual(
            ProfileCardExportLifecyclePolicy.feedbackDelivery(
                isError: false,
                isOriginSheetStillMounted: false,
                isAnySheetVisible: true,
                isWindowOpen: true,
                isPresentingSavePanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: false,
                isSystemSuspended: false
            ),
            .settingsToast
        )
    }

    func test_pauseAfterSheetDismissal_cancelsClipboardCopyButPreservesConfirmedSavePNG() {
        XCTAssertTrue(
            ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                activeKind: .clipboardCopy,
                isMiniaturized: true,
                isSystemSuspended: false
            )
        )
        XCTAssertTrue(
            ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                activeKind: .clipboardCopy,
                isMiniaturized: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                activeKind: .savePNG,
                isMiniaturized: true,
                isSystemSuspended: false
            )
        )
        XCTAssertFalse(
            ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                activeKind: .savePNG,
                isMiniaturized: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
                activeKind: .savePNG,
                isMiniaturized: true,
                isSystemSuspended: true
            )
        )
    }

    func test_closedWindow_dropsAllFeedbackAndNeverShowsModalAlert() {
        for isError in [false, true] {
            for isOriginMounted in [false, true] {
                for isAnySheetVisible in [false, true] {
                    XCTAssertEqual(
                        ProfileCardExportLifecyclePolicy.feedbackDelivery(
                            isError: isError,
                            isOriginSheetStillMounted: isOriginMounted,
                            isAnySheetVisible: isAnySheetVisible,
                            isWindowOpen: false,
                            isPresentingSavePanel: false,
                            hasActiveModalWindow: false,
                            isMiniaturized: false,
                            isSystemSuspended: false
                        ),
                        .drop
                    )
                }
            }
        }
    }
}
