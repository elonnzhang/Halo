import Foundation
import XCTest
@testable import HaloUI

final class Wave194Batch417ArcCommitTests: XCTestCase {
    // MARK: - LauncherArcCommitPolicy.canTriggerDigitChip (2×2×2 Truth Table)

    func test_canTriggerDigitChip_fullTruthTable() {
        for isCommitting in [false, true] {
            for hasActiveArc in [false, true] {
                for isChipAvailable in [false, true] {
                    let expected = !isCommitting && hasActiveArc && isChipAvailable
                    let actual = LauncherArcCommitPolicy.canTriggerDigitChip(
                        isCommitting: isCommitting,
                        hasActiveArc: hasActiveArc,
                        isChipAvailable: isChipAvailable
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "isCommitting=\(isCommitting), hasActiveArc=\(hasActiveArc), isChipAvailable=\(isChipAvailable)"
                    )
                }
            }
        }
    }

    // MARK: - LauncherArcCommitPolicy.canCommitChip Matrix

    func test_canCommitChip_allowsValidLiveSessionAndAvailableIndex() {
        let session = UUID()
        for chipIndex in 0..<6 {
            XCTAssertTrue(
                LauncherArcCommitPolicy.canCommitChip(
                    isCommitting: false,
                    activeArcSessionID: session,
                    targetArcSessionID: session,
                    chipIndex: chipIndex,
                    chipCount: 6,
                    isChipAvailable: true
                ),
                "Expected valid commit at chipIndex=\(chipIndex)"
            )
        }
        // Single-chip edge case.
        XCTAssertTrue(
            LauncherArcCommitPolicy.canCommitChip(
                isCommitting: false,
                activeArcSessionID: session,
                targetArcSessionID: session,
                chipIndex: 0,
                chipCount: 1,
                isChipAvailable: true
            )
        )
    }

    func test_canCommitChip_rejectsWhenCommitting() {
        let session = UUID()
        XCTAssertFalse(
            LauncherArcCommitPolicy.canCommitChip(
                isCommitting: true,
                activeArcSessionID: session,
                targetArcSessionID: session,
                chipIndex: 0,
                chipCount: 4,
                isChipAvailable: true
            )
        )
    }

    func test_canCommitChip_rejectsNilOrMismatchedLiveSessionID() {
        let targetSession = UUID()
        let otherSession = UUID()

        XCTAssertFalse(
            LauncherArcCommitPolicy.canCommitChip(
                isCommitting: false,
                activeArcSessionID: nil,
                targetArcSessionID: targetSession,
                chipIndex: 0,
                chipCount: 4,
                isChipAvailable: true
            )
        )

        XCTAssertFalse(
            LauncherArcCommitPolicy.canCommitChip(
                isCommitting: false,
                activeArcSessionID: otherSession,
                targetArcSessionID: targetSession,
                chipIndex: 0,
                chipCount: 4,
                isChipAvailable: true
            )
        )
    }

    func test_canCommitChip_rejectsNegativeOrOutOfBoundsChipIndex() {
        let session = UUID()
        for badIndex in [-100, -1, 4, 5, 99] {
            XCTAssertFalse(
                LauncherArcCommitPolicy.canCommitChip(
                    isCommitting: false,
                    activeArcSessionID: session,
                    targetArcSessionID: session,
                    chipIndex: badIndex,
                    chipCount: 4,
                    isChipAvailable: true
                ),
                "Expected rejection for out-of-bounds chipIndex=\(badIndex)"
            )
        }
    }

    func test_canCommitChip_rejectsNonPositiveChipCount() {
        let session = UUID()
        for badCount in [-3, -1, 0] {
            for idx in [-1, 0, 1] {
                XCTAssertFalse(
                    LauncherArcCommitPolicy.canCommitChip(
                        isCommitting: false,
                        activeArcSessionID: session,
                        targetArcSessionID: session,
                        chipIndex: idx,
                        chipCount: badCount,
                        isChipAvailable: true
                    ),
                    "Expected rejection for chipCount=\(badCount), chipIndex=\(idx)"
                )
            }
        }
    }

    func test_canCommitChip_rejectsUnavailableChip() {
        let session = UUID()
        XCTAssertFalse(
            LauncherArcCommitPolicy.canCommitChip(
                isCommitting: false,
                activeArcSessionID: session,
                targetArcSessionID: session,
                chipIndex: 1,
                chipCount: 4,
                isChipAvailable: false
            )
        )
    }

    // MARK: - Regression: LauncherArcCommitPolicy.canCommit

    func test_canCommit_regressionFullTruthTable() {
        for isCommitting in [false, true] {
            for hasActiveArc in [false, true] {
                XCTAssertEqual(
                    LauncherArcCommitPolicy.canCommit(
                        isCommitting: isCommitting,
                        hasActiveArc: hasActiveArc
                    ),
                    !isCommitting && hasActiveArc
                )
            }
        }
        XCTAssertTrue(LauncherArcCommitPolicy.shouldRequireHaloActiveForFallbackRestore())
    }
}
