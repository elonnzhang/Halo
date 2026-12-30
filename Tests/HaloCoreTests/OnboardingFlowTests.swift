import XCTest
@testable import HaloCore

final class OnboardingFlowTests: XCTestCase {
    func testAllStepsWhenAccessibilityNotGranted() {
        let flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertEqual(flow.steps, OnboardingStep.allCases)
        XCTAssertEqual(flow.step, .intro)
        XCTAssertTrue(flow.isFirst)
        XCTAssertFalse(flow.isLast)
    }

    func testPermissionStepDroppedWhenAlreadyTrusted() {
        let flow = OnboardingFlow(accessibilityTrusted: true)
        XCTAssertFalse(flow.steps.contains(.permission))
        XCTAssertEqual(flow.stepCount, OnboardingStep.allCases.count - 1)
        XCTAssertEqual(flow.steps.last, .finish)
    }

    func testNextAndBackStayInBounds() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertFalse(flow.back())
        XCTAssertEqual(flow.step, .intro)

        for _ in 1..<flow.stepCount { XCTAssertTrue(flow.next()) }
        XCTAssertEqual(flow.step, .finish)
        XCTAssertTrue(flow.isLast)
        XCTAssertFalse(flow.next())
        XCTAssertEqual(flow.step, .finish)

