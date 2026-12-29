import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ActionArcLiveSyncTests: XCTestCase {
    private func makeCustomAction() -> HaloAction {
        HaloAction(
            id: UUID(),
            label: "Docs",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "globe"
        )
    }

    private func makeWindows() -> [AppWindowSummary] {
        [
            AppWindowSummary(id: 101, title: "Editor", isMinimized: false),
            AppWindowSummary(id: 102, title: "Terminal", isMinimized: true),
        ]
    }

    // MARK: - LauncherActionArcSyncPolicy

    func test_metadataFetchAction_exhaustive8CaseTruthTable() {
        var seen = Set<Int>()
        for wasRunning in [false, true] {
            for isRunning in [false, true] {
                for axGranted in [false, true] {
                    let mask = (wasRunning ? 4 : 0)
                        | (isRunning ? 2 : 0)
                        | (axGranted ? 1 : 0)
                    seen.insert(mask)

                    let expected: LauncherActionArcSyncPolicy.MetadataFetchAction
                    if wasRunning && !isRunning {
                        expected = .cancelInFlight
                    } else if !wasRunning && isRunning && axGranted {
                        expected = .startFetches
                    } else {
                        expected = .none
                    }

                    XCTAssertEqual(
                        LauncherActionArcSyncPolicy.metadataFetchAction(
                            wasAppRunning: wasRunning,
                            isAppRunning: isRunning,
                            axGranted: axGranted
                        ),
                        expected,
                        "Mismatch for wasRunning=\(wasRunning) isRunning=\(isRunning) axGranted=\(axGranted)"
                    )
                }
            }
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    // MARK: - HaloState end-to-end live running-state & AX metadata sync

    func test_haloState_liveRunningStateSync_preservesSessionAndSyncsFullscreenAndWindows() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(2)

        let bundleID = "com.test.livearc"
        let custom = makeCustomAction()
        let initialArc = ActiveArc(
            slotIndex: 2,
            bundleID: bundleID,
            appName: "LiveArc",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .custom(custom),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: false
        )
        state.showArc(initialArc)

        guard let presentedSessionID = state.activeArc?.sessionID else {
            return XCTFail("Expected activeArc to be presented")
        }
        XCTAssertEqual(state.activeArc?.isAppRunning, false)

        // While not running, built-in chips cannot hover and AX metadata updates are ignored.
        state.updateArcPointer(chip: 0, pointerMoved: true)
        XCTAssertNil(state.arcHoverChip)
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 2)
        state.updateActiveArcWindows(makeWindows(), forBundleID: bundleID, slotIndex: 2)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // App launches in the background -> transitions to running, preserving sessionID.
        XCTAssertEqual(
            LauncherActionArcSyncPolicy.metadataFetchAction(
                wasAppRunning: false,
                isAppRunning: true,
                axGranted: true
            ),
            .startFetches
        )
        state.updateActiveArcRunningState(true, forBundleID: bundleID)
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        XCTAssertEqual(state.activeArc?.sessionID, presentedSessionID)

        // Built-in chips now hover cleanly, and async fullscreen + window fetches land on the same session.
        state.updateArcPointer(chip: 1, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 1)

        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 2)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.sessionID, presentedSessionID)

        let windows = makeWindows()
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 2)
        XCTAssertEqual(state.activeArc?.windows, windows)
        XCTAssertEqual(state.activeArc?.sessionID, presentedSessionID)

        // Focus a window capsule via keyboard, then re-hover a built-in chip to test quit cleanup.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        state.arcHoverChip = 0

        // App quits in the background -> cancels metadata and clears fullscreen, windows, built-in hover, and window focus.
        XCTAssertEqual(
            LauncherActionArcSyncPolicy.metadataFetchAction(
                wasAppRunning: true,
                isAppRunning: false,
                axGranted: true
            ),
            .cancelInFlight
        )
        state.updateActiveArcRunningState(false, forBundleID: bundleID)
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
        XCTAssertEqual(state.activeArc?.sessionID, presentedSessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcSelectedWindowIndex)
    }
}
