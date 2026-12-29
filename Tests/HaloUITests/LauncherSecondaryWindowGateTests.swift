import XCTest
@testable import HaloUI

final class LauncherSecondaryWindowGateTests: XCTestCase {
    // MARK: - LauncherSecondaryWindowGate.canOpenSecondaryWindow

    func test_canOpenSecondaryWindow_exhaustive4CombinationTruthTable() {
        let cases: [(hasModalWindow: Bool, isCapturingHotkey: Bool, expected: Bool)] = [
            (false, false, true),
            (false, true,  false),
            (true,  false, false),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.hasModalWindow ? 2 : 0) | (c.isCapturingHotkey ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: c.hasModalWindow,
                    isCapturingHotkey: c.isCapturingHotkey
                ),
                c.expected,
                "Mismatch for hasModalWindow=\(c.hasModalWindow) isCapturingHotkey=\(c.isCapturingHotkey)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    // MARK: - Simulated openActionEditor & secondary window flows

    func test_openActionEditorFlow_blocksBothOpenSettingsAndFocusActionsTabWhenModalOrCapturing() {
        struct ActionEditorFlow {
            var openSettingsCount = 0
            var focusedBundleIDs: [String] = []
            var events: [String] = []

            mutating func openActionEditor(
                forBundleID bundleID: String,
                hasModalWindow: Bool,
                isCapturingHotkey: Bool
            ) {
                guard LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: hasModalWindow,
                    isCapturingHotkey: isCapturingHotkey
                ) else {
                    return
                }
                openSettingsCount += 1
                events.append("openSettings")
                focusedBundleIDs.append(bundleID)
                events.append("focusActionsTab:\(bundleID)")
            }
        }

        // Blocked while capturing hotkey (prevents yanking Settings off Controls tab mid-recording).
        var capturingFlow = ActionEditorFlow()
        capturingFlow.openActionEditor(
            forBundleID: "com.apple.Safari",
            hasModalWindow: false,
            isCapturingHotkey: true
        )
        XCTAssertEqual(capturingFlow.openSettingsCount, 0)
        XCTAssertTrue(capturingFlow.focusedBundleIDs.isEmpty)

        // Blocked while an app-modal window is open.
        var modalFlow = ActionEditorFlow()
        modalFlow.openActionEditor(
            forBundleID: "com.apple.Safari",
            hasModalWindow: true,
            isCapturingHotkey: false
        )
        XCTAssertEqual(modalFlow.openSettingsCount, 0)
        XCTAssertTrue(modalFlow.focusedBundleIDs.isEmpty)

        // Blocked when both modal and hotkey capture are active.
        var bothFlow = ActionEditorFlow()
        bothFlow.openActionEditor(
            forBundleID: "com.apple.Safari",
            hasModalWindow: true,
            isCapturingHotkey: true
        )
        XCTAssertEqual(bothFlow.openSettingsCount, 0)
        XCTAssertTrue(bothFlow.focusedBundleIDs.isEmpty)

        // Allowed only when neither modal nor hotkey capture is active; runs both in order.
        var allowedFlow = ActionEditorFlow()
        allowedFlow.openActionEditor(
            forBundleID: "com.apple.Safari",
            hasModalWindow: false,
            isCapturingHotkey: false
        )
        XCTAssertEqual(allowedFlow.openSettingsCount, 1)
        XCTAssertEqual(allowedFlow.focusedBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(allowedFlow.events, ["openSettings", "focusActionsTab:com.apple.Safari"])
    }
}
