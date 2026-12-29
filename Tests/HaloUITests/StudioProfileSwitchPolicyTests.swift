import XCTest
@testable import HaloUI

final class StudioProfileSwitchPolicyTests: XCTestCase {
    // MARK: - canSelectProfile(isSaving:isPresentingModalPanel:)

    func test_canSelectProfile_exhaustiveTruthTable() {
        let cases: [(isSaving: Bool, isPresentingModalPanel: Bool, expected: Bool)] = [
            (false, false, true),
            (true, false, false),
            (false, true, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canSelectProfile(
                    isSaving: entry.isSaving,
                    isPresentingModalPanel: entry.isPresentingModalPanel
                ),
                entry.expected,
                "canSelectProfile(isSaving: \(entry.isSaving), isPresentingModalPanel: \(entry.isPresentingModalPanel))"
            )
        }
    }

    // MARK: - shouldShowEditedPill(isLoading:isDraftModified:)

    func test_shouldShowEditedPill_exhaustiveTruthTable() {
        let cases: [(isLoading: Bool, isDraftModified: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldShowEditedPill(
                    isLoading: entry.isLoading,
                    isDraftModified: entry.isDraftModified
                ),
                entry.expected,
                "shouldShowEditedPill(isLoading: \(entry.isLoading), isDraftModified: \(entry.isDraftModified))"
            )
        }
    }

    // MARK: - shouldPreserveDraftThemeArtworkOnClose(isLoading:isProfileLoaded:)

    func test_shouldPreserveDraftThemeArtworkOnClose_exhaustiveTruthTable() {
        let cases: [(isLoading: Bool, isProfileLoaded: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldPreserveDraftThemeArtworkOnClose(
                    isLoading: entry.isLoading,
                    isProfileLoaded: entry.isProfileLoaded
                ),
                entry.expected,
                "shouldPreserveDraftThemeArtworkOnClose(isLoading: \(entry.isLoading), isProfileLoaded: \(entry.isProfileLoaded))"
            )
        }
    }

    // MARK: - canExportTheme(isLoading:isSaving:isGenerating:isImporting:isExporting:isPresentingModalPanel:hasActiveModalWindow:)

