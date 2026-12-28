import XCTest
@testable import HaloCore

final class ArcExecutorTests: XCTestCase {
    final class FakeArcRuntime: ArcRuntime, @unchecked Sendable {
        var quitBundleID: String?
        var hideBundleID: String?
        var fullscreenBundleID: String?
        var customExecuted: HaloAction?
        var customBundleID: String?
        var quitOK = true
        var hideOK = true
        var fullscreenOK = true
        var customOutcome: ActionOutcome = .executed

        func quit(bundleID: String) -> Bool {
            quitBundleID = bundleID; return quitOK
        }
        func hide(bundleID: String) -> Bool {
            hideBundleID = bundleID; return hideOK
        }
        func toggleFullscreen(bundleID: String) -> Bool {
            fullscreenBundleID = bundleID; return fullscreenOK
        }
        func executeCustom(_ action: HaloAction, forBundleID bundleID: String) -> ActionOutcome {
            customExecuted = action
            customBundleID = bundleID
            return customOutcome
        }
    }

    func test_quitChip_dispatchesQuit_andSurfacesFailure() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        XCTAssertEqual(exec.execute(chip: .builtin(.quit), forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.quitBundleID, "com.x")

        fake.quitOK = false
        XCTAssertEqual(exec.execute(chip: .builtin(.quit), forBundleID: "com.y"), .failed)
    }

    func test_hideChip_dispatchesHide() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        XCTAssertEqual(exec.execute(chip: .builtin(.hide), forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.hideBundleID, "com.x")
    }

    func test_fullscreenChip_dispatchesToggle() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        XCTAssertEqual(exec.execute(chip: .builtin(.fullscreenToggle), forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.fullscreenBundleID, "com.x")
    }

    func test_customChip_dispatchesAction_andForwardsBundleID() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        let a = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        XCTAssertEqual(exec.execute(chip: .custom(a), forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.customExecuted?.label, "New Window")
        XCTAssertEqual(fake.customBundleID, "com.x")
    }

