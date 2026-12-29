import XCTest
@testable import HaloUI

final class StudioDraftEditGuardTests: XCTestCase {
    // MARK: - canInteractWithStageWheel

    func test_canInteractWithStageWheel_exhaustive512CombinationTruthTable() {
        var casesChecked = 0
        for isImmersive in [false, true] {
            for canEditDraft in [false, true] {
                for isLoading in [false, true] {
                    for isSaving in [false, true] {
                        for isPresentingModalPanel in [false, true] {
                            for isToolSheetPresented in [false, true] {
                                for isWindowOpen in [false, true] {
                                    for isMiniaturized in [false, true] {
                                        for isSystemSuspended in [false, true] {
                                            casesChecked += 1
                                            let expected: Bool
                                            if !isImmersive {
                                                expected = canEditDraft
                                            } else {
                                                expected = !isLoading
                                                    && !isSaving
                                                    && !isPresentingModalPanel
                                                    && !isToolSheetPresented
                                                    && isWindowOpen
                                                    && !isMiniaturized
                                                    && !isSystemSuspended
                                            }
                                            XCTAssertEqual(
                                                StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                                                    isImmersive: isImmersive,
                                                    canEditDraft: canEditDraft,
                                                    isLoading: isLoading,
                                                    isSaving: isSaving,
                                                    isPresentingModalPanel: isPresentingModalPanel,
                                                    isToolSheetPresented: isToolSheetPresented,
                                                    isWindowOpen: isWindowOpen,
                                                    isMiniaturized: isMiniaturized,
                                                    isSystemSuspended: isSystemSuspended
                                                ),
                                                expected,
                                                "canInteractWithStageWheel mismatch for immersive=\(isImmersive) canEditDraft=\(canEditDraft) loading=\(isLoading) saving=\(isSaving) modalPanel=\(isPresentingModalPanel) toolSheet=\(isToolSheetPresented) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended)"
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
        XCTAssertEqual(casesChecked, 512)
    }

    func test_canInteractWithStageWheel_immersiveAllowsPreviewPulseWhenUnblocked() {
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                isImmersive: true,
                canEditDraft: false,
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isToolSheetPresented: false,
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                isImmersive: false,
                canEditDraft: false,
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isToolSheetPresented: false,
                isWindowOpen: true,
                isMiniaturized: false,
                isSystemSuspended: false
            )
        )
    }

    // MARK: - canInteractWithStageWidgets

    func test_canInteractWithStageWidgets_exhaustive4CaseTruthTable() {
        let cases: [(isImmersive: Bool, canEditDraft: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        XCTAssertEqual(cases.count, 4)
        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canInteractWithStageWidgets(
                    isImmersive: entry.isImmersive,
                    canEditDraft: entry.canEditDraft
                ),
                entry.expected,
                "canInteractWithStageWidgets(isImmersive: \(entry.isImmersive), canEditDraft: \(entry.canEditDraft))"
            )
        }
    }

    // MARK: - canMutateInspectorDraft

    func test_canMutateInspectorDraft_exhaustiveTruthTable() {
        XCTAssertFalse(StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: false))
        XCTAssertTrue(StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: true))
    }

    // MARK: - canEnterContourHandles

    func test_canEnterContourHandles_exhaustive4CaseTruthTable() {
        let cases: [(canEditDraft: Bool, hasContour: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, false),
            (true, false, false),
            (true, true, true),
        ]

        XCTAssertEqual(cases.count, 4)
        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canEnterContourHandles(
                    canEditDraft: entry.canEditDraft,
                    hasContour: entry.hasContour
                ),
                entry.expected,
                "canEnterContourHandles(canEditDraft: \(entry.canEditDraft), hasContour: \(entry.hasContour))"
            )
        }
    }

    // MARK: - Composed lifecycle guard invariants

    func test_composedCanEditDraft_blocksNonImmersiveStageAndInspectorWhenBlocked() {
        var casesChecked = 0
        for isLoading in [false, true] {
            for isSaving in [false, true] {
                for isPresentingModalPanel in [false, true] {
                    for hasActiveModalWindow in [false, true] {
                        for isWindowOpen in [false, true] {
                            for isMiniaturized in [false, true] {
                                for isSystemSuspended in [false, true] {
                                    for isToolSheetPresented in [false, true] {
                                        casesChecked += 1
                                        let canEdit = StudioWindowLifecyclePolicy.canEditDraft(
                                            isLoading: isLoading,
                                            isSaving: isSaving,
                                            isPresentingModalPanel: isPresentingModalPanel,
                                            hasActiveModalWindow: hasActiveModalWindow,
                                            isWindowOpen: isWindowOpen,
                                            isMiniaturized: isMiniaturized,
                                            isSystemSuspended: isSystemSuspended,
                                            isToolSheetPresented: isToolSheetPresented
                                        )
                                        XCTAssertEqual(
                                            StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                                                isImmersive: false,
                                                canEditDraft: canEdit,
                                                isLoading: isLoading,
                                                isSaving: isSaving,
                                                isPresentingModalPanel: isPresentingModalPanel,
                                                isToolSheetPresented: isToolSheetPresented,
                                                isWindowOpen: isWindowOpen,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended
                                            ),
                                            canEdit
                                        )
                                        XCTAssertEqual(
                                            StudioWindowLifecyclePolicy.canInteractWithStageWidgets(
                                                isImmersive: false,
                                                canEditDraft: canEdit
                                            ),
                                            canEdit
                                        )
                                        XCTAssertEqual(
                                            StudioWindowLifecyclePolicy.canMutateInspectorDraft(
                                                canEditDraft: canEdit
                                            ),
                                            canEdit
                                        )
                                        XCTAssertEqual(
                                            StudioWindowLifecyclePolicy.canEnterContourHandles(
                                                canEditDraft: canEdit,
                                                hasContour: true
                                            ),
                                            canEdit
                                        )
                                        XCTAssertFalse(
                                            StudioWindowLifecyclePolicy.canEnterContourHandles(
                                                canEditDraft: canEdit,
                                                hasContour: false
                                            )
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 256)
    }
}