    func test_canExportTheme_exhaustive128CombinationTruthTable() {
        var casesChecked = 0
        for isLoading in [false, true] {
            for isSaving in [false, true] {
                for isGenerating in [false, true] {
                    for isImporting in [false, true] {
                        for isExporting in [false, true] {
                            for isPresentingModalPanel in [false, true] {
                                for hasActiveModalWindow in [false, true] {
                                    casesChecked += 1
                                    let expected = !isLoading
                                        && !isSaving
                                        && !isGenerating
                                        && !isImporting
                                        && !isExporting
                                        && !isPresentingModalPanel
                                        && !hasActiveModalWindow
                                    XCTAssertEqual(
                                        StudioWindowLifecyclePolicy.canExportTheme(
                                            isLoading: isLoading,
                                            isSaving: isSaving,
                                            isGenerating: isGenerating,
                                            isImporting: isImporting,
                                            isExporting: isExporting,
                                            isPresentingModalPanel: isPresentingModalPanel,
                                            hasActiveModalWindow: hasActiveModalWindow
                                        ),
                                        expected,
                                        "canExportTheme mismatch for loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) exporting=\(isExporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 128)
    }

    func test_canExportTheme_exhaustive2048CombinationTruthTableAndModalLifecycleDefaults() {
        // Default arguments (`isWindowOpen: true`, `isMiniaturized: false`,
        // `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canExportTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isExporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canExportTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isExporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canExportTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isExporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canExportTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isExporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canExportTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isExporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isToolSheetPresented: true
            )
        )

        var casesChecked = 0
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
                                                    XCTAssertEqual(
                                                        StudioWindowLifecyclePolicy.canExportTheme(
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
                                                        "canExportTheme mismatch for loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) exporting=\(isExporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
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
    }

    // MARK: - postApplyDeletedProfileAction(isWindowOpen:isMiniaturized:isSystemSuspended:)

    func test_postApplyDeletedProfileAction_exhaustive8CaseTruthTable() {
        let cases: [(
            isWindowOpen: Bool,
            isMiniaturized: Bool,
            isSystemSuspended: Bool,
            expected: StudioWindowLifecyclePolicy.PostApplyDeletedProfileAction
        )] = [
            (false, false, false, .resetClosed),
            (false, false, true, .resetClosed),
            (false, true, false, .resetClosed),
            (false, true, true, .resetClosed),
            (true, false, false, .selectFallback),
            (true, false, true, .deferRefresh),
            (true, true, false, .deferRefresh),
            (true, true, true, .deferRefresh),
        ]

        XCTAssertEqual(cases.count, 8)
        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.postApplyDeletedProfileAction(
                    isWindowOpen: entry.isWindowOpen,
                    isMiniaturized: entry.isMiniaturized,
                    isSystemSuspended: entry.isSystemSuspended
                ),
                entry.expected,
                "postApplyDeletedProfileAction(isWindowOpen: \(entry.isWindowOpen), isMiniaturized: \(entry.isMiniaturized), isSystemSuspended: \(entry.isSystemSuspended))"
            )
        }
    }

    // MARK: - shouldRetainDecodedArtworkAfterApply(isWindowOpen:)

    func test_shouldRetainDecodedArtworkAfterApply_truthTable() {
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldRetainDecodedArtworkAfterApply(isWindowOpen: false)
        )
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldRetainDecodedArtworkAfterApply(isWindowOpen: true)
        )
    }

    // MARK: - canApplyTheme

    func test_canApplyTheme_exhaustive1024CombinationTruthTableAndDefaults() {
        // Default arguments (`isWindowOpen: true`, `isMiniaturized: false`,
        // `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canApplyTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canApplyTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canApplyTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canApplyTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canApplyTheme(
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isToolSheetPresented: true
            )
        )

        var casesChecked = 0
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
                                                XCTAssertEqual(
                                                    StudioWindowLifecyclePolicy.canApplyTheme(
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
                                                    "canApplyTheme mismatch for loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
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
    }

    // MARK: - canStartGeneration

    func test_canStartGeneration_exhaustive2048CombinationTruthTableAndDefaults() {
        // Default arguments (`isWindowOpen: true`, `isMiniaturized: false`,
        // `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: false,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: true,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false
            )
        )
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: true,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isToolSheetPresented: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: false,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isToolSheetPresented: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: false,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: true,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isMiniaturized: true,
                isToolSheetPresented: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canStartGeneration(
                isTest: true,
                isLoading: false,
                isSaving: false,
                isGenerating: false,
                isImporting: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: false,
                isSystemSuspended: true,
                isToolSheetPresented: true
            )
        )

        var casesChecked = 0
        for isTest in [false, true] {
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
                                                        && (isTest ? isToolSheetPresented : !isToolSheetPresented)
                                                    XCTAssertEqual(
                                                        StudioWindowLifecyclePolicy.canStartGeneration(
                                                            isTest: isTest,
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
                                                        "canStartGeneration mismatch for isTest=\(isTest) loading=\(isLoading) saving=\(isSaving) generating=\(isGenerating) importing=\(isImporting) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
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
    }

    // MARK: - canEditDraft

    func test_canEditDraft_exhaustive256CombinationTruthTableAndDefaults() {
        // Default arguments (`hasActiveModalWindow: false`, `isWindowOpen: true`,
        // `isMiniaturized: false`, `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canEditDraft(
                isLoading: false,
                isSaving: false,
                isPresentingModalPanel: false,
                isToolSheetPresented: true
            )
        )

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
                                        let expected = !isLoading
                                            && !isSaving
                                            && !isPresentingModalPanel
                                            && !hasActiveModalWindow
                                            && isWindowOpen
                                            && !isMiniaturized
                                            && !isSystemSuspended
                                            && !isToolSheetPresented
                                        XCTAssertEqual(
                                            StudioWindowLifecyclePolicy.canEditDraft(
                                                isLoading: isLoading,
                                                isSaving: isSaving,
                                                isPresentingModalPanel: isPresentingModalPanel,
                                                hasActiveModalWindow: hasActiveModalWindow,
                                                isWindowOpen: isWindowOpen,
                                                isMiniaturized: isMiniaturized,
                                                isSystemSuspended: isSystemSuspended,
                                                isToolSheetPresented: isToolSheetPresented
                                            ),
                                            expected,
                                            "canEditDraft mismatch for loading=\(isLoading) saving=\(isSaving) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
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

    // MARK: - shouldPublishApplyMessage(isWindowOpen:)

    func test_shouldPublishApplyMessage_truthTable() {
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldPublishApplyMessage(isWindowOpen: false)
        )
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldPublishApplyMessage(isWindowOpen: true)
        )
    }

    // MARK: - canSelectProfile (128-case truth table & defaults)

    func test_canSelectProfile_exhaustive128CombinationTruthTableAndDefaults() {
        // Default arguments (`hasActiveModalWindow: false`, `isWindowOpen: true`,
        // `isMiniaturized: false`, `isSystemSuspended: false`, `isToolSheetPresented: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false,
                isWindowOpen: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false,
                isMiniaturized: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false,
                isSystemSuspended: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canSelectProfile(
                isSaving: false,
                isPresentingModalPanel: false,
                isToolSheetPresented: true
            )
        )

        var casesChecked = 0
        for isSaving in [false, true] {
            for isPresentingModalPanel in [false, true] {
                for hasActiveModalWindow in [false, true] {
                    for isWindowOpen in [false, true] {
                        for isMiniaturized in [false, true] {
                            for isSystemSuspended in [false, true] {
                                for isToolSheetPresented in [false, true] {
                                    casesChecked += 1
                                    let expected = !isSaving
                                        && !isPresentingModalPanel
                                        && !hasActiveModalWindow
                                        && isWindowOpen
                                        && !isMiniaturized
                                        && !isSystemSuspended
                                        && !isToolSheetPresented
                                    XCTAssertEqual(
                                        StudioWindowLifecyclePolicy.canSelectProfile(
                                            isSaving: isSaving,
                                            isPresentingModalPanel: isPresentingModalPanel,
                                            hasActiveModalWindow: hasActiveModalWindow,
                                            isWindowOpen: isWindowOpen,
                                            isMiniaturized: isMiniaturized,
                                            isSystemSuspended: isSystemSuspended,
                                            isToolSheetPresented: isToolSheetPresented
                                        ),
                                        expected,
                                        "canSelectProfile mismatch for saving=\(isSaving) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow) open=\(isWindowOpen) min=\(isMiniaturized) susp=\(isSystemSuspended) sheet=\(isToolSheetPresented)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 128)
    }

    // MARK: - canNavigatePetal

    func test_canNavigatePetal_exhaustive4CaseTruthTable() {
        let cases: [(isImmersive: Bool, canEditDraft: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        XCTAssertEqual(cases.count, 4)
        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canNavigatePetal(
                    isImmersive: entry.isImmersive,
                    canEditDraft: entry.canEditDraft
                ),
                entry.expected,
                "canNavigatePetal(isImmersive: \(entry.isImmersive), canEditDraft: \(entry.canEditDraft))"
            )
        }
    }

    // MARK: - canHandleParentEscape

    func test_canHandleParentEscape_exhaustive8CaseTruthTableAndDefaults() {
        // Default argument (`hasActiveModalWindow: false`)
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.canHandleParentEscape(
                isToolSheetPresented: false,
                isPresentingModalPanel: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canHandleParentEscape(
                isToolSheetPresented: true,
                isPresentingModalPanel: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canHandleParentEscape(
                isToolSheetPresented: false,
                isPresentingModalPanel: true
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.canHandleParentEscape(
                isToolSheetPresented: false,
                isPresentingModalPanel: false,
                hasActiveModalWindow: true
            )
        )

        var casesChecked = 0
        for isToolSheetPresented in [false, true] {
            for isPresentingModalPanel in [false, true] {
                for hasActiveModalWindow in [false, true] {
                    casesChecked += 1
                    let expected = !isToolSheetPresented
                        && !isPresentingModalPanel
                        && !hasActiveModalWindow
                    XCTAssertEqual(
                        StudioWindowLifecyclePolicy.canHandleParentEscape(
                            isToolSheetPresented: isToolSheetPresented,
                            isPresentingModalPanel: isPresentingModalPanel,
                            hasActiveModalWindow: hasActiveModalWindow
                        ),
                        expected,
                        "canHandleParentEscape mismatch for sheet=\(isToolSheetPresented) modalPanel=\(isPresentingModalPanel) modalWindow=\(hasActiveModalWindow)"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }
}
