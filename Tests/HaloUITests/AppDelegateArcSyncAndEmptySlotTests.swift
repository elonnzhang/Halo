import AppKit
import XCTest
import HaloCore
@testable import HaloUI

final class AppDelegateArcSyncAndEmptySlotTests: XCTestCase {
    private typealias Candidate = NSWorkspaceArcRuntime.ArcProcessCandidate

    // MARK: - LauncherLiveArcRunningPolicy

    func test_liveArcRunningPolicy_matchesActiveArcInitialRunningState() {
        let samples: [pid_t?] = [nil, 1, 42, 4242, Int32.max]
        for pid in samples {
            let liveResult = LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: pid)
            let initialResult = ActiveArc.resolveInitialRunningState(liveProcessIdentifier: pid)
            XCTAssertEqual(
                liveResult,
                initialResult,
                "Live running policy must match ActiveArc.resolveInitialRunningState for pid=\(String(describing: pid))"
            )
        }
        XCTAssertFalse(LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: nil))
        XCTAssertTrue(LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: 1))
        XCTAssertTrue(LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: 4242))
    }

    func test_liveArcRunningPolicy_withSelectTargets_excludesSelfProhibitedTerminatedAndInvalidPIDs() {
        let liveRegular = Candidate(processIdentifier: 201, isTerminated: false, activationPolicy: .regular)
        let liveAccessory = Candidate(processIdentifier: 202, isTerminated: false, activationPolicy: .accessory)
        let prohibited = Candidate(processIdentifier: 203, isTerminated: false, activationPolicy: .prohibited)
        let terminatedRegular = Candidate(processIdentifier: 204, isTerminated: true, activationPolicy: .regular)
        let terminatedAccessory = Candidate(processIdentifier: 205, isTerminated: true, activationPolicy: .accessory)
        let zeroPID = Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .regular)
        let negativePID = Candidate(processIdentifier: -7, isTerminated: false, activationPolicy: .accessory)

        // 1. Halo's own bundle ID always resolves to not running even when live regular/accessory instances exist.
        for selfTarget in [
            "com.halo.launcher",
            "COM.HALO.LAUNCHER",
            "  com.halo.launcher \n",
        ] {
            let selfTargets = NSWorkspaceArcRuntime.selectTargets(
                bundleID: selfTarget,
                selfBundleID: "com.halo.launcher",
                candidates: [liveRegular, liveAccessory]
            )
            XCTAssertFalse(
                LauncherLiveArcRunningPolicy.isTargetRunning(
                    liveArcTargetPID: selfTargets.first?.processIdentifier
                ),
                "Self bundle ID \(selfTarget.debugDescription) must never resolve as running"
            )
        }

        // 2. Prohibited helpers, terminated instances, and non-positive PIDs always resolve to false.
        let nonActionableTargets = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "com.example.helper",
            selfBundleID: "com.halo.launcher",
            candidates: [prohibited, terminatedRegular, terminatedAccessory, zeroPID, negativePID]
        )
        XCTAssertTrue(nonActionableTargets.isEmpty)
        XCTAssertFalse(
            LauncherLiveArcRunningPolicy.isTargetRunning(
                liveArcTargetPID: nonActionableTargets.first?.processIdentifier
            )
        )

        // 3. External live regular or accessory targets resolve to true.
        let regularTargets = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "com.example.app",
            selfBundleID: "com.halo.launcher",
            candidates: [prohibited, terminatedRegular, liveRegular]
        )
        XCTAssertTrue(
            LauncherLiveArcRunningPolicy.isTargetRunning(
                liveArcTargetPID: regularTargets.first?.processIdentifier
            )
        )

        let accessoryTargets = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "com.example.menubar",
            selfBundleID: "com.halo.launcher",
            candidates: [prohibited, terminatedAccessory, liveAccessory]
        )
        XCTAssertTrue(
            LauncherLiveArcRunningPolicy.isTargetRunning(
                liveArcTargetPID: accessoryTargets.first?.processIdentifier
            )
        )
    }

    func test_liveArcRunningPolicy_withPrimaryArcTarget_excludesSelfOnLiveFinder() {
        guard NSRunningApplication.haloLiveInstance(forBundleID: "com.apple.finder") != nil else {
            return
        }
        let selfExcludedPID = NSWorkspaceArcRuntime.primaryArcTarget(
            forBundleID: "com.apple.finder",
            selfBundleID: "com.apple.finder"
        )?.processIdentifier
        XCTAssertFalse(
            LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: selfExcludedPID)
        )

        let externalPID = NSWorkspaceArcRuntime.primaryArcTarget(
            forBundleID: "com.apple.finder",
            selfBundleID: "com.halo.launcher"
        )?.processIdentifier
        XCTAssertTrue(
            LauncherLiveArcRunningPolicy.isTargetRunning(liveArcTargetPID: externalPID)
        )
    }

    // MARK: - LauncherEmptySlotCommitPolicy

    func test_emptySlotCommitPolicy_exhaustive4CaseTruthTable() {
        var casesChecked = 0
        for canPinEmptySlot in [false, true] {
            for canOpenSecondaryWindow in [false, true] {
                casesChecked += 1
                let expected: LauncherEmptySlotCommitPolicy.Decision =
                    (canPinEmptySlot && canOpenSecondaryWindow)
                    ? .openPinPicker
                    : .cancelAndRestoreFocus
                XCTAssertEqual(
                    LauncherEmptySlotCommitPolicy.resolve(
                        canPinEmptySlot: canPinEmptySlot,
                        canOpenSecondaryWindow: canOpenSecondaryWindow
                    ),
                    expected,
                    "Unexpected decision for canPinEmptySlot=\(canPinEmptySlot), canOpenSecondaryWindow=\(canOpenSecondaryWindow)"
                )
            }
        }
        XCTAssertEqual(casesChecked, 4)
    }

    func test_emptySlotCommitPolicy_blocksPinPickerWhenSecondaryWindowGateBlocks() {
        // Modal window active -> cancels and restores focus instead of stranding focus.
        let modalBlocked = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: true,
            isCapturingHotkey: false
        )
        XCTAssertEqual(
            LauncherEmptySlotCommitPolicy.resolve(
                canPinEmptySlot: true,
                canOpenSecondaryWindow: modalBlocked
            ),
            .cancelAndRestoreFocus
        )

        // Hotkey capture active -> cancels and restores focus.
        let captureBlocked = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: false,
            isCapturingHotkey: true
        )
        XCTAssertEqual(
            LauncherEmptySlotCommitPolicy.resolve(
                canPinEmptySlot: true,
                canOpenSecondaryWindow: captureBlocked
            ),
            .cancelAndRestoreFocus
        )

        // Gate open & slot pinnable -> opens Pin Picker.
        let gateOpen = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
            hasModalWindow: false,
            isCapturingHotkey: false
        )
        XCTAssertEqual(
            LauncherEmptySlotCommitPolicy.resolve(
                canPinEmptySlot: true,
                canOpenSecondaryWindow: gateOpen
            ),
            .openPinPicker
        )
    }
}
