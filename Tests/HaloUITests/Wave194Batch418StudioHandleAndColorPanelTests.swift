import XCTest
@testable import HaloUI

final class Wave194Batch418StudioHandleAndColorPanelTests: XCTestCase {

    // MARK: - StudioContourHandleDragPolicy.isContourHandleGestureKey

    func testIsContourHandleGestureKeyRecognizesOnlyContourHandles() {
        XCTAssertTrue(StudioContourHandleDragPolicy.isContourHandleGestureKey("petal-shape-edge"))
        XCTAssertTrue(StudioContourHandleDragPolicy.isContourHandleGestureKey("petal-shape-shoulder"))

        let nonContourKeys: [String?] = [
            nil,
            "",
            "petal-shape",
            "petal-shape-rim",
            "petal-shape-EDGE",
            "move-widget-clock",
            "move-widget-agents",
            "color-wheel",
            "color-background",
            "slider-curve",
            "slider-shoulder",
        ]
        for key in nonContourKeys {
            XCTAssertFalse(
                StudioContourHandleDragPolicy.isContourHandleGestureKey(key),
                "Unexpectedly recognized \(String(describing: key)) as contour handle gesture key"
            )
        }
    }

    // MARK: - StudioContourHandleDragPolicy.shouldIgnoreDragFrame

