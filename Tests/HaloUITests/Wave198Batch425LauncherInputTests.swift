import CoreGraphics
import Foundation
import HaloCore
import XCTest
@testable import HaloUI

final class Wave198Batch425LauncherInputTests: XCTestCase {
    // MARK: - Bug 425-1: GridScrollRouting.effectiveHasShift

    func test_gridScrollRouting_effectiveHasShift_fullTruthTable() {
        let nonShiftModifierSets: [HotkeyModifiers] = [
            [],
            [.command],
            [.option],
            [.control],
            [.command, .option],
            [.command, .control],
            [.option, .control],
            [.command, .option, .control],
        ]
        let shiftModifierSets: [HotkeyModifiers] = [
            [.shift],
            [.shift, .command],
            [.shift, .option],
            [.shift, .control],
            [.shift, .command, .option],
            [.shift, .command, .control],
            [.shift, .option, .control],
            [.shift, .command, .option, .control],
        ]

        for mods in nonShiftModifierSets {
            XCTAssertFalse(
                GridScrollRouting.effectiveHasShift(rawHasShift: false, heldSummonModifiers: mods),
                "rawHasShift=false must always stay false (held=\(mods.symbols))"
            )
            XCTAssertTrue(
                GridScrollRouting.effectiveHasShift(rawHasShift: true, heldSummonModifiers: mods),
                "rawHasShift=true must stay true when .shift is not in heldSummonModifiers (held=\(mods.symbols))"
            )
        }

        for mods in shiftModifierSets {
            XCTAssertFalse(
                GridScrollRouting.effectiveHasShift(rawHasShift: false, heldSummonModifiers: mods),
                "rawHasShift=false must stay false when .shift is held (held=\(mods.symbols))"
            )
            XCTAssertFalse(
                GridScrollRouting.effectiveHasShift(rawHasShift: true, heldSummonModifiers: mods),
                "rawHasShift=true must be stripped when .shift is part of heldSummonModifiers (held=\(mods.symbols))"
            )
        }
    }

    // MARK: - Bug 425-1: GridScrollRouting.resolve with held summon Shift