    func test_emptyCustomChip_returnsExecutedNoOp() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        XCTAssertEqual(exec.execute(chip: .emptyCustom, forBundleID: "com.x"), .executed)
        XCTAssertNil(fake.customExecuted)
        XCTAssertNil(fake.quitBundleID)
    }

    func test_builtInActionKind_metadataIsStable() {
        XCTAssertTrue(BuiltInActionKind.fullscreenToggle.requiresAX)
        XCTAssertFalse(BuiltInActionKind.quit.requiresAX)
        XCTAssertFalse(BuiltInActionKind.hide.requiresAX)
        XCTAssertNotEqual(
            BuiltInActionKind.fullscreenToggle.sfSymbol,
            BuiltInActionKind.fullscreenToggle.sfSymbolAlt
        )
        XCTAssertEqual(
            BuiltInActionKind.quit.sfSymbol,
            BuiltInActionKind.quit.sfSymbolAlt
        )
    }

    func test_execute_trimsBundleIDAndRejectsBlankInputs() {
        let fake = FakeArcRuntime()
        let exec = ArcExecutor(runtime: fake)
        let custom = HaloAction(label: "New", kind: .keyboardShortcut, payload: "cmd+n")
        let chips: [ArcChip] = [
            .builtin(.quit),
            .builtin(.hide),
            .builtin(.fullscreenToggle),
            .custom(custom),
            .emptyCustom,
        ]

        for blank in ["", "   ", "\n\t "] {
            for chip in chips {
                XCTAssertEqual(exec.execute(chip: chip, forBundleID: blank), .failed)
            }
        }
        XCTAssertNil(fake.quitBundleID)
        XCTAssertNil(fake.hideBundleID)
        XCTAssertNil(fake.fullscreenBundleID)
        XCTAssertNil(fake.customBundleID)

        XCTAssertEqual(exec.execute(chip: .builtin(.quit), forBundleID: "  com.a  "), .executed)
        XCTAssertEqual(fake.quitBundleID, "com.a")
        XCTAssertEqual(exec.execute(chip: .builtin(.hide), forBundleID: "\tcom.b\n"), .executed)
        XCTAssertEqual(fake.hideBundleID, "com.b")
        XCTAssertEqual(exec.execute(chip: .builtin(.fullscreenToggle), forBundleID: " com.c "), .executed)
        XCTAssertEqual(fake.fullscreenBundleID, "com.c")
        XCTAssertEqual(exec.execute(chip: .custom(custom), forBundleID: "  com.d  "), .executed)
        XCTAssertEqual(fake.customBundleID, "com.d")
    }

    func test_shouldRestorePreviousFront_matrixAcrossAllChipTypesAndOrigins() {
        let target = "com.apple.Safari"
        let sameOrigin = "com.apple.Safari"
        let caseVariantOrigin = "COM.APPLE.SAFARI"
        let paddedCaseVariantOrigin = "  com.apple.SAFARI \n"
        let differentOrigin = "com.apple.Terminal"
        let origins: [String?] = [
            sameOrigin,
            caseVariantOrigin,
            paddedCaseVariantOrigin,
            differentOrigin,
            nil,
            "",
            "   \t\n ",
        ]

        // Fullscreen toggle always restores previousFrontApp because AX updates
        // AXFullScreen without activating any app.
        for origin in origins {
            XCTAssertTrue(
                ArcExecutor.shouldRestorePreviousFront(
                    for: .builtin(.fullscreenToggle),
                    targetBundleID: target,
                    originBundleID: origin
                ),
                "fullscreenToggle should always restore previousFrontApp (origin=\(String(describing: origin)))"
            )
        }

        // Quit and Hide restore previousFrontApp only when targeting a different
        // background app than the non-empty summon origin (case-insensitive).
        for chip in [ArcChip.builtin(.quit), ArcChip.builtin(.hide)] {
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: sameOrigin
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: caseVariantOrigin
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: "  \(target) ",
                    originBundleID: paddedCaseVariantOrigin
                )
            )
            XCTAssertTrue(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: differentOrigin
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: nil
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: ""
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: target,
                    originBundleID: "   \t "
                )
            )
            XCTAssertFalse(
                ArcExecutor.shouldRestorePreviousFront(
                    for: chip,
                    targetBundleID: "   ",
                    originBundleID: differentOrigin
                )
            )
        }

        // Custom actions (all kinds) and emptyCustom never restore previousFrontApp.
        let customChips: [ArcChip] = [
            .custom(HaloAction(label: "New", kind: .keyboardShortcut, payload: "cmd+n")),
            .custom(HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")),
            .custom(HaloAction(label: "Folder", kind: .openFolder, payload: "/tmp")),
            .custom(HaloAction(label: "Shortcut", kind: .runShortcut, payload: "Demo")),
            .custom(HaloAction(label: "Script", kind: .appleScript, payload: "beep")),
            .emptyCustom,
        ]
        for chip in customChips {
            for origin in origins {
                XCTAssertFalse(
                    ArcExecutor.shouldRestorePreviousFront(
                        for: chip,
                        targetBundleID: target,
                        originBundleID: origin
                    ),
                    "\(chip) should never restore previousFrontApp (origin=\(String(describing: origin)))"
                )
            }
        }
    }

    func test_shouldYieldHaloActivation_fullMatrix() {
        let customChips: [ArcChip] = [
            .custom(HaloAction(label: "New", kind: .keyboardShortcut, payload: "cmd+n")),
            .custom(HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")),
            .custom(HaloAction(label: "Folder", kind: .openFolder, payload: "/tmp")),
            .custom(HaloAction(label: "Shortcut", kind: .runShortcut, payload: "Demo")),
            .custom(HaloAction(label: "Script", kind: .appleScript, payload: "beep")),
            .emptyCustom,
        ]
        let allChips: [ArcChip] = [
            .builtin(.quit),
            .builtin(.hide),
            .builtin(.fullscreenToggle),
        ] + customChips
        let outcomes: [ActionOutcome] = [.executed, .failed]
        let bools = [false, true]

        for chip in allChips {
            let yieldsChip: Bool
            switch chip {
            case .builtin(.quit), .builtin(.hide):
                yieldsChip = true
            case .custom(let action) where action.kind == .appleScript:
                yieldsChip = true
            case .builtin(.fullscreenToggle), .custom, .emptyCustom:
                yieldsChip = false
            }

            for outcome in outcomes {
                for restorePreviousFront in bools {
                    for hasVisibleSecondaryWindow in bools {
                        let expected = yieldsChip
                            && outcome == .executed
                            && !restorePreviousFront
                            && !hasVisibleSecondaryWindow
                        let actual = ArcExecutor.shouldYieldHaloActivation(
                            for: chip,
                            outcome: outcome,
                            restorePreviousFront: restorePreviousFront,
                            hasVisibleSecondaryWindow: hasVisibleSecondaryWindow
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "chip=\(chip) outcome=\(outcome) restore=\(restorePreviousFront) secondary=\(hasVisibleSecondaryWindow)"
                        )
                    }
                }
            }
        }
    }

    func test_shouldYieldHaloActivation_appleScriptCustomChipAndOtherCustomKinds() {
        let appleScriptChip: ArcChip = .custom(
            HaloAction(label: "Play/Pause", kind: .appleScript, payload: "beep")
        )

        XCTAssertTrue(
            ArcExecutor.shouldYieldHaloActivation(
                for: appleScriptChip,
                outcome: .executed,
                restorePreviousFront: false,
                hasVisibleSecondaryWindow: false
            )
        )
        XCTAssertFalse(
            ArcExecutor.shouldYieldHaloActivation(
                for: appleScriptChip,
                outcome: .failed,
                restorePreviousFront: false,
                hasVisibleSecondaryWindow: false
            )
        )
        XCTAssertFalse(
            ArcExecutor.shouldYieldHaloActivation(
                for: appleScriptChip,
                outcome: .executed,
                restorePreviousFront: false,
                hasVisibleSecondaryWindow: true
            )
        )
        XCTAssertFalse(
            ArcExecutor.shouldYieldHaloActivation(
                for: appleScriptChip,
                outcome: .executed,
                restorePreviousFront: true,
                hasVisibleSecondaryWindow: false
            )
        )

        let nonYieldingCustomChips: [ArcChip] = [
            .custom(HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")),
            .custom(HaloAction(label: "Folder", kind: .openFolder, payload: "/tmp")),
            .custom(HaloAction(label: "Shortcut", kind: .runShortcut, payload: "Demo")),
            .custom(HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")),
            .emptyCustom,
        ]
        for chip in nonYieldingCustomChips {
            XCTAssertFalse(
                ArcExecutor.shouldYieldHaloActivation(
                    for: chip,
                    outcome: .executed,
                    restorePreviousFront: false,
                    hasVisibleSecondaryWindow: false
                ),
                "Expected \(chip) not to yield Halo activation"
            )
        }
    }
}