    func testShouldIgnoreDragFrameExhaustiveTruthTable() {
        let profileA = UUID()
        let profileB = UUID()
        let tokenOptions: [UInt64?] = [nil, 7, 6]
        let profileOptions: [UUID?] = [nil, profileA, profileB]

        for isInvalidated in [false, true] {
            for sessionToken in tokenOptions {
                for sessionProfileID in profileOptions {
                    let expected = isInvalidated
                        || (sessionToken != nil && sessionToken != 7)
                        || (sessionProfileID != nil && sessionProfileID != profileA)
                    let actual = StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                        isInvalidated: isInvalidated,
                        sessionToken: sessionToken,
                        currentToken: 7,
                        sessionProfileID: sessionProfileID,
                        currentProfileID: profileA
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for isInvalidated=\(isInvalidated), sessionToken=\(String(describing: sessionToken)), sessionProfileID=\(String(describing: sessionProfileID))"
                    )
                }
            }
        }
    }

    // MARK: - StudioContourHandleDragPolicy.shouldInvalidateActiveDrag

    func testShouldInvalidateActiveDragExhaustiveTruthTable() {
        // Default 2-argument call (`wasInvalidated = false`).
        XCTAssertFalse(StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(isDragging: false, hasActiveGesture: false))
        XCTAssertTrue(StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(isDragging: true, hasActiveGesture: false))
        XCTAssertTrue(StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(isDragging: false, hasActiveGesture: true))
        XCTAssertTrue(StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(isDragging: true, hasActiveGesture: true))

        // Exhaustive 2 x 2 x 2 = 8-state truth table.
        for isDragging in [false, true] {
            for hasActiveGesture in [false, true] {
                for wasInvalidated in [false, true] {
                    let expected = isDragging || hasActiveGesture || wasInvalidated
                    let actual = StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(
                        isDragging: isDragging,
                        hasActiveGesture: hasActiveGesture,
                        wasInvalidated: wasInvalidated
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for isDragging=\(isDragging), hasActiveGesture=\(hasActiveGesture), wasInvalidated=\(wasInvalidated)"
                    )
                }
            }
        }
    }

    // MARK: - StudioContourHandleDragPolicy.shouldAcceptHandleEdit

    func testShouldAcceptHandleEditExhaustiveTruthTable() {
        let profileA = UUID()
        let profileB = UUID()

        for sameProfile in [false, true] {
            for isProfileLoaded in [false, true] {
                for canEditDraft in [false, true] {
                    for sameToken in [false, true] {
                        let expected = sameProfile && isProfileLoaded && canEditDraft && sameToken
                        let actual = StudioContourHandleDragPolicy.shouldAcceptHandleEdit(
                            targetProfileID: sameProfile ? profileA : profileB,
                            currentProfileID: profileA,
                            isProfileLoaded: isProfileLoaded,
                            canEditDraft: canEditDraft,
                            sessionToken: sameToken ? 42 : 41,
                            currentToken: 42
                        )
                        XCTAssertEqual(
                            actual,
                            expected,
                            "Mismatch for sameProfile=\(sameProfile), isProfileLoaded=\(isProfileLoaded), canEditDraft=\(canEditDraft), sameToken=\(sameToken)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - StudioContourHandleDragPolicy.shouldEndGestureOnHandleExit

    func testShouldEndGestureOnHandleExitExhaustiveTruthTable() {
        let gestureKeys: [String?] = [
            "petal-shape-edge",
            "petal-shape-shoulder",
            nil,
            "move-widget-clock",
            "move-widget-agents",
            "slider-curve",
            "color-wheel",
        ]

        for hasActiveLocalDrag in [false, true] {
            for isInvalidated in [false, true] {
                for activeGestureKey in gestureKeys {
                    let expected = hasActiveLocalDrag
                        && !isInvalidated
                        && StudioContourHandleDragPolicy.isContourHandleGestureKey(activeGestureKey)
                    let actual = StudioContourHandleDragPolicy.shouldEndGestureOnHandleExit(
                        hasActiveLocalDrag: hasActiveLocalDrag,
                        isInvalidated: isInvalidated,
                        activeGestureKey: activeGestureKey
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for hasActiveLocalDrag=\(hasActiveLocalDrag), isInvalidated=\(isInvalidated), activeGestureKey=\(String(describing: activeGestureKey))"
                    )
                }
            }
        }
    }

    // MARK: - End-to-End Latch Lifecycle Simulation

    func testContourDragInvalidationLatchSurvivesTokenBumpAndProfileSwitchThenResetsOnExit() {
        let profileA = UUID()
        let profileB = UUID()

        for activeGestureDuringProfileChange in [true, false] {
            var currentProfileID = profileA
            var currentToken: UInt64 = 10
            var activeGestureKey: String? = "petal-shape-edge"

            // Local StudioHandles state.
            var draggingHandle: String? = nil
            var activeHandle: String? = "edge"
            var dragSessionToken: UInt64? = nil
            var dragSessionProfileID: UUID? = nil
            var dragInvalidated = false

            // 1. First live drag frame latches token & profile, passes model guard, sets draggingHandle.
            XCTAssertFalse(
                StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: dragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: currentToken,
                    sessionProfileID: dragSessionProfileID,
                    currentProfileID: currentProfileID
                )
            )
            dragSessionToken = currentToken
            dragSessionProfileID = currentProfileID
            XCTAssertTrue(
                StudioContourHandleDragPolicy.shouldAcceptHandleEdit(
                    targetProfileID: dragSessionProfileID!,
                    currentProfileID: currentProfileID,
                    isProfileLoaded: true,
                    canEditDraft: true,
                    sessionToken: dragSessionToken!,
                    currentToken: currentToken
                )
            )
            draggingHandle = "edge"

            // 2. Mid-drag invalidation (e.g. Undo / Apply / selectProfile) bumps token.
            currentToken &+= 1
            // Even before `.compatOnChange` runs, both frame guard and model guard reject stale frame.
            XCTAssertTrue(
                StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: dragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: currentToken,
                    sessionProfileID: dragSessionProfileID,
                    currentProfileID: currentProfileID
                )
            )
            XCTAssertFalse(
                StudioContourHandleDragPolicy.shouldAcceptHandleEdit(
                    targetProfileID: dragSessionProfileID!,
                    currentProfileID: currentProfileID,
                    isProfileLoaded: true,
                    canEditDraft: true,
                    sessionToken: dragSessionToken!,
                    currentToken: currentToken
                )
            )

            // 3. `.compatOnChange(of: contourDragInvalidationToken)` latches invalidation and clears session.
            dragInvalidated = StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(
                isDragging: draggingHandle != nil,
                hasActiveGesture: activeHandle != nil,
                wasInvalidated: dragInvalidated
            )
            draggingHandle = nil
            dragSessionToken = nil
            dragSessionProfileID = nil
            XCTAssertTrue(dragInvalidated)

            // 4. `.compatOnChange(of: profileID)` preserves the latch regardless of GestureState timing.
            currentProfileID = profileB
            activeHandle = activeGestureDuringProfileChange ? "edge" : nil
            dragInvalidated = StudioContourHandleDragPolicy.shouldInvalidateActiveDrag(
                isDragging: draggingHandle != nil,
                hasActiveGesture: activeHandle != nil,
                wasInvalidated: dragInvalidated
            )
            draggingHandle = nil
            dragSessionToken = nil
            dragSessionProfileID = nil
            XCTAssertTrue(dragInvalidated)

            // 5. Trailing `.onChanged` frame is still ignored even though sessionToken/sessionProfileID are nil.
            XCTAssertTrue(
                StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: dragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: currentToken,
                    sessionProfileID: dragSessionProfileID,
                    currentProfileID: currentProfileID
                )
            )

            // 6. Physical exit must NOT call `endNonWidgetGesture()`, and must reset latch for next fresh drag.
            activeGestureKey = "move-widget-clock"
            XCTAssertFalse(
                StudioContourHandleDragPolicy.shouldEndGestureOnHandleExit(
                    hasActiveLocalDrag: draggingHandle != nil,
                    isInvalidated: dragInvalidated,
                    activeGestureKey: activeGestureKey
                )
            )
            draggingHandle = nil
            dragSessionToken = nil
            dragSessionProfileID = nil
            dragInvalidated = false

            // 7. Next fresh drag on profileB is accepted cleanly.
            XCTAssertFalse(
                StudioContourHandleDragPolicy.shouldIgnoreDragFrame(
                    isInvalidated: dragInvalidated,
                    sessionToken: dragSessionToken,
                    currentToken: currentToken,
                    sessionProfileID: dragSessionProfileID,
                    currentProfileID: currentProfileID
                )
            )
            XCTAssertTrue(
                StudioContourHandleDragPolicy.shouldAcceptHandleEdit(
                    targetProfileID: currentProfileID,
                    currentProfileID: currentProfileID,
                    isProfileLoaded: true,
                    canEditDraft: true,
                    sessionToken: currentToken,
                    currentToken: currentToken
                )
            )
        }
    }

    // MARK: - StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange

    func testShouldDismissColorPanelOnControlVisibilityChangeExhaustiveTruthTable() {
        for isOwnerTabActive in [false, true] {
            for isControlVisible in [false, true] {
                let expected = isOwnerTabActive && !isControlVisible
                let actual = StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                    isOwnerTabActive: isOwnerTabActive,
                    isControlVisible: isControlVisible
                )
                XCTAssertEqual(
                    actual,
                    expected,
                    "Mismatch for isOwnerTabActive=\(isOwnerTabActive), isControlVisible=\(isControlVisible)"
                )
            }
        }
    }

    func testTabScopedColorPanelDismissalScenariosAndLegacyHelperPreserved() {
        // Background gradient end color picker disappears: dismiss only when Background tab is active.
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                isOwnerTabActive: true, // model.tab == .background
                isControlVisible: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                isOwnerTabActive: false, // model.tab == .petal / .wheel / .widgets
                isControlVisible: false
            )
        )

        // Wheel color picker disappears: dismiss only when Wheel tab is active AND handles are hidden.
        for isWheelTab in [false, true] {
            for showHandles in [false, true] {
                let isOwnerTabActive = isWheelTab && !showHandles
                let shouldDismiss = StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                    isOwnerTabActive: isOwnerTabActive,
                    isControlVisible: false
                )
                XCTAssertEqual(shouldDismiss, isWheelTab && !showHandles)
            }
        }

        // Legacy helper remains intact and unchanged.
        XCTAssertTrue(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnGradientEndVisibilityChange(
                usesGradientEndColor: false
            )
        )
        XCTAssertFalse(
            StudioWindowLifecyclePolicy.shouldDismissColorPanelOnGradientEndVisibilityChange(
                usesGradientEndColor: true
            )
        )
    }
}