    func test_gridScrollRouting_resolve_trackpadStripsHeldSummonShiftFor2DPan() {
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 4,
                deltaY: -18,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true,
                heldSummonModifiers: [.shift, .command]
            ),
            .pan(delta: CGSize(width: 4, height: -18), usesDiscreteEndPhase: false)
        )

        // Phased non-precise gesture also preserves 2D scaled pan when Shift is stripped.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 1,
                deltaY: -2,
                hasPreciseScrollingDeltas: false,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true,
                heldSummonModifiers: [.shift]
            ),
            .pan(delta: CGSize(width: 12, height: -24), usesDiscreteEndPhase: false)
        )
    }

    func test_gridScrollRouting_resolve_discreteWheelStripsHeldSummonShiftForZoom() {
        if case .zoom(let factor) = GridScrollRouting.resolve(
            deltaX: 0,
            deltaY: 2,
            hasPreciseScrollingDeltas: false,
            hasPhase: false,
            hasMomentumPhase: false,
            hasShift: true,
            heldSummonModifiers: [.shift, .option]
        ) {
            XCTAssertEqual(factor, exp(0.22), accuracy: 0.0001)
        } else {
            XCTFail("Expected discrete vertical wheel with held summon Shift to zoom")
        }

        // Pure horizontal tilt on discrete wheel still pans horizontally even when summon Shift is stripped.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: -2,
                deltaY: 0,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: true,
                heldSummonModifiers: [.shift, .control]
            ),
            .pan(delta: CGSize(width: -56, height: 0), usesDiscreteEndPhase: true)
        )
    }

    func test_gridScrollRouting_resolve_activeUserShiftStillPansHorizontallyWhenSummonHasNoShift() {
        let nonShiftHeldSets: [HotkeyModifiers] = [[], [.command, .option], [.control]]

        for held in nonShiftHeldSets {
            // Trackpad: active user Shift remaps vertical movement to horizontal pan.
            XCTAssertEqual(
                GridScrollRouting.resolve(
                    deltaX: 4,
                    deltaY: -18,
                    hasPreciseScrollingDeltas: true,
                    hasPhase: true,
                    hasMomentumPhase: false,
                    hasShift: true,
                    heldSummonModifiers: held
                ),
                .pan(delta: CGSize(width: -18, height: 0), usesDiscreteEndPhase: false),
                "Expected trackpad horizontal pan with active Shift (held=\(held.symbols))"
            )

            // Discrete wheel: active user Shift remaps vertical ticks to horizontal pan instead of zoom.
            XCTAssertEqual(
                GridScrollRouting.resolve(
                    deltaX: 0,
                    deltaY: 2,
                    hasPreciseScrollingDeltas: false,
                    hasPhase: false,
                    hasMomentumPhase: false,
                    hasShift: true,
                    heldSummonModifiers: held
                ),
                .pan(delta: CGSize(width: 56, height: 0), usesDiscreteEndPhase: true),
                "Expected discrete wheel horizontal pan with active Shift (held=\(held.symbols))"
            )
        }
    }

    // MARK: - Bug 425-2: LauncherArcCommitPolicy.resolvedWindowCommit

    private func makeArc(
        bundleID: String = "com.apple.Safari",
        axGranted: Bool = true,
        isAppRunning: Bool = true,
        windows: [AppWindowSummary]
    ) -> ActiveArc {
        var arc = ActiveArc(
            slotIndex: 0,
            bundleID: bundleID,
            appName: "Safari",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide)],
            appIsFullscreen: false,
            axGranted: axGranted,
            isAppRunning: isAppRunning
        )
        arc.windows = windows
        return arc
    }

    func test_resolvedWindowCommit_returnsExactDisplayedWindowAndSupportsCaseVariantBundleID() {
        let windows = [
            AppWindowSummary(id: 10, title: "Docs — Safari", isMinimized: false),
            AppWindowSummary(id: 20, title: "Release Notes", isMinimized: true),
            AppWindowSummary(id: 30, title: "Inbox", isMinimized: false),
        ]
        let arc = makeArc(bundleID: "com.apple.Safari", windows: windows)

        let resolved = LauncherArcCommitPolicy.resolvedWindowCommit(
            isCommitting: false,
            activeArc: arc,
            windowID: 20,
            bundleID: "  COM.APPLE.SAFARI  "
        )
        XCTAssertEqual(resolved, windows[1])
    }

    func test_resolvedWindowCommit_rejectsCommittingOrMissingArc() {
        let windows = [
            AppWindowSummary(id: 1, title: "Window A", isMinimized: false),
            AppWindowSummary(id: 2, title: "Window B", isMinimized: false),
        ]
        let arc = makeArc(windows: windows)

        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: true,
                activeArc: arc,
                windowID: 1,
                bundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: nil,
                windowID: 1,
                bundleID: "com.apple.Safari"
            )
        )
    }

    func test_resolvedWindowCommit_rejectsNotRunningOrAXNotGranted() {
        let windows = [
            AppWindowSummary(id: 1, title: "Window A", isMinimized: false),
            AppWindowSummary(id: 2, title: "Window B", isMinimized: false),
        ]

        let notRunningArc = makeArc(axGranted: true, isAppRunning: false, windows: windows)
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: notRunningArc,
                windowID: 1,
                bundleID: "com.apple.Safari"
            )
        )

        let noAXArc = makeArc(axGranted: false, isAppRunning: true, windows: windows)
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: noAXArc,
                windowID: 1,
                bundleID: "com.apple.Safari"
            )
        )
    }

    func test_resolvedWindowCommit_rejectsMismatchedOrBlankBundleIDAndNegativeWindowID() {
        let windows = [
            AppWindowSummary(id: 0, title: "Window A", isMinimized: false),
            AppWindowSummary(id: 1, title: "Window B", isMinimized: false),
        ]
        let arc = makeArc(bundleID: "com.apple.Safari", windows: windows)

        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 0,
                bundleID: "com.apple.Terminal"
            )
        )
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 0,
                bundleID: "   "
            )
        )
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: -1,
                bundleID: "com.apple.Safari"
            )
        )
    }

    func test_resolvedWindowCommit_rejectsInsufficientDisplayedWindowsOrMaxDisplayedBelowTwo() {
        let emptyArc = makeArc(windows: [])
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: emptyArc,
                windowID: 0,
                bundleID: "com.apple.Safari"
            )
        )

        let singleWindowArc = makeArc(windows: [
            AppWindowSummary(id: 1, title: "Only Window", isMinimized: false),
        ])
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: singleWindowArc,
                windowID: 1,
                bundleID: "com.apple.Safari"
            )
        )

        let twoWindowArc = makeArc(windows: [
            AppWindowSummary(id: 1, title: "Window A", isMinimized: false),
            AppWindowSummary(id: 2, title: "Window B", isMinimized: false),
        ])
        for invalidMax in [-1, 0, 1] {
            XCTAssertNil(
                LauncherArcCommitPolicy.resolvedWindowCommit(
                    isCommitting: false,
                    activeArc: twoWindowArc,
                    windowID: 1,
                    bundleID: "com.apple.Safari",
                    maxDisplayedWindows: invalidMax
                ),
                "Expected nil when maxDisplayedWindows=\(invalidMax)"
            )
        }
    }

    func test_resolvedWindowCommit_rejectsStaleAbsentAndOverflowWindowIDs() {
        let windows = (0..<7).map { idx in
            AppWindowSummary(id: 100 + idx, title: "Window \(idx)", isMinimized: idx % 2 == 1)
        }
        let arc = makeArc(windows: windows)

        // All displayed windows (0..<5) resolve cleanly.
        for idx in 0..<WindowSwitcher.maxDisplayedWindows {
            XCTAssertEqual(
                LauncherArcCommitPolicy.resolvedWindowCommit(
                    isCommitting: false,
                    activeArc: arc,
                    windowID: 100 + idx,
                    bundleID: "com.apple.Safari"
                ),
                windows[idx]
            )
        }

        // Overflow windows (index 5 and 6) are not displayed and must be rejected.
        for overflowID in [105, 106] {
            XCTAssertNil(
                LauncherArcCommitPolicy.resolvedWindowCommit(
                    isCommitting: false,
                    activeArc: arc,
                    windowID: overflowID,
                    bundleID: "com.apple.Safari"
                ),
                "Expected overflow windowID=\(overflowID) to be rejected"
            )
        }

        // Stale / absent windowID must be rejected.
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 999,
                bundleID: "com.apple.Safari"
            )
        )
    }

    func test_resolvedWindowCommit_rejectsBlankOrWhitespaceTitle() {
        let windows = [
            AppWindowSummary(id: 1, title: "Valid Window", isMinimized: false),
            AppWindowSummary(id: 2, title: "", isMinimized: false),
            AppWindowSummary(id: 3, title: "   \n\t  ", isMinimized: false),
        ]
        let arc = makeArc(windows: windows)

        XCTAssertEqual(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 1,
                bundleID: "com.apple.Safari"
            ),
            windows[0]
        )
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 2,
                bundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            LauncherArcCommitPolicy.resolvedWindowCommit(
                isCommitting: false,
                activeArc: arc,
                windowID: 3,
                bundleID: "com.apple.Safari"
            )
        )
    }
}
