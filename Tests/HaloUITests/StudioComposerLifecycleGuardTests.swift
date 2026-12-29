import XCTest
@testable import HaloUI

final class StudioComposerLifecycleGuardTests: XCTestCase {
    // MARK: - canOpenToolSheet

    func test_canOpenToolSheet_exhaustiveTruthTable() {
        var casesChecked = 0
        var allowedCount = 0
        for isLoading in [false, true] {
            for isSaving in [false, true] {
                for isGenerating in [false, true] {
                    for isImporting in [false, true] {
                        for isExporting in [false, true] {
                            for isPresentingModalPanel in [false, true] {
                                for hasActiveModalWindow in [false, true] {
                                    for isWindowOpen in [false, true] {
                                        for isMiniaturized in [false, true] {
                                            for isSystemSuspended in [false, true] {
                                                for isToolSheetPresented in [false, true] {
                                                    casesChecked += 1
                                                    let expected = !isLoading
                                                        && !isSaving
                                                        && !isGenerating
                                                        && !isImporting
                                                        && !isExporting
                                                        && !isPresentingModalPanel
                                                        && !hasActiveModalWindow
                                                        && isWindowOpen
                                                        && !isMiniaturized
                                                        && !isSystemSuspended
                                                        && !isToolSheetPresented
                                                    if expected {
                                                        allowedCount += 1
                                                    }
                                                    XCTAssertEqual(
                                                        StudioWindowLifecyclePolicy.canOpenToolSheet(
                                                            isLoading: isLoading,
                                                            isSaving: isSaving,
                                                            isGenerating: isGenerating,
                                                            isImporting: isImporting,
                                                            isExporting: isExporting,
                                                            isPresentingModalPanel: isPresentingModalPanel,
                                                            hasActiveModalWindow: hasActiveModalWindow,
                                                            isWindowOpen: isWindowOpen,
                                                            isMiniaturized: isMiniaturized,
                                                            isSystemSuspended: isSystemSuspended,
                                                            isToolSheetPresented: isToolSheetPresented
                                                        ),
                                                        expected,
                                                        "canOpenToolSheet mismatch for loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) exporting=\(isExporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) toolSheet=\(isToolSheetPresented)"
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
            }
        }
        XCTAssertEqual(casesChecked, 2048)
        XCTAssertEqual(allowedCount, 1)
    }

    // MARK: - canEditComposerControls

    func test_canEditComposerControls_exhaustiveTruthTable() {
        var casesChecked = 0
        var allowedCount = 0
        for isLoading in [false, true] {
            for isSaving in [false, true] {
                for isGenerating in [false, true] {
                    for isImporting in [false, true] {
                        for isPresentingModalPanel in [false, true] {
                            for hasActiveModalWindow in [false, true] {
                                for isWindowOpen in [false, true] {
                                    for isMiniaturized in [false, true] {
                                        for isSystemSuspended in [false, true] {
                                            for isToolSheetPresented in [false, true] {
                                                casesChecked += 1
                                                let expected = !isLoading
                                                    && !isSaving
                                                    && !isGenerating
                                                    && !isImporting
                                                    && !isPresentingModalPanel
                                                    && !hasActiveModalWindow
                                                    && isWindowOpen
                                                    && !isMiniaturized
                                                    && !isSystemSuspended
                                                    && !isToolSheetPresented
                                                if expected {
                                                    allowedCount += 1
                                                }
                                                XCTAssertEqual(
                                                    StudioWindowLifecyclePolicy.canEditComposerControls(
                                                        isLoading: isLoading,
                                                        isSaving: isSaving,
                                                        isGenerating: isGenerating,
                                                        isImporting: isImporting,
                                                        isPresentingModalPanel: isPresentingModalPanel,
                                                        hasActiveModalWindow: hasActiveModalWindow,
                                                        isWindowOpen: isWindowOpen,
                                                        isMiniaturized: isMiniaturized,
                                                        isSystemSuspended: isSystemSuspended,
                                                        isToolSheetPresented: isToolSheetPresented
                                                    ),
                                                    expected,
                                                    "canEditComposerControls mismatch for loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) toolSheet=\(isToolSheetPresented)"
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
        }
        XCTAssertEqual(casesChecked, 1024)
        XCTAssertEqual(allowedCount, 1)
    }

    // MARK: - canTriggerGenerateShortcut

    func test_canTriggerGenerateShortcut_truthTable() {
        let cases: [(canStartGeneration: Bool, hasNonEmptyPrompt: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, false),
            (true, false, false),
            (true, true, true),
        ]

        XCTAssertEqual(cases.count, 4)
        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canTriggerGenerateShortcut(
                    canStartGeneration: entry.canStartGeneration,
                    hasNonEmptyPrompt: entry.hasNonEmptyPrompt
                ),
                entry.expected,
                "canTriggerGenerateShortcut(canStartGeneration: \(entry.canStartGeneration), hasNonEmptyPrompt: \(entry.hasNonEmptyPrompt))"
            )
        }
    }
}
