import XCTest
@testable import HaloUI

final class SettingsWindowShortcutAndOverflowPolicyTests: XCTestCase {
    // MARK: - SettingsWindowShortcutPolicy (exhaustive 2^10 = 1,024 truth table)

    func test_settingsWindowShortcutPolicy_blocksTextEditingHotkeyCaptureModalsSheetsAndPausedStates() {
        var totalCases = 0
        var allowedCases = 0

        for mask in 0..<(1 << 10) {
            let isTargetWindow = (mask & (1 << 0)) != 0
            let isKeyWindow = (mask & (1 << 1)) != 0
            let isWindowOpen = (mask & (1 << 2)) != 0
            let isMiniaturized = (mask & (1 << 3)) != 0
            let isSystemSuspended = (mask & (1 << 4)) != 0
            let hasAttachedSheet = (mask & (1 << 5)) != 0
            let hasBlockingChildWindow = (mask & (1 << 6)) != 0
            let hasModalWindow = (mask & (1 << 7)) != 0
            let isCapturingHotkey = (mask & (1 << 8)) != 0
            let isEditingText = (mask & (1 << 9)) != 0

            let expected = isTargetWindow
                && isKeyWindow
                && isWindowOpen
                && !isMiniaturized
                && !isSystemSuspended
                && !hasAttachedSheet
                && !hasBlockingChildWindow
                && !hasModalWindow
                && !isCapturingHotkey
                && !isEditingText

            let actual = SettingsWindowShortcutPolicy.shouldHandleWindowShortcut(
                isTargetWindow: isTargetWindow,
                isKeyWindow: isKeyWindow,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                hasAttachedSheet: hasAttachedSheet,
                hasBlockingChildWindow: hasBlockingChildWindow,
                hasModalWindow: hasModalWindow,
                isCapturingHotkey: isCapturingHotkey,
                isEditingText: isEditingText
            )

            XCTAssertEqual(
                actual,
                expected,
                "Mismatch for mask=\(mask) (target=\(isTargetWindow), key=\(isKeyWindow), open=\(isWindowOpen), mini=\(isMiniaturized), suspended=\(isSystemSuspended), sheet=\(hasAttachedSheet), child=\(hasBlockingChildWindow), modal=\(hasModalWindow), capture=\(isCapturingHotkey), editing=\(isEditingText))"
            )
            totalCases += 1
            if actual { allowedCases += 1 }
        }

        XCTAssertEqual(totalCases, 1024)
        XCTAssertEqual(allowedCases, 1)
    }

    // MARK: - SettingsWindowVisibilityPolicy.shouldCommitOverflowMetadataWarmup (exhaustive 2^5 = 32 truth table)

    func test_settingsWindowVisibilityPolicy_shouldCommitOverflowMetadataWarmup_matrix() {
        var totalCases = 0
        var allowedCases = 0

        for mask in 0..<(1 << 5) {
            let isTaskCancelled = (mask & (1 << 0)) != 0
            let isMatchingKey = (mask & (1 << 1)) != 0
            let isWindowOpen = (mask & (1 << 2)) != 0
            let isMiniaturized = (mask & (1 << 3)) != 0
            let isSystemSuspended = (mask & (1 << 4)) != 0

            let expected = !isTaskCancelled
                && isMatchingKey
                && isWindowOpen
                && !isMiniaturized
                && !isSystemSuspended

            let actual = SettingsWindowVisibilityPolicy.shouldCommitOverflowMetadataWarmup(
                isTaskCancelled: isTaskCancelled,
                isMatchingKey: isMatchingKey,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended
            )

            XCTAssertEqual(
                actual,
                expected,
                "Mismatch for mask=\(mask) (cancelled=\(isTaskCancelled), matchingKey=\(isMatchingKey), open=\(isWindowOpen), mini=\(isMiniaturized), suspended=\(isSystemSuspended))"
            )
            totalCases += 1
            if actual { allowedCases += 1 }
        }

        XCTAssertEqual(totalCases, 32)
        XCTAssertEqual(allowedCases, 1)
    }
}