        XCTAssertTrue(flow.back())
        XCTAssertEqual(flow.step, .permission)
    }

    func testGoToSkipsMissingStep() {
        var flow = OnboardingFlow(accessibilityTrusted: true)
        XCTAssertFalse(flow.go(to: .permission))
        XCTAssertEqual(flow.step, .intro)
        XCTAssertTrue(flow.go(to: .tour))
        XCTAssertEqual(flow.step, .tour)
    }

    func testInteractiveStepPendingUntilCompleted() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertFalse(flow.isCurrentStepPending, "intro is not interactive")
        flow.go(to: .summon)
        XCTAssertTrue(flow.isCurrentStepPending)
        flow.markCompleted(.summon)
        XCTAssertFalse(flow.isCurrentStepPending)
        XCTAssertTrue(flow.isCompleted(.summon))
    }

    func testAimCompletesAfterRequiredHitsAndCaps() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        for hit in 1..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
            XCTAssertEqual(flow.aimHits, hit)
            XCTAssertFalse(flow.isCompleted(.aim))
        }
        flow.recordAimHit()
        XCTAssertTrue(flow.isCompleted(.aim))
        flow.recordAimHit()
        XCTAssertEqual(flow.aimHits, OnboardingFlow.aimHitsRequired)
    }

    func testResetCompletion() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        flow.markCompleted(.summon)
        for _ in 0..<OnboardingFlow.aimHitsRequired { flow.recordAimHit() }

        flow.resetCompletion(.summon)
        XCTAssertFalse(flow.isCompleted(.summon))
        XCTAssertTrue(flow.isCompleted(.aim), "other steps untouched")

        flow.resetCompletion(.aim)
        XCTAssertFalse(flow.isCompleted(.aim))
        XCTAssertEqual(flow.aimHits, 0)
    }

    // MARK: Fallback wheel (no app delegate)

    /// An unresolved snapshot reports 0 slots, which `HaloState.slotCount`
    /// rejects; onboarding must never pass this through unclamped.
    func testEmptySnapshotHasNoSlots() {
        XCTAssertEqual(WheelSlotSnapshot(configuredSlotCount: 8, slots: []).displaySlotCount, 0)
    }

    /// Onboarding's fallback resolves a wheel from prefs alone (no usage,
    /// no running apps); every slot source must still yield 1...36 slots.
    func testFallbackResolveWithoutDataYieldsUsableSlotCount() {
        for source in [ProfileSlotSource.usageAndPins, .runningDockApps] {
            for configured in [0, 4, 8, 12, 99] {
                for pins in [[String?](), ["com.apple.finder", nil]] {
                    let snapshot = WheelSlotResolver.resolve(
                        slotCount: configured,
                        frequencyProfile: .balanced,
                        pinnedBundleIDs: pins,
                        usageRecords: [],
                        identityOverride: { _ in nil },
                        appRef: { AppRef(bundleID: $0, name: $0) },
                        extractColor: { _ in nil },
                        slotSource: source
                    )
                    XCTAssertTrue((1...WheelSlotResolver.maxDynamicSlotCount).contains(snapshot.displaySlotCount),
                                  "source=\(source) configured=\(configured) pins=\(pins)")
                    XCTAssertEqual(snapshot.slots.map(\.index), Array(0..<snapshot.displaySlotCount))
                }
            }
        }
    }

    // MARK: Pure Key Routing

    func testEscapeSkipsAllOnEveryStep() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        for step in OnboardingStep.allCases {
            XCTAssertTrue(flow.go(to: step))
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 53)),
                .skipAll,
                "Unmodified Esc should skip on \(step)"
            )
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 53, hasCommand: true)),
                .ignore,
                "Modified Esc (e.g. ⌘Esc) should pass through on \(step)"
            )
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 53, hasCommand: true, hasOtherModifiers: true)),
                .ignore,
                "Modified Esc (e.g. ⌘⌥Esc Force Quit) should pass through on \(step)"
            )
            let expectedChord: OnboardingKeyAction = (step == .summon) ? .chordPressed : .ignore
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 53, hasCommand: true, matchesSummonChord: true)),
                expectedChord,
                "Summon chord takes precedence on .summon and passes through elsewhere (\(step))"
            )
        }
    }

    func testOtherModifiersPassThroughUnlessSummonChord() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        let keys = [53, 123, 124, 125, 126, 49, 36, 76, 18]

        for step in OnboardingStep.allCases {
            XCTAssertTrue(flow.go(to: step))
            for keyCode in keys {
                let input = OnboardingKeyInput(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasOtherModifiers: true,
                    matchesSummonChord: false,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    currentHoverSlot: 2,
                    digitSlot: keyCode == 18 ? 0 : nil
                )
                XCTAssertEqual(
                    flow.routeKey(input),
                    .ignore,
                    "⌃/⌥/⇧ + keyCode(\(keyCode)) should pass through on \(step)"
                )
            }

            let expectedChord: OnboardingKeyAction = (step == .summon) ? .chordPressed : .ignore
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 49, hasCommand: false, hasOtherModifiers: true, matchesSummonChord: true)),
                expectedChord,
                "⌃Space / ⌥Space summon chord should still trigger on .summon (\(step))"
            )
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 49, hasCommand: true, hasOtherModifiers: true, matchesSummonChord: true)),
                expectedChord,
                "⇧⌘… summon chord should still trigger on .summon (\(step))"
            )
        }
    }

    func testSummonChordConsumedOnlyOnSummonStep() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        let chordWithCmd = OnboardingKeyInput(keyCode: 38, hasCommand: true, matchesSummonChord: true)

        for step in OnboardingStep.allCases {
            XCTAssertTrue(flow.go(to: step))
            let expected: OnboardingKeyAction = (step == .summon) ? .chordPressed : .ignore
            XCTAssertEqual(
                flow.routeKey(chordWithCmd),
                expected,
                "step=\(step)"
            )
        }

        // Non-Command chord (e.g. Option+Space) also triggers only on .summon.
        flow.go(to: .summon)
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, hasCommand: false, matchesSummonChord: true)),
            .chordPressed
        )
        flow.go(to: .intro)
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, hasCommand: false, matchesSummonChord: true)),
            .ignore
        )
    }

    func testCommandShortcutsPassThroughUnlessEscOrSummonChord() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        let nonEscKeys = [36, 76, 123, 124, 125, 126, 49, 18, 12]

        for step in OnboardingStep.allCases {
            XCTAssertTrue(flow.go(to: step))
            for keyCode in nonEscKeys {
                let input = OnboardingKeyInput(
                    keyCode: keyCode,
                    hasCommand: true,
                    matchesSummonChord: false,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    currentHoverSlot: 2,
                    digitSlot: 0
                )
                XCTAssertEqual(
                    flow.routeKey(input),
                    .ignore,
                    "Cmd+keyCode(\(keyCode)) should pass through on \(step)"
                )
            }
        }
    }

    func testAimStepArrowSpaceAndReturnRouting() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 123)), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 126)), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 124)), .advanceSelection(1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 125)), .advanceSelection(1))

        // Space is consumed on .aim both with and without a hovered slot.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: 3)),
            .chooseHoveredSlot
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: nil)),
            .chooseHoveredSlot
        )

        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 36)), .next)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 76)), .next)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 0)), .ignore)
    }

    func testAimStepReturnCommitsHighlightedSlot() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 36), hasHighlightedAimSlot: true),
            .commitHighlighted
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 76), hasHighlightedAimSlot: true),
            .commitHighlighted
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 36), hasHighlightedAimSlot: false),
            .next
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 36)),
            .next
        )

        // Outside .aim, Return still advances to the next step even if flag is true.
        for step in OnboardingStep.allCases where step != .aim {
            XCTAssertTrue(flow.go(to: step))
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 36), hasHighlightedAimSlot: true),
                .next,
                "Return on \(step) should always advance"
            )
        }
    }

    func testAimStepDigitRoutingAndBounds() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        // Valid digit slots inside 0..<slotCount.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0)),
            .chooseDigitSlot(0)
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 28, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 7)),
            .chooseDigitSlot(7)
        )

        // Disabled number-key commit ignores digits.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: false, slotCount: 8, digitSlot: 0)),
            .ignore
        )

        // Out-of-range and negative digit slots are ignored.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 25, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 8)),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 24, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 11)),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: -1)),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 0, digitSlot: 0)),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 0, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: nil)),
            .ignore
        )
    }

    func testAimStepSettlingSwallowsAimControlsAndGuardsReturn() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        // Esc still skips onboarding during settlement.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 53), isAimSettling: true),
            .skipAll
        )

        // Arrow keys and Space are swallowed so `.committing` is never overwritten.
        for arrow in [123, 124, 125, 126] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: arrow), isAimSettling: true),
                .swallow,
                "Arrow keyCode(\(arrow)) should be swallowed during aim settling"
            )
        }
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: 2), isAimSettling: true),
            .swallow
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: nil), isAimSettling: true),
            .swallow
        )

        // In-range digit keys are swallowed when enabled; disabled or out-of-range pass through.
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0),
                isAimSettling: true
            ),
            .swallow
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: false, slotCount: 8, digitSlot: 0),
                isAimSettling: true
            ),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 25, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 8),
                isAimSettling: true
            ),
            .ignore
        )

        // Unrelated keys still pass through.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 0), isAimSettling: true),
            .ignore
        )

        // Return / Enter are swallowed while `.aim` is still incomplete.
        XCTAssertFalse(flow.isCompleted(.aim))
        for enter in [36, 76] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: enter), hasHighlightedAimSlot: false, isAimSettling: true),
                .swallow
            )
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: enter), hasHighlightedAimSlot: true, isAimSettling: true),
                .swallow
            )
        }

        // Once `.aim` reaches required hits, Return / Enter immediately advance.
        for _ in 0..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
        }
        XCTAssertTrue(flow.isCompleted(.aim))
        for enter in [36, 76] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: enter), hasHighlightedAimSlot: false, isAimSettling: true),
                .next
            )
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: enter), hasHighlightedAimSlot: true, isAimSettling: true),
                .next
            )
        }
        // Arrows, Space, and digits remain swallowed until settling completes.
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 124), isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 49), isAimSettling: true), .swallow)
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0),
                isAimSettling: true
            ),
            .swallow
        )
    }

    func testAimStepCompletedAndSettledAllowsArrowAndReturnStepNavigation() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        let left = OnboardingKeyInput(keyCode: 123)
        let right = OnboardingKeyInput(keyCode: 124)
        let down = OnboardingKeyInput(keyCode: 125)
        let up = OnboardingKeyInput(keyCode: 126)
        let space = OnboardingKeyInput(keyCode: 49, currentHoverSlot: 2)
        let enterReturn = OnboardingKeyInput(keyCode: 36)
        let numpadEnter = OnboardingKeyInput(keyCode: 76)
        let digit = OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0)
        let esc = OnboardingKeyInput(keyCode: 53)

        // (a) Incomplete & not settling: Aim wheel owns arrows, Space, digits, and highlighted Return.
        XCTAssertFalse(flow.isCompleted(.aim))
        XCTAssertEqual(flow.routeKey(left, isAimSettling: false), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(right, isAimSettling: false), .advanceSelection(1))
        XCTAssertEqual(flow.routeKey(enterReturn, hasHighlightedAimSlot: true, isAimSettling: false), .commitHighlighted)
        XCTAssertEqual(flow.routeKey(space, isAimSettling: false), .chooseHoveredSlot)
        XCTAssertEqual(flow.routeKey(digit, isAimSettling: false), .chooseDigitSlot(0))

        // Complete `.aim`.
        for _ in 0..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
        }
        XCTAssertTrue(flow.isCompleted(.aim))

        // (b) Completed + settling: arrows, Space, and digits stay swallowed; Return/Enter advance.
        XCTAssertEqual(flow.routeKey(left, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(right, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(up, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(down, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(space, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(digit, isAimSettling: true), .swallow)
        XCTAssertEqual(flow.routeKey(enterReturn, hasHighlightedAimSlot: true, isAimSettling: true), .next)
        XCTAssertEqual(flow.routeKey(numpadEnter, hasHighlightedAimSlot: true, isAimSettling: true), .next)
        XCTAssertEqual(flow.routeKey(esc, isAimSettling: true), .skipAll)

        // (c) Completed + settled: ← goes back, →/Return/Enter advance, ↑/↓/Space/digits fall through cleanly.
        XCTAssertEqual(flow.routeKey(left, isAimSettling: false), .back)
        XCTAssertEqual(flow.routeKey(right, isAimSettling: false), .next)
        XCTAssertEqual(flow.routeKey(enterReturn, hasHighlightedAimSlot: true, isAimSettling: false), .next)
        XCTAssertEqual(flow.routeKey(numpadEnter, hasHighlightedAimSlot: true, isAimSettling: false), .next)
        XCTAssertEqual(flow.routeKey(enterReturn, hasHighlightedAimSlot: false, isAimSettling: false), .next)
        XCTAssertEqual(flow.routeKey(up, isAimSettling: false), .ignore)
        XCTAssertEqual(flow.routeKey(down, isAimSettling: false), .ignore)
        XCTAssertEqual(flow.routeKey(space, isAimSettling: false), .ignore)
        XCTAssertEqual(flow.routeKey(digit, isAimSettling: false), .ignore)
        XCTAssertEqual(flow.routeKey(esc, isAimSettling: false), .skipAll)

        // Resetting `.aim` completion restores interactive wheel controls.
        flow.resetCompletion(.aim)
        XCTAssertFalse(flow.isCompleted(.aim))
        XCTAssertEqual(flow.routeKey(left, isAimSettling: false), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(right, isAimSettling: false), .advanceSelection(1))
        XCTAssertEqual(flow.routeKey(space, isAimSettling: false), .chooseHoveredSlot)
        XCTAssertEqual(flow.routeKey(digit, isAimSettling: false), .chooseDigitSlot(0))
    }

    func testNonAimStepsNavigationKeys() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        let nonAimSteps = OnboardingStep.allCases.filter { $0 != .aim }

        for step in nonAimSteps {
            XCTAssertTrue(flow.go(to: step))
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 36)), .next, "Return on \(step)")
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 76)), .next, "Enter on \(step)")
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 124)), .next, "Right arrow on \(step)")
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 123)), .back, "Left arrow on \(step)")

            // Up, Down, Space, digits, and letters are ignored outside .aim.
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 125)), .ignore, "Down arrow on \(step)")
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 126)), .ignore, "Up arrow on \(step)")
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: 1)), .ignore, "Space on \(step)")
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0)),
                .ignore,
                "Digit on \(step)"
            )
            XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 0)), .ignore, "Unhandled key on \(step)")
        }
    }

    // MARK: Pure Aim Helpers

    func testAimTargetKeyLabelMapping() {
        let expected = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="]
        for (slot, label) in expected.enumerated() {
            XCTAssertEqual(OnboardingFlow.aimTargetKeyLabel(forSlot: slot), label)
        }
        XCTAssertNil(OnboardingFlow.aimTargetKeyLabel(forSlot: -1))
        XCTAssertNil(OnboardingFlow.aimTargetKeyLabel(forSlot: 12))
        XCTAssertNil(OnboardingFlow.aimTargetKeyLabel(forSlot: 99))
    }

    func testCandidateAimSlotsAvoidsPreviousWhenMultipleAvailable() {
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [], avoiding: nil), [])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [], avoiding: 0), [])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [2], avoiding: 2), [2])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [2], avoiding: 5), [2])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [0, 1, 2], avoiding: nil), [0, 1, 2])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [0, 1, 2], avoiding: 1), [0, 2])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [0, 1, 2], avoiding: 9), [0, 1, 2])
        XCTAssertEqual(OnboardingFlow.candidateAimSlots(from: [3, 3], avoiding: 3), [3, 3])
    }

    func testKeyRepeatSwallowsDiscreteActionsPreservesAimArrowsAndPassThrough() {
        var flow = OnboardingFlow(accessibilityTrusted: false)

        // 1. Non-.aim steps: Return/Enter/→ (.next), ← (.back), Esc (.skipAll), and summon chord (.chordPressed)
        //    are swallowed on key repeat, while unowned keys stay `.ignore`.
        XCTAssertTrue(flow.go(to: .intro))
        for keyCode in [36, 76, 124, 123, 53] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(keyCode: keyCode, isRepeat: true)),
                .swallow,
                "Repeat of keyCode(\(keyCode)) on .intro should swallow"
            )
        }
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 0, isRepeat: true)),
            .ignore,
            "Unowned key repeat should stay .ignore"
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 36, hasCommand: true, isRepeat: true)),
            .ignore,
            "Modified shortcut repeat should stay .ignore"
        )

        XCTAssertTrue(flow.go(to: .summon))
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, hasCommand: false, hasOtherModifiers: true, matchesSummonChord: true, isRepeat: true)),
            .swallow,
            "Repeated summon chord should swallow instead of re-firing .chordPressed"
        )

        // 2. Active `.aim` step (incomplete, not settling):
        //    - Arrow keys keep returning `.advanceSelection` so holding rotates around the wheel.
        //    - Discrete actions (Space, Return/Enter with or without highlight, digit slot, Esc) swallow.
        //    - Unowned keys (out-of-range digits, disabled digits, letters) stay `.ignore`.
        XCTAssertTrue(flow.go(to: .aim))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 123, isRepeat: true)), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 126, isRepeat: true)), .advanceSelection(-1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 124, isRepeat: true)), .advanceSelection(1))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 125, isRepeat: true)), .advanceSelection(1))

        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 49, currentHoverSlot: 2, isRepeat: true)),
            .swallow,
            "Repeated Space (.chooseHoveredSlot) should swallow"
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 36, isRepeat: true), hasHighlightedAimSlot: true),
            .swallow,
            "Repeated Return (.commitHighlighted) should swallow"
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 76, isRepeat: true), hasHighlightedAimSlot: false),
            .swallow,
            "Repeated Enter (.next) should swallow"
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 0, isRepeat: true)
            ),
            .swallow,
            "Repeated valid digit (.chooseDigitSlot) should swallow"
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 53, isRepeat: true)),
            .swallow,
            "Repeated Esc (.skipAll) should swallow"
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 18, numberKeyCommitEnabled: false, slotCount: 8, digitSlot: 0, isRepeat: true)
            ),
            .ignore,
            "Disabled digit repeat stays .ignore"
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(keyCode: 25, numberKeyCommitEnabled: true, slotCount: 8, digitSlot: 8, isRepeat: true)
            ),
            .ignore,
            "Out-of-range digit repeat stays .ignore"
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(keyCode: 0, isRepeat: true)),
            .ignore,
            "Unowned letter repeat on .aim stays .ignore"
        )

        // 3. Completed + settled `.aim`: ←/→ become discrete `.back`/`.next`, so repeats swallow.
        for _ in 0..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
        }
        XCTAssertTrue(flow.isCompleted(.aim))
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 123, isRepeat: true), isAimSettling: false), .swallow)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 124, isRepeat: true), isAimSettling: false), .swallow)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 36, isRepeat: true), isAimSettling: false), .swallow)
        XCTAssertEqual(flow.routeKey(OnboardingKeyInput(keyCode: 125, isRepeat: true), isAimSettling: false), .ignore)
    }

    // MARK: Double-Tap Monitor Step Scoping & Focus Gate

    func testUsesDoubleTapMonitorOnlyOnSummonAndAim() {
        XCTAssertFalse(OnboardingStep.intro.usesDoubleTapMonitor)
        XCTAssertFalse(OnboardingStep.trigger.usesDoubleTapMonitor)
        XCTAssertTrue(OnboardingStep.summon.usesDoubleTapMonitor)
        XCTAssertTrue(OnboardingStep.aim.usesDoubleTapMonitor)
        XCTAssertFalse(OnboardingStep.tour.usesDoubleTapMonitor)
        XCTAssertFalse(OnboardingStep.permission.usesDoubleTapMonitor)
        XCTAssertFalse(OnboardingStep.finish.usesDoubleTapMonitor)

        let enabledSteps = OnboardingStep.allCases.filter(\.usesDoubleTapMonitor)
        XCTAssertEqual(enabledSteps, [.summon, .aim])
    }

    func testAllowsDoubleTapGestureMatrix() {
        let bools = [false, true]
        for step in OnboardingStep.allCases {
            for hasHostWindow in bools {
                for isKeyWindow in bools {
                    for hasAttachedSheet in bools {
                        for hasInteractiveChild in bools {
                            let expected = (step == .summon || step == .aim)
                                && hasHostWindow
                                && isKeyWindow
                                && !hasAttachedSheet
                                && !hasInteractiveChild
                            let actual = OnboardingFlow.allowsDoubleTapGesture(
                                step: step,
                                hasHostWindow: hasHostWindow,
                                isKeyWindow: isKeyWindow,
                                hasAttachedSheet: hasAttachedSheet,
                                hasInteractiveChild: hasInteractiveChild
                            )
                            XCTAssertEqual(
                                actual,
                                expected,
                                "step=\(step) host=\(hasHostWindow) key=\(isKeyWindow) sheet=\(hasAttachedSheet) child=\(hasInteractiveChild)"
                            )
                        }
                    }
                }
            }
        }
    }

    func testShouldRunDoubleTapMonitorExhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for step in OnboardingStep.allCases {
            for isRunning in bools {
                for isSystemSuspended in bools {
                    let expected = isRunning && !isSystemSuspended && step.usesDoubleTapMonitor
                    let actual = OnboardingFlow.shouldRunDoubleTapMonitor(
                        isRunning: isRunning,
                        step: step,
                        isSystemSuspended: isSystemSuspended
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "step=\(step) isRunning=\(isRunning) isSystemSuspended=\(isSystemSuspended)"
                    )
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, OnboardingStep.allCases.count * 4)
    }

    func testShouldRunAXPollingExhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for step in OnboardingStep.allCases {
            for isRunning in bools {
                for accessibilityGranted in bools {
                    for isSystemSuspended in bools {
                        let expected = isRunning
                            && !isSystemSuspended
                            && step == .permission
                            && !accessibilityGranted
                        let actual = OnboardingFlow.shouldRunAXPolling(
                            isRunning: isRunning,
                            step: step,
                            accessibilityGranted: accessibilityGranted,
                            isSystemSuspended: isSystemSuspended
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "step=\(step) isRunning=\(isRunning) accessibilityGranted=\(accessibilityGranted) isSystemSuspended=\(isSystemSuspended)"
                        )
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, OnboardingStep.allCases.count * 8)
    }

    func testShouldAnimateStepDemosExhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for reduceMotion in bools {
            for isSystemSuspended in bools {
                for isWindowActive in bools {
                    let expected = !reduceMotion && !isSystemSuspended && isWindowActive
                    let actual = OnboardingFlow.shouldAnimateStepDemos(
                        reduceMotion: reduceMotion,
                        isSystemSuspended: isSystemSuspended,
                        isWindowActive: isWindowActive
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "reduceMotion=\(reduceMotion) isSystemSuspended=\(isSystemSuspended) isWindowActive=\(isWindowActive)"
                    )
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 8)
    }

    func testShouldProcessBackgroundRefreshExhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for isRunning in bools {
            for isSystemSuspended in bools {
                let expected = isRunning && !isSystemSuspended
                let actual = OnboardingFlow.shouldProcessBackgroundRefresh(
                    isRunning: isRunning,
                    isSystemSuspended: isSystemSuspended
                )
                XCTAssertEqual(
                    actual,
                    expected,
                    "isRunning=\(isRunning) isSystemSuspended=\(isSystemSuspended)"
                )
                checked += 1
            }
        }
        XCTAssertEqual(checked, 4)
    }

    func testShouldStartBackgroundWorkExhaustiveMatrix() {
        let bools = [false, true]
        var checked = 0
        for isRunning in bools {
            for isSystemSuspended in bools {
                let expected = isRunning && !isSystemSuspended
                let actual = OnboardingFlow.shouldStartBackgroundWork(
                    isRunning: isRunning,
                    isSystemSuspended: isSystemSuspended
                )
                XCTAssertEqual(
                    actual,
                    expected,
                    "isRunning=\(isRunning) isSystemSuspended=\(isSystemSuspended)"
                )
                checked += 1
            }
        }
        XCTAssertEqual(checked, 4)
    }

    func testShouldReloadArtworkOnStartExhaustive8CaseMatrix() {
        let targetID = UUID()
        let otherID = UUID()
        let loadedStates: [(label: String, id: UUID?, matchesTarget: Bool)] = [
            ("nil", nil, false),
            ("other", otherID, false),
            ("matching", targetID, true),
        ]
        // Also cover explicit 8-case truth table over (hasLoadedID, matchesTarget, hasInFlightArtworkTask)
        // plus exact UUID matching semantics.
        var checked = 0
        for hasLoadedID in [false, true] {
            for matchesTarget in [false, true] {
                for hasInFlightArtworkTask in [false, true] {
                    let loadedID: UUID? = hasLoadedID ? (matchesTarget ? targetID : otherID) : nil
                    let expected = (loadedID != targetID) && !hasInFlightArtworkTask
                    let actual = OnboardingFlow.shouldReloadArtworkOnStart(
                        loadedArtworkProfileID: loadedID,
                        targetProfileID: targetID,
                        hasInFlightArtworkTask: hasInFlightArtworkTask
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "hasLoadedID=\(hasLoadedID) matchesTarget=\(matchesTarget) hasInFlightArtworkTask=\(hasInFlightArtworkTask)"
                    )
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 8)
        for state in loadedStates {
            for inFlight in [false, true] {
                XCTAssertEqual(
                    OnboardingFlow.shouldReloadArtworkOnStart(
                        loadedArtworkProfileID: state.id,
                        targetProfileID: targetID,
                        hasInFlightArtworkTask: inFlight
                    ),
                    !state.matchesTarget && !inFlight,
                    "state=\(state.label) inFlight=\(inFlight)"
                )
            }
        }
    }

    func testShouldAnnounceExhaustive16CaseMatrix() {
        let bools = [false, true]
        var checked = 0
        for isRunning in bools {
            for isSystemSuspended in bools {
                for isHostWindowKey in bools {
                    for isAppActive in bools {
                        let expected = isRunning && !isSystemSuspended && isHostWindowKey && isAppActive
                        let actual = OnboardingFlow.shouldAnnounce(
                            isRunning: isRunning,
                            isSystemSuspended: isSystemSuspended,
                            isHostWindowKey: isHostWindowKey,
                            isAppActive: isAppActive
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "isRunning=\(isRunning) isSystemSuspended=\(isSystemSuspended) isHostWindowKey=\(isHostWindowKey) isAppActive=\(isAppActive)"
                        )
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 16)
    }

    func testCanHandleUserActionExhaustive4CaseMatrixAndDefaultParameter() {
        // Default parameter (`hasActiveModalWindow: false`)
        XCTAssertTrue(OnboardingFlow.canHandleUserAction(isRunning: true))
        XCTAssertFalse(OnboardingFlow.canHandleUserAction(isRunning: false))

        let bools = [false, true]
        var checked = 0
        for isRunning in bools {
            for hasActiveModalWindow in bools {
                let expected = isRunning && !hasActiveModalWindow
                let actual = OnboardingFlow.canHandleUserAction(
                    isRunning: isRunning,
                    hasActiveModalWindow: hasActiveModalWindow
                )
                XCTAssertEqual(
                    actual,
                    expected,
                    "isRunning=\(isRunning) hasActiveModalWindow=\(hasActiveModalWindow)"
                )
                checked += 1
            }
        }
        XCTAssertEqual(checked, 4)
    }

    func testAllowsAimWheelInteractionExhaustive16CaseMatrix() {
        let bools = [false, true]
        var checked = 0
        for isRunning in bools {
            for interactive in bools {
                for isAimSettling in bools {
                    for isSystemSuspended in bools {
                        let expected = isRunning && interactive && !isAimSettling && !isSystemSuspended
                        let actual = OnboardingFlow.allowsAimWheelInteraction(
                            isRunning: isRunning,
                            interactive: interactive,
                            isAimSettling: isAimSettling,
                            isSystemSuspended: isSystemSuspended
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "isRunning=\(isRunning) interactive=\(interactive) isAimSettling=\(isAimSettling) isSystemSuspended=\(isSystemSuspended)"
                        )
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 16)
    }

    func testShouldRestoreOverlayLevelBlocksRestorationWhileDismissing() {
        XCTAssertTrue(OnboardingFlow.shouldRestoreOverlayLevel(isDismissing: false))
        XCTAssertFalse(OnboardingFlow.shouldRestoreOverlayLevel(isDismissing: true))
    }

    func testPrecomputedRunningBundleIDsForSlotSources() {
        // `.runningDockApps` with nil cache yields empty Set (not nil) so callers skip sync IPC.
        let emptyFromNil = OnboardingFlow.precomputedRunningBundleIDs(
            slotSource: .runningDockApps,
            cachedRunningDockBundleIDs: nil
        )
        XCTAssertNotNil(emptyFromNil)
        XCTAssertEqual(emptyFromNil, Set())

        // `.runningDockApps` deduplicates cached bundle IDs.
        let deduped = OnboardingFlow.precomputedRunningBundleIDs(
            slotSource: .runningDockApps,
            cachedRunningDockBundleIDs: ["com.apple.Safari", "com.apple.finder", "com.apple.Safari"]
        )
        XCTAssertEqual(deduped, Set(["com.apple.Safari", "com.apple.finder"]))

        // `.usageAndPins` always returns nil regardless of whether cache is populated.
        XCTAssertNil(
            OnboardingFlow.precomputedRunningBundleIDs(
                slotSource: .usageAndPins,
                cachedRunningDockBundleIDs: nil
            )
        )
        XCTAssertNil(
            OnboardingFlow.precomputedRunningBundleIDs(
                slotSource: .usageAndPins,
                cachedRunningDockBundleIDs: ["com.apple.Safari"]
            )
        )
    }

    func testSeededRunningBundleIDsCoversAllSlotSourcesWithoutNilFallback() {
        let cachedRunning: Set<String> = ["com.apple.Safari", "com.apple.Notes"]
        let dockApps = ["com.apple.finder", "com.apple.Safari"]

        // `.runningDockApps` unions cached dock IDs with cached running IDs.
        XCTAssertEqual(
            OnboardingFlow.seededRunningBundleIDs(
                slotSource: .runningDockApps,
                cachedRunningDockBundleIDs: dockApps,
                cachedRunningBundleIDs: cachedRunning
            ),
            ["com.apple.Safari", "com.apple.Notes", "com.apple.finder"]
        )
        XCTAssertEqual(
            OnboardingFlow.seededRunningBundleIDs(
                slotSource: .runningDockApps,
                cachedRunningDockBundleIDs: nil,
                cachedRunningBundleIDs: cachedRunning
            ),
            cachedRunning
        )
        XCTAssertEqual(
            OnboardingFlow.seededRunningBundleIDs(
                slotSource: .runningDockApps,
                cachedRunningDockBundleIDs: nil,
                cachedRunningBundleIDs: []
            ),
            []
        )

        // `.usageAndPins` returns only cached running IDs (ignoring stale dock cache).
        XCTAssertEqual(
            OnboardingFlow.seededRunningBundleIDs(
                slotSource: .usageAndPins,
                cachedRunningDockBundleIDs: dockApps,
                cachedRunningBundleIDs: cachedRunning
            ),
            cachedRunning
        )
        XCTAssertEqual(
            OnboardingFlow.seededRunningBundleIDs(
                slotSource: .usageAndPins,
                cachedRunningDockBundleIDs: dockApps,
                cachedRunningBundleIDs: []
            ),
            []
        )
    }

    func testShiftedDigitSlotCommitOnActiveAimAndStrictPassThroughElsewhere() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertTrue(flow.go(to: .aim))

        // 1. Active `.aim` + pure `⇧` + in-range digit + numberKeyCommitEnabled -> `.chooseDigitSlot`.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 18,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 8,
                digitSlot: 0
            )),
            .chooseDigitSlot(0)
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 28,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 8,
                digitSlot: 7
            )),
            .chooseDigitSlot(7)
        )

        // Key-repeat folds `.chooseDigitSlot` to `.swallow`.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 18,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 8,
                digitSlot: 0,
                isRepeat: true
            )),
            .swallow
        )

        // Aim settling swallows valid shifted digits (both initial and repeat).
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0
                ),
                isAimSettling: true
            ),
            .swallow
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0,
                    isRepeat: true
                ),
                isAimSettling: true
            ),
            .swallow
        )

        // 2. Disabled number-key commit or out-of-range digit slots pass through as `.ignore`.
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 18,
                hasShift: true,
                numberKeyCommitEnabled: false,
                slotCount: 8,
                digitSlot: 0
            )),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: false,
                    slotCount: 8,
                    digitSlot: 0
                ),
                isAimSettling: true
            ),
            .ignore
        )
        for badSlot in [-1, 8, 11] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(
                    keyCode: 25,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: badSlot
                )),
                .ignore,
                "Out-of-range shifted digitSlot(\(badSlot)) should be ignored"
            )
        }
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 18,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 0,
                digitSlot: 0
            )),
            .ignore
        )
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 0,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 8,
                digitSlot: nil
            )),
            .ignore
        )

        // 3. Every non-digit shifted key (`⇧Esc`, `⇧Return`, `⇧Enter`, `⇧Space`, `⇧←/→/↓/↑`) -> `.ignore`.
        for nonDigitKeyCode in [53, 36, 76, 49, 123, 124, 125, 126, 0] {
            let input = OnboardingKeyInput(
                keyCode: nonDigitKeyCode,
                hasShift: true,
                numberKeyCommitEnabled: true,
                slotCount: 8,
                currentHoverSlot: 2,
                digitSlot: nil
            )
            XCTAssertEqual(
                flow.routeKey(input, hasHighlightedAimSlot: true, isAimSettling: false),
                .ignore,
                "Shifted keyCode(\(nonDigitKeyCode)) must pass through on active .aim"
            )
            XCTAssertEqual(
                flow.routeKey(input, hasHighlightedAimSlot: true, isAimSettling: true),
                .ignore,
                "Shifted keyCode(\(nonDigitKeyCode)) must pass through while .aim is settling"
            )
        }

        // 4. Multi-modifier chords (`⌘⇧`, `⌥⇧`/`⌃⇧`, `⌘⌥⇧`) on `.aim` always pass through.
        for (cmd, other) in [(true, false), (false, true), (true, true)] {
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(
                    keyCode: 18,
                    hasCommand: cmd,
                    hasOtherModifiers: other,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0
                )),
                .ignore,
                "cmd=\(cmd) other=\(other) shift=true must pass through"
            )
        }

        // 5. Completed `.aim`: swallows valid shifted digit while settling, ignores once settled.
        for _ in 0..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
        }
        XCTAssertTrue(flow.isCompleted(.aim))
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0
                ),
                isAimSettling: true
            ),
            .swallow
        )
        XCTAssertEqual(
            flow.routeKey(
                OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0
                ),
                isAimSettling: false
            ),
            .ignore
        )

        // 6. Every non-`.aim` step ignores shifted digits and shifted navigation keys,
        //    while `matchesSummonChord: true` on `.summon` still fires `.chordPressed`.
        for step in OnboardingStep.allCases where step != .aim {
            XCTAssertTrue(flow.go(to: step))
            XCTAssertEqual(
                flow.routeKey(OnboardingKeyInput(
                    keyCode: 18,
                    hasShift: true,
                    numberKeyCommitEnabled: true,
                    slotCount: 8,
                    digitSlot: 0
                )),
                .ignore,
                "Shifted digit should be ignored on \(step)"
            )
            for keyCode in [53, 36, 76, 49, 123, 124] {
                XCTAssertEqual(
                    flow.routeKey(OnboardingKeyInput(
                        keyCode: keyCode,
                        hasShift: true,
                        numberKeyCommitEnabled: true,
                        slotCount: 8,
                        currentHoverSlot: 1,
                        digitSlot: nil
                    )),
                    .ignore,
                    "Shifted keyCode(\(keyCode)) should be ignored on \(step)"
                )
            }

            let expectedChord: OnboardingKeyAction = (step == .summon) ? .chordPressed : .ignore
            for (cmd, other) in [(false, false), (true, false), (false, true), (true, true)] {
                XCTAssertEqual(
                    flow.routeKey(OnboardingKeyInput(
                        keyCode: 49,
                        hasCommand: cmd,
                        hasOtherModifiers: other,
                        hasShift: true,
                        matchesSummonChord: true
                    )),
                    expectedChord,
                    "Shifted summon chord (cmd=\(cmd) other=\(other)) on \(step)"
                )
            }
        }

        // Repeat of shifted summon chord on `.summon` swallows.
        XCTAssertTrue(flow.go(to: .summon))
        XCTAssertEqual(
            flow.routeKey(OnboardingKeyInput(
                keyCode: 49,
                hasCommand: true,
                hasShift: true,
                matchesSummonChord: true,
                isRepeat: true
            )),
            .swallow
        )
    }
}
