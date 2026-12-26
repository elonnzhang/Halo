import XCTest
@testable import HaloUI

final class LauncherInputRoutingTests: XCTestCase {
    // MARK: - LauncherLocalClickDismissPolicy

    func test_localClickDismiss_returnsTrueForSecondaryHaloWindowWhileVisible() {
        XCTAssertTrue(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
    }

    func test_localClickDismiss_returnsFalseWhenHiddenOrTargetingLauncherPanel() {
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 0,
                hasTargetWindow: true,
                isTargetLauncherPanel: true
            )
        )
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 0,
                hasTargetWindow: false,
                isTargetLauncherPanel: false
            )
        )
    }

    func test_localClickDismiss_respectsOpenContextMenusAndProfileMenuCloseTimestamp() {
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: true,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: true,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        // Closing click timestamp equal to or earlier than profileMenuClosedAt must not dismiss.
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 100.0,
                profileMenuClosedAt: 100.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 99.9,
                profileMenuClosedAt: 100.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
    }

    // MARK: - GridKeyRouting

    func test_gridKeyRouting_spaceVariantsPreserveIMEAndSystemShortcuts() {
        // ⌃Space (macOS IME switcher) must ALWAYS pass through regardless of search or Shift.
        for searchIsEmpty in [true, false] {
            for hasShift in [false, true] {
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: 49,
                        hasCommand: false,
                        hasControl: true,
                        hasOption: false,
                        hasShift: hasShift,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .passThrough
                )
            }
            // ⌘Space (Spotlight) and ⌥Space must pass through.
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: 49,
                    hasCommand: true,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: searchIsEmpty
                ),
                .passThrough
            )
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: 49,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: true,
                    hasShift: false,
                    searchIsEmpty: searchIsEmpty
                ),
                .passThrough
            )
        }

        // Bare Space commits when search is empty, and types into search once non-empty.
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: false,
                searchIsEmpty: true
            ),
            .commit
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: false,
                searchIsEmpty: false
            ),
            .continueHandling
        )

        // ⇧Space never commits on empty search, but still types space when searching.
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: true,
                searchIsEmpty: true
            ),
            .passThrough
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: true,
                searchIsEmpty: false
            ),
            .continueHandling
        )
    }

    func test_gridKeyRouting_returnAndEnterCommitBareOnlyAndPassThroughModified() {
        for keyCode: UInt16 in [36, 76] {
            for searchIsEmpty in [true, false] {
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: keyCode,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .commit
                )
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: keyCode,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: true,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .commit
                )
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: keyCode,
                        hasCommand: true,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .passThrough
                )
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: keyCode,
                        hasCommand: false,
                        hasControl: true,
                        hasOption: false,
                        hasShift: false,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .passThrough
                )
                XCTAssertEqual(
                    GridKeyRouting.classify(
                        keyCode: keyCode,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: true,
                        hasShift: false,
                        searchIsEmpty: searchIsEmpty
                    ),
                    .passThrough
                )
            }
        }
    }

    func test_gridKeyRouting_arrowsStepBareOnlyAndPassThroughSpacesAndModifiedArrows() {
        for keyCode: UInt16 in [123, 124, 125, 126] {
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: true
                ),
                .stepArrow
            )
            // ⌃← / ⌃→ (Spaces), ⌘←, ⌥← must pass through.
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: true,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: true
                ),
                .passThrough
            )
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: true,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: false
                ),
                .passThrough
            )
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: true,
                    hasShift: false,
                    searchIsEmpty: false
                ),
                .passThrough
            )
        }
    }

    func test_gridKeyRouting_otherKeysContinueHandlingForShortcutsAndSearchTyping() {
        // ⌘P (35), ⌘L (37), ⌘R (15), ⌘Q (12), ⌘A (0), Backspace (51)
        for keyCode: UInt16 in [0, 12, 15, 35, 37, 51] {
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: true,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: true
                ),
                .continueHandling
            )
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    searchIsEmpty: false
                ),
                .continueHandling
            )
        }
    }

    // MARK: - WheelKeyRouting

    func test_wheelKeyRouting_commitKeysRejectControlCommandOption() {
        for keyCode: UInt16 in [36, 49, 76] {
            XCTAssertTrue(
                WheelKeyRouting.allowsCommitKey(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false
                )
            )
            XCTAssertFalse(
                WheelKeyRouting.allowsCommitKey(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: true,
                    hasOption: false
                )
            )
            XCTAssertFalse(
                WheelKeyRouting.allowsCommitKey(
                    keyCode: keyCode,
                    hasCommand: true,
                    hasControl: false,
                    hasOption: false
                )
            )
            XCTAssertFalse(
                WheelKeyRouting.allowsCommitKey(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: true
                )
            )
        }
        // Unrelated keyCodes return false even when bare.
        XCTAssertFalse(
            WheelKeyRouting.allowsCommitKey(
                keyCode: 0,
                hasCommand: false,
                hasControl: false,
                hasOption: false
            )
        )
    }

    func test_wheelKeyRouting_arrowKeysAllowBareAndCommandHoldButRejectControlAndOption() {
        XCTAssertTrue(WheelKeyRouting.allowsArrowKey(hasControl: false, hasOption: false))
        XCTAssertFalse(WheelKeyRouting.allowsArrowKey(hasControl: true, hasOption: false))
        XCTAssertFalse(WheelKeyRouting.allowsArrowKey(hasControl: false, hasOption: true))
        XCTAssertFalse(WheelKeyRouting.allowsArrowKey(hasControl: true, hasOption: true))
    }
}
