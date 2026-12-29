import XCTest
@testable import HaloUI

final class WheelDragDropPolicyTests: XCTestCase {
    func testShouldClearDragOnDropExitDependsOnlyOnPrimaryButtonBit() {
        // Bit 0 clear -> primary mouse button released / cancelled.
        XCTAssertTrue(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 0))
        XCTAssertTrue(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1 << 1)) // right button only
        XCTAssertTrue(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1 << 2)) // middle button only
        XCTAssertTrue(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: (1 << 1) | (1 << 2)))

        // Bit 0 set -> primary mouse button still held.
        XCTAssertFalse(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1))
        XCTAssertFalse(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1 | (1 << 1)))
        XCTAssertFalse(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1 | (1 << 2)))
        XCTAssertFalse(WheelDragDropPolicy.shouldClearDragOnDropExit(pressedMouseButtons: 1 | (1 << 1) | (1 << 2)))
    }

    func testShouldWatchExternalDropReleaseTruthTable() {
        var testedCases = 0
        for hasActiveDrag in [false, true] {
            for isPointerOutsideWheel in [false, true] {
                for isWindowOpen in [false, true] {
                    for isMiniaturized in [false, true] {
                        for isSystemSuspended in [false, true] {
                            testedCases += 1
                            let expected = hasActiveDrag
                                && isPointerOutsideWheel
                                && isWindowOpen
                                && !isMiniaturized
                                && !isSystemSuspended
                            XCTAssertEqual(
                                WheelDragDropPolicy.shouldWatchExternalDropRelease(
                                    hasActiveDrag: hasActiveDrag,
                                    isPointerOutsideWheel: isPointerOutsideWheel,
                                    isWindowOpen: isWindowOpen,
                                    isMiniaturized: isMiniaturized,
                                    isSystemSuspended: isSystemSuspended
                                ),
                                expected,
                                "Failed for hasActiveDrag=\(hasActiveDrag), isPointerOutsideWheel=\(isPointerOutsideWheel), isWindowOpen=\(isWindowOpen), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(testedCases, 32)
    }

    func testShouldClearDragOnLifecycleChangeTruthTable() {
        var testedCases = 0
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    testedCases += 1
                    let expected = !isWindowOpen || isMiniaturized || isSystemSuspended
                    XCTAssertEqual(
                        WheelDragDropPolicy.shouldClearDragOnLifecycleChange(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Failed for isWindowOpen=\(isWindowOpen), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(testedCases, 8)
    }

    func testShouldDismissTransientEditorOnLifecycleChangeTruthTable() {
        var testedCases = 0
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    testedCases += 1
                    let expected = !isWindowOpen || isMiniaturized || isSystemSuspended
                    XCTAssertEqual(
                        WheelDragDropPolicy.shouldDismissTransientEditorOnLifecycleChange(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "Failed for isWindowOpen=\(isWindowOpen), isMiniaturized=\(isMiniaturized), isSystemSuspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(testedCases, 8)
    }

    func testShouldWatchExternalDropReleaseDefaults() {
        XCTAssertTrue(
            WheelDragDropPolicy.shouldWatchExternalDropRelease(
                hasActiveDrag: true,
                isPointerOutsideWheel: true,
                isWindowOpen: true
            )
        )
        XCTAssertFalse(
            WheelDragDropPolicy.shouldWatchExternalDropRelease(
                hasActiveDrag: false,
                isPointerOutsideWheel: true,
                isWindowOpen: true
            )
        )
    }
}
